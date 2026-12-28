///|
/// Errors raised while executing a TraceQL query against a `TraceStore`.
#derive(Eq, Debug)
pub(all) suberror EvalError {
  InvalidRegex(String)
  RuntimeError(String)
}

///|
pub impl Show for EvalError with fn output(self, logger) {
  match self {
    InvalidRegex(msg) => logger.write_string("Eval regex error: \{msg}")
    RuntimeError(msg) => logger.write_string("Eval runtime error: \{msg}")
  }
}

///|
/// A single projected span row (populated for every matched span, enriched by `select(...)`).
#derive(Eq, Debug)
pub(all) struct SelectedRow {
  trace_id : String
  span_id : String
  span_name : String
  service_name : String
  duration_ns : Int64
  status : @model.SpanStatus
  fields : Array[(String, @model.AttrValue)]
}

///|
/// Matched trace summary including matched span sets and projected rows.
#derive(Eq, Debug)
pub(all) struct MatchedTrace {
  trace_id : String
  root_name : String
  root_service_name : String
  trace_duration_ns : Int64
  matched_span_ids : Array[String]
  matched_span_indices : Array[Int32]
  spansets : Array[Array[Int32]]
  rows : Array[SelectedRow]
}

///|
/// A single histogram bucket (`le` upper bound label and cumulative count).
#derive(Eq, Debug)
pub(all) struct HistogramBucket {
  le_label : String
  count : Int32
}

///|
/// A single grouped time-series entry produced by a TraceQL Metrics query.
#derive(Eq, Debug)
pub(all) struct MetricSeries {
  labels : Array[(String, String)]
  value : Double
  sample_count : Int32
  formatted_value : String
  buckets : Array[HistogramBucket]
}

///|
/// Output of a TraceQL Metrics query (`rate()`, `quantile_over_time()`, etc.).
#derive(Eq, Debug)
pub(all) struct MetricsResult {
  metric_name : String
  is_duration : Bool
  window_secs : Double
  series : Array[MetricSeries]
}

///|
/// Unified evaluation output: either matched traces or grouped TraceQL metrics.
#derive(Eq, Debug)
pub(all) enum EvalOutput {
  TraceResults(Array[MatchedTrace])
  MetricResults(MetricsResult)
}

///|
/// Resolves an intrinsic field on a span within its trace.
pub fn resolve_intrinsic(
  trace : @model.Trace,
  span : @model.Span,
  intr : @ast.Intrinsic,
) -> @model.AttrValue {
  match intr {
    Duration => Duration(span.duration_ns())
    Name => Str(span.name)
    Status => Status(span.status)
    StatusMessage =>
      if span.status_message == "" {
        Nil
      } else {
        Str(span.status_message)
      }
    Kind => Kind(span.kind)
    RootName => Str(trace.root_name)
    RootServiceName => Str(trace.root_service_name)
    TraceDuration => Duration(trace.trace_duration_ns)
    NestedSetLeft => Int(span.nested_set_left.to_int64())
    NestedSetRight => Int(span.nested_set_right.to_int64())
    ChildCount => Int(span.children.length().to_int64())
    Parent => if span.parent_index < 0 { Nil } else { Str(span.parent_span_id) }
    InstrumentationName =>
      if span.instrumentation_name == "" {
        Nil
      } else {
        Str(span.instrumentation_name)
      }
    InstrumentationVersion =>
      if span.instrumentation_version == "" {
        Nil
      } else {
        Str(span.instrumentation_version)
      }
    EventName =>
      if span.events.length() > 0 {
        Str(span.events[0].name)
      } else {
        Nil
      }
    EventTimeSinceStart =>
      if span.events.length() > 0 {
        Duration(span.events[0].time_unix_nano - span.start_time_unix_nano)
      } else {
        Nil
      }
    LinkTraceId =>
      if span.links.length() > 0 {
        Str(span.links[0].trace_id)
      } else {
        Nil
      }
    LinkSpanId =>
      if span.links.length() > 0 {
        Str(span.links[0].span_id)
      } else {
        Nil
      }
  }
}

///|
/// Resolves an attribute reference on a span within its trace.
pub fn resolve_attr(
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> @model.AttrValue {
  match attr {
    IntrinsicRef(intr) => resolve_intrinsic(trace, span, intr)
    ScopedAttr(scope, key) => resolve_scoped(span, scope, key)
    ParentIntrinsic(intr) =>
      if span.parent_index >= 0 && span.parent_index < trace.spans.length() {
        resolve_intrinsic(trace, trace.spans[span.parent_index], intr)
      } else {
        Nil
      }
    ParentScopedAttr(scope, key) =>
      if span.parent_index >= 0 && span.parent_index < trace.spans.length() {
        resolve_scoped(trace.spans[span.parent_index], scope, key)
      } else {
        Nil
      }
  }
}

///|
fn resolve_scoped(
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> @model.AttrValue {
  match scope {
    Span =>
      match span.span_attrs.get(key) {
        Some(v) => v
        None => Nil
      }
    Resource =>
      match span.resource_attrs.get(key) {
        Some(v) => v
        None => Nil
      }
    Instrumentation =>
      if key == "name" && span.instrumentation_name != "" {
        Str(span.instrumentation_name)
      } else if key == "version" && span.instrumentation_version != "" {
        Str(span.instrumentation_version)
      } else {
        match span.instrumentation_attrs.get(key) {
          Some(v) => v
          None => Nil
        }
      }
    Event => {
      for i = 0; i < span.events.length(); i = i + 1 {
        match span.events[i].attributes.get(key) {
          Some(v) => return v
          None => ()
        }
      }
      Nil
    }
    Link => {
      for i = 0; i < span.links.length(); i = i + 1 {
        match span.links[i].attributes.get(key) {
          Some(v) => return v
          None => ()
        }
      }
      Nil
    }
    Unscoped =>
      match span.span_attrs.get(key) {
        Some(v) => v
        None =>
          match span.instrumentation_attrs.get(key) {
            Some(v) => v
            None =>
              match span.resource_attrs.get(key) {
                Some(v) => v
                None => Nil
              }
          }
      }
  }
}

///|
/// Collects all candidate values for multi-valued event/link attributes so
/// predicates like `{ event:name = "retry" }` match if ANY event matches.
fn resolve_multi_values(
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> Array[@model.AttrValue]? {
  match attr {
    IntrinsicRef(EventName) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.events.length(); i = i + 1 {
        vals.push(Str(span.events[i].name))
      }
      Some(vals)
    }
    IntrinsicRef(EventTimeSinceStart) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.events.length(); i = i + 1 {
        vals.push(
          Duration(span.events[i].time_unix_nano - span.start_time_unix_nano),
        )
      }
      Some(vals)
    }
    ScopedAttr(Event, key) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.events.length(); i = i + 1 {
        match span.events[i].attributes.get(key) {
          Some(v) => vals.push(v)
          None => ()
        }
      }
      Some(vals)
    }
    IntrinsicRef(LinkTraceId) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.links.length(); i = i + 1 {
        vals.push(Str(span.links[i].trace_id))
      }
      Some(vals)
    }
    IntrinsicRef(LinkSpanId) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.links.length(); i = i + 1 {
        vals.push(Str(span.links[i].span_id))
      }
      Some(vals)
    }
    ScopedAttr(Link, key) => {
      let vals : Array[@model.AttrValue] = []
      for i = 0; i < span.links.length(); i = i + 1 {
        match span.links[i].attributes.get(key) {
          Some(v) => vals.push(v)
          None => ()
        }
      }
      Some(vals)
    }
    _ => {
      ignore(trace)
      None
    }
  }
}

///|
fn is_truthy(v : @model.AttrValue) -> Bool {
  match v {
    Bool(b) => b
    Nil => false
    Int(i) => i != 0L
    Float(f) => f != 0.0
    Duration(ns) => ns != 0L
    Str(s) => !s.is_empty()
    Status(_) | Kind(_) => true
  }
}

///|
fn values_equal(a : @model.AttrValue, b : @model.AttrValue) -> Bool {
  match (a, b) {
    (Nil, Nil) => true
    (Nil, _) | (_, Nil) => false
    (Str(x), Str(y)) => x == y
    (Bool(x), Bool(y)) => x == y
    (Status(x), Status(y)) => x == y
    (Kind(x), Kind(y)) => x == y
    (Duration(x), Duration(y)) => x == y
    (Int(x), Int(y)) => x == y
    (Float(x), Float(y)) => x == y
    (Int(x), Float(y)) => x.to_double() == y
    (Float(x), Int(y)) => x == y.to_double()
    (Status(x), Str(y)) => x.to_string() == y.to_lower()
    (Str(x), Status(y)) => x.to_lower() == y.to_string()
    (Kind(x), Str(y)) => x.to_string() == y.to_lower()
    (Str(x), Kind(y)) => x.to_lower() == y.to_string()
    _ => false
  }
}

///|
fn compare_values(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
  regex_cache : Map[String, @regex.Regex],
) -> Bool raise EvalError {
  match op {
    Eq => values_equal(a, b)
    NotEq => !values_equal(a, b)
    RegexEq => match_regex_val(a, b, regex_cache)
    NotRegexEq =>
      match a {
        Nil => false
        _ => !match_regex_val(a, b, regex_cache)
      }
    Lt | LtEq | Gt | GtEq =>
      match (a, b) {
        (Duration(x), Duration(y)) => cmp_int64(op, x, y)
        (Int(x), Int(y)) => cmp_int64(op, x, y)
        (Str(x), Str(y)) => cmp_int(op, x.compare(y), 0)
        _ =>
          match (a.as_number(), b.as_number()) {
            (Some(x), Some(y)) => cmp_double(op, x, y)
            _ => false
          }
      }
    _ => false
  }
}

///|
fn cmp_int64(op : @ast.BinaryOp, x : Int64, y : Int64) -> Bool {
  match op {
    Lt => x < y
    LtEq => x <= y
    Gt => x > y
    GtEq => x >= y
    _ => false
  }
}

///|
fn cmp_int(op : @ast.BinaryOp, x : Int32, y : Int32) -> Bool {
  match op {
    Lt => x < y
    LtEq => x <= y
    Gt => x > y
    GtEq => x >= y
    _ => false
  }
}

///|
fn cmp_double(op : @ast.BinaryOp, x : Double, y : Double) -> Bool {
  match op {
    Lt => x < y
    LtEq => x <= y
    Gt => x > y
    GtEq => x >= y
    _ => false
  }
}

///|
fn match_regex_val(
  lhs : @model.AttrValue,
  rhs : @model.AttrValue,
  regex_cache : Map[String, @regex.Regex],
) -> Bool raise EvalError {
  let text = match lhs {
    Str(s) => s
    Nil => return false
    other => other.to_display_string()
  }
  let pat = match rhs {
    Str(s) => s
    _ => raise RuntimeError("Regex right-hand side must evaluate to a string")
  }
  let re = match regex_cache.get(pat) {
    Some(cached) => cached
    None => {
      let compiled = @regex.Regex::compile(pat) catch {
        err => raise InvalidRegex(Show::to_string(err))
      }
      regex_cache[pat] = compiled
      compiled
    }
  }
  re.is_match(text)
}

///|
fn eval_arith(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
) -> @model.AttrValue {
  match (a, b) {
    (Duration(x), Duration(y)) =>
      match op {
        Add => Duration(x + y)
        Sub => Duration(x - y)
        Div => if y == 0L { Nil } else { Float(x.to_double() / y.to_double()) }
        Mod => if y == 0L { Nil } else { Duration(x % y) }
        _ => Nil
      }
    (Duration(x), Int(y)) =>
      match op {
        Mul => Duration(x * y)
        Div => if y == 0L { Nil } else { Duration(x / y) }
        _ => Nil
      }
    (Duration(x), Float(y)) =>
      match op {
        Mul => Duration((x.to_double() * y).round().to_int64())
        Div =>
          if y == 0.0 {
            Nil
          } else {
            Duration((x.to_double() / y).round().to_int64())
          }
        _ => Nil
      }
    (Int(x), Int(y)) =>
      match op {
        Add => Int(x + y)
        Sub => Int(x - y)
        Mul => Int(x * y)
        Div => if y == 0L { Nil } else { Int(x / y) }
        Mod => if y == 0L { Nil } else { Int(x % y) }
        Pow => Float(@math.pow(x.to_double(), y.to_double()))
        _ => Nil
      }
    _ =>
      match (a.as_number(), b.as_number()) {
        (Some(x), Some(y)) =>
          match op {
            Add => Float(x + y)
            Sub => Float(x - y)
            Mul => Float(x * y)
            Div => if y == 0.0 { Nil } else { Float(x / y) }
            Mod => if y == 0.0 { Nil } else { Float(x % y) }
            Pow => Float(@math.pow(x, y))
            _ => Nil
          }
        _ => Nil
      }
  }
}

///|
fn eval_field_value(
  trace : @model.Trace,
  span : @model.Span,
  expr : @ast.FieldExpr,
  regex_cache : Map[String, @regex.Regex],
) -> @model.AttrValue raise EvalError {
  match expr {
    Empty => Bool(true)
    Literal(v) => v
    Attr(a) => resolve_attr(trace, span, a)
    Unary(Not, inner) =>
      Bool(!is_truthy(eval_field_value(trace, span, inner, regex_cache)))
    Unary(Neg, inner) =>
      match eval_field_value(trace, span, inner, regex_cache) {
        Int(i) => Int(-i)
        Float(f) => Float(-f)
        Duration(ns) => Duration(-ns)
        _ => Nil
      }
    Binary(And, lhs, rhs) =>
      if !is_truthy(eval_field_value(trace, span, lhs, regex_cache)) {
        Bool(false)
      } else {
        Bool(is_truthy(eval_field_value(trace, span, rhs, regex_cache)))
      }
    Binary(Or, lhs, rhs) =>
      if is_truthy(eval_field_value(trace, span, lhs, regex_cache)) {
        Bool(true)
      } else {
        Bool(is_truthy(eval_field_value(trace, span, rhs, regex_cache)))
      }
    Binary(
      Eq
      | NotEq
      | RegexEq
      | NotRegexEq
      | Lt
      | LtEq
      | Gt
      | GtEq as op,
      lhs,
      rhs,
    ) => {
      // Support multi-valued event/link attributes existentially
      match lhs {
        Attr(attr_ref) =>
          match resolve_multi_values(trace, span, attr_ref) {
            Some(vals) => {
              let rv = eval_field_value(trace, span, rhs, regex_cache)
              if vals.length() == 0 {
                return Bool(compare_values(op, Nil, rv, regex_cache))
              }
              match op {
                NotEq | NotRegexEq => {
                  for i = 0; i < vals.length(); i = i + 1 {
                    if !compare_values(op, vals[i], rv, regex_cache) {
                      return Bool(false)
                    }
                  }
                  return Bool(true)
                }
                _ => {
                  for i = 0; i < vals.length(); i = i + 1 {
                    if compare_values(op, vals[i], rv, regex_cache) {
                      return Bool(true)
                    }
                  }
                  return Bool(false)
                }
              }
            }
            None => ()
          }
        _ => ()
      }
      let lv = eval_field_value(trace, span, lhs, regex_cache)
      let rv = eval_field_value(trace, span, rhs, regex_cache)
      Bool(compare_values(op, lv, rv, regex_cache))
    }
    Binary(Add | Sub | Mul | Div | Mod | Pow as op, lhs, rhs) => {
      let lv = eval_field_value(trace, span, lhs, regex_cache)
      let rv = eval_field_value(trace, span, rhs, regex_cache)
      eval_arith(op, lv, rv)
    }
  }
}

///|
/// Flattens and deduplicates an array of spansets in O(N log N) using a single
/// visited map and single sort (replacing repeated O(N^2 log N) pairwise merges).
fn flatten_spansets(sets : Array[Array[Int32]]) -> Array[Int32] {
  let out : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for i = 0; i < sets.length(); i = i + 1 {
    let s = sets[i]
    for j = 0; j < s.length(); j = j + 1 {
      let idx = s[j]
      if !seen.contains(idx) {
        seen[idx] = true
        out.push(idx)
      }
    }
  }
  out.sort()
  out
}

///|
fn merge_span_indices(a : Array[Int32], b : Array[Int32]) -> Array[Int32] {
  let out : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for i = 0; i < a.length(); i = i + 1 {
    let idx = a[i]
    if !seen.contains(idx) {
      seen[idx] = true
      out.push(idx)
    }
  }
  for i = 0; i < b.length(); i = i + 1 {
    let idx = b[i]
    if !seen.contains(idx) {
      seen[idx] = true
      out.push(idx)
    }
  }
  out.sort()
  out
}

///|
fn spanset_signature(indices : Array[Int32]) -> String {
  let buf = StringBuilder()
  for i = 0; i < indices.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string(indices[i].to_string())
  }
  buf.to_string()
}

///|
fn dedup_spansets(sets : Array[Array[Int32]]) -> Array[Array[Int32]] {
  let out : Array[Array[Int32]] = []
  let seen : Map[String, Bool] = Map([])
  for i = 0; i < sets.length(); i = i + 1 {
    let s = sets[i]
    if s.length() == 0 {
      continue
    }
    let sig = spanset_signature(s)
    if !seen.contains(sig) {
      seen[sig] = true
      out.push(s)
    }
  }
  out
}

///|
fn check_structural_relation(
  trace : @model.Trace,
  op : @ast.StructuralOp,
  left_set : Array[Int32],
  right_set : Array[Int32],
) -> Bool {
  for i = 0; i < left_set.length(); i = i + 1 {
    let lspan = trace.spans[left_set[i]]
    for j = 0; j < right_set.length(); j = j + 1 {
      let rspan = trace.spans[right_set[j]]
      let matched = match op {
        Descendant | NotDescendant => lspan.is_ancestor_of(rspan)
        Child | NotChild => lspan.is_parent_of(rspan)
        Ancestor | NotAncestor => lspan.is_descendant_of(rspan)
        Parent | NotParent => lspan.is_child_of(rspan)
        Sibling | NotSibling => lspan.is_sibling_of(rspan)
        _ => false
      }
      if matched {
        return true
      }
    }
  }
  false
}

///|
fn eval_spanset_on_trace(
  trace : @model.Trace,
  expr : @ast.SpansetExpr,
  regex_cache : Map[String, @regex.Regex],
) -> Array[Array[Int32]] raise EvalError {
  match expr {
    Selector(field_expr, _) => {
      let matched : Array[Array[Int32]] = []
      for i = 0; i < trace.spans.length(); i = i + 1 {
        let sp = trace.spans[i]
        let ok = is_truthy(eval_field_value(trace, sp, field_expr, regex_cache))
        if ok {
          matched.push([i])
        }
      }
      matched
    }
    BinarySpanset(op, lhs, rhs, _) => {
      let left_sets = eval_spanset_on_trace(trace, lhs, regex_cache)
      let right_sets = eval_spanset_on_trace(trace, rhs, regex_cache)
      match op {
        Or => {
          let all : Array[Array[Int32]] = []
          for i = 0; i < left_sets.length(); i = i + 1 {
            all.push(left_sets[i])
          }
          for i = 0; i < right_sets.length(); i = i + 1 {
            all.push(right_sets[i])
          }
          dedup_spansets(all)
        }
        Union => {
          if left_sets.length() == 0 || right_sets.length() == 0 {
            return []
          }
          // Combine all left & right spansets present in the trace
          let merged_l : Array[Int32] = []
          for i = 0; i < left_sets.length(); i = i + 1 {
            for j = 0; j < left_sets[i].length(); j = j + 1 {
              merged_l.push(left_sets[i][j])
            }
          }
          let merged_r : Array[Int32] = []
          for i = 0; i < right_sets.length(); i = i + 1 {
            for j = 0; j < right_sets[i].length(); j = j + 1 {
              merged_r.push(right_sets[i][j])
            }
          }
          [merge_span_indices(merged_l, merged_r)]
        }
        Descendant | Child | Ancestor | Parent | Sibling => {
          let results : Array[Array[Int32]] = []
          for i = 0; i < left_sets.length(); i = i + 1 {
            for j = 0; j < right_sets.length(); j = j + 1 {
              if check_structural_relation(
                  trace,
                  op,
                  left_sets[i],
                  right_sets[j],
                ) {
                results.push(merge_span_indices(left_sets[i], right_sets[j]))
              }
            }
          }
          dedup_spansets(results)
        }
        NotDescendant | NotChild | NotAncestor | NotParent | NotSibling => {
          let results : Array[Array[Int32]] = []
          for i = 0; i < left_sets.length(); i = i + 1 {
            let mut any_hit = false
            for j = 0; j < right_sets.length(); j = j + 1 {
              if check_structural_relation(
                  trace,
                  op,
                  left_sets[i],
                  right_sets[j],
                ) {
                any_hit = true
                break
              }
            }
            if !any_hit {
              results.push(left_sets[i])
            }
          }
          dedup_spansets(results)
        }
      }
    }
  }
}

///|
fn eval_aggregate_on_spanset(
  trace : @model.Trace,
  spanset : Array[Int32],
  func : @ast.AggregateFunc,
  attr_opt : @ast.AttributeRef?,
) -> @model.AttrValue {
  match func {
    Count => Int(spanset.length().to_int64())
    _ => {
      let attr = match attr_opt {
        Some(a) => a
        None => return Nil
      }
      let nums : Array[Double] = []
      let mut all_duration = true
      for i = 0; i < spanset.length(); i = i + 1 {
        let v = resolve_attr(trace, trace.spans[spanset[i]], attr)
        match v {
          Duration(ns) => nums.push(ns.to_double())
          Int(n) => {
            all_duration = false
            nums.push(n.to_double())
          }
          Float(f) => {
            all_duration = false
            nums.push(f)
          }
          _ => ()
        }
      }
      if nums.length() == 0 {
        return Nil
      }
      let result_num = match func {
        Avg => {
          let mut sum = 0.0
          for i = 0; i < nums.length(); i = i + 1 {
            sum = sum + nums[i]
          }
          sum / nums.length().to_double()
        }
        Sum => {
          let mut sum = 0.0
          for i = 0; i < nums.length(); i = i + 1 {
            sum = sum + nums[i]
          }
          sum
        }
        Min => {
          let mut m = nums[0]
          for i = 1; i < nums.length(); i = i + 1 {
            if nums[i] < m {
              m = nums[i]
            }
          }
          m
        }
        Max => {
          let mut m = nums[0]
          for i = 1; i < nums.length(); i = i + 1 {
            if nums[i] > m {
              m = nums[i]
            }
          }
          m
        }
        Count => nums.length().to_double()
      }
      if all_duration {
        Duration(result_num.round().to_int64())
      } else {
        Float(result_num)
      }
    }
  }
}

///|
fn apply_trace_pipeline(
  trace : @model.Trace,
  initial_sets : Array[Array[Int32]],
  stages : Array[@ast.PipelineStage],
  regex_cache : Map[String, @regex.Regex],
) -> (Array[Array[Int32]], Array[@ast.AttributeRef]) raise EvalError {
  let mut sets = initial_sets
  let mut selected_attrs : Array[@ast.AttributeRef] = []
  let mut is_grouped = false
  for i = 0; i < stages.length(); i = i + 1 {
    match stages[i] {
      Select(attrs, _) => selected_attrs = attrs
      Coalesce(_) =>
        if sets.length() > 0 {
          let combined = flatten_spansets(sets)
          sets = if combined.length() > 0 { [combined] } else { [] }
          is_grouped = false
        }
      By(attr, _) => {
        is_grouped = true
        let groups : Map[String, Array[Int32]] = Map([])
        let order : Array[String] = []
        for j = 0; j < sets.length(); j = j + 1 {
          for k = 0; k < sets[j].length(); k = k + 1 {
            let idx = sets[j][k]
            let key = resolve_attr(trace, trace.spans[idx], attr).to_display_string()
            match groups.get(key) {
              Some(arr) => arr.push(idx)
              None => {
                groups[key] = [idx]
                order.push(key)
              }
            }
          }
        }
        let next_sets : Array[Array[Int32]] = []
        for j = 0; j < order.length(); j = j + 1 {
          match groups.get(order[j]) {
            Some(arr) => next_sets.push(merge_span_indices(arr, []))
            None => ()
          }
        }
        sets = next_sets
      }
      AggregateFilter(func, attr_opt, cmp, rhs_val, _) => {
        // When matching selector-level spansets (each length 1) without an explicit
        // `by(...)` partition, TraceQL aggregates evaluate over the trace's matched spans.
        let agg_sets = if !is_grouped && sets.length() > 1 {
          let mut all_singletons = true
          for j = 0; j < sets.length(); j = j + 1 {
            if sets[j].length() != 1 {
              all_singletons = false
              break
            }
          }
          if all_singletons {
            [flatten_spansets(sets)]
          } else {
            sets
          }
        } else {
          sets
        }
        let kept : Array[Array[Int32]] = []
        for j = 0; j < agg_sets.length(); j = j + 1 {
          let agg_val = eval_aggregate_on_spanset(
            trace,
            agg_sets[j],
            func,
            attr_opt,
          )
          if compare_values(cmp, agg_val, rhs_val, regex_cache) {
            kept.push(agg_sets[j])
          }
        }
        sets = kept
      }
      MetricsOp(_, _, _, _) => break
    }
  }
  (sets, selected_attrs)
}

///|
/// Evaluates a parsed TraceQL v2 query against an in-memory `TraceStore`.
/// Automatically dispatches to TraceQL Metrics evaluation when a metrics stage is present.
pub fn eval(
  store : @model.TraceStore,
  query : @ast.Query,
) -> EvalOutput raise EvalError {
  let regex_cache : Map[String, @regex.Regex] = Map([])

  // Check if the query terminates with a TraceQL Metrics stage
  let mut metrics_stage : (
    @ast.MetricFunc,
    @ast.AttributeRef?,
    Array[@ast.AttributeRef],
  )? = None
  let pre_stages : Array[@ast.PipelineStage] = []
  for i = 0; i < query.pipeline.length(); i = i + 1 {
    match query.pipeline[i] {
      MetricsOp(mfunc, attr_opt, group_by, _) => {
        metrics_stage = Some((mfunc, attr_opt, group_by))
        break
      }
      other => pre_stages.push(other)
    }
  }

  let matched_traces : Array[MatchedTrace] = []
  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    let raw_sets = eval_spanset_on_trace(trace, query.spanset, regex_cache)
    if raw_sets.length() == 0 {
      continue
    }
    let (final_sets, selected_attrs) = apply_trace_pipeline(
      trace, raw_sets, pre_stages, regex_cache,
    )
    if final_sets.length() == 0 {
      continue
    }
    let flat_indices = flatten_spansets(final_sets)
    let span_ids : Array[String] = []
    let rows : Array[SelectedRow] = []
    if metrics_stage is None {
      for j = 0; j < flat_indices.length(); j = j + 1 {
        let sp = trace.spans[flat_indices[j]]
        span_ids.push(sp.span_id)
        let fields : Array[(String, @model.AttrValue)] = []
        for k = 0; k < selected_attrs.length(); k = k + 1 {
          let attr_ref = selected_attrs[k]
          fields.push(
            (@ast.format_attr_ref(attr_ref), resolve_attr(trace, sp, attr_ref)),
          )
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
    }
    matched_traces.push({
      trace_id: trace.trace_id,
      root_name: trace.root_name,
      root_service_name: trace.root_service_name,
      trace_duration_ns: trace.trace_duration_ns,
      matched_span_ids: span_ids,
      matched_span_indices: flat_indices,
      spansets: final_sets,
      rows,
    })
  }

  match metrics_stage {
    Some((mfunc, attr_opt, group_by)) =>
      MetricResults(
        eval_metrics(store, matched_traces, mfunc, attr_opt, group_by),
      )
    None => TraceResults(matched_traces)
  }
}
