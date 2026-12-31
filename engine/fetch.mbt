///|
/// Models which spans and attribute values a query gets to see.
///
/// Tempo answers a search in two steps. It first turns the query into a flat
/// list of conditions and fetches the spans that satisfy them, keeping only the
/// values the conditions asked for; then it evaluates the query on what came
/// back. The first step is observable: `{ .n > 5 || true }` returns only spans
/// with `.n > 5`, `{ .n = 2.0 }` never sees the integer 2, and stages after
/// `select()` cannot read attributes that nothing before it mentioned.
///
/// `FetchPlan` reproduces that step over an in-memory store. It was derived
/// from the answers of a Tempo v2.9.5 binary, not from its source.

///|
/// Conditions that decide whether one stored value is returned. A value passes
/// when any of them holds; `any_value` accepts everything.
priv struct ValueFilter {
  mut any_value : Bool
  /// The query also asks for the bare value, without comparing it
  mut requested : Bool
  /// How many conditions were added
  mut conditions : Int32
  tests : Array[(@ast.BinaryOp, @model.AttrValue)]
}

///|
fn ValueFilter::new() -> ValueFilter {
  { any_value: false, requested: false, conditions: 0, tests: [], }
}

///|
fn ValueFilter::add(
  self : ValueFilter,
  test_op : @ast.BinaryOp?,
  operand : @model.AttrValue,
) -> Unit {
  self.conditions = self.conditions + 1
  match test_op {
    None => self.any_value = true
    Some(op) => self.tests.push((op, operand))
  }
}

///|
fn ValueFilter::clear(self : ValueFilter) -> Unit {
  self.any_value = false
  self.requested = false
  self.conditions = 0
  self.tests.clear()
}

///|
/// See `AttrPool::drop_pointless_conditions`.
fn ValueFilter::drop_pointless_conditions(self : ValueFilter) -> Unit {
  if self.requested {
    self.tests.clear()
    self.conditions = 1
    return
  }
  let tests = self.tests.copy()
  self.tests.clear()
  for i, one in tests {
    if tests[:i].iter().any(earlier => earlier == one) {
      self.conditions = self.conditions - 1
    } else {
      self.tests.push(one)
    }
  }
}

///|
/// The value types that comparisons search among generic attributes. A status, a
/// kind and a duration are not among them: attributes are never stored as one,
/// so a comparison with those reads nothing.
fn ValueFilter::searched_types(
  self : ValueFilter,
) -> Array[@semantics.StaticType] {
  let types : Array[@semantics.StaticType] = []
  for entry in self.tests {
    let (_, operand) = entry
    let t = @semantics.type_of_value(operand)
    if operand is (Str(_) | Int(_) | Float(_) | Bool(_)) && !types.contains(t) {
      types.push(t)
    }
  }
  types
}

///|
fn ValueFilter::reads_nothing(self : ValueFilter) -> Bool {
  !self.any_value && self.searched_types().is_empty()
}

///|
/// An attribute as the query spells it: `.a` and `span.a` are different names
/// even where they read the same value.
#derive(Eq)
priv struct QueryName {
  key : String
  unscoped : Bool
}

///|
/// `test_op` is `None` when the query needs the value without comparing it.
#derive(Eq)
priv struct AttrCondition {
  name : QueryName
  test_op : @ast.BinaryOp?
  operand : @model.AttrValue
  in_own_column : Bool
}

///|
/// Attributes of one scope. Generic attributes share a single filter because
/// they live in the same value columns; well-known ones have their own column.
priv struct AttrPool {
  keys : Map[String, Unit]
  /// Keys that some condition looks up among the generic attributes
  generic_keys : Map[String, Unit]
  shared : ValueFilter
  /// Every condition behind these filters
  conditions : Array[AttrCondition]
  /// Names that some condition uses, and those that one uses without comparing
  names : Array[QueryName]
  bare_names : Array[QueryName]
  dedicated : Map[String, ValueFilter]
}

///|
fn AttrPool::new() -> AttrPool {
  {
    keys: Map([]),
    generic_keys: Map([]),
    shared: ValueFilter::new(),
    conditions: [],
    names: [],
    bare_names: [],
    dedicated: Map([]),
  }
}

///|
/// Attributes that the storage format keeps in columns of their own, with the
/// type of that column. Values of any other type stay with the generic ones.
fn dedicated_column(
  scope : @ast.AttrScope,
  key : String,
) -> @semantics.StaticType? {
  match (scope, key) {
    (
      Resource,
      "service.name"
      | "cluster"
      | "namespace"
      | "pod"
      | "container"
      | "k8s.cluster.name"
      | "k8s.namespace.name"
      | "k8s.pod.name"
      | "k8s.container.name",
    ) => Some(TString)
    (Span, "http.method" | "http.url") => Some(TString)
    (Span, "http.status_code") => Some(TInt)
    _ => None
  }
}

///|
fn AttrPool::add(
  self : AttrPool,
  scope : @ast.AttrScope,
  name : QueryName,
  test_op : @ast.BinaryOp?,
  operand : @model.AttrValue,
) -> Unit {
  self.keys[name.key] = ()
  self.names.push(name)
  if test_op is None {
    self.bare_names.push(name)
  }
  // Only a comparison with another type looks beyond an attribute's own column
  let in_own_column = match dedicated_column(scope, name.key) {
    Some(column_type) => {
      ignore(self.dedicated.get_or_init(name.key, ValueFilter::new))
      test_op is None || @semantics.type_of_value(operand) == column_type
    }
    None => false
  }
  self.store({ name, test_op, operand, in_own_column, })
}

///|
/// Puts a condition where the values it asks for are stored.
fn AttrPool::store(self : AttrPool, condition : AttrCondition) -> Unit {
  let { name, test_op, operand, in_own_column, } = condition
  self.conditions.push(condition)
  if in_own_column {
    self.dedicated.get_or_init(name.key, ValueFilter::new).add(test_op, operand)
  } else {
    self.generic_keys[name.key] = ()
    self.shared.add(test_op, operand)
  }
}

///|
/// When conditions are alternatives, asking whether an attribute exists makes
/// its other conditions pointless, and so does repeating one. For an attribute
/// with a column of its own this also stops the search for other types.
fn AttrPool::drop_pointless_conditions(self : AttrPool) -> Unit {
  let conditions = self.conditions.copy()
  self.conditions.clear()
  self.generic_keys.clear()
  self.shared.clear()
  for _, column in self.dedicated {
    column.clear()
  }
  for i, condition in conditions {
    let { name, test_op, .. } = condition
    let is_repeated = conditions[:i].iter().any(earlier => earlier == condition)
    if !is_repeated && (test_op is None || !self.bare_names.contains(name)) {
      self.store(condition)
    }
  }
}

///|
/// The filter that applies to a value of this attribute, or `None` when no
/// condition looks where the value is stored.
fn AttrPool::filter_for(
  self : AttrPool,
  key : String,
  in_own_column : Bool,
) -> ValueFilter? {
  if in_own_column {
    self.dedicated.get(key)
  } else if self.generic_keys.contains(key) {
    Some(self.shared)
  } else {
    None
  }
}

///|
priv struct FetchPlan {
  dialect : @semantics.Dialect
  cache : @semantics.RegexCache
  /// All filters are joined by `&&`
  mut conjunctive : Bool
  /// Some attribute is named without a scope
  mut unscoped : Bool
  /// Some filter has no conditions, so nothing can be ruled out
  mut every_span : Bool
  /// A structural operator asked for tree positions
  mut tree_positions : Bool
  /// Positions that structural operators load without a filter
  loaded_positions : Array[@ast.Intrinsic]
  span_attrs : AttrPool
  resource_attrs : AttrPool
  instrumentation_attrs : AttrPool
  event_attrs : AttrPool
  link_attrs : AttrPool
  intrinsics : Array[(@ast.Intrinsic, ValueFilter)]
  /// Extremes of event names and times, used the way column statistics are
  mut event_bounds : EventBounds?
  /// The same for columns of attribute values
  column_bounds : Map[String, (@model.AttrValue, @model.AttrValue)]
  /// The metrics function asks for something that cannot be fetched
  mut keeps_all : Bool
  /// A metrics query returns spans even when no condition gave a value
  mut keeps_empty : Bool
  /// What a metrics query reads besides its filters
  mut requested : FetchPlan?
  /// For the filter of `compare()`: the plan of the query around it
  mut outer : FetchPlan?
}

///|
fn FetchPlan::new(
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> FetchPlan {
  {
    dialect,
    cache,
    conjunctive: true,
    unscoped: false,
    every_span: dialect == Extended,
    tree_positions: false,
    loaded_positions: [],
    span_attrs: AttrPool::new(),
    resource_attrs: AttrPool::new(),
    instrumentation_attrs: AttrPool::new(),
    event_attrs: AttrPool::new(),
    link_attrs: AttrPool::new(),
    intrinsics: [],
    event_bounds: None,
    column_bounds: Map([]),
    keeps_all: false,
    keeps_empty: false,
    requested: None,
    outer: None,
  }
}

///|
/// Whether every condition must hold on a span. One attribute without a scope
/// is enough to make all conditions alternatives.
fn FetchPlan::all_required(self : FetchPlan) -> Bool {
  self.conjunctive && !self.unscoped
}

///|
fn FetchPlan::pool(self : FetchPlan, scope : @ast.AttrScope) -> AttrPool {
  match scope {
    Span | Unscoped => self.span_attrs
    Resource => self.resource_attrs
    Instrumentation => self.instrumentation_attrs
    Event => self.event_attrs
    Link => self.link_attrs
  }
}

///|
fn FetchPlan::intrinsic_filter(
  self : FetchPlan,
  intr : @ast.Intrinsic,
) -> ValueFilter? {
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    let (known, filter) = self.intrinsics[i]
    if known == intr {
      return Some(filter)
    }
  }
  None
}

///|
fn FetchPlan::has_conditions(self : FetchPlan) -> Bool {
  self.intrinsics.length() > 0 ||
  self.span_attrs.keys.length() > 0 ||
  self.resource_attrs.keys.length() > 0 ||
  self.instrumentation_attrs.keys.length() > 0 ||
  self.event_attrs.keys.length() > 0 ||
  self.link_attrs.keys.length() > 0
}

///|
/// Lets attribute conditions return values of every type.
fn FetchPlan::lift_attribute_types(self : FetchPlan) -> Unit {
  self.span_attrs.shared.any_value = true
  self.resource_attrs.shared.any_value = true
  self.instrumentation_attrs.shared.any_value = true
  self.event_attrs.shared.any_value = true
  self.link_attrs.shared.any_value = true
}

///|
/// Whether every intrinsic and resource column has a single condition.
fn FetchPlan::reads_each_once(self : FetchPlan) -> Bool {
  self.intrinsics.iter().all(fn(entry) { entry.1.conditions == 1 }) &&
  self.resource_attrs.names.length() <= self.resource_attrs.keys.length()
}

///|
/// Whether two conditions name the same intrinsic or attribute.
fn FetchPlan::repeats_a_name(self : FetchPlan) -> Bool {
  if self.intrinsics.iter().any(entry => entry.1.conditions > 1) {
    return true
  }
  let pools = [
    self.span_attrs,
    self.resource_attrs,
    self.instrumentation_attrs,
    self.event_attrs,
    self.link_attrs,
  ]
  pools.iter().any(pool => pool.names.length() > pool.keys.length())
}

///|
/// Whether the conditions name only intrinsics and `resource.service.name`.
fn FetchPlan::reads_only_built_ins(self : FetchPlan) -> Bool {
  self.span_attrs.keys.length() == 0 &&
  self.instrumentation_attrs.keys.length() == 0 &&
  self.event_attrs.keys.length() == 0 &&
  self.link_attrs.keys.length() == 0 &&
  self.resource_attrs.keys.keys().all(fn(key) { key == "service.name" })
}

///|
fn is_id_intrinsic(intr : @ast.Intrinsic) -> Bool {
  match intr {
    TraceId | SpanId | ParentId | LinkTraceId | LinkSpanId => true
    _ => false
  }
}

///|
fn id_text_length(intr : @ast.Intrinsic) -> Int32 {
  match intr {
    TraceId | LinkTraceId => 32
    _ => 16
  }
}

///|
fn is_id_text(text : String, max_length : Int32) -> Bool {
  text.length() <= max_length &&
  text
  .iter()
  .all(fn(c) { c is ('0'..<='9') || c is ('a'..<='f') || c is ('A'..<='F') })
}

///|
/// Explains why a comparison cannot run against its column, if it cannot:
/// ordering or matching an ID against hexadecimal text, a tree position or an
/// event offset against a float, an instrumentation name against a non-string.
fn unsupported_comparison(
  intr : @ast.Intrinsic,
  op : @ast.BinaryOp,
  operand : @model.AttrValue,
) -> String? {
  match (intr, operand) {
    (TraceId | SpanId | ParentId | LinkTraceId | LinkSpanId, Str(_)) if !(op
      is (Eq | NotEq)) =>
      Some("does not support \{@ast.format_binary_op(op)} with an ID")
    (NestedSetLeft | NestedSetRight | NestedSetParent, Float(_)) =>
      Some("can only be compared with an integer")
    (EventTimeSinceStart, Float(_)) =>
      Some("can only be compared with an integer or a duration")
    (InstrumentationName | InstrumentationVersion, v) if !(v is Str(_)) =>
      Some("can only be compared with a string")
    _ => None
  }
}

///|
/// Rejects unsupported comparisons even when no span would reach them. When
/// conditions are alternatives, also asking for the bare value makes its column
/// unconditional, and the comparison is left to evaluation.
fn FetchPlan::check_comparisons(self : FetchPlan) -> Unit raise EvalError {
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    let (intr, filter) = self.intrinsics[i]
    if filter.requested && !self.conjunctive {
      continue
    }
    for t = 0; t < filter.tests.length(); t = t + 1 {
      let (op, operand) = filter.tests[t]
      if unsupported_comparison(intr, op, operand) is Some(reason) {
        raise InvalidQuery("`\{@ast.format_intrinsic(intr)}` \{reason}")
      }
    }
  }
}

///|
/// Adds one condition. `test_op` is `None` when the query needs the value but
/// does not compare it with a constant.
fn FetchPlan::add_condition(
  self : FetchPlan,
  attr : @ast.AttributeRef,
  test_op : @ast.BinaryOp?,
  operand : @model.AttrValue,
) -> Unit {
  match attr {
    ScopedAttr(Unscoped, key) => {
      // An unscoped name may live in either scope, so no single condition can
      // be required any more
      let name : QueryName = { key, unscoped: true, }
      self.span_attrs.add(Span, name, test_op, operand)
      self.resource_attrs.add(Resource, name, test_op, operand)
      self.unscoped = true
    }
    ScopedAttr(scope, key) =>
      self.pool(scope).add(scope, { key, unscoped: false, }, test_op, operand)
    IntrinsicRef(intr) => {
      let filter = match self.intrinsic_filter(intr) {
        Some(f) => f
        None => {
          let f = ValueFilter::new()
          self.intrinsics.push((intr, f))
          f
        }
      }
      if test_op is None {
        filter.requested = true
      }
      filter.add(
        if has_index_test(intr, test_op, operand) {
          test_op
        } else {
          None
        },
        operand,
      )
    }
    // Only reachable in the extended dialect, which fetches everything
    ParentIntrinsic(_, _) | ParentScopedAttr(_, _) | ParentAttr(_) => ()
  }
}

///|
/// Whether some condition names an attribute with this very spelling.
fn FetchPlan::names(self : FetchPlan, attr : @ast.AttributeRef) -> Bool {
  let (scope, name) : (@ast.AttrScope, QueryName) = match attr {
    ScopedAttr(Unscoped, key) => (Span, { key, unscoped: true, })
    ScopedAttr(scope, key) => (scope, { key, unscoped: false, })
    IntrinsicRef(intr) => return !(self.intrinsic_filter(intr) is None)
    _ => return false
  }
  self.pool(scope).names.contains(name)
}

///|
/// Whether a comparison can be answered from the stored column. When it cannot,
/// every row is fetched and the comparison is left to evaluation: text that is
/// not an ID, a duration equal to a fraction of a nanosecond, and one compared
/// with a number that no duration can reach.
fn has_index_test(
  intr : @ast.Intrinsic,
  test_op : @ast.BinaryOp?,
  operand : @model.AttrValue,
) -> Bool {
  match (intr, operand) {
    (TraceId | SpanId | ParentId | LinkTraceId | LinkSpanId, Str(text)) =>
      is_id_text(text, id_text_length(intr))
    (Duration | TraceDuration, Float(f)) =>
      f.abs() < 9223372036854775808.0 &&
      (!(test_op is Some(Eq)) || f == f.floor())
    _ => true
  }
}

///|
/// Collects the conditions of a folded field expression.
fn FetchPlan::collect_expr(self : FetchPlan, expr : @ast.FieldExpr) -> Unit {
  match expr {
    Empty | Literal(_) => ()
    Attr(a) => self.add_condition(a, None, Nil)
    Unary(_, inner) => self.collect_expr(inner)
    Binary(
      Eq
      | NotEq
      | Lt
      | LtEq
      | Gt
      | GtEq
      | RegexEq
      | NotRegexEq as op,
      Attr(a),
      Literal(v),
    )
    // The operator is not mirrored: `5 < .n` asks for `.n < 5` and then finds
    // that no returned value satisfies `5 < .n`.
    | Binary(
      Eq
      | NotEq
      | Lt
      | LtEq
      | Gt
      | GtEq
      | RegexEq
      | NotRegexEq as op,
      Literal(v),
      Attr(a),
    ) =>
      if v is Nil {
        self.add_condition(a, None, Nil)
      } else {
        self.add_condition(a, Some(op), v)
      }
    Binary(_, Attr(a), rhs) => {
      self.add_condition(a, None, Nil)
      self.collect_expr(rhs)
    }
    Binary(_, Literal(_), rhs) => self.collect_expr(rhs)
    Binary(op, lhs, rhs) => {
      self.collect_expr(lhs)
      self.collect_expr(rhs)
      if op == Or {
        self.conjunctive = false
      }
    }
  }
}

///|
fn is_structural(op : @ast.StructuralOp) -> Bool {
  !(op is (Union | Or))
}

///|
/// Tree positions that a structural operator compares.
fn positions_used_by(op : @ast.StructuralOp) -> Array[@ast.Intrinsic] {
  match op {
    Child | Parent | NotChild | NotParent | UnionChild | UnionParent =>
      [NestedSetLeft, NestedSetParent]
    Sibling | NotSibling | UnionSibling => [NestedSetParent]
    Union | Or => []
    _ => [NestedSetLeft, NestedSetRight]
  }
}

///|
fn FetchPlan::collect_spanset(
  self : FetchPlan,
  expr : @ast.SpansetExpr,
) -> Unit {
  match expr {
    Selector(filter, _) =>
      if @semantics.references_span(filter) {
        self.collect_expr(filter)
      } else if !self.tree_positions && !(filter is Literal(Bool(false))) {
        self.every_span = true
      }
    BinarySpanset(op, lhs, rhs, _) => {
      if is_structural(op) {
        self.tree_positions = true
        self.loaded_positions.append(positions_used_by(op))
      }
      self.collect_spanset(lhs)
      self.collect_spanset(rhs)
      self.conjunctive = false
    }
    PipelineExpr(stages, _) => self.collect_stages(stages)
  }
}

///|
fn FetchPlan::collect_scalar(self : FetchPlan, expr : @ast.ScalarExpr) -> Unit {
  match expr {
    AggregateExpr(_, Some(e)) => self.collect_expr(e)
    _ => ()
  }
}

///|
/// Collects conditions stage by stage. `select()` ends the first step: later
/// stages run on the values gathered so far.
fn FetchPlan::collect_stages(
  self : FetchPlan,
  stages : Array[@ast.PipelineStage],
) -> Unit {
  for i = 0; i < stages.length(); i = i + 1 {
    match stages[i] {
      SpansetStage(expr, _) => self.collect_spanset(expr)
      By(expr, _) => {
        self.collect_expr(expr)
        self.conjunctive = false
      }
      ScalarFilter(_, lhs, rhs, _) => {
        self.collect_scalar(lhs)
        self.collect_scalar(rhs)
        self.conjunctive = false
      }
      Coalesce(_) => ()
      Select(_, _) | MetricsOp(_, _, _, _) | MetricsSecondStage(_, _, _) =>
        break
    }
  }
}

///|
/// Collects the conditions of everything from the first `select()` on, which
/// Tempo fetches in a second step.
fn FetchPlan::collect_second_step(
  self : FetchPlan,
  stages : Array[@ast.PipelineStage],
) -> Unit {
  let mut selected = false
  for i = 0; i < stages.length(); i = i + 1 {
    match stages[i] {
      Select(attrs, _) => {
        selected = true
        for k = 0; k < attrs.length(); k = k + 1 {
          self.add_condition(attrs[k], None, Nil)
        }
      }
      stage =>
        if selected {
          self.collect_stages([stage])
        } else if stage is SpansetStage(expr, _) {
          self.collect_nested_second_step(expr)
        }
    }
  }
}

///|
fn FetchPlan::collect_nested_second_step(
  self : FetchPlan,
  expr : @ast.SpansetExpr,
) -> Unit {
  match expr {
    Selector(_, _) => ()
    BinarySpanset(_, lhs, rhs, _) => {
      self.collect_nested_second_step(lhs)
      self.collect_nested_second_step(rhs)
    }
    PipelineExpr(stages, _) => self.collect_second_step(stages)
  }
}

///|
/// Builds the plan for a query whose field expressions are already folded.
fn FetchPlan::build(
  stages : Array[@ast.PipelineStage],
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> FetchPlan raise EvalError {
  let plan = FetchPlan::new(dialect, cache)
  plan.collect_stages(stages)
  if !plan.conjunctive {
    for entry in plan.intrinsics {
      entry.1.drop_pointless_conditions()
    }
    plan.span_attrs.drop_pointless_conditions()
    plan.resource_attrs.drop_pointless_conditions()
  }
  if dialect == Tempo295 {
    plan.check_comparisons()
    let second = FetchPlan::new(dialect, cache)
    second.collect_second_step(stages)
    second.check_comparisons()
  }
  if !plan.has_conditions() && !plan.tree_positions {
    plan.every_span = true
  }
  plan
}

///|
/// Attribute values as the storage layer returns them: one-element arrays read
/// as their element. Maps and bytes are not queryable, and of the arrays only
/// those whose elements are plain values of the same type.
fn stored_value(v : @model.AttrValue) -> @model.AttrValue {
  match v {
    Array([]) | Array([Array(_) | KvList(_) | Bytes(_) | Nil, ..]) => Nil
    Array([only]) => only
    Array([first, .. rest]) => {
      let element_type = @semantics.type_of_value(first)
      if rest.iter().all(x => @semantics.type_of_value(x) == element_type) {
        v
      } else {
        Nil
      }
    }
    KvList(_) | Bytes(_) => Nil
    _ => v
  }
}

///|
/// Runs the tests of a filter. Conditions on one column are alternatives, and
/// the evaluation that follows sorts them out. Where `separate` holds, each
/// condition of an all-required query is looked up on its own instead, so all
/// of them have to pass.
fn FetchPlan::filter_passes(
  self : FetchPlan,
  filter : ValueFilter,
  separate : Bool,
  test_passes : (@ast.BinaryOp, @model.AttrValue) -> Bool raise EvalError,
) -> Bool raise EvalError {
  let every = separate && self.all_required() && filter.tests.length() > 0
  if filter.any_value && !every {
    return true
  }
  for i = 0; i < filter.tests.length(); i = i + 1 {
    let (op, operand) = filter.tests[i]
    if test_passes(op, operand) != every {
      return !every
    }
  }
  every
}

///|
/// How many conditions of a column that is looked up separately return a value.
fn FetchPlan::passing_conditions(
  self : FetchPlan,
  filter : ValueFilter,
  value : @model.AttrValue,
) -> Int32 raise EvalError {
  // Conditions without a comparison always do
  let mut count = filter.conditions - filter.tests.length()
  for i = 0; i < filter.tests.length(); i = i + 1 {
    let (op, operand) = filter.tests[i]
    if self.compare(op, value, operand) {
      count = count + 1
    }
  }
  count
}

///|
/// Intrinsics of the trace, of the instrumentation scope and of events and
/// links: conditions on them are looked up separately.
fn looked_up_separately(intr : @ast.Intrinsic) -> Bool {
  match intr {
    TraceId
    | RootName
    | RootServiceName
    | TraceDuration
    | InstrumentationName
    | InstrumentationVersion
    | EventName
    | EventTimeSinceStart
    | LinkTraceId
    | LinkSpanId => true
    _ => false
  }
}

///|
/// Applies a filter to a stored value. The operand type must equal the stored
/// type; integers and floats are different columns. An array keeps only the
/// elements that pass, and reads as a plain value when one is left.
fn FetchPlan::filter_value(
  self : FetchPlan,
  filter : ValueFilter,
  separate : Bool,
  value : @model.AttrValue,
) -> @model.AttrValue raise EvalError {
  let passes = fn(v : @model.AttrValue) raise EvalError {
    self.filter_passes(filter, separate, (op, operand) => {
      @semantics.type_of_value(operand) == @semantics.type_of_value(v) &&
      self.compare(op, v, operand)
    })
  }
  match value {
    Array(items) => {
      let kept : Array[@model.AttrValue] = []
      for i = 0; i < items.length(); i = i + 1 {
        if passes(items[i]) {
          kept.push(items[i])
        }
      }
      stored_value(Array(kept))
    }
    _ => if passes(value) { value } else { Nil }
  }
}

///|
fn FetchPlan::compare(
  self : FetchPlan,
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
) -> Bool raise EvalError {
  @semantics.compare_values(op, a, b, self.cache) catch {
    e => raise lift_semantic_error(e)
  }
}

///|
/// Tests an intrinsic, whose numeric operands may be of any numeric type.
fn FetchPlan::intrinsic_passes(
  self : FetchPlan,
  intr : @ast.Intrinsic,
  filter : ValueFilter,
  value : @model.AttrValue,
) -> Bool raise EvalError {
  self.filter_passes(filter, looked_up_separately(intr), (op, operand) => {
    self.compare(op, value, operand)
  })
}

///|
/// Smallest and largest event name and offset over the whole store.
priv struct EventBounds {
  min_name : String
  max_name : String
  min_offset : Int64
  max_offset : Int64
  any : Bool
}

///|
fn compute_event_bounds(store : @model.TraceStore) -> EventBounds {
  let mut min_name = ""
  let mut max_name = ""
  let mut min_offset = 0L
  let mut max_offset = 0L
  let mut any = false
  for t = 0; t < store.traces.length(); t = t + 1 {
    let spans = store.traces[t].spans
    for s = 0; s < spans.length(); s = s + 1 {
      let events = spans[s].events
      for e = 0; e < events.length(); e = e + 1 {
        let name = events[e].name
        let offset = events[e].time_unix_nano - spans[s].start_time_unix_nano
        if !any || @semantics.compare_text(name, min_name) < 0 {
          min_name = name
        }
        if !any || @semantics.compare_text(name, max_name) > 0 {
          max_name = name
        }
        if !any || offset < min_offset {
          min_offset = offset
        }
        if !any || offset > max_offset {
          max_offset = offset
        }
        any = true
      }
    }
  }
  { min_name, max_name, min_offset, max_offset, any, }
}

///|
/// How a span without events or links answers a condition on `event:name`,
/// `event:timeSinceStart`, `link:traceID` or `link:spanID`. Such a span has one
/// empty row, which reads as `""` or `0s`, except that no ID equals it. It is
/// skipped together with its column when the smallest or largest stored value
/// already rules the comparison out.
fn FetchPlan::empty_row_passes(
  self : FetchPlan,
  intr : @ast.Intrinsic,
  filter : ValueFilter,
) -> Bool raise EvalError {
  let empty : @model.AttrValue = match intr {
    EventTimeSinceStart => Duration(0L)
    _ => Str("")
  }
  self.filter_passes(filter, looked_up_separately(intr), (op, operand) => {
    match op {
      Eq if intr is (EventName | EventTimeSinceStart) =>
        self.compare(op, empty, operand) &&
        self.column_may_match(intr, op, operand)
      // An absent parent equals any run of zeros, even an empty one
      Eq =>
        intr == ParentId &&
        operand is Str(text) &&
        text.iter().all(fn(c) { c == '0' })
      RegexEq | NotRegexEq if intr == EventName => false
      Lt | LtEq | Gt | GtEq =>
        self.compare(op, empty, operand) &&
        self.column_may_match(intr, op, operand)
      // A missing trace ID differs from every ID, even from an empty one; a
      // missing span ID equals the empty and the all-zero one
      NotEq if intr == LinkTraceId => true
      NotEq if operand is Str(text) &&
        is_id_intrinsic(intr) &&
        text.iter().all(fn(c) { c == '0' }) => false
      _ => self.compare(op, empty, operand)
    }
  })
}

///|
fn FetchPlan::column_may_match(
  self : FetchPlan,
  intr : @ast.Intrinsic,
  op : @ast.BinaryOp,
  operand : @model.AttrValue,
) -> Bool raise EvalError {
  let bounds = match self.event_bounds {
    Some(b) if b.any => b
    _ => return true
  }
  let (low, high) : (@model.AttrValue, @model.AttrValue) = match intr {
    EventName => (Str(bounds.min_name), Str(bounds.max_name))
    EventTimeSinceStart =>
      (Duration(bounds.min_offset), Duration(bounds.max_offset))
    _ => return true
  }
  match op {
    Lt | LtEq => self.compare(op, low, operand)
    Eq => self.compare(LtEq, low, operand) && self.compare(GtEq, high, operand)
    _ => self.compare(op, high, operand)
  }
}

///|
/// Name of the column that holds generic values of one scope and type.
fn generic_column(scope : @ast.AttrScope, value : @model.AttrValue) -> String {
  "\{@ast.format_scope_prefix(scope)}(\{@semantics.type_name(value)})"
}

///|
/// Records the smallest and largest value in the columns whose empty cells can
/// decide a query: generic attributes compared with a single type, and span
/// attributes with a column of their own.
fn FetchPlan::load_column_bounds(
  self : FetchPlan,
  store : @model.TraceStore,
) -> Unit {
  fn note(column : String, value : @model.AttrValue) -> Unit {
    match self.column_bounds.get(column) {
      None => self.column_bounds[column] = (value, value)
      Some((low, high)) =>
        self.column_bounds[column] = (
          if order_same_type(value, low) < 0 {
            value
          } else {
            low
          },
          if order_same_type(value, high) > 0 {
            value
          } else {
            high
          },
        )
    }
  }

  fn note_all(
    scope : @ast.AttrScope,
    attrs : Map[String, @model.AttrValue],
  ) -> Unit {
    for key, raw in attrs {
      match (stored_value(raw), dedicated_column(scope, key)) {
        (Nil, _) => ()
        (Array(items), _) =>
          for item in items {
            note(generic_column(scope, item), item)
          }
        (value, Some(column_type)) if !(raw is Array(_)) &&
          @semantics.type_of_value(value) == column_type =>
          note("\{@ast.format_scope_prefix(scope)}\{key}", value)
        (value, _) => note(generic_column(scope, value), value)
      }
    }
  }

  let compares = fn(scope : @ast.AttrScope) {
    let pool = self.pool(scope)
    (!pool.shared.any_value && pool.shared.searched_types().length() == 1) ||
    (
      scope is Span &&
      pool.dedicated.values().any(fn(f) { f.tests.length() > 0 })
    )
  }
  let all : Array[@ast.AttrScope] = [
    Span,
    Resource,
    Instrumentation,
    Event,
    Link,
  ]
  let scopes = all.filter(compares)
  if !self.all_required() || scopes.length() == 0 {
    return
  }
  for trace in store.traces {
    for span in trace.spans {
      for scope in scopes {
        for row = 0; row < row_count(span, scope); row = row + 1 {
          note_all(scope, raw_attributes(span, scope, row))
        }
      }
    }
  }
}

///|
fn order_same_type(a : @model.AttrValue, b : @model.AttrValue) -> Int32 {
  match (a, b) {
    (Str(x), Str(y)) => @semantics.compare_text(x, y)
    (Int(x), Int(y)) => x.compare(y)
    (Float(x), Float(y)) => x.compare(y)
    (Bool(x), Bool(y)) => x.compare(y)
    _ => 0
  }
}

///|
/// Whether an empty cell satisfies one of the tests on its column. v2.9.5 reads
/// it as `0`, `""` or `false`, unless the values in the column rule the
/// comparison out, which is not checked for booleans other than those of spans.
/// `own_column` names the column of a dedicated attribute.
fn FetchPlan::empty_cell_passes(
  self : FetchPlan,
  filter : ValueFilter,
  scope : @ast.AttrScope,
  own_column : String?,
) -> Bool raise EvalError {
  let mut in_range = false
  let mut passes = false
  for entry in filter.tests {
    let (op, operand) = entry
    let empty : @model.AttrValue = match operand {
      _ if op is (RegexEq | NotRegexEq) => continue
      Str(_) => Str("")
      Int(_) => Int(0L)
      Float(_) => Float(0.0)
      Bool(_) => Bool(false)
      _ => continue
    }
    passes = passes || self.compare(op, empty, operand)
    let column = own_column.unwrap_or(generic_column(scope, operand))
    in_range = in_range ||
      (match self.column_bounds.get(column) {
        _ if operand is Bool(_) && !(scope is Span) => true
        None => true
        Some((low, high)) => {
          let to_low = order_same_type(low, operand)
          let to_high = order_same_type(high, operand)
          match op {
            Eq => to_low <= 0 && to_high >= 0
            NotEq => to_low != 0 || to_high != 0
            Lt => to_low < 0
            LtEq => to_low <= 0
            Gt => to_high > 0
            GtEq => to_high >= 0
            _ => true
          }
        }
      })
  }
  in_range && passes
}

///|
/// Prepares to read the filter of `compare()`, which sees complete spans: every
/// attribute whatever its type, but no IDs, tree positions, events or links
/// beyond what the filters of the query itself fetched.
fn FetchPlan::collect_whole_spans(
  self : FetchPlan,
  expr : @ast.FieldExpr,
  rows : Array[@ast.AttrScope],
) -> Unit {
  self.conjunctive = false
  match expr {
    Empty | Literal(_) => ()
    Attr(ScopedAttr(Unscoped, key)) => {
      self.request_any_type(Span, key)
      self.request_any_type(Resource, key)
      self.request_any_type(Instrumentation, key)
      for scope in rows {
        self.request_any_type(scope, key)
      }
    }
    Attr(ScopedAttr(scope, key)) =>
      if !(scope is (Event | Link)) || rows.contains(scope) {
        self.request_any_type(scope, key)
      }
    Attr(IntrinsicRef(intr) as a) =>
      if is_in_whole_span(intr) {
        self.add_condition(a, None, Nil)
      }
    Attr(_) => ()
    Unary(_, inner) => self.collect_whole_spans(inner, rows)
    Binary(_, lhs, rhs) => {
      self.collect_whole_spans(lhs, rows)
      self.collect_whole_spans(rhs, rows)
    }
  }
}

///|
/// Asks for an attribute both in its own column and among the generic ones.
fn FetchPlan::request_any_type(
  self : FetchPlan,
  scope : @ast.AttrScope,
  key : String,
) -> Unit {
  let pool = self.pool(scope)
  pool.add(scope, { key, unscoped: false, }, None, Nil)
  pool.generic_keys[key] = ()
  pool.shared.any_value = true
}

///|
fn is_in_whole_span(intr : @ast.Intrinsic) -> Bool {
  match intr {
    SpanId
    | ParentId
    | NestedSetLeft
    | NestedSetRight
    | NestedSetParent
    | EventName
    | EventTimeSinceStart
    | LinkTraceId
    | LinkSpanId => false
    _ => true
  }
}
