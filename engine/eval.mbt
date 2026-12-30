///|
/// Errors raised while executing a TraceQL query against a `TraceStore`.
#derive(Eq, Debug)
pub(all) suberror EvalError {
  InvalidRegex(String)
  InvalidQuery(String)
  RuntimeError(String)
}

///|
pub impl Show for EvalError with fn output(self, logger) {
  match self {
    InvalidRegex(msg) => logger.write_string("Eval regex error: \{msg}")
    InvalidQuery(msg) => logger.write_string("Eval query error: \{msg}")
    RuntimeError(msg) => logger.write_string("Eval runtime error: \{msg}")
  }
}

///|
/// Configurable evaluation resource caps to bound work on untrusted inputs.
/// A zero or negative field disables that individual cap.
#derive(Eq, Debug)
pub(all) struct EvalLimits {
  max_traces : Int32
  max_spans_per_trace : Int32
  max_metric_series : Int32
  max_range_buckets : Int32
}

///|
/// Returns the default conservative resource bounds used by `eval` and `eval_range_metrics`.
pub fn EvalLimits::default() -> EvalLimits {
  {
    max_traces: 100_000,
    max_spans_per_trace: 100_000,
    max_metric_series: 10_000,
    max_range_buckets: MAX_RANGE_BUCKETS,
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
/// A representative span exemplar attached when `with (exemplars = true)` is active.
#derive(Eq, Debug)
pub(all) struct MetricExemplar {
  trace_id : String
  span_id : String
  timestamp_ns : Int64
  value : Double?
}

///|
/// A single grouped snapshot metric series produced by a TraceQL Metrics query.
/// `value` is `None` when no matched spans had a numeric value for the target attribute.
#derive(Eq, Debug)
pub(all) struct MetricSeries {
  labels : Array[(String, String)]
  value : Double?
  /// Valid numeric observations for value metrics (or matched spans for rate/count_over_time).
  sample_count : Int32
  /// Total matched spans in this label group (including spans missing the metric attribute).
  matched_span_count : Int32
  formatted_value : String
  buckets : Array[HistogramBucket]
  exemplars : Array[MetricExemplar]
}

///|
/// Output of a TraceQL Metrics query (`rate()`, `quantile_over_time()`, `compare()`, etc.).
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
/// First-class evaluation spanset representing a grouped span slice and its group attributes.
priv struct EvalSpanset {
  spans : Array[Int32]
  attrs : Array[(String, @model.AttrValue)]
}

///|
/// Parsed query execution hints from trailing `with (...)` clauses.
priv struct HintConfig {
  most_recent : Bool
  exemplars : Bool
  trace_sample : Double?
  span_sample : Double?
}

///|
fn extract_hints(hints : Array[@ast.QueryHint]) -> HintConfig {
  let mut most_recent = false
  let mut exemplars = false
  let mut trace_sample : Double? = None
  let mut span_sample : Double? = None
  for i = 0; i < hints.length(); i = i + 1 {
    let h = hints[i]
    match h.name {
      "most_recent" =>
        match h.value {
          Bool(b) => most_recent = b
          _ => ()
        }
      "exemplars" =>
        match h.value {
          Bool(b) => exemplars = b
          Int(n) => exemplars = n > 0L
          _ => ()
        }
      "sample" | "trace_sample" =>
        match h.value {
          Float(f) if f > 0.0 && f <= 1.0 => trace_sample = Some(f)
          Int(n) if n == 1L => trace_sample = Some(1.0)
          _ => ()
        }
      "span_sample" =>
        match h.value {
          Float(f) if f > 0.0 && f <= 1.0 => span_sample = Some(f)
          Int(n) if n == 1L => span_sample = Some(1.0)
          _ => ()
        }
      _ => ()
    }
  }
  { most_recent, exemplars, trace_sample, span_sample, }
}

///|
/// Deterministic FNV-1a hash mapped to [0.0, 1.0) for reproducible query hint sampling.
fn deterministic_unit_hash(key : String) -> Double {
  let mut h : UInt64 = 14695981039346656037UL
  let chars = key.to_array()
  for i = 0; i < chars.length(); i = i + 1 {
    h = h ^ chars[i].to_int().to_uint64()
    h = h * 1099511628211UL
  }
  (h % 1_000_000UL).to_double() / 1_000_000.0
}

///|
fn should_keep_sample(key : String, rate : Double?) -> Bool {
  match rate {
    None => true
    Some(r) if r >= 1.0 => true
    Some(r) if r <= 0.0 => false
    Some(r) => deterministic_unit_hash(key) < r
  }
}

///|
fn hint_metric_multiplier(cfg : HintConfig) -> Double {
  let mut mult = 1.0
  match cfg.trace_sample {
    Some(r) if r > 0.0 && r < 1.0 => mult = mult / r
    _ => ()
  }
  match cfg.span_sample {
    Some(r) if r > 0.0 && r < 1.0 => mult = mult / r
    _ => ()
  }
  mult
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
    StatusMessage => Str(span.status_message)
    Kind => Kind(span.kind)
    SpanId => Str(span.span_id)
    ParentId => Str(span.parent_span_id)
    TraceId => Str(trace.trace_id)
    RootName => Str(trace.root_name)
    RootServiceName => Str(trace.root_service_name)
    TraceDuration => Duration(trace.trace_duration_ns)
    NestedSetLeft => Int(span.nested_set_left.to_int64())
    NestedSetRight => Int(span.nested_set_right.to_int64())
    NestedSetParent => Int(span.nested_set_parent.to_int64())
    ChildCount => Int(span.children.length().to_int64())
    Parent => if span.parent_index < 0 { Nil } else { Str(span.parent_span_id) }
    InstrumentationName => Str(span.instrumentation_name)
    InstrumentationVersion => Str(span.instrumentation_version)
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
    _ => false
  }
}

///|
fn values_comparable_for_eq(a : @model.AttrValue, b : @model.AttrValue) -> Bool {
  match (a, b) {
    (Nil, _) | (_, Nil) => false
    (Str(_), Str(_))
    | (Bool(_), Bool(_))
    | (Status(_), Status(_))
    | (Kind(_), Kind(_))
    | (Array(_), Array(_))
    | (KvList(_), KvList(_))
    | (Bytes(_), Bytes(_)) => true
    (Int(_) | Float(_) | Duration(_), Int(_) | Float(_) | Duration(_)) => true
    (Status(_), Str(_))
    | (Str(_), Status(_))
    | (Kind(_), Str(_))
    | (Str(_), Kind(_)) => true
    _ => false
  }
}

///|
fn flip_cmp_op(op : @ast.BinaryOp) -> @ast.BinaryOp {
  match op {
    Lt => Gt
    LtEq => GtEq
    Gt => Lt
    GtEq => LtEq
    other => other
  }
}

///|
fn values_equal(a : @model.AttrValue, b : @model.AttrValue) -> Bool {
  match (a, b) {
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
    (Duration(x), Int(y)) => x == y
    (Int(x), Duration(y)) => x == y
    (Duration(x), Float(y)) => x.to_double() == y
    (Float(x), Duration(y)) => x == y.to_double()
    (Status(x), Str(y)) => x.to_string() == y.to_lower()
    (Str(x), Status(y)) => x.to_lower() == y.to_string()
    (Kind(x), Str(y)) => x.to_string() == y.to_lower()
    (Str(x), Kind(y)) => x.to_lower() == y.to_string()
    (Array(x), Array(y)) => x == y
    (KvList(x), KvList(y)) => x == y
    (Bytes(x), Bytes(y)) => x == y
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
  // Tempo 2.9.x symmetric OTLP array element matching:
  // matches when ANY element of the array satisfies the boolean operator.
  match (a, b) {
    (Array(elems), other) if !(other is Array(_)) && !(other is Nil) => {
      for i = 0; i < elems.length(); i = i + 1 {
        if compare_values(op, elems[i], other, regex_cache) {
          return true
        }
      }
      return false
    }
    (other, Array(elems)) if !(other is Array(_)) && !(other is Nil) => {
      let flipped = flip_cmp_op(op)
      for i = 0; i < elems.length(); i = i + 1 {
        if compare_values(flipped, elems[i], other, regex_cache) {
          return true
        }
      }
      return false
    }
    _ => ()
  }
  match op {
    Eq =>
      match (a, b) {
        (Nil, _) | (_, Nil) => false
        _ => values_equal(a, b)
      }
    NotEq => values_comparable_for_eq(a, b) && !values_equal(a, b)
    RegexEq =>
      match (a, b) {
        (Str(_), Str(_)) => match_regex_val(a, b, regex_cache)
        _ => false
      }
    NotRegexEq =>
      match (a, b) {
        (Str(_), Str(_)) => !match_regex_val(a, b, regex_cache)
        _ => false
      }
    Lt | LtEq | Gt | GtEq =>
      match (a, b) {
        (Duration(x), Duration(y)) => cmp_int64(op, x, y)
        (Int(x), Int(y)) => cmp_int64(op, x, y)
        (Str(x), Str(y)) => cmp_int(op, lexical_compare_str(x, y), 0)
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
/// Lexicographical Unicode code-point comparison (MoonBit's `String::compare` is shortlex).
fn lexical_compare_str(a : String, b : String) -> Int32 {
  let ac = a.to_array()
  let bc = b.to_array()
  let min_len = if ac.length() < bc.length() {
    ac.length()
  } else {
    bc.length()
  }
  for i = 0; i < min_len; i = i + 1 {
    if ac[i] != bc[i] {
      return if ac[i] < bc[i] { -1 } else { 1 }
    }
  }
  ac.length().compare(bc.length())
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
    _ => return false
  }
  let pat = match rhs {
    Str(s) => s
    _ => return false
  }
  let re = match regex_cache.get(pat) {
    Some(cached) => cached
    None => {
      let compiled = @regex.Regex::compile(pat, dot_matches_nl=true) catch {
        err => raise InvalidRegex(Show::to_string(err))
      }
      regex_cache[pat] = compiled
      compiled
    }
  }
  // TraceQL regex comparisons (=~ / !~) use full-string matching (anchored ^...$).
  re.is_full_match(text)
}

///|
fn eval_arith(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
) -> @model.AttrValue raise EvalError {
  match (a, b) {
    (Array(_), _) | (_, Array(_)) =>
      raise InvalidQuery(
        "Arithmetic operators are not supported on array attributes",
      )
    _ => ()
  }
  match (a, b) {
    (Duration(x), Duration(y)) =>
      match op {
        Add => Duration(x + y)
        Sub => Duration(x - y)
        Mul => Duration(x * y)
        Div => if y == 0L { Nil } else { Float(x.to_double() / y.to_double()) }
        Mod => if y == 0L { Nil } else { Duration(x % y) }
        _ => Nil
      }
    (Duration(x), Int(y)) =>
      match op {
        Add => Duration(x + y)
        Sub => Duration(x - y)
        Mul => Duration(x * y)
        Div => if y == 0L { Nil } else { Duration(x / y) }
        Mod => if y == 0L { Nil } else { Duration(x % y) }
        _ => Nil
      }
    (Int(x), Duration(y)) =>
      match op {
        Add => Duration(x + y)
        Sub => Duration(x - y)
        Mul => Duration(x * y)
        Div => if y == 0L { Nil } else { Float(x.to_double() / y.to_double()) }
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
        Add => Duration((x.to_double() + y).round().to_int64())
        Sub => Duration((x.to_double() - y).round().to_int64())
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
      match eval_field_value(trace, span, inner, regex_cache) {
        Bool(b) => Bool(!b)
        _ => Nil
      }
    Unary(Neg, inner) =>
      match eval_field_value(trace, span, inner, regex_cache) {
        Int(i) => Int(-i)
        Float(f) => Float(-f)
        Duration(ns) => Duration(-ns)
        _ => Nil
      }
    Binary(And, lhs, rhs) => {
      let lv = eval_field_value(trace, span, lhs, regex_cache)
      let rv = eval_field_value(trace, span, rhs, regex_cache)
      match (lv, rv) {
        (Bool(a), Bool(b)) => Bool(a && b)
        _ => Bool(false)
      }
    }
    Binary(Or, lhs, rhs) => {
      let lv = eval_field_value(trace, span, lhs, regex_cache)
      let rv = eval_field_value(trace, span, rhs, regex_cache)
      match (lv, rv) {
        (Bool(a), Bool(b)) => Bool(a || b)
        _ => Bool(false)
      }
    }
    Binary(Eq | NotEq, Literal(Nil), Literal(Nil)) =>
      // Tempo 2.9.x: both `nil = nil` and `nil != nil` evaluate to false.
      Bool(false)
    Binary(NotEq, lhs, Literal(Nil)) => {
      // Tempo 2.9.x: `x != nil` rewrites to `exists(x)`.
      let lv = eval_field_value(trace, span, lhs, regex_cache)
      Bool(!(lv is Nil))
    }
    Binary(NotEq, Literal(Nil), rhs) => {
      let rv = eval_field_value(trace, span, rhs, regex_cache)
      Bool(!(rv is Nil))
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
      // Tempo v2.9.5 multi-valued event/link attributes use existential ANY semantics
      // across all operators (=, !=, =~, !~, <, <=, >, >=), matching OTLP arrayValue.
      match lhs {
        Attr(attr_ref) =>
          match resolve_multi_values(trace, span, attr_ref) {
            Some(vals) => {
              let rv = eval_field_value(trace, span, rhs, regex_cache)
              if vals.length() == 0 {
                return match attr_ref {
                  IntrinsicRef(EventName | LinkTraceId | LinkSpanId) => Nil
                  _ => Bool(false)
                }
              }
              for i = 0; i < vals.length(); i = i + 1 {
                if compare_values(op, vals[i], rv, regex_cache) {
                  return Bool(true)
                }
              }
              return Bool(false)
            }
            None => ()
          }
        _ => ()
      }
      match rhs {
        Attr(attr_ref) =>
          match resolve_multi_values(trace, span, attr_ref) {
            Some(vals) => {
              let lv = eval_field_value(trace, span, lhs, regex_cache)
              if vals.length() == 0 {
                return match attr_ref {
                  IntrinsicRef(EventName | LinkTraceId | LinkSpanId) => Nil
                  _ => Bool(false)
                }
              }
              let flipped = flip_cmp_op(op)
              for i = 0; i < vals.length(); i = i + 1 {
                if compare_values(flipped, vals[i], lv, regex_cache) {
                  return Bool(true)
                }
              }
              return Bool(false)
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
fn flatten_eval_spansets(sets : Array[EvalSpanset]) -> Array[Int32] {
  let out : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for i = 0; i < sets.length(); i = i + 1 {
    let s = sets[i].spans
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
fn unique_spans_from_two_sets(
  a : Array[EvalSpanset],
  b : Array[EvalSpanset],
) -> Array[Int32] {
  let out : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for i = 0; i < a.length(); i = i + 1 {
    let s = a[i].spans
    for j = 0; j < s.length(); j = j + 1 {
      let idx = s[j]
      if !seen.contains(idx) {
        seen[idx] = true
        out.push(idx)
      }
    }
  }
  for i = 0; i < b.length(); i = i + 1 {
    let s = b[i].spans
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
fn mark_span_slice_members(n : Int32, spans : Array[Int32]) -> Array[Bool] {
  let mask : Array[Bool] = Array::make(n, false)
  for i = 0; i < spans.length(); i = i + 1 {
    let idx = spans[i]
    if idx >= 0 && idx < n {
      mask[idx] = true
    }
  }
  mask
}

///|
/// O(N) Euler-preorder sweep: marks spans that have at least one strict ancestor in `in_set`.
fn compute_has_ancestor(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  let active_rights : Array[Int32] = []
  for k = 0; k < trace.dfs_order.length(); k = k + 1 {
    let idx = trace.dfs_order[k]
    let sp = trace.spans[idx]
    while active_rights.length() > 0 &&
          active_rights[active_rights.length() - 1] < sp.nested_set_right {
      ignore(active_rights.pop())
    }
    if active_rights.length() > 0 {
      result[idx] = true
    }
    if in_set[idx] {
      active_rights.push(sp.nested_set_right)
    }
  }
  result
}

///|
/// O(N) reverse Euler-order sweep: marks spans that have at least one strict descendant in `in_set`.
fn compute_has_descendant(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let has_desc : Array[Bool] = Array::make(n, false)
  let in_subtree : Array[Bool] = Array::make(n, false)
  for k = trace.dfs_order.length() - 1; k >= 0; k = k - 1 {
    let idx = trace.dfs_order[k]
    let sp = trace.spans[idx]
    let children = sp.children
    let mut found = false
    for j = 0; j < children.length(); j = j + 1 {
      let c = children[j]
      let csp = trace.spans[c]
      if sp.nested_set_left < csp.nested_set_left &&
        csp.nested_set_right < sp.nested_set_right &&
        in_subtree[c] {
        found = true
        break
      }
    }
    has_desc[idx] = found
    in_subtree[idx] = found || in_set[idx]
  }
  has_desc
}

///|
/// O(N) direct-parent check: marks rooted spans whose direct rooted parent is in `in_set`.
fn compute_has_parent_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    let sp = trace.spans[i]
    if sp.nested_set_left <= 0 {
      continue
    }
    let p = sp.parent_index
    if p >= 0 && p < n && trace.spans[p].nested_set_left > 0 && in_set[p] {
      result[i] = true
    }
  }
  result
}

///|
/// O(N) direct-child check: marks rooted spans that have at least one direct rooted child in `in_set`.
fn compute_has_child_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    if in_set[i] && trace.spans[i].nested_set_left > 0 {
      let p = trace.spans[i].parent_index
      if p >= 0 && p < n && trace.spans[p].nested_set_left > 0 {
        result[p] = true
      }
    }
  }
  result
}

///|
/// O(N) sibling check: marks rooted spans sharing a `nested_set_parent` with a distinct
/// rooted span in `in_set` (orphan spans with `nested_set_left == 0` are excluded).
fn compute_has_sibling_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let counts : Map[Int32, Int32] = Map([])
  for i = 0; i < n; i = i + 1 {
    if in_set[i] && trace.spans[i].nested_set_left > 0 {
      let key = trace.spans[i].nested_set_parent
      counts[key] = counts.get(key).unwrap_or(0) + 1
    }
  }
  let result : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    if trace.spans[i].nested_set_left > 0 {
      let key = trace.spans[i].nested_set_parent
      let c = counts.get(key).unwrap_or(0)
      if c > 1 || (c == 1 && !in_set[i]) {
        result[i] = true
      }
    }
  }
  result
}

///|
fn initial_trace_spansets(trace : @model.Trace) -> Array[EvalSpanset] {
  let n = trace.spans.length()
  if n == 0 {
    return []
  }
  let all : Array[Int32] = []
  for i = 0; i < n; i = i + 1 {
    all.push(i)
  }
  [{ spans: all, attrs: [], }]
}

///|
fn eval_spanset_on_sets(
  trace : @model.Trace,
  expr : @ast.SpansetExpr,
  input : Array[EvalSpanset],
  regex_cache : Map[String, @regex.Regex],
) -> Array[EvalSpanset] raise EvalError {
  let n = trace.spans.length()
  match expr {
    Selector(field_expr, _) => {
      let out : Array[EvalSpanset] = []
      for i = 0; i < input.length(); i = i + 1 {
        let ss = input[i]
        let kept : Array[Int32] = []
        for j = 0; j < ss.spans.length(); j = j + 1 {
          let idx = ss.spans[j]
          let sp = trace.spans[idx]
          if is_truthy(eval_field_value(trace, sp, field_expr, regex_cache)) {
            kept.push(idx)
          }
        }
        if kept.length() > 0 {
          out.push({ spans: kept, attrs: ss.attrs, })
        }
      }
      out
    }
    PipelineExpr(stages, _) => {
      let out : Array[EvalSpanset] = []
      for i = 0; i < input.length(); i = i + 1 {
        let (sub_sets, _) = apply_trace_pipeline(
          trace,
          [input[i]],
          stages,
          regex_cache,
        )
        for j = 0; j < sub_sets.length(); j = j + 1 {
          out.push(sub_sets[j])
        }
      }
      out
    }
    BinarySpanset(op, lhs, rhs, _) => {
      let out : Array[EvalSpanset] = []
      for i = 0; i < input.length(); i = i + 1 {
        let ss = input[i]
        let curr : Array[EvalSpanset] = [ss]
        let left_sets = eval_spanset_on_sets(trace, lhs, curr, regex_cache)
        let right_sets = eval_spanset_on_sets(trace, rhs, curr, regex_cache)
        match op {
          // Logical spanset `&&`: per input spanset, if both sides are non-empty,
          // emit one spanset containing the deduplicated union of matched spans.
          Union =>
            if left_sets.length() > 0 && right_sets.length() > 0 {
              let merged = unique_spans_from_two_sets(left_sets, right_sets)
              if merged.length() > 0 {
                out.push({ spans: merged, attrs: ss.attrs, })
              }
            }
          // Logical spanset `||`: per input spanset, if either side is non-empty,
          // emit one spanset containing the deduplicated union of matched spans.
          Or =>
            if left_sets.length() > 0 || right_sets.length() > 0 {
              let merged = unique_spans_from_two_sets(left_sets, right_sets)
              if merged.length() > 0 {
                out.push({ spans: merged, attrs: ss.attrs, })
              }
            }
          Descendant
          | Child
          | Ancestor
          | Parent
          | Sibling
          | NotDescendant
          | NotChild
          | NotAncestor
          | NotParent
          | NotSibling
          | UnionDescendant
          | UnionChild
          | UnionAncestor
          | UnionParent
          | UnionSibling => {
            // Structural spanset joins require at most one spanset on each side.
            if right_sets.length() == 0 {
              continue
            }
            if left_sets.length() > 1 || right_sets.length() > 1 {
              raise InvalidQuery(
                "Structural spanset joins require at most one spanset per side; apply coalesce() before joining grouped spansets",
              )
            }
            let rhs_spans = right_sets[0].spans
            if rhs_spans.length() == 0 {
              continue
            }
            let lhs_spans : Array[Int32] = if left_sets.length() >= 1 {
              left_sets[0].spans
            } else {
              []
            }
            match op {
              Descendant | Child | Ancestor | Parent | Sibling => {
                if lhs_spans.length() == 0 {
                  continue
                }
                let in_left = mark_span_slice_members(n, lhs_spans)
                let rhs_hit = match op {
                  Descendant => compute_has_ancestor(trace, in_left)
                  Child => compute_has_parent_in(trace, in_left)
                  Ancestor => compute_has_descendant(trace, in_left)
                  Parent => compute_has_child_in(trace, in_left)
                  Sibling => compute_has_sibling_in(trace, in_left)
                  _ => Array::make(n, false)
                }
                let matched : Array[Int32] = []
                for k = 0; k < rhs_spans.length(); k = k + 1 {
                  let idx = rhs_spans[k]
                  if rhs_hit[idx] {
                    matched.push(idx)
                  }
                }
                if matched.length() > 0 {
                  out.push({ spans: matched, attrs: ss.attrs, })
                }
              }
              NotDescendant | NotChild | NotAncestor | NotParent | NotSibling =>
                if lhs_spans.length() == 0 {
                  out.push({ spans: rhs_spans, attrs: ss.attrs, })
                } else {
                  let in_left = mark_span_slice_members(n, lhs_spans)
                  let rhs_hit = match op {
                    NotDescendant => compute_has_ancestor(trace, in_left)
                    NotChild => compute_has_parent_in(trace, in_left)
                    NotAncestor => compute_has_descendant(trace, in_left)
                    NotParent => compute_has_child_in(trace, in_left)
                    NotSibling => compute_has_sibling_in(trace, in_left)
                    _ => Array::make(n, false)
                  }
                  let matched : Array[Int32] = []
                  for k = 0; k < rhs_spans.length(); k = k + 1 {
                    let idx = rhs_spans[k]
                    if !rhs_hit[idx] {
                      matched.push(idx)
                    }
                  }
                  if matched.length() > 0 {
                    out.push({ spans: matched, attrs: ss.attrs, })
                  }
                }
              UnionDescendant
              | UnionChild
              | UnionAncestor
              | UnionParent
              | UnionSibling => {
                if lhs_spans.length() == 0 {
                  continue
                }
                let in_left = mark_span_slice_members(n, lhs_spans)
                let in_right = mark_span_slice_members(n, rhs_spans)
                let (rhs_hit, lhs_hit) = match op {
                  UnionDescendant =>
                    (
                      compute_has_ancestor(trace, in_left),
                      compute_has_descendant(trace, in_right),
                    )
                  UnionChild =>
                    (
                      compute_has_parent_in(trace, in_left),
                      compute_has_child_in(trace, in_right),
                    )
                  UnionAncestor =>
                    (
                      compute_has_descendant(trace, in_left),
                      compute_has_ancestor(trace, in_right),
                    )
                  UnionParent =>
                    (
                      compute_has_child_in(trace, in_left),
                      compute_has_parent_in(trace, in_right),
                    )
                  UnionSibling =>
                    (
                      compute_has_sibling_in(trace, in_left),
                      compute_has_sibling_in(trace, in_right),
                    )
                  _ => (Array::make(n, false), Array::make(n, false))
                }
                let combined : Array[Int32] = []
                for idx = 0; idx < n; idx = idx + 1 {
                  if (in_left[idx] && lhs_hit[idx]) ||
                    (in_right[idx] && rhs_hit[idx]) {
                    combined.push(idx)
                  }
                }
                if combined.length() > 0 {
                  out.push({ spans: combined, attrs: ss.attrs, })
                }
              }
              _ => ()
            }
          }
        }
      }
      out
    }
  }
}

///|
fn eval_aggregate_on_spans(
  trace : @model.Trace,
  spans : Array[Int32],
  func : @ast.AggregateFunc,
  expr_opt : @ast.FieldExpr?,
  regex_cache : Map[String, @regex.Regex],
) -> @model.AttrValue raise EvalError {
  match func {
    Count => Int(spans.length().to_int64())
    _ => {
      let field_expr = match expr_opt {
        Some(fe) => fe
        None => return Nil
      }
      let nums : Array[Double] = []
      let mut all_duration = true
      for i = 0; i < spans.length(); i = i + 1 {
        let v = eval_field_value(
          trace,
          trace.spans[spans[i]],
          field_expr,
          regex_cache,
        )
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
fn eval_scalar_expr(
  trace : @model.Trace,
  ss : EvalSpanset,
  expr : @ast.ScalarExpr,
  regex_cache : Map[String, @regex.Regex],
) -> @model.AttrValue raise EvalError {
  match expr {
    ScalarLiteral(v) => v
    AggregateExpr(func, expr_opt) =>
      eval_aggregate_on_spans(trace, ss.spans, func, expr_opt, regex_cache)
    ScalarPipeline(stages, func, expr_opt, _) => {
      let (sub_sets, _) = apply_trace_pipeline(trace, [ss], stages, regex_cache)
      let spans = flatten_eval_spansets(sub_sets)
      eval_aggregate_on_spans(trace, spans, func, expr_opt, regex_cache)
    }
    ScalarBinary(op, lhs, rhs) => {
      let lv = eval_scalar_expr(trace, ss, lhs, regex_cache)
      let rv = eval_scalar_expr(trace, ss, rhs, regex_cache)
      eval_arith(op, lv, rv)
    }
  }
}

///|
fn clone_attrs_with(
  existing : Array[(String, @model.AttrValue)],
  key : String,
  val : @model.AttrValue,
) -> Array[(String, @model.AttrValue)] {
  let out : Array[(String, @model.AttrValue)] = []
  for i = 0; i < existing.length(); i = i + 1 {
    out.push(existing[i])
  }
  out.push((key, val))
  out
}

///|
fn apply_trace_pipeline(
  trace : @model.Trace,
  initial_sets : Array[EvalSpanset],
  stages : Array[@ast.PipelineStage],
  regex_cache : Map[String, @regex.Regex],
) -> (Array[EvalSpanset], Array[@ast.AttributeRef]) raise EvalError {
  let mut sets = initial_sets
  let mut selected_attrs : Array[@ast.AttributeRef] = []
  for i = 0; i < stages.length(); i = i + 1 {
    if sets.length() == 0 {
      return ([], selected_attrs)
    }
    match stages[i] {
      SpansetStage(expr, _) =>
        sets = eval_spanset_on_sets(trace, expr, sets, regex_cache)
      Select(attrs, _) => selected_attrs = attrs
      Coalesce(_) => {
        let combined = flatten_eval_spansets(sets)
        sets = if combined.length() > 0 {
          [{ spans: combined, attrs: [], }]
        } else {
          []
        }
      }
      By(field_expr, _) => {
        // Sub-group each input spanset independently while forwarding prior group attributes.
        let by_label = "by(\{@ast.format_field_expr(field_expr)})"
        let next_sets : Array[EvalSpanset] = []
        for s_idx = 0; s_idx < sets.length(); s_idx = s_idx + 1 {
          let ss = sets[s_idx]
          let groups : Map[String, Array[Int32]] = Map([])
          let group_vals : Map[String, @model.AttrValue] = Map([])
          let order : Array[String] = []
          for k = 0; k < ss.spans.length(); k = k + 1 {
            let idx = ss.spans[k]
            let val = eval_field_value(
              trace,
              trace.spans[idx],
              field_expr,
              regex_cache,
            )
            let key = val.to_display_string()
            match groups.get(key) {
              Some(arr) => arr.push(idx)
              None => {
                groups[key] = [idx]
                group_vals[key] = val
                order.push(key)
              }
            }
          }
          for j = 0; j < order.length(); j = j + 1 {
            let k = order[j]
            match (groups.get(k), group_vals.get(k)) {
              (Some(arr), Some(v)) =>
                next_sets.push({
                  spans: arr,
                  attrs: clone_attrs_with(ss.attrs, by_label, v),
                })
              _ => ()
            }
          }
        }
        sets = next_sets
      }
      ScalarFilter(cmp, lhs, rhs, _) => {
        let kept : Array[EvalSpanset] = []
        for j = 0; j < sets.length(); j = j + 1 {
          let ss = sets[j]
          let lv = eval_scalar_expr(trace, ss, lhs, regex_cache)
          let rv = eval_scalar_expr(trace, ss, rhs, regex_cache)
          if compare_values(cmp, lv, rv, regex_cache) {
            kept.push(ss)
          }
        }
        sets = kept
      }
      MetricsOp(_, _, _, _) | MetricsSecondStage(_, _, _) => break
    }
  }
  (sets, selected_attrs)
}

///|
priv struct ParsedPipelinePlan {
  pre_stages : Array[@ast.PipelineStage]
  metrics_stage : (
    @ast.MetricFunc,
    @ast.AttributeRef?,
    Array[@ast.AttributeRef],
  )?
  second_stage : (@ast.MetricsSecondStageOp, Int32)?
}

///|
fn build_pipeline_plan(
  query : @ast.Query,
) -> ParsedPipelinePlan raise EvalError {
  let pre_stages : Array[@ast.PipelineStage] = []
  let mut metrics_stage : (
    @ast.MetricFunc,
    @ast.AttributeRef?,
    Array[@ast.AttributeRef],
  )? = None
  let mut second_stage : (@ast.MetricsSecondStageOp, Int32)? = None
  for i = 0; i < query.pipeline.length(); i = i + 1 {
    match query.pipeline[i] {
      MetricsOp(mfunc, attr_opt, group_by, _) => {
        if !(metrics_stage is None) {
          raise InvalidQuery(
            "Pipeline stage cannot follow a terminal TraceQL metrics stage",
          )
        }
        match mfunc {
          QuantileOverTime(qs) => {
            if qs.length() == 0 {
              raise InvalidQuery(
                "`quantile_over_time` requires at least one quantile parameter in [0.0, 1.0]",
              )
            }
            for k = 0; k < qs.length(); k = k + 1 {
              let p = qs[k]
              if !(p >= 0.0 && p <= 1.0) {
                raise InvalidQuery(
                  "Quantile parameter `\{p}` must be in range [0.0, 1.0]",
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
        metrics_stage = Some((mfunc, attr_opt, group_by))
      }
      MetricsSecondStage(op, limit, _) => {
        match metrics_stage {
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
        if !(metrics_stage is None) {
          raise InvalidQuery(
            "Pipeline stage cannot follow a terminal TraceQL metrics stage",
          )
        }
        pre_stages.push(other)
      }
    }
  }
  { pre_stages, metrics_stage, second_stage, }
}

///|
/// Evaluates a single trace through the spanset root + pre-metrics pipeline.
fn eval_trace_spansets(
  trace : @model.Trace,
  query : @ast.Query,
  pre_stages : Array[@ast.PipelineStage],
  regex_cache : Map[String, @regex.Regex],
) -> (Array[EvalSpanset], Array[@ast.AttributeRef]) raise EvalError {
  let init = initial_trace_spansets(trace)
  if init.length() == 0 {
    return ([], [])
  }
  let after_root = if query.has_implicit_root {
    init
  } else {
    eval_spanset_on_sets(trace, query.spanset, init, regex_cache)
  }
  if after_root.length() == 0 {
    return ([], [])
  }
  apply_trace_pipeline(trace, after_root, pre_stages, regex_cache)
}

///|
/// Pre-compiled query plan holding the parsed AST, validated pipeline plan, hint
/// configuration, and pre-compiled Thompson NFA regexes for repeated evaluation
/// across trace stores without reparsing or recompiling patterns.
pub struct PreparedQuery {
  query : @ast.Query
  priv plan : ParsedPipelinePlan
  priv hint_cfg : HintConfig
  priv regex_cache : Map[String, @regex.Regex]
}

///|
fn precompile_regex_pattern(
  pat : String,
  regex_cache : Map[String, @regex.Regex],
) -> Unit raise EvalError {
  if regex_cache.contains(pat) {
    return
  }
  let compiled = @regex.Regex::compile(pat, dot_matches_nl=true) catch {
    err => raise InvalidRegex(Show::to_string(err))
  }
  regex_cache[pat] = compiled
}

///|
fn precompile_field_regexes(
  expr : @ast.FieldExpr,
  regex_cache : Map[String, @regex.Regex],
) -> Unit raise EvalError {
  match expr {
    Empty | Literal(_) | Attr(_) => ()
    Unary(_, inner) => precompile_field_regexes(inner, regex_cache)
    Binary(RegexEq | NotRegexEq, lhs, rhs) => {
      match rhs {
        Literal(Str(pat)) => precompile_regex_pattern(pat, regex_cache)
        _ => ()
      }
      match lhs {
        Literal(Str(pat)) => precompile_regex_pattern(pat, regex_cache)
        _ => ()
      }
      precompile_field_regexes(lhs, regex_cache)
      precompile_field_regexes(rhs, regex_cache)
    }
    Binary(_, lhs, rhs) => {
      precompile_field_regexes(lhs, regex_cache)
      precompile_field_regexes(rhs, regex_cache)
    }
  }
}

///|
fn precompile_scalar_regexes(
  expr : @ast.ScalarExpr,
  regex_cache : Map[String, @regex.Regex],
) -> Unit raise EvalError {
  match expr {
    ScalarLiteral(_) => ()
    AggregateExpr(_, Some(fe)) => precompile_field_regexes(fe, regex_cache)
    AggregateExpr(_, None) => ()
    ScalarPipeline(stages, _, fe_opt, _) => {
      for i = 0; i < stages.length(); i = i + 1 {
        precompile_stage_regexes(stages[i], regex_cache)
      }
      match fe_opt {
        Some(fe) => precompile_field_regexes(fe, regex_cache)
        None => ()
      }
    }
    ScalarBinary(_, l, r) => {
      precompile_scalar_regexes(l, regex_cache)
      precompile_scalar_regexes(r, regex_cache)
    }
  }
}

///|
fn precompile_spanset_regexes(
  expr : @ast.SpansetExpr,
  regex_cache : Map[String, @regex.Regex],
) -> Unit raise EvalError {
  match expr {
    Selector(fe, _) => precompile_field_regexes(fe, regex_cache)
    BinarySpanset(_, l, r, _) => {
      precompile_spanset_regexes(l, regex_cache)
      precompile_spanset_regexes(r, regex_cache)
    }
    PipelineExpr(stages, _) =>
      for i = 0; i < stages.length(); i = i + 1 {
        precompile_stage_regexes(stages[i], regex_cache)
      }
  }
}

///|
fn precompile_stage_regexes(
  stage : @ast.PipelineStage,
  regex_cache : Map[String, @regex.Regex],
) -> Unit raise EvalError {
  match stage {
    SpansetStage(se, _) => precompile_spanset_regexes(se, regex_cache)
    By(fe, _) => precompile_field_regexes(fe, regex_cache)
    ScalarFilter(_, l, r, _) => {
      precompile_scalar_regexes(l, regex_cache)
      precompile_scalar_regexes(r, regex_cache)
    }
    MetricsOp(Compare(fe, _, _, _), _, _, _) =>
      precompile_field_regexes(fe, regex_cache)
    Select(_, _)
    | Coalesce(_)
    | MetricsOp(_, _, _, _)
    | MetricsSecondStage(_, _, _) => ()
  }
}

///|
/// Compiles a parsed TraceQL v2 AST into a reusable `PreparedQuery`, building
/// the pipeline plan and pre-compiling all static Thompson NFA regex patterns.
pub fn compile(query : @ast.Query) -> PreparedQuery raise EvalError {
  let plan = build_pipeline_plan(query)
  let hint_cfg = extract_hints(query.hints)
  let regex_cache : Map[String, @regex.Regex] = Map([])
  precompile_spanset_regexes(query.spanset, regex_cache)
  for i = 0; i < query.pipeline.length(); i = i + 1 {
    precompile_stage_regexes(query.pipeline[i], regex_cache)
  }
  { query, plan, hint_cfg, regex_cache, }
}

///|
/// Returns the number of pre-compiled regex patterns cached in this prepared query.
pub fn PreparedQuery::cached_regex_count(self : PreparedQuery) -> Int32 {
  self.regex_cache.length()
}

///|
fn eval_with_plan(
  store : @model.TraceStore,
  query : @ast.Query,
  plan : ParsedPipelinePlan,
  hint_cfg : HintConfig,
  regex_cache : Map[String, @regex.Regex],
  limits : EvalLimits,
) -> EvalOutput raise EvalError {
  if limits.max_traces > 0 && store.traces.length() > limits.max_traces {
    raise RuntimeError(
      "Trace count \{store.traces.length()} exceeds EvalLimits.max_traces (\{limits.max_traces})",
    )
  }
  let apply_sampling = !(plan.metrics_stage is None)
  let matched_traces : Array[MatchedTrace] = []
  let matched_starts : Array[Int64] = []
  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    if limits.max_spans_per_trace > 0 &&
      trace.spans.length() > limits.max_spans_per_trace {
      raise RuntimeError(
        "Span count \{trace.spans.length()} in trace `\{trace.trace_id}` exceeds EvalLimits.max_spans_per_trace (\{limits.max_spans_per_trace})",
      )
    }
    if apply_sampling &&
      !should_keep_sample(trace.trace_id, hint_cfg.trace_sample) {
      continue
    }
    let (final_sets, selected_attrs) = eval_trace_spansets(
      trace,
      query,
      plan.pre_stages,
      regex_cache,
    )
    if final_sets.length() == 0 {
      continue
    }
    let raw_flat = flatten_eval_spansets(final_sets)
    let flat_indices : Array[Int32] = if !apply_sampling {
      raw_flat
    } else {
      match hint_cfg.span_sample {
        None => raw_flat
        Some(_) => {
          let kept : Array[Int32] = []
          for j = 0; j < raw_flat.length(); j = j + 1 {
            let sp = trace.spans[raw_flat[j]]
            if should_keep_sample(
                "\{trace.trace_id}:\{sp.span_id}",
                hint_cfg.span_sample,
              ) {
              kept.push(raw_flat[j])
            }
          }
          kept
        }
      }
    }
    if flat_indices.length() == 0 {
      continue
    }
    let span_ids : Array[String] = []
    let rows : Array[SelectedRow] = []
    let raw_spansets : Array[Array[Int32]] = []
    for j = 0; j < final_sets.length(); j = j + 1 {
      raw_spansets.push(final_sets[j].spans)
    }
    if plan.metrics_stage is None {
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
      spansets: raw_spansets,
      rows,
    })
    matched_starts.push(trace.start_time_unix_nano)
  }

  match plan.metrics_stage {
    Some((mfunc, attr_opt, group_by)) => {
      let mres = eval_metrics(
        store,
        matched_traces,
        mfunc,
        attr_opt,
        group_by,
        plan.second_stage,
        hint_cfg,
        regex_cache,
      )
      if limits.max_metric_series > 0 &&
        mres.series.length() > limits.max_metric_series {
        raise RuntimeError(
          "Metric series count \{mres.series.length()} exceeds EvalLimits.max_metric_series (\{limits.max_metric_series})",
        )
      }
      MetricResults(mres)
    }
    None =>
      if hint_cfg.most_recent && matched_traces.length() > 1 {
        let order : Array[Int32] = []
        for i = 0; i < matched_traces.length(); i = i + 1 {
          order.push(i)
        }
        order.sort_by(fn(a, b) { matched_starts[b].compare(matched_starts[a]) })
        let sorted_traces : Array[MatchedTrace] = []
        for i = 0; i < order.length(); i = i + 1 {
          sorted_traces.push(matched_traces[order[i]])
        }
        TraceResults(sorted_traces)
      } else {
        TraceResults(matched_traces)
      }
  }
}

///|
/// Evaluates a pre-compiled `PreparedQuery` against an in-memory `TraceStore`,
/// reusing its pipeline plan and compiled Thompson NFA regex cache.
pub fn eval_prepared(
  store : @model.TraceStore,
  prepared : PreparedQuery,
  limits~ : EvalLimits = EvalLimits::default(),
) -> EvalOutput raise EvalError {
  eval_with_plan(
    store,
    prepared.query,
    prepared.plan,
    prepared.hint_cfg,
    prepared.regex_cache,
    limits,
  )
}

///|
/// Evaluates a parsed TraceQL v2 query against an in-memory `TraceStore`.
/// Automatically dispatches to TraceQL Metrics evaluation when a metrics stage is present.
pub fn eval(
  store : @model.TraceStore,
  query : @ast.Query,
  limits~ : EvalLimits = EvalLimits::default(),
) -> EvalOutput raise EvalError {
  let regex_cache : Map[String, @regex.Regex] = Map([])
  let plan = build_pipeline_plan(query)
  let hint_cfg = extract_hints(query.hints)
  eval_with_plan(store, query, plan, hint_cfg, regex_cache, limits)
}
