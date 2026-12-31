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
/// Normalizes an OpenTelemetry trace or span identifier to canonical lowercase hex/string.
pub fn normalize_id(raw : String) -> String {
  raw.trim().to_owned().to_lower()
}

///|
/// Returns true when an identifier is non-empty and consists solely of `'0'` digits.
pub fn is_all_zero_id(id : String) -> Bool {
  let chars = id.to_array()
  if chars.length() == 0 {
    return false
  }
  for i = 0; i < chars.length(); i = i + 1 {
    if chars[i] != '0' {
      return false
    }
  }
  true
}

///|
/// Returns true when `id` is a valid non-zero lowercase hex identifier of `expected_len` chars.
pub fn is_valid_hex_id(id : String, expected_len : Int32) -> Bool {
  let chars = id.to_array()
  if chars.length() != expected_len || is_all_zero_id(id) {
    return false
  }
  for i = 0; i < chars.length(); i = i + 1 {
    let c = chars[i]
    let ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
    if !ok {
      return false
    }
  }
  true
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
  /// Structured OTLP `arrayValue`.
  Array(Array[AttrValue])
  /// Structured OTLP `kvlistValue`.
  KvList(Array[(String, AttrValue)])
  /// OTLP `bytesValue` preserved as base64 string.
  Bytes(String)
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
  logger.write_string(self.to_display_string())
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
    Array(items) => {
      let buf = StringBuilder()
      buf.write_char('[')
      for i = 0; i < items.length(); i = i + 1 {
        if i > 0 {
          buf.write_string(", ")
        }
        buf.write_string(items[i].to_display_string())
      }
      buf.write_char(']')
      buf.to_string()
    }
    KvList(entries) => {
      let buf = StringBuilder()
      buf.write_char('{')
      for i = 0; i < entries.length(); i = i + 1 {
        if i > 0 {
          buf.write_string(", ")
        }
        let (k, v) = entries[i]
        buf.write_string("\{k}: \{v.to_display_string()}")
      }
      buf.write_char('}')
      buf.to_string()
    }
    Bytes(b64) => b64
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
  mut nested_set_parent : Int32
  /// True when following parents ends at a span without a parent ID. Spans
  /// below a parent that was never received have no position in the tree.
  mut in_tree : Bool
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
  let norm_trace_id = normalize_id(trace_id)
  let norm_span_id = normalize_id(span_id)
  let norm_parent_raw = normalize_id(parent_span_id)
  let norm_parent_id = if is_all_zero_id(norm_parent_raw) {
    ""
  } else {
    norm_parent_raw
  }
  {
    trace_id: norm_trace_id,
    span_id: norm_span_id,
    parent_span_id: norm_parent_id,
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
    nested_set_parent: -1,
    in_tree: false,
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
  /// Span indices ordered by DFS pre-order (`nested_set_left` ascending).
  dfs_order : Array[Int32]
  root_index : Int32
  root_count : Int32
  orphan_count : Int32
  clock_skew_count : Int32
  root_name : String
  root_service_name : String
  start_time_unix_nano : Int64
  end_time_unix_nano : Int64
  trace_duration_ns : Int64
  span_id_to_index : Map[String, Int32]
}

///|
/// Builds an indexed `Trace` from raw spans, linking parent/child edges, sorting
/// children chronologically, and running an iterative DFS Euler tour to assign
/// nested-set intervals (`nestedSetLeft`, `nestedSetRight`) and tree depths.
pub fn Trace::from_spans(trace_id : String, raw_spans : Array[Span]) -> Trace {
  let norm_trace_id = normalize_id(trace_id)
  let spans : Array[Span] = []
  let span_id_to_index : Map[String, Int32] = Map([])
  for i = 0; i < raw_spans.length(); i = i + 1 {
    let s = raw_spans[i]
    let norm_sid = normalize_id(s.span_id)
    let norm_pid_raw = normalize_id(s.parent_span_id)
    let norm_pid = if is_all_zero_id(norm_pid_raw) { "" } else { norm_pid_raw }
    let copy : Span = {
      trace_id: norm_trace_id,
      span_id: norm_sid,
      parent_span_id: norm_pid,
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
      nested_set_parent: -1,
      in_tree: false,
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
  let mut orphan_count = 0
  for i = 0; i < spans.length(); i = i + 1 {
    let pid = spans[i].parent_span_id
    if pid != "" {
      match span_id_to_index.get(pid) {
        Some(pidx) if pidx != i => {
          spans[i].parent_index = pidx
          spans[pidx].children.push(i)
        }
        _ => {
          orphan_count = orphan_count + 1
          roots.push(i)
        }
      }
    } else {
      roots.push(i)
    }
  }

  // Iterative Euler tour DFS (explicit stack avoids call-stack overflow on deep traces)
  let visited : Array[Bool] = Array::make(spans.length(), false)
  let dfs_order : Array[Int32] = []
  let mut counter = 1
  let stack : Array[(Int32, Int32, Bool)] = []

  fn run_iter_dfs(start_node : Int32, in_tree : Bool) -> Unit {
    stack.push((start_node, 0, true))
    while stack.length() > 0 {
      let (node, depth, entering) = stack.pop().unwrap()
      if entering {
        if visited[node] {
          continue
        }
        visited[node] = true
        spans[node].depth = depth
        spans[node].in_tree = in_tree
        spans[node].nested_set_left = counter
        counter = counter + 1
        dfs_order.push(node)
        stack.push((node, depth, false))
        let children = spans[node].children
        for j = children.length() - 1; j >= 0; j = j - 1 {
          let c = children[j]
          if !visited[c] {
            stack.push((c, depth + 1, true))
          }
        }
      } else {
        spans[node].nested_set_right = counter
        counter = counter + 1
      }
    }
  }

  // Real roots are numbered first so that orphans never shift their intervals
  for i = 0; i < roots.length(); i = i + 1 {
    if spans[roots[i]].parent_span_id == "" {
      run_iter_dfs(roots[i], true)
    }
  }
  for i = 0; i < roots.length(); i = i + 1 {
    if !visited[roots[i]] {
      run_iter_dfs(roots[i], false)
    }
  }
  // Visit any disconnected cycle nodes if present
  for i = 0; i < spans.length(); i = i + 1 {
    if !visited[i] {
      run_iter_dfs(i, false)
    }
  }
  // Intervals number siblings in the order they were received, as Tempo does;
  // from here on children are listed chronologically
  for i = 0; i < spans.length(); i = i + 1 {
    spans[i].children.sort_by(fn(a, b) {
      spans[a].start_time_unix_nano.compare(spans[b].start_time_unix_nano)
    })
  }
  roots.sort_by(fn(a, b) {
    spans[a].start_time_unix_nano.compare(spans[b].start_time_unix_nano)
  })
  // Assign nestedSetParent: parent's nestedSetLeft, or -1 for root spans (Tempo 2.9.x convention)
  for i = 0; i < spans.length(); i = i + 1 {
    let pidx = spans[i].parent_index
    if pidx >= 0 && pidx < spans.length() {
      spans[i].nested_set_parent = spans[pidx].nested_set_left
    } else {
      spans[i].nested_set_parent = -1
    }
  }

  // Compute trace-level bounds, clock-skew count, and root intrinsics
  let mut min_start = 0L
  let mut max_end = 0L
  let mut clock_skew_count = 0
  if spans.length() > 0 {
    min_start = spans[0].start_time_unix_nano
    max_end = spans[0].end_time_unix_nano
    for i = 0; i < spans.length(); i = i + 1 {
      let sp = spans[i]
      if sp.start_time_unix_nano < min_start {
        min_start = sp.start_time_unix_nano
      }
      if sp.end_time_unix_nano > max_end {
        max_end = sp.end_time_unix_nano
      }
      let mut skewed = sp.end_time_unix_nano < sp.start_time_unix_nano
      if !skewed && sp.parent_index >= 0 {
        let p = spans[sp.parent_index]
        if sp.start_time_unix_nano < p.start_time_unix_nano ||
          sp.end_time_unix_nano > p.end_time_unix_nano {
          skewed = true
        }
      }
      if skewed {
        clock_skew_count = clock_skew_count + 1
      }
    }
  }
  let trace_duration_ns = if max_end > min_start {
    max_end - min_start
  } else {
    0L
  }
  // Views follow the earliest top-level span. The trace's name comes from the
  // last root span received, and stays empty when no root was received.
  let mut root_index = if roots.length() > 0 { roots[0] } else { -1 }
  let mut root_name = ""
  let mut root_service_name = ""
  for i = 0; i < spans.length(); i = i + 1 {
    if spans[i].parent_span_id == "" {
      root_name = spans[i].name
      root_service_name = match spans[i].resource_attrs.get("service.name") {
        Some(Str(service)) => service
        _ => ""
      }
    }
  }
  if root_index < 0 && spans.length() > 0 {
    root_index = 0
  }
  {
    trace_id: norm_trace_id,
    spans,
    dfs_order,
    root_index,
    root_count: roots.length(),
    orphan_count,
    clock_skew_count,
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
  let tid = normalize_id(trace.trace_id)
  match self.trace_index.get(tid) {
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
      self.traces[idx] = Trace::from_spans(tid, combined)
    }
    None => {
      self.trace_index[tid] = self.traces.length()
      self.traces.push(trace)
    }
  }
}

///|
/// Groups a flat array of spans by normalized `trace_id` and inserts them into the store.
pub fn TraceStore::add_spans(self : TraceStore, spans : Array[Span]) -> Unit {
  let groups : Map[String, Array[Span]] = Map([])
  let order : Array[String] = []
  for i = 0; i < spans.length(); i = i + 1 {
    let sp = spans[i]
    let tid = normalize_id(sp.trace_id)
    match groups.get(tid) {
      Some(arr) => arr.push(sp)
      None => {
        groups[tid] = [sp]
        order.push(tid)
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
  match self.trace_index.get(normalize_id(trace_id)) {
    Some(idx) => Some(self.traces[idx])
    None => None
  }
}

///|
/// `service:name` of a trace's root span. The placeholder for a root that has
/// not arrived is the one Tempo's search response uses.
pub fn root_label(service_name : String, name : String) -> String {
  let service = if service_name == "" {
    "<root span not yet received>"
  } else {
    service_name
  }
  if name == "" {
    service
  } else {
    "\{service}:\{name}"
  }
}
