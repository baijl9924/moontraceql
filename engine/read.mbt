///|
/// Eight zero bytes in hex: how Tempo prints the ID of an absent parent or link.
const ZERO_SPAN_ID : String = "0000000000000000"

///|
fn is_trace_level(intr : @ast.Intrinsic) -> Bool {
  match intr {
    TraceId | RootName | RootServiceName | TraceDuration => true
    _ => false
  }
}

///|
/// Child scope whose rows an intrinsic belongs to, if any.
fn row_scope(intr : @ast.Intrinsic) -> @ast.AttrScope? {
  match intr {
    EventName | EventTimeSinceStart => Some(Event)
    LinkTraceId | LinkSpanId => Some(Link)
    _ => None
  }
}

///|
/// Number of event or link rows. A span without any still has one empty row.
fn row_count(span : @model.Span, scope : @ast.AttrScope) -> Int32 {
  let n = match scope {
    Event => span.events.length()
    Link => span.links.length()
    _ => 0
  }
  if n == 0 {
    1
  } else {
    n
  }
}

///|
/// Value of an event or link intrinsic on one row.
fn row_intrinsic(
  span : @model.Span,
  intr : @ast.Intrinsic,
  row : Int32,
) -> @model.AttrValue {
  match intr {
    EventName =>
      Str(if row < span.events.length() { span.events[row].name } else { "" })
    EventTimeSinceStart =>
      Duration(
        if row < span.events.length() {
          span.events[row].time_unix_nano - span.start_time_unix_nano
        } else {
          0L
        },
      )
    LinkTraceId =>
      Str(if row < span.links.length() { span.links[row].trace_id } else { "" })
    LinkSpanId =>
      Str(
        if row < span.links.length() {
          span.links[row].span_id
        } else {
          ZERO_SPAN_ID
        },
      )
    _ => Nil
  }
}

///|
fn row_is_empty(span : @model.Span, scope : @ast.AttrScope) -> Bool {
  match scope {
    Event => span.events.length() == 0
    Link => span.links.length() == 0
    _ => false
  }
}

///|
fn row_attribute(
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
  row : Int32,
) -> @model.AttrValue {
  let attrs = match scope {
    Event if row < span.events.length() => span.events[row].attributes
    Link if row < span.links.length() => span.links[row].attributes
    _ => return Nil
  }
  match attrs.get(key) {
    Some(v) => stored_value(v)
    None => Nil
  }
}

///|
/// Resolves an intrinsic field on a span within its trace. Event and link
/// intrinsics give the value of the first row.
pub fn resolve_intrinsic(
  trace : @model.Trace,
  span : @model.Span,
  intr : @ast.Intrinsic,
) -> @model.AttrValue {
  match intr {
    Duration => Duration(span.duration_ns())
    Name => Str(span.name)
    Status => Status(span.status)
    StatusMessage => Str(span.status_message)
    Kind => Kind(span.kind)
    SpanId => Str(span.span_id)
    ParentId =>
      Str(
        if span.parent_span_id == "" {
          ZERO_SPAN_ID
        } else {
          span.parent_span_id
        },
      )
    TraceId => Str(trace.trace_id)
    RootName => Str(trace.root_name)
    RootServiceName => Str(trace.root_service_name)
    TraceDuration => Duration(trace.trace_duration_ns)
    NestedSetLeft =>
      Int(if span.in_tree { span.nested_set_left.to_int64() } else { 0L })
    NestedSetRight =>
      Int(if span.in_tree { span.nested_set_right.to_int64() } else { 0L })
    NestedSetParent =>
      Int(if span.in_tree { span.nested_set_parent.to_int64() } else { 0L })
    InstrumentationName => Str(span.instrumentation_name)
    InstrumentationVersion => Str(span.instrumentation_version)
    EventName | EventTimeSinceStart | LinkTraceId | LinkSpanId =>
      row_intrinsic(span, intr, 0)
    ChildCount => Int(span.children.length().to_int64())
    Parent => if span.parent_index < 0 { Nil } else { Str(span.parent_span_id) }
  }
}

///|
fn lookup(
  attrs : Map[String, @model.AttrValue],
  key : String,
) -> @model.AttrValue {
  match attrs.get(key) {
    Some(v) => stored_value(v)
    None => Nil
  }
}

///|
fn resolve_scoped(
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> @model.AttrValue {
  match scope {
    Span => lookup(span.span_attrs, key)
    Resource => lookup(span.resource_attrs, key)
    Instrumentation => lookup(span.instrumentation_attrs, key)
    Event | Link => {
      for row = 0; row < row_count(span, scope); row = row + 1 {
        let v = row_attribute(span, scope, key, row)
        if !(v is Nil) {
          return v
        }
      }
      Nil
    }
    Unscoped =>
      match lookup(span.span_attrs, key) {
        Nil => lookup(span.resource_attrs, key)
        v => v
      }
  }
}

///|
/// Resolves an attribute reference on a span, ignoring any query conditions.
pub fn resolve_attr(
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> @model.AttrValue {
  match attr {
    IntrinsicRef(intr) => resolve_intrinsic(trace, span, intr)
    ScopedAttr(scope, key) => resolve_scoped(span, scope, key)
    ParentIntrinsic(intr, _) =>
      if span.parent_index >= 0 && span.parent_index < trace.spans.length() {
        resolve_intrinsic(trace, trace.spans[span.parent_index], intr)
      } else {
        Nil
      }
    ParentAttr(key) =>
      resolve_attr(trace, span, ParentScopedAttr(Unscoped, key))
    ParentScopedAttr(scope, key) =>
      if span.parent_index >= 0 && span.parent_index < trace.spans.length() {
        resolve_scoped(trace.spans[span.parent_index], scope, key)
      } else {
        Nil
      }
  }
}

///|
/// Tests an intrinsic of the span itself or of its trace.
fn FetchPlan::span_intrinsic_passes(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
  intr : @ast.Intrinsic,
  filter : ValueFilter,
) -> Bool raise EvalError {
  // A root span stores no parent ID at all, which only reads as zeros
  if intr == ParentId && span.parent_span_id == "" {
    return self.empty_row_passes(intr, filter)
  }
  self.intrinsic_passes(intr, filter, resolve_intrinsic(trace, span, intr))
}

///|
fn FetchPlan::row_intrinsic_passes(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  intr : @ast.Intrinsic,
  filter : ValueFilter,
  row : Int32,
) -> Bool raise EvalError {
  if row_is_empty(span, scope) {
    self.empty_row_passes(intr, filter)
  } else {
    self.intrinsic_passes(intr, filter, row_intrinsic(span, intr, row))
  }
}

///|
/// True when one event or link satisfies every condition on that scope.
fn FetchPlan::row_satisfies_all(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  row : Int32,
) -> Bool raise EvalError {
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    let (intr, filter) = self.intrinsics[i]
    if row_scope(intr) == Some(scope) &&
      !self.row_intrinsic_passes(span, scope, intr, filter, row) {
      return false
    }
  }
  let pool = self.pool(scope)
  for key, _ in pool.keys {
    if !self.finds_attr(span, scope, key, row) {
      return false
    }
  }
  true
}

///|
fn FetchPlan::has_row_conditions(
  self : FetchPlan,
  scope : @ast.AttrScope,
) -> Bool {
  if self.pool(scope).keys.length() > 0 {
    return true
  }
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    if row_scope(self.intrinsics[i].0) == Some(scope) {
      return true
    }
  }
  false
}

///|
/// Whether conditions on events or links return an actual value.
fn FetchPlan::rows_give_value(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
) -> Bool raise EvalError {
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    if row_scope(self.intrinsics[i].0) == Some(scope) {
      return true
    }
  }
  for key, _ in self.pool(scope).keys {
    if self.attr_selects(span, scope, key) {
      return true
    }
  }
  false
}

///|
fn FetchPlan::count_matching_rows(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
) -> Int32 raise EvalError {
  let mut count = 0
  for row = 0; row < row_count(span, scope); row = row + 1 {
    if self.row_satisfies_all(span, scope, row) {
      count = count + 1
    }
  }
  count
}

///|
/// The part of a stored value that the conditions return, `Nil` if none.
fn FetchPlan::returned_value(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
  value : @model.AttrValue,
) -> @model.AttrValue raise EvalError {
  if value is Nil {
    return Nil
  }
  let pool = self.pool(scope)
  match pool.filter_for(key, in_own_column(span, scope, key, value)) {
    Some(filter) =>
      self.filter_value(
        filter,
        scope is Resource && !physical_equal(filter, pool.shared),
        value,
      )
    None => Nil
  }
}

///|
/// The attributes of one scope as they were stored.
fn raw_attributes(
  span : @model.Span,
  scope : @ast.AttrScope,
  row : Int32,
) -> Map[String, @model.AttrValue] {
  match scope {
    Resource => span.resource_attrs
    Instrumentation => span.instrumentation_attrs
    Event if row < span.events.length() => span.events[row].attributes
    Link if row < span.links.length() => span.links[row].attributes
    Event | Link => Map([])
    Span | Unscoped => span.span_attrs
  }
}

///|
/// Whether a condition finds this attribute, even if no comparison holds and
/// it reads as missing. `row` selects an event or a link.
fn FetchPlan::finds_attr(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
  row : Int32,
) -> Bool raise EvalError {
  let pool = self.pool(scope)
  let raw = match raw_attributes(span, scope, row).get(key) {
    Some(v) => v
    None => return false
  }
  let value = stored_value(raw)
  if !(self.returned_value(span, scope, key, value) is Nil) {
    return true
  }
  if !pool.generic_keys.contains(key) || in_own_column(span, scope, key, value) {
    return false
  }
  // With a single type only its column is searched, and a failed comparison
  // finds nothing unless the empty cell of a value stored elsewhere passes.
  // Otherwise the attribute is found, if without a value.
  let types = pool.shared.searched_types()
  if pool.shared.any_value || types.length() > 1 {
    return true
  }
  let first = match value {
    Array([first, ..]) => first
    _ => value
  }
  types is [only] &&
  @semantics.type_of_value(first) != only &&
  self.empty_cell_passes(pool.shared, scope, None)
}

///|
/// Whether a filter looked at this generic attribute and none of its tests
/// held, which leaves the attribute in the result without a value.
fn FetchPlan::found_without_value(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> Bool raise EvalError {
  let pool = self.pool(scope)
  raw_attributes(span, scope, 0).get(key) is Some(raw) &&
  !pool.shared.reads_nothing() &&
  pool.generic_keys.contains(key) &&
  !in_own_column(span, scope, key, stored_value(raw)) &&
  self.fetched_attr(span, scope, key) is Nil
}

///|
/// Value of an attribute in one scope if a condition returned it, else `Nil`.
fn FetchPlan::fetched_attr(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> @model.AttrValue raise EvalError {
  let pool = self.pool(scope)
  if !pool.keys.contains(key) {
    return Nil
  }
  if self.outer is Some(outer) &&
    !(scope is (Event | Link)) &&
    outer.found_without_value(span, scope, key) {
    return Nil
  }
  match scope {
    Event | Link => {
      for row = 0; row < row_count(span, scope); row = row + 1 {
        let v = row_attribute(span, scope, key, row)
        if v is Nil {
          continue
        }
        let returned = self.returned_value(span, scope, key, v)
        if !self.all_required() {
          // The first row with the attribute stands for the span, even if it
          // is another row that brought the span in
          return returned
        }
        if self.row_satisfies_all(span, scope, row) {
          return returned
        }
      }
      Nil
    }
    _ => {
      let v = resolve_scoped(span, scope, key)
      let returned = self.returned_value(span, scope, key, v)
      if !(scope is Resource && key == "service.name") ||
        in_own_column(span, scope, key, v) {
        return returned
      }
      // Every resource has a service name, if only an empty one next to a value
      // stored elsewhere. A search for other types that comes across the latter
      // replaces it, whether or not a comparison holds.
      let searched = pool.generic_keys.contains(key) &&
        span.resource_attrs.contains(key)
      let column_was_read = self.outer is Some(outer) &&
        outer.fetched_attr(span, scope, key) is Str(_)
      if (!searched || column_was_read) &&
        pool.dedicated.get(key) is Some(column) {
        let empty = self.filter_value(column, true, Str(""))
        if !(empty is Nil) {
          return empty
        }
      }
      returned
    }
  }
}

///|
/// Whether an attribute of this scope brings the span into the result.
fn FetchPlan::attr_selects(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> Bool raise EvalError {
  if !(scope is (Event | Link)) {
    return !(self.fetched_attr(span, scope, key) is Nil)
  }
  for row = 0; row < row_count(span, scope); row = row + 1 {
    let v = row_attribute(span, scope, key, row)
    if !(self.returned_value(span, scope, key, v) is Nil) {
      return true
    }
  }
  false
}

///|
/// Whether a search among the generic attributes of the span or its resource
/// comes across this one. A value that failed its condition or cannot be read
/// then still hides those in the scopes after it.
fn FetchPlan::finds_generic(
  self : FetchPlan,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> Bool {
  self.pool(scope).generic_keys.contains(key) &&
  raw_attributes(span, scope, 0).get(key) is Some(raw) &&
  !in_own_column(span, scope, key, raw)
}

///|
/// Reads an attribute the way the query sees it.
fn FetchPlan::read(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> @model.AttrValue raise EvalError {
  if self.dialect == Extended {
    return resolve_attr(trace, span, attr)
  }
  if self.outer is Some(outer) {
    let is_fetched = match attr {
      ScopedAttr(Event | Link as scope, key) =>
        self.pool(scope).keys.contains(key)
      IntrinsicRef(intr) => !(self.intrinsic_filter(intr) is None)
      _ => true
    }
    if !is_fetched {
      return outer.read(trace, span, attr)
    }
  }
  match attr {
    ScopedAttr(Unscoped, key) => {
      let scopes : Array[@ast.AttrScope] = [
        Span,
        Resource,
        Event,
        Link,
        Instrumentation,
      ]
      for i = 0; i < scopes.length(); i = i + 1 {
        let v = self.fetched_attr(span, scopes[i], key)
        if !(v is Nil) {
          return v
        }
        if scopes[i] is (Span | Resource as scope) &&
          self.finds_generic(span, scope, key) {
          return Nil
        }
      }
      Nil
    }
    ScopedAttr(scope, key) => self.fetched_attr(span, scope, key)
    // Tree positions that no condition returned read as 0, not as missing
    IntrinsicRef(NestedSetLeft | NestedSetRight | NestedSetParent as intr) => {
      let passes = match self.intrinsic_filter(intr) {
        Some(f) => self.span_intrinsic_passes(trace, span, intr, f)
        None => false
      }
      if passes || self.loaded_positions.contains(intr) {
        resolve_intrinsic(trace, span, intr)
      } else {
        Int(0L)
      }
    }
    IntrinsicRef(intr) => {
      let filter = match self.intrinsic_filter(intr) {
        Some(f) => f
        None => return Nil
      }
      match row_scope(intr) {
        Some(scope) => {
          for row = 0; row < row_count(span, scope); row = row + 1 {
            if self.row_intrinsic_passes(span, scope, intr, filter, row) &&
              (!self.all_required() || self.row_satisfies_all(span, scope, row)) {
              return row_intrinsic(span, intr, row)
            }
          }
          Nil
        }
        None =>
          if self.span_intrinsic_passes(trace, span, intr, filter) {
            resolve_intrinsic(trace, span, intr)
          } else {
            Nil
          }
      }
    }
    ParentIntrinsic(_, _) | ParentScopedAttr(_, _) | ParentAttr(_) => Nil
  }
}

///|
/// Decides whether the first step returns this span.
fn FetchPlan::selects(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
) -> Bool raise EvalError {
  if self.dialect == Extended || self.keeps_all {
    true
  } else if self.all_required() {
    // `{}` adds a condition that always holds; it does not lift the others
    self.satisfies_all(trace, span)
  } else {
    self.every_span || self.satisfies_any(trace, span)
  }
}

///|
/// Whether a value of this intrinsic is counted along with the attributes of the
/// span. A span without a place in the tree has no position to count.
fn counts_as_attribute(intr : @ast.Intrinsic, span : @model.Span) -> Bool {
  match intr {
    SpanId => true
    NestedSetLeft | NestedSetRight | NestedSetParent => span.in_tree
    _ => false
  }
}

///|
/// How many more values a metrics query fetches for this span along with its
/// filters.
fn FetchPlan::requested_values(
  self : FetchPlan,
  span : @model.Span,
) -> Int32 raise EvalError {
  guard self.requested is Some(requested) else { return 0 }
  let mut count = 0
  for entry in requested.intrinsics {
    if counts_as_attribute(entry.0, span) &&
      self.intrinsic_filter(entry.0) is None {
      count = count + 1
    }
  }
  let row_scopes : Array[@ast.AttrScope] = [Event, Link]
  for scope in row_scopes {
    if requested.has_row_conditions(scope) && !self.has_row_conditions(scope) {
      count = count + requested.count_matching_rows(span, scope)
    }
  }
  count
}

///|
/// Whether this value of the span is kept in the attribute's own column. An
/// array never is, not even one that reads as its only element.
fn in_own_column(
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
  value : @model.AttrValue,
) -> Bool {
  dedicated_column(scope, key) is Some(column_type) &&
  @semantics.type_of_value(value) == column_type &&
  !(raw_attributes(span, scope, 0).get(key) is Some(Array(_)))
}

///|
/// Whether a span meets a query whose conditions are all required.
///
/// Intrinsics must pass, and every attribute of the resource and of the
/// instrumentation scope must be found. Span attributes are counted instead:
/// matching events and links, tree positions and the span ID count along, so
/// next to a condition on those a span can come back although one of its
/// attributes is missing.
fn FetchPlan::satisfies_all(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
) -> Bool raise EvalError {
  // At least one condition has to return a value
  let mut any_match = self.every_span ||
    self.keeps_empty ||
    !self.has_conditions()
  let mut found = 0
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    let (intr, filter) = self.intrinsics[i]
    if row_scope(intr) is None {
      if !self.span_intrinsic_passes(trace, span, intr, filter) {
        return false
      }
      any_match = true
      if counts_as_attribute(intr, span) {
        found = found + 1
      }
    }
  }
  let row_scopes : Array[@ast.AttrScope] = [Event, Link]
  for i = 0; i < row_scopes.length(); i = i + 1 {
    if self.has_row_conditions(row_scopes[i]) {
      let rows = self.count_matching_rows(span, row_scopes[i])
      if rows == 0 {
        return false
      }
      found = found + rows
      if self.rows_give_value(span, row_scopes[i]) {
        any_match = true
      }
    }
  }
  let group_scopes : Array[@ast.AttrScope] = [Resource, Instrumentation]
  for i = 0; i < group_scopes.length(); i = i + 1 {
    let scope = group_scopes[i]
    let pool = self.pool(scope)
    for key, _ in pool.keys {
      // A comparison with another type than the attribute's own column has must
      // find its value outside of that column
      if pool.generic_keys.contains(key) &&
        in_own_column(span, scope, key, resolve_scoped(span, scope, key)) {
        return false
      }
      if pool.generic_keys.contains(key) &&
        pool.dedicated.contains(key) &&
        !self.finds_attr(span, scope, key, 0) {
        return false
      }
      if !(self.fetched_attr(span, scope, key) is Nil) {
        any_match = true
      } else if !self.finds_attr(span, scope, key, 0) {
        return false
      }
    }
  }
  let requested = self.requested_values(span)
  found = found + requested
  let pool = self.span_attrs
  let mut generic_found = pool.generic_keys.length() == 0 ||
    pool.shared.reads_nothing()
  for key, _ in pool.keys {
    if !(self.fetched_attr(span, Span, key) is Nil) {
      found = found + 1
      any_match = true
    } else if pool.dedicated.get(key) is Some(column) &&
      !column.any_value &&
      column.tests.length() > 0 {
      if in_own_column(span, Span, key, lookup(span.span_attrs, key)) ||
        !self.empty_cell_passes(column, Span, Some("span.\{key}")) {
        return false
      }
    }
    if pool.generic_keys.contains(key) &&
      !in_own_column(span, Span, key, lookup(span.span_attrs, key)) &&
      self.finds_attr(span, Span, key, 0) {
      generic_found = true
    }
  }
  any_match && generic_found && found >= pool.keys.length()
}

///|
fn FetchPlan::satisfies_any(
  self : FetchPlan,
  trace : @model.Trace,
  span : @model.Span,
) -> Bool raise EvalError {
  if self.tree_positions && span.in_tree {
    return true
  }
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    let (intr, filter) = self.intrinsics[i]
    if is_trace_level(intr) || self.loaded_positions.contains(intr) {
      return true
    }
    match row_scope(intr) {
      Some(scope) =>
        for row = 0; row < row_count(span, scope); row = row + 1 {
          if self.row_intrinsic_passes(span, scope, intr, filter, row) {
            return true
          }
        }
      None =>
        if self.span_intrinsic_passes(trace, span, intr, filter) {
          return true
        }
    }
  }
  let scopes : Array[@ast.AttrScope] = [
    Span,
    Resource,
    Instrumentation,
    Event,
    Link,
  ]
  for i = 0; i < scopes.length(); i = i + 1 {
    for key, _ in self.pool(scopes[i]).keys {
      if self.attr_selects(span, scopes[i], key) {
        return true
      }
    }
  }
  false
}
