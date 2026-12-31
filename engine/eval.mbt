///|
/// A group of spans moving through the pipeline with the names and values of
/// the stages that formed it.
priv struct EvalSpanset {
  spans : Array[Int32]
  attrs : Array[(String, @model.AttrValue)]
}

///|
/// A checked query with its constants folded and its regular expressions
/// compiled. It does not depend on the traces, so it can run on any store.
pub struct PreparedQuery {
  query : @ast.Query
  dialect : @semantics.Dialect
  priv cache : @semantics.RegexCache
  /// The root spanset and every stage before metrics
  priv stages : Array[@ast.PipelineStage]
  priv metrics : (@ast.MetricFunc, @ast.AttributeRef?, Array[@ast.AttributeRef])?
  priv second_stage : (@ast.MetricsSecondStageOp, Int32)?
  priv hints : HintConfig
}

///|
/// A prepared query together with what to fetch from one store.
priv struct BoundQuery {
  stages : Array[@ast.PipelineStage]
  metrics : (@ast.MetricFunc, @ast.AttributeRef?, Array[@ast.AttributeRef])?
  second_stage : (@ast.MetricsSecondStageOp, Int32)?
  hints : HintConfig
  limits : EvalLimits
  plan : FetchPlan
  /// A metrics query that counts whatever its conditions return
  fetch_decides : Bool
  /// Every filter is the constant `false`
  never_matches : Bool
}

///|
fn fold_expr(
  expr : @ast.FieldExpr,
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> @ast.FieldExpr raise EvalError {
  @semantics.fold_constants(expr, dialect, cache) catch {
    DivisionByZero =>
      raise InvalidQuery(
        "integer division by zero in constant expression `\{@ast.format_field_expr(expr)}`",
      )
    e => raise lift_semantic_error(e)
  }
}

///|
fn fold_spanset(
  expr : @ast.SpansetExpr,
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> @ast.SpansetExpr raise EvalError {
  match expr {
    Selector(filter, span) => Selector(fold_expr(filter, dialect, cache), span)
    BinarySpanset(op, lhs, rhs, span) =>
      BinarySpanset(
        op,
        fold_spanset(lhs, dialect, cache),
        fold_spanset(rhs, dialect, cache),
        span,
      )
    PipelineExpr(stages, span) =>
      PipelineExpr(fold_stages(stages, dialect, cache), span)
  }
}

///|
fn fold_scalar(
  expr : @ast.ScalarExpr,
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> @ast.ScalarExpr raise EvalError {
  match expr {
    ScalarLiteral(_) | AggregateExpr(_, None) => expr
    AggregateExpr(func, Some(e)) =>
      AggregateExpr(func, Some(fold_expr(e, dialect, cache)))
    ScalarPipeline(stages, func, arg, span) => {
      let folded = match arg {
        Some(e) => Some(fold_expr(e, dialect, cache))
        None => None
      }
      ScalarPipeline(fold_stages(stages, dialect, cache), func, folded, span)
    }
    ScalarBinary(op, lhs, rhs) =>
      ScalarBinary(
        op,
        fold_scalar(lhs, dialect, cache),
        fold_scalar(rhs, dialect, cache),
      )
  }
}

///|
fn fold_stages(
  stages : Array[@ast.PipelineStage],
  dialect : @semantics.Dialect,
  cache : @semantics.RegexCache,
) -> Array[@ast.PipelineStage] raise EvalError {
  let out : Array[@ast.PipelineStage] = []
  for i = 0; i < stages.length(); i = i + 1 {
    out.push(
      match stages[i] {
        SpansetStage(expr, span) =>
          SpansetStage(fold_spanset(expr, dialect, cache), span)
        By(expr, span) => By(fold_expr(expr, dialect, cache), span)
        ScalarFilter(op, lhs, rhs, span) =>
          ScalarFilter(
            op,
            fold_scalar(lhs, dialect, cache),
            fold_scalar(rhs, dialect, cache),
            span,
          )
        MetricsOp(Compare(filter, top_n, start, end), attr, by, span) =>
          MetricsOp(
            Compare(fold_expr(filter, dialect, cache), top_n, start, end),
            attr,
            by,
            span,
          )
        other => other
      },
    )
  }
  out
}

///|
/// Checks the arguments that the engine relies on even when linting was skipped.
fn check_metric_arguments(func : @ast.MetricFunc) -> Unit raise EvalError {
  match func {
    QuantileOverTime(qs) => {
      if qs.length() == 0 {
        raise InvalidQuery(
          "`quantile_over_time` requires at least one quantile parameter in [0.0, 1.0]",
        )
      }
      for i = 0; i < qs.length(); i = i + 1 {
        if !(qs[i] >= 0.0 && qs[i] <= 1.0) {
          raise InvalidQuery(
            "Quantile parameter `\{qs[i]}` must be in range [0.0, 1.0]",
          )
        }
      }
    }
    Compare(_, top_n, start_ns, end_ns) => {
      if top_n <= 0 {
        raise InvalidQuery("`compare()` topN must be greater than 0")
      }
      if (start_ns != 0L || end_ns != 0L) &&
        (start_ns <= 0L || end_ns <= 0L || end_ns <= start_ns) {
        raise InvalidQuery(
          "`compare()` timestamps must be positive with end > start",
        )
      }
    }
    _ => ()
  }
}

///|
/// Prepares a query for repeated use. Whatever is wrong with the query itself is
/// reported here, not when it runs.
pub fn compile(
  query : @ast.Query,
  dialect~ : @semantics.Dialect = Tempo295,
) -> PreparedQuery raise EvalError {
  let cache = @semantics.RegexCache::new()
  let source : Array[@ast.PipelineStage] = []
  if !query.has_implicit_root {
    let span = match query.spanset {
      Selector(_, s) | BinarySpanset(_, _, _, s) | PipelineExpr(_, s) => s
    }
    source.push(SpansetStage(query.spanset, span))
  }
  source.append(query.pipeline)
  let folded = fold_stages(source, dialect, cache)
  let stages : Array[@ast.PipelineStage] = []
  let mut metrics : (
    @ast.MetricFunc,
    @ast.AttributeRef?,
    Array[@ast.AttributeRef],
  )? = None
  let mut second_stage : (@ast.MetricsSecondStageOp, Int32)? = None
  for i = 0; i < folded.length(); i = i + 1 {
    match folded[i] {
      MetricsOp(func, attr, by, _) => {
        if !(metrics is None) {
          raise InvalidQuery(
            "Pipeline stage cannot follow a terminal TraceQL metrics stage",
          )
        }
        check_metric_arguments(func)
        metrics = Some((func, attr, by))
      }
      MetricsSecondStage(op, limit, _) => {
        match metrics {
          None =>
            raise InvalidQuery(
              "Second-stage metrics operator (`topk` / `bottomk`) requires a preceding metrics stage",
            )
          Some((Compare(_, _, _, _), _, _)) =>
            raise InvalidQuery(
              "A compare() result cannot be ranked; remove topk() or bottomk()",
            )
          Some(_) => ()
        }
        if !(second_stage is None) {
          raise InvalidQuery(
            "Pipeline stage cannot follow a terminal TraceQL metrics stage",
          )
        }
        if limit <= 0 {
          raise InvalidQuery("`topk` / `bottomk` limit must be greater than 0")
        }
        second_stage = Some((op, limit))
      }
      other => {
        if !(metrics is None) {
          raise InvalidQuery(
            "Pipeline stage cannot follow a terminal TraceQL metrics stage",
          )
        }
        stages.push(other)
      }
    }
  }
  ignore(FetchPlan::build(stages, dialect, cache))
  {
    query,
    dialect,
    cache,
    stages,
    metrics,
    second_stage,
    hints: extract_hints(query.hints),
  }
}

///|
/// Collects the conditions of the query and what they need to know about the
/// store.
fn PreparedQuery::bind(
  self : PreparedQuery,
  store : @model.TraceStore,
  limits : EvalLimits,
) -> BoundQuery raise EvalError {
  limits.check_store(store)
  let { dialect, cache, stages, metrics, second_stage, hints, .. } = self
  let plan = FetchPlan::build(stages, dialect, cache)
  if plan.has_row_conditions(Event) {
    plan.event_bounds = Some(compute_event_bounds(store))
  }
  plan.load_column_bounds(store)
  match metrics {
    None | Some((Compare(_, _, _, _), _, _)) => ()
    Some((_, attr, by)) => {
      let measured = [..attr.iter(), ..by]
      let asked : Array[@ast.AttributeRef] = []
      for stage in stages {
        if stage is Select(attrs, _) {
          asked.append(attrs)
        }
      }
      for a in measured {
        if attribute_read_for(a, dialect) is Some(a) {
          asked.push(a)
        }
      }
      // One step is enough if the query asks for nothing beyond built-in fields
      // and what its filters fetch anyway. A repeated condition or an attribute
      // of the parent prevents it.
      let in_one_step = asked
        .iter()
        .all(a => {
          a is (IntrinsicRef(_) | ScopedAttr(Resource, "service.name")) ||
          plan.names(a)
        }) &&
        !measured
        .iter()
        .any(a => a is (ParentIntrinsic(_, _) | ParentScopedAttr(_, _))) &&
        !plan.repeats_a_name()
      if in_one_step {
        let requested = FetchPlan::new(dialect, cache)
        requested.conjunctive = false
        for a in asked {
          requested.add_condition(a, None, Nil)
        }
        plan.keeps_empty = true
        plan.requested = Some(requested)
        // `parent` and `childCount` cannot be fetched, and all conditions are
        // lifted with them
        if plan.all_required() &&
          measured.iter().any(a => a is IntrinsicRef(Parent | ChildCount)) {
          plan.keeps_all = true
          plan.lift_attribute_types()
        }
      }
    }
  }
  let fetch_decides = fetch_decides_metrics(plan, stages, metrics)
  if fetch_decides {
    // Selecting a span intrinsic lifts the condition on it
    for stage in stages {
      if stage is Select(attrs, _) {
        for attr in attrs {
          if attr is IntrinsicRef(intr) &&
            plan.intrinsic_filter(intr) is Some(filter) {
            filter.any_value = true
          }
        }
      }
    }
  }
  {
    fetch_decides,
    never_matches: dialect == Tempo295 && never_matches(stages),
    stages,
    metrics,
    second_stage,
    hints,
    limits,
    plan,
  }
}

///|
/// Evaluates a folded field expression on one span. Both operands of `&&` and
/// `||` are always evaluated, so an error on either side is reported.
fn FetchPlan::eval_expr(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
  expr : @ast.FieldExpr,
) -> @model.AttrValue raise EvalError {
  match expr {
    Empty => Bool(true)
    Literal(v) => v
    Attr(a) => self.read(trace, span, a)
    Unary(op, inner) => {
      let v = self.eval_expr(trace, span, inner)
      @semantics.apply_unary(op, v, () => @ast.expr_label(expr)) catch {
        e => raise lift_semantic_error(e)
      }
    }
    Binary(NotEq, inner, Literal(Nil)) =>
      Bool(!(self.eval_expr(trace, span, inner) is Nil))
    Binary(op, lhs, rhs) => {
      let l = self.eval_expr(trace, span, lhs)
      let r = self.eval_expr(trace, span, rhs)
      @semantics.apply_binary(op, l, r, self.dialect, self.cache) catch {
        e => raise lift_semantic_error(e)
      }
    }
  }
}

///|
/// Union of the spans of all given sets, in order of first appearance.
fn merge_spans(groups : Array[Array[EvalSpanset]]) -> Array[Int32] {
  let seen : Map[Int32, Bool] = Map([])
  let out : Array[Int32] = []
  for g = 0; g < groups.length(); g = g + 1 {
    let sets = groups[g]
    for i = 0; i < sets.length(); i = i + 1 {
      let spans = sets[i].spans
      for j = 0; j < spans.length(); j = j + 1 {
        if !seen.contains(spans[j]) {
          seen[spans[j]] = true
          out.push(spans[j])
        }
      }
    }
  }
  out
}

///|
/// `&&` and `||` list the smaller side first, and the right one on a tie.
fn join_sides(
  left : Array[EvalSpanset],
  right : Array[EvalSpanset],
) -> Array[Int32] {
  let a = merge_spans([left])
  let b = merge_spans([right])
  if a.length() < b.length() {
    merge_spans([left, right])
  } else {
    merge_spans([right, left])
  }
}

///|
/// The order of spans inside a set matters: it decides which value an aggregate
/// sees first, and how `sum_over_time` adds up. Every operator therefore keeps
/// the order that v2.9.5 produces.
fn FetchPlan::eval_spanset(
  self : FetchPlan,
  trace : @model.Trace,
  expr : @ast.SpansetExpr,
  input : Array[EvalSpanset],
) -> Array[EvalSpanset] raise EvalError {
  let out : Array[EvalSpanset] = []
  for i = 0; i < input.length(); i = i + 1 {
    let set = input[i]
    match expr {
      Selector(filter, _) => {
        let kept : Array[Int32] = []
        for j = 0; j < set.spans.length(); j = j + 1 {
          let idx = set.spans[j]
          if self.eval_expr(trace, trace.spans[idx], filter) is Bool(true) {
            kept.push(idx)
          }
        }
        if kept.length() == set.spans.length() {
          // Stays the same array, which `sort_for_walk` relies on
          out.push(set)
        } else if kept.length() > 0 {
          out.push({ spans: kept, attrs: set.attrs, })
        }
      }
      PipelineExpr(stages, _) => {
        let (sets, _) = self.run_stages(trace, [set], stages)
        out.append(sets)
      }
      BinarySpanset(op, lhs, rhs, _) => {
        let left = self.eval_spanset(trace, lhs, [set])
        let right = self.eval_spanset(trace, rhs, [set])
        let spans = match op {
          Union =>
            if left.length() > 0 && right.length() > 0 {
              join_sides(left, right)
            } else {
              []
            }
          Or => join_sides(left, right)
          _ => self.join_structurally(trace, op, left, right)
        }
        if spans.length() > 0 {
          out.push({ spans, attrs: set.attrs, })
        }
      }
    }
  }
  // v2.9.5 joins groups in a buffer that they share, so each of them ends up with
  // the spans of all, under labels that change from run to run
  if self.dialect == Tempo295 &&
    out.length() > 1 &&
    expr is BinarySpanset(op, _, _, _) &&
    is_structural(op) {
    return [{ spans: merge_spans([out]), attrs: out[0].attrs, }]
  }
  out
}

///|
/// Category used to rank unlike values in `min()` and `max()`.
fn aggregate_rank(v : @model.AttrValue) -> Int32 {
  match v {
    Int(_) | Float(_) | Duration(_) => 0
    Str(_) => 1
    Array([Int(_), ..]) => 3
    Array([Float(_), ..]) => 4
    Array(_) => 5
    _ => 2
  }
}

///|
/// Compares two arrays of numbers element by element; a longer one is greater
/// than its own beginning.
fn compare_arrays(
  a : Array[@model.AttrValue],
  b : Array[@model.AttrValue],
) -> Int32 {
  for i = 0; i < a.length() && i < b.length(); i = i + 1 {
    let order = match (a[i], b[i]) {
      (Int(x), Int(y)) => x.compare(y)
      (Float(x), Float(y)) => x.compare(y)
      _ => 0
    }
    if order != 0 {
      return order
    }
  }
  a.length().compare(b.length())
}

///|
/// v2.9.5 orders two floats by their bits read as a signed integer, which
/// reverses negative numbers: `min` of -1.0 and -3.0 is -1.0. An invalid
/// operation yields a NaN with its sign bit set, between them and zero.
fn float_bits(x : Double) -> Int64 {
  if x.is_nan() {
    0xFFF8000000000000UL.reinterpret_as_int64()
  } else {
    x.reinterpret_as_int64()
  }
}

///|
/// True when `candidate` should replace `best` in `min()` (or `max()`).
fn FetchPlan::replaces_extreme(
  self : FetchPlan,
  candidate : @model.AttrValue,
  best : @model.AttrValue,
  want_max : Bool,
) -> Bool {
  let rank_order = aggregate_rank(candidate).compare(aggregate_rank(best))
  let order = if rank_order != 0 {
    rank_order
  } else {
    match (candidate, best) {
      (Str(x), Str(y)) => @semantics.compare_text(x, y)
      (Int(x) | Duration(x), Int(y) | Duration(y)) => x.compare(y)
      (Float(x), Float(y)) if self.dialect == Tempo295 =>
        float_bits(x).compare(float_bits(y))
      (Array(x), Array(y)) => compare_arrays(x, y)
      _ =>
        match (candidate.as_number(), best.as_number()) {
          (Some(x), Some(y)) => x.compare(y)
          _ => 0
        }
    }
  }
  if want_max {
    order > 0
  } else {
    order < 0
  }
}

///|
/// Adds a value to a running sum. In v2.9.5 the first value fixes the type and
/// values of any other type are left out: 1.5 and 2 add up to 1.5.
fn FetchPlan::add_to_sum(
  self : FetchPlan,
  sum : @model.AttrValue,
  v : @model.AttrValue,
) -> @model.AttrValue {
  match (sum, v) {
    (Int(x), Int(y)) => Int(x + y)
    (Duration(x), Duration(y)) => Duration(x + y)
    (Float(x), Float(y)) => Float(x + y)
    _ if self.dialect == Tempo295 => sum
    _ =>
      match (sum.as_number(), v.as_number()) {
        (Some(x), Some(y)) => Float(x + y)
        _ => sum
      }
  }
}

///|
/// Aggregates one expression over a spanset. Missing values are skipped. The
/// first value fixes the kind of a sum, so a set that starts with a value that
/// is not a number has no `sum()` or `avg()`.
fn FetchPlan::aggregate(
  self : FetchPlan,
  trace : @model.Trace,
  spans : Array[Int32],
  func : @ast.AggregateFunc,
  arg : @ast.FieldExpr?,
) -> @model.AttrValue raise EvalError {
  let expr = match (func, arg) {
    (Count, _) => return Int(spans.length().to_int64())
    (_, Some(e)) => e
    (_, None) => return Nil
  }
  let mut acc : @model.AttrValue = Nil
  let mut count = 0L
  for i = 0; i < spans.length(); i = i + 1 {
    let v = self.eval_expr(trace, trace.spans[spans[i]], expr)
    if v is Nil {
      continue
    }
    count = count + 1L
    if acc is Nil {
      acc = v
      continue
    }
    match func {
      Min => if self.replaces_extreme(v, acc, false) { acc = v }
      Max => if self.replaces_extreme(v, acc, true) { acc = v }
      _ => acc = self.add_to_sum(acc, v)
    }
  }
  if func == Avg {
    match acc {
      Duration(total) => Duration(total / count)
      Float(total) => Float(total / count.to_double())
      Int(total) =>
        match self.dialect {
          // v2.9.5 divides the bits of an integer sum as an unsigned number,
          // which shows when the sum is negative
          Tempo295 =>
            Float(total.reinterpret_as_uint64().to_double() / count.to_double())
          Extended => Float(total.to_double() / count.to_double())
        }
      other => other
    }
  } else {
    acc
  }
}

///|
fn FetchPlan::eval_scalar(
  self : FetchPlan,
  trace : @model.Trace,
  set : EvalSpanset,
  expr : @ast.ScalarExpr,
) -> @model.AttrValue raise EvalError {
  match expr {
    ScalarLiteral(v) => v
    AggregateExpr(func, arg) => self.aggregate(trace, set.spans, func, arg)
    ScalarPipeline(stages, func, arg, _) => {
      let (sets, _) = self.run_stages(trace, [set], stages)
      self.aggregate(trace, merge_spans([sets]), func, arg)
    }
    ScalarBinary(op, lhs, rhs) => {
      let l = self.eval_scalar(trace, set, lhs)
      let r = self.eval_scalar(trace, set, rhs)
      @semantics.apply_binary(op, l, r, self.dialect, self.cache) catch {
        e => raise lift_semantic_error(e)
      }
    }
  }
}

///|
fn with_attr(
  attrs : Array[(String, @model.AttrValue)],
  name : String,
  value : @model.AttrValue,
) -> Array[(String, @model.AttrValue)] {
  let out = attrs.copy()
  out.push((name, value))
  out
}

///|
/// Splits every set by the value of `expr`. Groups are ordered by where the last
/// span added to them was stored.
fn FetchPlan::group_sets(
  self : FetchPlan,
  trace : @model.Trace,
  sets : Array[EvalSpanset],
  expr : @ast.FieldExpr,
) -> Array[EvalSpanset] raise EvalError {
  let label = "by(\{@ast.expr_label(expr)})"
  let groups : Array[EvalSpanset] = []
  for set in sets {
    let positions : Map[String, Int32] = Map([])
    for idx in set.spans {
      let v = self.eval_expr(trace, trace.spans[idx], expr)
      let key = typed_key(v)
      match positions.get(key) {
        Some(at) => groups[at].spans.push(idx)
        None => {
          positions[key] = groups.length()
          groups.push({ spans: [idx], attrs: with_attr(set.attrs, label, v), })
        }
      }
    }
  }
  groups
  .mut_view()
  .stable_sort_by((a, b) => {
    a.spans[a.spans.length() - 1].compare(b.spans[b.spans.length() - 1])
  })
  groups
}

///|
/// Runs pipeline stages over the spansets of one trace and returns the
/// surviving sets with the attributes named by `select()`.
fn FetchPlan::run_stages(
  self : FetchPlan,
  trace : @model.Trace,
  initial : Array[EvalSpanset],
  stages : Array[@ast.PipelineStage],
) -> (Array[EvalSpanset], Array[@ast.AttributeRef]) raise EvalError {
  let mut sets = initial
  let selected : Array[@ast.AttributeRef] = []
  for i = 0; i < stages.length(); i = i + 1 {
    if sets.length() == 0 {
      break
    }
    match stages[i] {
      SpansetStage(expr, _) => sets = self.eval_spanset(trace, expr, sets)
      Select(attrs, _) => selected.append(attrs)
      Coalesce(_) => sets = [{ spans: merge_spans([sets]), attrs: [], }]
      By(expr, _) => sets = self.group_sets(trace, sets, expr)
      ScalarFilter(op, lhs, rhs, _) => {
        let kept : Array[EvalSpanset] = []
        for j = 0; j < sets.length(); j = j + 1 {
          let set = sets[j]
          let l = self.eval_scalar(trace, set, lhs)
          let r = self.eval_scalar(trace, set, rhs)
          let passes = if self.dialect == Tempo295 && l is Array(_) {
            // An array of numbers as a whole differs from every number. Other
            // arrays fail any comparison, like strings and booleans.
            op == NotEq && l is Array([Int(_) | Float(_), ..])
          } else {
            let answer = @semantics.apply_binary(
              op,
              l,
              r,
              self.dialect,
              self.cache,
            ) catch {
              e => raise lift_semantic_error(e)
            }
            answer is Bool(true)
          }
          if passes {
            let attrs = match lhs {
              AggregateExpr(func, arg) =>
                with_attr(set.attrs, @ast.aggregate_label(func, arg), l)
              _ => set.attrs
            }
            kept.push({ spans: set.spans, attrs, })
          }
        }
        sets = kept
      }
      MetricsOp(_, _, _, _) | MetricsSecondStage(_, _, _) => break
    }
  }
  (sets, selected)
}

///|
/// Spans that satisfy the conditions of the query, before it is evaluated.
fn BoundQuery::fetch_spans(
  self : BoundQuery,
  trace : @model.Trace,
) -> Array[Int32] raise EvalError {
  let fetched : Array[Int32] = []
  for i = 0; i < trace.spans.length(); i = i + 1 {
    if self.plan.selects(trace, trace.spans[i]) {
      fetched.push(i)
    }
  }
  fetched
}

///|
/// Whether v2.9.5 counts whatever the conditions of a metrics query return,
/// without evaluating the pipeline on it. It does when every condition is
/// required and concerns only intrinsics and `resource.service.name`, so
/// `{ !(name = "a") } | rate()` is the rate of spans named `a`.
fn fetch_decides_metrics(
  plan : FetchPlan,
  stages : Array[@ast.PipelineStage],
  metrics : (@ast.MetricFunc, @ast.AttributeRef?, Array[@ast.AttributeRef])?,
) -> Bool {
  let (attr, by) = match metrics {
    None | Some((Compare(_, _, _, _), _, _)) => return false
    Some((_, attr, by)) => (attr, by)
  }
  let built_in = fn(a : @ast.AttributeRef) {
    a is (IntrinsicRef(_) | ScopedAttr(Resource, "service.name"))
  }
  plan.dialect == Tempo295 &&
  plan.all_required() &&
  plan.reads_only_built_ins() &&
  plan.reads_each_once() &&
  (attr is None || (attr is Some(a) && built_in(a))) &&
  by.iter().all(built_in) &&
  stages
  .iter()
  .all(fn(stage) {
    match stage {
      Select(attrs, _) => attrs.iter().all(built_in)
      _ => true
    }
  })
}

///|
/// Whether the query consists of nothing but the constant filter `{ false }`.
fn never_matches(stages : Array[@ast.PipelineStage]) -> Bool {
  fn constant_false(expr : @ast.SpansetExpr) -> Bool {
    match expr {
      Selector(filter, _) => filter is Literal(Bool(false))
      BinarySpanset(_, lhs, rhs, _) =>
        constant_false(lhs) && constant_false(rhs)
      PipelineExpr(inner, _) => never_matches(inner)
    }
  }

  stages.length() > 0 &&
  stages
  .iter()
  .all(fn(stage) { stage is SpansetStage(expr, _) && constant_false(expr) })
}

///|
/// Fetches the spans of one trace and runs the pipeline on them.
fn BoundQuery::match_trace(
  self : BoundQuery,
  trace : @model.Trace,
) -> (Array[EvalSpanset], Array[@ast.AttributeRef]) raise EvalError {
  let fetched = self.fetch_spans(trace)
  if fetched.length() == 0 {
    return ([], [])
  }
  self.plan.run_stages(trace, [{ spans: fetched, attrs: [], }], self.stages)
}

///|
fn describe_match(
  trace : @model.Trace,
  sets : Array[EvalSpanset],
  selected : Array[@ast.AttributeRef],
) -> MatchedTrace {
  let indices = merge_spans([sets])
  indices.sort()
  let span_ids : Array[String] = []
  let rows : Array[SelectedRow] = []
  for i = 0; i < indices.length(); i = i + 1 {
    let sp = trace.spans[indices[i]]
    span_ids.push(sp.span_id)
    let fields : Array[(String, @model.AttrValue)] = []
    for attr in selected {
      let value = match (attr, resolve_attr(trace, sp, attr)) {
        // Maps and bytes cannot be queried, but they can be shown
        (ScopedAttr(scope, key), Nil) =>
          raw_attributes(sp, scope, 0).get(key).unwrap_or(Nil)
        (_, value) => value
      }
      fields.push((@ast.format_attr_ref(attr), value))
    }
    rows.push({
      trace_id: trace.trace_id,
      span_id: sp.span_id,
      span_name: sp.name,
      service_name: sp.service_name(),
      duration_ns: sp.duration_ns(),
      status: sp.status,
      fields,
    })
  }
  {
    trace_id: trace.trace_id,
    root_name: trace.root_name,
    root_service_name: trace.root_service_name,
    trace_duration_ns: trace.trace_duration_ns,
    matched_span_ids: span_ids,
    matched_span_indices: indices,
    spansets: sets.map(fn(s) { s.spans }),
    spanset_attrs: sets.map(fn(s) { s.attrs }),
    rows,
  }
}

///|
/// Evaluates a parsed TraceQL query against an in-memory `TraceStore`. Queries
/// that end in a metrics stage give one value per series over the time span of
/// the store; use `eval_range_metrics` for time buckets.
pub fn eval(
  store : @model.TraceStore,
  query : @ast.Query,
  dialect~ : @semantics.Dialect = Tempo295,
  limits~ : EvalLimits = EvalLimits::default(),
) -> EvalOutput raise EvalError {
  eval_prepared(store, compile(query, dialect~), limits~)
}

///|
/// Like `eval`, for a query prepared by `compile`.
pub fn eval_prepared(
  store : @model.TraceStore,
  prepared : PreparedQuery,
  limits~ : EvalLimits = EvalLimits::default(),
) -> EvalOutput raise EvalError {
  let compiled = prepared.bind(store, limits)
  if !(compiled.metrics is None) {
    return MetricResults(eval_snapshot_metrics(store, compiled))
  }
  let matches : Array[(Int64, MatchedTrace)] = []
  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    let (sets, selected) = compiled.match_trace(trace)
    if sets.length() > 0 {
      matches.push(
        (trace.start_time_unix_nano, describe_match(trace, sets, selected)),
      )
    }
  }
  if compiled.hints.most_recent {
    matches.sort_by(fn(a, b) { b.0.compare(a.0) })
  }
  TraceResults(matches.map(fn(m) { m.1 }))
}
