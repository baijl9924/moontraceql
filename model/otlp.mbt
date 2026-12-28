///|
/// Errors raised while decoding OpenTelemetry OTLP/JSON payloads.
#derive(Eq, Debug)
pub(all) suberror OtlpParseError {
  InvalidJson(String)
  InvalidSchema(String)
}

///|
pub impl Show for OtlpParseError with fn output(self, logger) {
  match self {
    InvalidJson(msg) => logger.write_string("Invalid OTLP JSON: \{msg}")
    InvalidSchema(msg) => logger.write_string("Invalid OTLP schema: \{msg}")
  }
}

///|
/// Parses an OpenTelemetry OTLP/JSON `ExportTraceServiceRequest` document
/// (`{ "resourceSpans": [...] }`), a JSON array of OTLP batch objects, or a
/// simplified `{ "spans": [...] }` payload into an indexed `TraceStore`.
pub fn parse_otlp_json(input : String) -> TraceStore raise OtlpParseError {
  let root = @json.parse(input) catch {
    err => raise InvalidJson(err.to_string())
  }
  let all_spans : Array[Span] = []
  collect_otlp_json_spans(root, all_spans)
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
/// Parses newline-delimited OpenTelemetry OTLP JSON (NDJSON, as written by the
/// OpenTelemetry Collector file exporter). Blank lines are skipped and spans
/// sharing a `traceId` across lines are batched once and deduplicated by `spanId`.
pub fn parse_otlp_ndjson(input : String) -> TraceStore raise OtlpParseError {
  let all_spans : Array[Span] = []
  let mut parsed_lines = 0
  let mut line_no = 0
  for raw_line in input.split("\n") {
    line_no = line_no + 1
    let trimmed = raw_line.trim().to_owned()
    if trimmed.is_empty() {
      continue
    }
    let root = @json.parse(trimmed) catch {
      err => raise InvalidJson("line \{line_no}: \{err.to_string()}")
    }
    collect_otlp_json_spans(root, all_spans) catch {
      InvalidJson(msg) => raise InvalidJson("line \{line_no}: \{msg}")
      InvalidSchema(msg) => raise InvalidSchema("line \{line_no}: \{msg}")
    }
    parsed_lines = parsed_lines + 1
  }
  if parsed_lines == 0 {
    raise InvalidSchema("NDJSON input contains no OTLP JSON records")
  }
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
/// Auto-detects and parses either standard OTLP JSON (single object or array of
/// batches) or newline-delimited OTLP NDJSON into an indexed `TraceStore`.
pub fn parse_otlp_auto(input : String) -> TraceStore raise OtlpParseError {
  let trimmed = input.trim().to_owned()
  if trimmed.is_empty() {
    raise InvalidSchema("Empty OTLP input")
  }
  let parsed_single : Result[TraceStore, OtlpParseError] = Ok(
    parse_otlp_json(trimmed),
  ) catch {
    err => Err(err)
  }
  match parsed_single {
    Ok(store) => store
    Err(InvalidSchema(_) as schema_err) => raise schema_err
    Err(InvalidJson(_) as json_err) =>
      if trimmed.contains("\n") {
        parse_otlp_ndjson(trimmed)
      } else {
        raise json_err
      }
  }
}

///|
fn collect_otlp_json_spans(
  root : Json,
  out : Array[Span],
) -> Unit raise OtlpParseError {
  match root {
    Array(batches) => {
      if batches.length() == 0 {
        return
      }
      for i = 0; i < batches.length(); i = i + 1 {
        collect_otlp_json_spans(batches[i], out)
      }
    }
    Object(obj) =>
      match obj.get("resourceSpans") {
        Some(Array(resource_spans)) =>
          for i = 0; i < resource_spans.length(); i = i + 1 {
            parse_resource_span(resource_spans[i], out)
          }
        None =>
          match obj.get("spans") {
            Some(Array(flat_spans)) =>
              for i = 0; i < flat_spans.length(); i = i + 1 {
                // Allocate fresh maps per span so inline resourceAttributes never alias across spans.
                let fresh_res : Map[String, AttrValue] = Map([])
                let fresh_scope : Map[String, AttrValue] = Map([])
                let sp = parse_span_object(
                  flat_spans[i],
                  fresh_res,
                  "",
                  "",
                  fresh_scope,
                )
                out.push(sp)
              }
            _ =>
              raise InvalidSchema(
                "Expected top-level `resourceSpans` or `spans` array",
              )
          }
        _ => raise InvalidSchema("`resourceSpans` must be a JSON array")
      }
    _ =>
      raise InvalidSchema(
        "OTLP root payload must be a JSON object or array of OTLP batches",
      )
  }
}

///|
fn parse_resource_span(
  node : Json,
  out : Array[Span],
) -> Unit raise OtlpParseError {
  match node {
    Object(rs) => {
      let resource_attrs : Map[String, AttrValue] = match rs.get("resource") {
        Some(Object(res_obj)) =>
          match res_obj.get("attributes") {
            Some(attr_json) => parse_attributes(attr_json)
            None => Map([])
          }
        _ => Map([])
      }
      let scope_list_json = match rs.get("scopeSpans") {
        Some(v) => Some(v)
        None => rs.get("instrumentationLibrarySpans")
      }
      match scope_list_json {
        Some(Array(scope_spans)) =>
          for i = 0; i < scope_spans.length(); i = i + 1 {
            parse_scope_span(scope_spans[i], resource_attrs, out)
          }
        None => ()
        _ => raise InvalidSchema("`scopeSpans` must be a JSON array")
      }
    }
    _ => raise InvalidSchema("Each entry in `resourceSpans` must be an object")
  }
}

///|
fn parse_scope_span(
  node : Json,
  resource_attrs : Map[String, AttrValue],
  out : Array[Span],
) -> Unit raise OtlpParseError {
  match node {
    Object(ss) => {
      let mut scope_name = ""
      let mut scope_version = ""
      let mut scope_attrs : Map[String, AttrValue] = Map([])
      let scope_json = match ss.get("scope") {
        Some(v) => Some(v)
        None => ss.get("instrumentationLibrary")
      }
      match scope_json {
        Some(Object(sc)) => {
          scope_name = get_opt_string(sc, "name", "")
          scope_version = get_opt_string(sc, "version", "")
          match sc.get("attributes") {
            Some(a) => scope_attrs = parse_attributes(a)
            None => ()
          }
        }
        _ => ()
      }
      match ss.get("spans") {
        Some(Array(spans)) =>
          for i = 0; i < spans.length(); i = i + 1 {
            let sp = parse_span_object(
              spans[i],
              clone_attr_map(resource_attrs),
              scope_name,
              scope_version,
              clone_attr_map(scope_attrs),
            )
            out.push(sp)
          }
        None => ()
        _ => raise InvalidSchema("`spans` must be a JSON array")
      }
    }
    _ => raise InvalidSchema("Each entry in `scopeSpans` must be an object")
  }
}

///|
fn parse_span_object(
  node : Json,
  resource_attrs : Map[String, AttrValue],
  scope_name : String,
  scope_version : String,
  scope_attrs : Map[String, AttrValue],
) -> Span raise OtlpParseError {
  match node {
    Object(obj) => {
      let trace_id = get_opt_string(obj, "traceId", "")
      let span_id = get_opt_string(obj, "spanId", "")
      if trace_id == "" || span_id == "" {
        raise InvalidSchema("Span requires non-empty `traceId` and `spanId`")
      }
      let parent_span_id = get_opt_string(obj, "parentSpanId", "")
      let name = get_opt_string(obj, "name", "")
      let kind = parse_kind(obj.get("kind"))
      let start_ns = parse_int64_field(obj.get("startTimeUnixNano"))
      let end_ns = parse_int64_field(obj.get("endTimeUnixNano"))
      let (status, status_message) = parse_status(obj.get("status"))
      let span_attrs = match obj.get("attributes") {
        Some(a) => parse_attributes(a)
        None => Map([])
      }
      // Allow inline `resourceAttributes` in simplified flat format
      match obj.get("resourceAttributes") {
        Some(ra) => {
          let extra = parse_attributes(ra)
          extra.each(fn(k, v) { resource_attrs[k] = v })
        }
        None => ()
      }
      let events = parse_events(obj.get("events"))
      let links = parse_links(obj.get("links"))
      Span::new(
        trace_id~,
        span_id~,
        parent_span_id~,
        name~,
        kind~,
        start_time_unix_nano=start_ns,
        end_time_unix_nano=end_ns,
        status~,
        status_message~,
        span_attrs~,
        resource_attrs~,
        instrumentation_name=scope_name,
        instrumentation_version=scope_version,
        instrumentation_attrs=scope_attrs,
        events~,
        links~,
      )
    }
    _ => raise InvalidSchema("Each span entry must be a JSON object")
  }
}

///|
fn parse_attributes(node : Json) -> Map[String, AttrValue] raise OtlpParseError {
  let map : Map[String, AttrValue] = Map([])
  match node {
    Array(items) =>
      for i = 0; i < items.length(); i = i + 1 {
        match items[i] {
          Object(kv) => {
            let key = get_opt_string(kv, "key", "")
            if key != "" {
              match kv.get("value") {
                Some(v) => map[key] = parse_any_value(v)
                None => map[key] = Nil
              }
            }
          }
          _ => raise InvalidSchema("Attribute item must be a JSON object")
        }
      }
    Object(obj) =>
      // Also support flat `{ "http.method": "GET", "http.status_code": 200 }` maps!
      obj.each(fn(k, v) { map[k] = parse_plain_json_value(v) })
    _ =>
      raise InvalidSchema(
        "Attributes must be an OTLP KeyValue array or a JSON object",
      )
  }
  map
}

///|
fn parse_any_value(node : Json) -> AttrValue {
  match node {
    Object(obj) =>
      if obj.contains("stringValue") {
        match obj.get("stringValue") {
          Some(String(s)) => Str(s)
          _ => Str("")
        }
      } else if obj.contains("intValue") {
        match obj.get("intValue") {
          Some(String(s)) => Int(@string.parse_int64(s) catch { _ => 0L })
          Some(Number(n, ..)) => Int(n.to_int64())
          _ => Int(0L)
        }
      } else if obj.contains("doubleValue") {
        match obj.get("doubleValue") {
          Some(Number(n, ..)) => Float(n)
          Some(String(s)) => Float(@string.parse_double(s) catch { _ => 0.0 })
          _ => Float(0.0)
        }
      } else if obj.contains("boolValue") {
        match obj.get("boolValue") {
          Some(True) => Bool(true)
          Some(False) => Bool(false)
          _ => Bool(false)
        }
      } else {
        Nil
      }
    other => parse_plain_json_value(other)
  }
}

///|
fn parse_plain_json_value(node : Json) -> AttrValue {
  match node {
    String(s) => Str(s)
    True => Bool(true)
    False => Bool(false)
    Null => Nil
    Number(n, repr~) => {
      match repr {
        Some(r) =>
          if !r.contains(".") && !r.contains("e") && !r.contains("E") {
            let parsed : Int64? = Some(@string.parse_int64(r)) catch {
              _ => None
            }
            match parsed {
              Some(i) => return Int(i)
              None => ()
            }
          }
        None => ()
      }
      if n.floor() == n && n >= -9007199254740991.0 && n <= 9007199254740991.0 {
        Int(n.to_int64())
      } else {
        Float(n)
      }
    }
    _ => Str(node.stringify())
  }
}

///|
fn parse_kind(node : Json?) -> SpanKind {
  match node {
    Some(Number(n, ..)) => SpanKind::from_otlp_int(n.to_int())
    Some(String(s)) =>
      match SpanKind::from_str(s) {
        Some(k) => k
        None => Unspecified
      }
    _ => Internal
  }
}

///|
fn parse_status(node : Json?) -> (SpanStatus, String) {
  match node {
    Some(Object(st)) => {
      let code = match st.get("code") {
        Some(Number(n, ..)) => SpanStatus::from_otlp_int(n.to_int())
        Some(String(s)) =>
          match SpanStatus::from_str(s) {
            Some(c) => c
            None => Unset
          }
        _ => Unset
      }
      let message = get_opt_string(st, "message", "")
      (code, message)
    }
    Some(String(s)) =>
      match SpanStatus::from_str(s) {
        Some(c) => (c, "")
        None => (Unset, "")
      }
    _ => (Unset, "")
  }
}

///|
fn parse_events(node : Json?) -> Array[SpanEvent] raise OtlpParseError {
  let out : Array[SpanEvent] = []
  match node {
    Some(Array(items)) =>
      for i = 0; i < items.length(); i = i + 1 {
        match items[i] {
          Object(ev) => {
            let name = get_opt_string(ev, "name", "")
            let time_unix_nano = parse_int64_field(ev.get("timeUnixNano"))
            let attributes = match ev.get("attributes") {
              Some(a) => parse_attributes(a)
              None => Map([])
            }
            out.push({ name, time_unix_nano, attributes, })
          }
          _ => raise InvalidSchema("Event entry must be a JSON object")
        }
      }
    _ => ()
  }
  out
}

///|
fn parse_links(node : Json?) -> Array[SpanLink] raise OtlpParseError {
  let out : Array[SpanLink] = []
  match node {
    Some(Array(items)) =>
      for i = 0; i < items.length(); i = i + 1 {
        match items[i] {
          Object(lk) => {
            let trace_id = get_opt_string(lk, "traceId", "")
            let span_id = get_opt_string(lk, "spanId", "")
            let attributes = match lk.get("attributes") {
              Some(a) => parse_attributes(a)
              None => Map([])
            }
            out.push({ trace_id, span_id, attributes, })
          }
          _ => raise InvalidSchema("Link entry must be a JSON object")
        }
      }
    _ => ()
  }
  out
}

///|
fn parse_int64_field(node : Json?) -> Int64 {
  match node {
    Some(String(s)) => @string.parse_int64(s) catch { _ => 0L }
    Some(Number(n, repr~)) =>
      match repr {
        Some(r) => @string.parse_int64(r) catch { _ => n.to_int64() }
        None => n.to_int64()
      }
    _ => 0L
  }
}

///|
fn get_opt_string(
  obj : Map[String, Json],
  key : String,
  default : String,
) -> String {
  match obj.get(key) {
    Some(String(s)) => s
    _ => default
  }
}

///|
fn clone_attr_map(src : Map[String, AttrValue]) -> Map[String, AttrValue] {
  let out : Map[String, AttrValue] = Map([])
  src.each(fn(k, v) { out[k] = v })
  out
}
