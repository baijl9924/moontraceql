///|
/// OpenTelemetry SpanKind enumeration matching TraceQL intrinsic `kind`.
#derive(Eq, Debug)
pub(all) enum SpanKind {
  Unspecified
  Internal
  Server
  Client
  Producer
  Consumer
}

///|
pub fn SpanKind::to_string(self : SpanKind) -> String {
  match self {
    Unspecified => "unspecified"
    Internal => "internal"
    Server => "server"
    Client => "client"
    Producer => "producer"
    Consumer => "consumer"
  }
}

///|
pub impl Show for SpanKind with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
pub fn SpanKind::from_otlp_int(code : Int32) -> SpanKind {
  match code {
    1 => Internal
    2 => Server
    3 => Client
    4 => Producer
    5 => Consumer
    _ => Unspecified
  }
}

///|
pub fn SpanKind::from_str(raw : String) -> SpanKind? {
  match raw.to_lower() {
    "unspecified" | "span_kind_unspecified" => Some(Unspecified)
    "internal" | "span_kind_internal" => Some(Internal)
    "server" | "span_kind_server" => Some(Server)
    "client" | "span_kind_client" => Some(Client)
    "producer" | "span_kind_producer" => Some(Producer)
    "consumer" | "span_kind_consumer" => Some(Consumer)
    _ => None
  }
}

///|
/// OpenTelemetry SpanStatus code matching TraceQL intrinsic `status`.
#derive(Eq, Debug)
pub(all) enum SpanStatus {
  Unset
  Ok
  Error
}

///|
pub fn SpanStatus::to_string(self : SpanStatus) -> String {
  match self {
    Unset => "unset"
    Ok => "ok"
    Error => "error"
  }
}

///|
pub impl Show for SpanStatus with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
pub fn SpanStatus::from_otlp_int(code : Int32) -> SpanStatus {
  match code {
    1 => Ok
    2 => Error
    _ => Unset
  }
}

///|
pub fn SpanStatus::from_str(raw : String) -> SpanStatus? {
  match raw.to_lower() {
    "unset" | "status_code_unset" => Some(Unset)
    "ok" | "status_code_ok" => Some(Ok)
    "error" | "status_code_error" => Some(Error)
    _ => None
  }
}

///|
/// Dynamic value type for OpenTelemetry attributes and TraceQL expressions.
#derive(Eq, Debug)
pub(all) enum AttrValue {
  Str(String)
  Int(Int64)
  Float(Double)
  Bool(Bool)
  /// Duration stored in nanoseconds.
  Duration(Int64)
  Status(SpanStatus)
  Kind(SpanKind)
  Nil
}

///|
/// Formats a duration in nanoseconds to human-readable TraceQL duration string.
pub fn format_duration_ns(ns : Int64) -> String {
  if ns == 0L {
    return "0s"
  }
  let negative = ns < 0L
  let abs_ns = if negative { -ns } else { ns }
  let prefix = if negative { "-" } else { "" }
  if abs_ns >= 3_600_000_000_000L {
    let hours = abs_ns.to_double() / 3_600_000_000_000.0
    if abs_ns % 3_600_000_000_000L == 0L {
      "\{prefix}\{abs_ns / 3_600_000_000_000L}h"
    } else {
      "\{prefix}\{format_two_decimals(hours)}h"
    }
  } else if abs_ns >= 60_000_000_000L {
    let mins = abs_ns.to_double() / 60_000_000_000.0
    if abs_ns % 60_000_000_000L == 0L {
      "\{prefix}\{abs_ns / 60_000_000_000L}m"
    } else {
      "\{prefix}\{format_two_decimals(mins)}m"
    }
  } else if abs_ns >= 1_000_000_000L {
    let secs = abs_ns.to_double() / 1_000_000_000.0
    if abs_ns % 1_000_000_000L == 0L {
      "\{prefix}\{abs_ns / 1_000_000_000L}s"
    } else {
      "\{prefix}\{format_two_decimals(secs)}s"
    }
  } else if abs_ns >= 1_000_000L {
    let ms = abs_ns.to_double() / 1_000_000.0
    if abs_ns % 1_000_000L == 0L {
      "\{prefix}\{abs_ns / 1_000_000L}ms"
    } else {
      "\{prefix}\{format_two_decimals(ms)}ms"
    }
  } else if abs_ns >= 1_000L {
    let us = abs_ns.to_double() / 1_000.0
    if abs_ns % 1_000L == 0L {
      "\{prefix}\{abs_ns / 1_000L}us"
    } else {
      "\{prefix}\{format_two_decimals(us)}us"
    }
  } else {
    "\{prefix}\{abs_ns}ns"
  }
}

///|
fn format_two_decimals(value : Double) -> String {
  let scaled = (value * 100.0).round().to_int64()
  let whole = scaled / 100L
  let frac = (scaled % 100L).abs()
  if frac == 0L {
    "\{whole}"
  } else if frac % 10L == 0L {
    "\{whole}.\{frac / 10L}"
  } else if frac < 10L {
    "\{whole}.0\{frac}"
  } else {
    "\{whole}.\{frac}"
  }
}

///|
pub impl Show for AttrValue with fn output(self, logger) {
  match self {
    Str(s) => logger.write_string(s)
    Int(i) => logger.write_string(i.to_string())
    Float(f) => logger.write_string(f.to_string())
    Bool(b) => logger.write_string(if b { "true" } else { "false" })
    Duration(ns) => logger.write_string(format_duration_ns(ns))
    Status(st) => Show::output(st, logger)
    Kind(k) => Show::output(k, logger)
    Nil => logger.write_string("nil")
  }
}

///|
/// Converts numeric or duration attribute values into Double for arithmetic/aggregation.
pub fn AttrValue::as_number(self : AttrValue) -> Double? {
  match self {
    Int(i) => Some(i.to_double())
    Float(f) => Some(f)
    Duration(ns) => Some(ns.to_double())
    _ => None
  }
}

///|
/// Converts an AttrValue to a canonical string representation for grouping/display.
pub fn AttrValue::to_display_string(self : AttrValue) -> String {
  match self {
    Str(s) => s
    Int(i) => i.to_string()
    Float(f) => f.to_string()
    Bool(b) => if b { "true" } else { "false" }
    Duration(ns) => format_duration_ns(ns)
    Status(st) => st.to_string()
    Kind(k) => k.to_string()
    Nil => "nil"
  }
}

///|
/// OpenTelemetry Span Event (timestamped log/annotation attached to a span).
#derive(Eq, Debug)
pub(all) struct SpanEvent {
  name : String
  time_unix_nano : Int64
  attributes : Map[String, AttrValue]
}

///|
/// OpenTelemetry Span Link (cross-trace causal reference).
#derive(Eq, Debug)
pub(all) struct SpanLink {
  trace_id : String
  span_id : String
  attributes : Map[String, AttrValue]
}

///|
/// OpenTelemetry Span with precomputed Euler-tour tree coordinates for O(1)
/// structural relationship queries (`>>`, `>`, `<<`, `<`, `~`).
pub(all) struct Span {
  trace_id : String
  span_id : String
  parent_span_id : String
  name : String
  kind : SpanKind
  start_time_unix_nano : Int64
  end_time_unix_nano : Int64
  status : SpanStatus
  status_message : String
  span_attrs : Map[String, AttrValue]
  resource_attrs : Map[String, AttrValue]
  instrumentation_name : String
  instrumentation_version : String
  instrumentation_attrs : Map[String, AttrValue]
  events : Array[SpanEvent]
  links : Array[SpanLink]
  // Tree index fields computed by Trace::from_spans
  mut index : Int32
  mut parent_index : Int32
  children : Array[Int32]
  mut depth : Int32
  mut nested_set_left : Int32
  mut nested_set_right : Int32
}

///|
/// Constructs a Span with default metadata and unindexed tree coordinates.
pub fn Span::new(
  trace_id~ : String,
  span_id~ : String,
  parent_span_id~ : String = "",
  name~ : String,
  kind~ : SpanKind = Internal,
  start_time_unix_nano~ : Int64,
  end_time_unix_nano~ : Int64,
  status~ : SpanStatus = Unset,
  status_message~ : String = "",
  span_attrs~ : Map[String, AttrValue] = Map([]),
  resource_attrs~ : Map[String, AttrValue] = Map([]),
  instrumentation_name~ : String = "",
  instrumentation_version~ : String = "",
  instrumentation_attrs~ : Map[String, AttrValue] = Map([]),
  events~ : Array[SpanEvent] = [],
  links~ : Array[SpanLink] = [],
) -> Span {
  {
    trace_id,
    span_id,
    parent_span_id,
    name,
    kind,
    start_time_unix_nano,
    end_time_unix_nano,
    status,
    status_message,
    span_attrs,
    resource_attrs,
    instrumentation_name,
    instrumentation_version,
    instrumentation_attrs,
    events,
    links,
    index: -1,
    parent_index: -1,
    children: [],
    depth: 0,
    nested_set_left: 0,
    nested_set_right: 0,
  }
}

///|
/// Span wall-clock duration in nanoseconds (clamped at 0).
pub fn Span::duration_ns(self : Span) -> Int64 {
  let d = self.end_time_unix_nano - self.start_time_unix_nano
  if d < 0L {
    0L
  } else {
    d
  }
}

///|
/// Returns the OpenTelemetry `resource.service.name` attribute or `"unknown"`.
pub fn Span::service_name(self : Span) -> String {
  match self.resource_attrs.get("service.name") {
    Some(Str(s)) => s
    Some(other) => other.to_display_string()
    None => "unknown"
  }
}

///|
/// O(1) strict ancestor check using precomputed Euler-tour nested-set intervals.
pub fn Span::is_ancestor_of(self : Span, other : Span) -> Bool {
  self.nested_set_left < other.nested_set_left &&
  other.nested_set_right < self.nested_set_right
}

///|
/// O(1) strict descendant check.
pub fn Span::is_descendant_of(self : Span, other : Span) -> Bool {
  other.is_ancestor_of(self)
}

///|
/// O(1) direct parent check.
pub fn Span::is_parent_of(self : Span, other : Span) -> Bool {
  self.index >= 0 && other.parent_index == self.index
}

///|
/// O(1) direct child check.
pub fn Span::is_child_of(self : Span, other : Span) -> Bool {
  other.index >= 0 && self.parent_index == other.index
}

///|
/// O(1) sibling check (distinct spans sharing the same parent; roots are siblings if multiple roots exist).
pub fn Span::is_sibling_of(self : Span, other : Span) -> Bool {
  self.index != other.index && self.parent_index == other.parent_index
}

///|
/// Complete indexed OpenTelemetry Trace containing all spans for a `trace_id`.
pub(all) struct Trace {
  trace_id : String
  spans : Array[Span]
  root_index : Int32
  root_name : String
  root_service_name : String
  start_time_unix_nano : Int64
  end_time_unix_nano : Int64
  trace_duration_ns : Int64
  span_id_to_index : Map[String, Int32]
}

///|
/// Builds an indexed `Trace` from raw spans, linking parent/child edges, sorting
/// children chronologically, and running a DFS Euler tour to assign nested-set
/// intervals (`nestedSetLeft`, `nestedSetRight`) and tree depths.
pub fn Trace::from_spans(trace_id : String, raw_spans : Array[Span]) -> Trace {
  let spans : Array[Span] = []
  let span_id_to_index : Map[String, Int32] = Map([])
  for i = 0; i < raw_spans.length(); i = i + 1 {
    let s = raw_spans[i]
    let copy : Span = {
      trace_id: s.trace_id,
      span_id: s.span_id,
      parent_span_id: s.parent_span_id,
      name: s.name,
      kind: s.kind,
      start_time_unix_nano: s.start_time_unix_nano,
      end_time_unix_nano: s.end_time_unix_nano,
      status: s.status,
      status_message: s.status_message,
      span_attrs: s.span_attrs,
      resource_attrs: s.resource_attrs,
      instrumentation_name: s.instrumentation_name,
      instrumentation_version: s.instrumentation_version,
      instrumentation_attrs: s.instrumentation_attrs,
      events: s.events,
      links: s.links,
      index: 0,
      parent_index: -1,
      children: [],
      depth: 0,
      nested_set_left: 0,
      nested_set_right: 0,
    }
    match span_id_to_index.get(copy.span_id) {
      Some(existing_idx) => {
        copy.index = existing_idx
        spans[existing_idx] = copy
      }
      None => {
        let next_idx = spans.length()
        copy.index = next_idx
        span_id_to_index[copy.span_id] = next_idx
        spans.push(copy)
      }
    }
  }

  // Link parents and children
  let roots : Array[Int32] = []
  for i = 0; i < spans.length(); i = i + 1 {
    let pid = spans[i].parent_span_id
    if pid != "" {
      match span_id_to_index.get(pid) {
        Some(pidx) if pidx != i => {
          spans[i].parent_index = pidx
          spans[pidx].children.push(i)
        }
        _ => roots.push(i)
      }
    } else {
      roots.push(i)
    }
  }

  // Sort roots and each span's children chronologically by start time
  roots.sort_by(fn(a, b) {
    spans[a].start_time_unix_nano.compare(spans[b].start_time_unix_nano)
  })
  for i = 0; i < spans.length(); i = i + 1 {
    spans[i].children.sort_by(fn(a, b) {
      spans[a].start_time_unix_nano.compare(spans[b].start_time_unix_nano)
    })
  }

  // Euler tour DFS with cycle guard
  let visited : Array[Bool] = Array::make(spans.length(), false)
  let counter : Ref[Int32] = Ref(1)
  fn dfs(node : Int32, depth : Int32) -> Unit {
    if visited[node] {
      return
    }
    visited[node] = true
    spans[node].depth = depth
    spans[node].nested_set_left = counter.val
    counter.val = counter.val + 1
    let children = spans[node].children
    for j = 0; j < children.length(); j = j + 1 {
      dfs(children[j], depth + 1)
    }
    spans[node].nested_set_right = counter.val
    counter.val = counter.val + 1
  }

  for i = 0; i < roots.length(); i = i + 1 {
    dfs(roots[i], 0)
  }
  // Visit any disconnected cycle nodes if present
  for i = 0; i < spans.length(); i = i + 1 {
    if !visited[i] {
      dfs(i, 0)
    }
  }

  // Compute trace-level bounds & root intrinsics
  let mut min_start = 0L
  let mut max_end = 0L
  if spans.length() > 0 {
    min_start = spans[0].start_time_unix_nano
    max_end = spans[0].end_time_unix_nano
    for i = 1; i < spans.length(); i = i + 1 {
      if spans[i].start_time_unix_nano < min_start {
        min_start = spans[i].start_time_unix_nano
      }
      if spans[i].end_time_unix_nano > max_end {
        max_end = spans[i].end_time_unix_nano
      }
    }
  }
  let trace_duration_ns = if max_end > min_start {
    max_end - min_start
  } else {
    0L
  }
  let root_index = if roots.length() > 0 {
    roots[0]
  } else if spans.length() > 0 {
    0
  } else {
    -1
  }
  let root_name = if root_index >= 0 { spans[root_index].name } else { "" }
  let root_service_name = if root_index >= 0 {
    spans[root_index].service_name()
  } else {
    ""
  }
  {
    trace_id,
    spans,
    root_index,
    root_name,
    root_service_name,
    start_time_unix_nano: min_start,
    end_time_unix_nano: max_end,
    trace_duration_ns,
    span_id_to_index,
  }
}

///|
/// In-memory collection of OpenTelemetry traces ready for TraceQL evaluation.
pub(all) struct TraceStore {
  traces : Array[Trace]
  trace_index : Map[String, Int32]
}

///|
pub fn TraceStore::new() -> TraceStore {
  { traces: [], trace_index: Map([]), }
}

///|
pub fn TraceStore::add_trace(self : TraceStore, trace : Trace) -> Unit {
  match self.trace_index.get(trace.trace_id) {
    Some(idx) => {
      // Merge spans into existing trace and rebuild index
      let combined : Array[Span] = []
      let existing = self.traces[idx]
      for i = 0; i < existing.spans.length(); i = i + 1 {
        combined.push(existing.spans[i])
      }
      for i = 0; i < trace.spans.length(); i = i + 1 {
        combined.push(trace.spans[i])
      }
      self.traces[idx] = Trace::from_spans(trace.trace_id, combined)
    }
    None => {
      self.trace_index[trace.trace_id] = self.traces.length()
      self.traces.push(trace)
    }
  }
}

///|
/// Groups a flat array of spans by `trace_id` and inserts them into the store.
pub fn TraceStore::add_spans(self : TraceStore, spans : Array[Span]) -> Unit {
  let groups : Map[String, Array[Span]] = Map([])
  let order : Array[String] = []
  for i = 0; i < spans.length(); i = i + 1 {
    let sp = spans[i]
    match groups.get(sp.trace_id) {
      Some(arr) => arr.push(sp)
      None => {
        groups[sp.trace_id] = [sp]
        order.push(sp.trace_id)
      }
    }
  }
  for i = 0; i < order.length(); i = i + 1 {
    let tid = order[i]
    match groups.get(tid) {
      Some(arr) => self.add_trace(Trace::from_spans(tid, arr))
      None => ()
    }
  }
}

///|
pub fn TraceStore::trace_count(self : TraceStore) -> Int32 {
  self.traces.length()
}

///|
pub fn TraceStore::span_count(self : TraceStore) -> Int32 {
  let mut total = 0
  for i = 0; i < self.traces.length(); i = i + 1 {
    total = total + self.traces[i].spans.length()
  }
  total
}

///|
pub fn TraceStore::get_trace(self : TraceStore, trace_id : String) -> Trace? {
  match self.trace_index.get(trace_id) {
    Some(idx) => Some(self.traces[idx])
    None => None
  }
}
