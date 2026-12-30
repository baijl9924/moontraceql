///|
const MAX_MICROS_FOR_NS : Int64 = 9_223_372_036_854_775L

///|
const MIN_MICROS_FOR_NS : Int64 = -9_223_372_036_854_775L

///|
const MAX_INT64 : Int64 = 9_223_372_036_854_775_807L

///|
fn parse_micros_to_nanos(
  node : Json?,
  path : String,
  non_negative~ : Bool = false,
) -> Int64 raise OtlpParseError {
  match node {
    None | Some(Null) => 0L
    Some(v) => {
      let us = parse_exact_int64_json(v, path)
      if non_negative && us < 0L {
        raise InvalidSchema(
          "\{path}: duration in microseconds cannot be negative (`\{us}`)",
        )
      }
      if us > MAX_MICROS_FOR_NS || us < MIN_MICROS_FOR_NS {
        raise InvalidSchema(
          "\{path}: microsecond value `\{us}` overflows int64 nanoseconds",
        )
      }
      us * 1000L
    }
  }
}

///|
fn checked_end_ns(
  start_ns : Int64,
  dur_ns : Int64,
  path : String,
) -> Int64 raise OtlpParseError {
  if start_ns > 0L && dur_ns > MAX_INT64 - start_ns {
    raise InvalidSchema(
      "\{path}: startTime + duration overflows int64 nanoseconds",
    )
  }
  start_ns + dur_ns
}

///|
/// Parses a Jaeger Query API JSON export (`{ "data": [ { "traceID": ..., "spans": [...], "processes": {...} } ] }`),
/// a single Jaeger trace object (`{ "traceID": ..., "spans": [...], "processes": {...} }`),
/// or a JSON array of Jaeger traces into an indexed `TraceStore`.
///
/// Timestamps and durations are converted from microseconds to nanoseconds with
/// exact int64 arithmetic. Same-trace `CHILD_OF` references set `parent_span_id`;
/// `FOLLOWS_FROM` and cross-trace references are preserved as `SpanLink`s with
/// `jaeger.ref_type`.
pub fn parse_jaeger_json(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let root = @json.parse(input, preserve_number_repr=true) catch {
    err => raise InvalidJson(err.to_string())
  }
  let all_spans : Array[Span] = []
  collect_jaeger_json_spans(root, all_spans, strict, "$")
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
/// Parses a Zipkin v2 JSON span array (`[ { "traceId": ..., "id": ..., ... } ]`)
/// or array of trace arrays (`GET /api/v2/traces` format `[[span, ...], ...]`)
/// into an indexed `TraceStore`.
///
/// Timestamps and durations are converted from microseconds to nanoseconds,
/// `localEndpoint` maps to `resource` attributes (`service.name`, `net.host.*`),
/// `remoteEndpoint` maps to `peer.service` / `net.peer.*`, `annotations` map to
/// `SpanEvent`s, and `error` / `otel.status_code` tags map to `SpanStatus`.
pub fn parse_zipkin_v2_json(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let root = @json.parse(input, preserve_number_repr=true) catch {
    err => raise InvalidJson(err.to_string())
  }
  let all_spans : Array[Span] = []
  collect_zipkin_v2_json_spans(root, all_spans, strict, "$")
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
/// Auto-detects and parses OpenTelemetry OTLP JSON, OTLP batch arrays, OTLP NDJSON,
/// Jaeger JSON (`data[]` or single trace), or Zipkin v2 JSON span arrays (flat or
/// nested trace arrays) into an indexed `TraceStore`.
pub fn parse_traces_auto(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let trimmed = input.trim().to_owned()
  if trimmed.is_empty() {
    raise InvalidSchema("Empty trace input")
  }
  let parsed_root : Result[Json, OtlpParseError] = Ok(
    @json.parse(trimmed, preserve_number_repr=true),
  ) catch {
    err => Err(InvalidJson(err.to_string()))
  }
  match parsed_root {
    Ok(root) => {
      let all_spans : Array[Span] = []
      collect_auto_trace_json_spans(root, all_spans, strict, "$")
      let store = TraceStore::new()
      store.add_spans(all_spans)
      store
    }
    Err(InvalidJson(_) as json_err) =>
      if trimmed.contains("\n") {
        parse_traces_ndjson(trimmed, strict~)
      } else {
        raise json_err
      }
    Err(other) => raise other
  }
}

///|
fn parse_traces_ndjson(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let all_spans : Array[Span] = []
  let mut parsed_lines = 0
  let mut line_no = 0
  for raw_line in input.split("\n") {
    line_no = line_no + 1
    let trimmed = raw_line.trim().to_owned()
    if trimmed.is_empty() {
      continue
    }
    let root = @json.parse(trimmed, preserve_number_repr=true) catch {
      err => raise InvalidJson("line \{line_no}: \{err.to_string()}")
    }
    collect_auto_trace_json_spans(root, all_spans, strict, "$") catch {
      InvalidJson(msg) => raise InvalidJson("line \{line_no}: \{msg}")
      InvalidSchema(msg) => raise InvalidSchema("line \{line_no}: \{msg}")
    }
    parsed_lines = parsed_lines + 1
  }
  if parsed_lines == 0 {
    raise InvalidSchema("NDJSON input contains no trace JSON records")
  }
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
fn is_zipkin_span_object(obj : Map[String, Json]) -> Bool {
  !obj.contains("resourceSpans") &&
  !obj.contains("spans") &&
  !obj.contains("data") &&
  (
    obj.contains("traceId") ||
    obj.contains("id") ||
    obj.contains("localEndpoint") ||
    obj.contains("remoteEndpoint")
  )
}

///|
fn collect_auto_trace_json_spans(
  root : Json,
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match root {
    Array(items) => {
      if items.length() == 0 {
        return
      }
      match items[0] {
        Array(_) => collect_zipkin_v2_json_spans(root, out, strict, path)
        Object(first) =>
          if first.contains("resourceSpans") ||
            (first.contains("spans") && !first.contains("traceID")) {
            collect_otlp_json_spans(root, out, strict, path)
          } else if first.contains("data") ||
            (first.contains("traceID") && first.contains("spans")) {
            collect_jaeger_json_spans(root, out, strict, path)
          } else if is_zipkin_span_object(first) {
            collect_zipkin_v2_json_spans(root, out, strict, path)
          } else {
            collect_otlp_json_spans(root, out, strict, path)
          }
        _ =>
          raise InvalidSchema(
            "\{path}[0]: expected OTLP batch object, Jaeger trace object, or Zipkin v2 span",
          )
      }
    }
    Object(obj) =>
      if obj.contains("resourceSpans") {
        collect_otlp_json_spans(root, out, strict, path)
      } else if obj.contains("data") {
        collect_jaeger_json_spans(root, out, strict, path)
      } else if obj.contains("traceID") && obj.contains("spans") {
        parse_jaeger_trace_object(obj, out, strict, path)
      } else if obj.contains("spans") {
        collect_otlp_json_spans(root, out, strict, path)
      } else {
        raise InvalidSchema(
          "\{path}: expected top-level OTLP (`resourceSpans`/`spans`), Jaeger (`data`/`traceID`), or Zipkin v2 span array",
        )
      }
    _ =>
      raise InvalidSchema(
        "\{path}: trace root payload must be a JSON object or array",
      )
  }
}

///|
fn collect_jaeger_json_spans(
  root : Json,
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match root {
    Array(items) =>
      for i = 0; i < items.length(); i = i + 1 {
        collect_jaeger_json_spans(items[i], out, strict, "\{path}[\{i}]")
      }
    Object(obj) =>
      if obj.contains("data") {
        match obj.get("data") {
          Some(Array(traces)) =>
            for i = 0; i < traces.length(); i = i + 1 {
              let tp = "\{path}.data[\{i}]"
              match traces[i] {
                Object(tr_obj) =>
                  parse_jaeger_trace_object(tr_obj, out, strict, tp)
                _ =>
                  raise InvalidSchema(
                    "\{tp}: Jaeger trace entry must be a JSON object",
                  )
              }
            }
          Some(Null) => ()
          _ => raise InvalidSchema("\{path}.data: expected a JSON array")
        }
      } else if obj.contains("spans") {
        parse_jaeger_trace_object(obj, out, strict, path)
      } else {
        raise InvalidSchema(
          "\{path}: expected Jaeger `data` array or trace object containing `spans`",
        )
      }
    _ =>
      raise InvalidSchema(
        "\{path}: Jaeger payload must be a JSON object or array of traces",
      )
  }
}

///|
fn parse_jaeger_trace_object(
  tr_obj : Map[String, Json],
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  let fallback_trace_id = get_opt_string(tr_obj, "traceID", "", path)
  let processes = parse_jaeger_processes(
    tr_obj.get("processes"),
    "\{path}.processes",
  )
  match tr_obj.get("spans") {
    Some(Array(spans)) =>
      for i = 0; i < spans.length(); i = i + 1 {
        let sp = parse_jaeger_span(
          spans[i],
          fallback_trace_id,
          processes,
          strict,
          "\{path}.spans[\{i}]",
        )
        out.push(sp)
      }
    Some(Null) => ()
    None =>
      raise InvalidSchema("\{path}.spans: Jaeger trace missing `spans` array")
    _ => raise InvalidSchema("\{path}.spans: expected a JSON array")
  }
}

///|
fn parse_jaeger_processes(
  node : Json?,
  path : String,
) -> Map[String, Map[String, AttrValue]] raise OtlpParseError {
  let map : Map[String, Map[String, AttrValue]] = Map([])
  match node {
    None | Some(Null) => ()
    Some(Object(procs)) => {
      let keys : Array[String] = []
      procs.each(fn(k, _) { keys.push(k) })
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        match procs.get(k) {
          Some(pnode) =>
            map[k] = parse_jaeger_process_entry(pnode, "\{path}.\{k}")
          None => ()
        }
      }
    }
    _ => raise InvalidSchema("\{path}: expected a JSON object")
  }
  map
}

///|
fn parse_jaeger_process_entry(
  node : Json,
  path : String,
) -> Map[String, AttrValue] raise OtlpParseError {
  match node {
    Object(obj) => {
      let attrs = parse_jaeger_tags(obj.get("tags"), "\{path}.tags")
      let service_name = get_opt_string(obj, "serviceName", "", path)
      if service_name != "" {
        attrs["service.name"] = Str(service_name)
      }
      attrs
    }
    _ => raise InvalidSchema("\{path}: Jaeger process must be a JSON object")
  }
}

///|
fn parse_jaeger_tag_value(
  tag_type : String,
  value : Json,
  path : String,
) -> AttrValue raise OtlpParseError {
  match tag_type.to_lower() {
    "" => parse_plain_json_value(value)
    "string" =>
      match value {
        String(s) => Str(s)
        Null => Nil
        _ =>
          raise InvalidSchema(
            "\{path}: expected a JSON string for Jaeger tag type `string`",
          )
      }
    "int64" => Int(parse_exact_int64_json(value, path))
    "float64" =>
      match value {
        Number(n, ..) => Float(n)
        String(s) => {
          let f = @string.parse_double(s) catch {
            _ =>
              raise InvalidSchema(
                "\{path}: invalid float64 string `\{s}` for Jaeger tag",
              )
          }
          Float(f)
        }
        _ =>
          raise InvalidSchema(
            "\{path}: expected a number or numeric string for Jaeger tag type `float64`",
          )
      }
    "bool" =>
      match value {
        True => Bool(true)
        False => Bool(false)
        String(s) =>
          match s.to_lower() {
            "true" => Bool(true)
            "false" => Bool(false)
            _ =>
              raise InvalidSchema(
                "\{path}: invalid bool string `\{s}` for Jaeger tag",
              )
          }
        _ =>
          raise InvalidSchema(
            "\{path}: expected a JSON boolean for Jaeger tag type `bool`",
          )
      }
    "binary" =>
      match value {
        String(b64) => Bytes(b64)
        Null => Nil
        _ =>
          raise InvalidSchema(
            "\{path}: expected a base64 string for Jaeger tag type `binary`",
          )
      }
    other => raise InvalidSchema("\{path}: unknown Jaeger tag type `\{other}`")
  }
}

///|
fn parse_jaeger_tags(
  node : Json?,
  path : String,
) -> Map[String, AttrValue] raise OtlpParseError {
  let map : Map[String, AttrValue] = Map([])
  match node {
    None | Some(Null) => ()
    Some(Array(items)) =>
      for i = 0; i < items.length(); i = i + 1 {
        let tp = "\{path}[\{i}]"
        match items[i] {
          Object(tag_obj) => {
            let key = get_opt_string(tag_obj, "key", "", tp)
            if key != "" {
              let tag_type = get_opt_string(tag_obj, "type", "", tp)
              match tag_obj.get("value") {
                Some(v) =>
                  map[key] = parse_jaeger_tag_value(tag_type, v, "\{tp}.value")
                None => map[key] = Nil
              }
            }
          }
          _ =>
            raise InvalidSchema("\{tp}: Jaeger tag entry must be a JSON object")
        }
      }
    _ => raise InvalidSchema("\{path}: expected a JSON array of Jaeger tags")
  }
  map
}

///|
fn parse_jaeger_span(
  node : Json,
  fallback_trace_id : String,
  processes : Map[String, Map[String, AttrValue]],
  strict : Bool,
  path : String,
) -> Span raise OtlpParseError {
  match node {
    Object(obj) => {
      let raw_trace_id = get_opt_string(obj, "traceID", fallback_trace_id, path)
      let raw_span_id = get_opt_string(obj, "spanID", "", path)
      let trace_id = validate_trace_id(raw_trace_id, strict, "\{path}.traceID")
      let span_id = validate_span_id(raw_span_id, strict, "\{path}.spanID")
      let name = get_opt_string(obj, "operationName", "", path)
      let start_ns = parse_micros_to_nanos(
        obj.get("startTime"),
        "\{path}.startTime",
      )
      let dur_ns = parse_micros_to_nanos(
        obj.get("duration"),
        "\{path}.duration",
        non_negative=true,
      )
      let end_ns = checked_end_ns(start_ns, dur_ns, path)

      let process_id = get_opt_string(obj, "processID", "", path)
      let resource_attrs : Map[String, AttrValue] = match
        processes.get(process_id) {
        Some(proc_attrs) => clone_attr_map(proc_attrs)
        None => Map([])
      }
      match obj.get("process") {
        Some(Null) | None => ()
        Some(inline_proc) => {
          let extra = parse_jaeger_process_entry(inline_proc, "\{path}.process")
          extra.each(fn(k, v) { resource_attrs[k] = v })
        }
      }

      let mut parent_span_id = ""
      let links : Array[SpanLink] = []
      match obj.get("references") {
        None | Some(Null) => ()
        Some(Array(refs)) =>
          for i = 0; i < refs.length(); i = i + 1 {
            let rp = "\{path}.references[\{i}]"
            match refs[i] {
              Object(ref_obj) => {
                let ref_type = get_opt_string(ref_obj, "refType", "", rp)
                let raw_rtid = get_opt_string(ref_obj, "traceID", "", rp)
                let raw_rsid = get_opt_string(ref_obj, "spanID", "", rp)
                let norm_rtid = if raw_rtid == "" {
                  ""
                } else {
                  validate_trace_id(raw_rtid, strict, "\{rp}.traceID")
                }
                if ref_type.to_upper() == "CHILD_OF" &&
                  (norm_rtid == "" || norm_rtid == trace_id) &&
                  parent_span_id == "" {
                  parent_span_id = validate_parent_span_id(
                    raw_rsid,
                    strict,
                    "\{rp}.spanID",
                  )
                } else {
                  let link_sid = if raw_rsid == "" {
                    ""
                  } else {
                    validate_span_id(raw_rsid, strict, "\{rp}.spanID")
                  }
                  let link_attrs : Map[String, AttrValue] = Map([])
                  if ref_type != "" {
                    link_attrs["jaeger.ref_type"] = Str(ref_type)
                  }
                  links.push({
                    trace_id: if norm_rtid == "" {
                      trace_id
                    } else {
                      norm_rtid
                    },
                    span_id: link_sid,
                    attributes: link_attrs,
                  })
                }
              }
              _ =>
                raise InvalidSchema(
                  "\{rp}: Jaeger reference must be a JSON object",
                )
            }
          }
        _ => raise InvalidSchema("\{path}.references: expected a JSON array")
      }
      if parent_span_id == "" {
        let raw_parent = get_opt_string(obj, "parentSpanID", "", path)
        if raw_parent != "" {
          parent_span_id = validate_parent_span_id(
            raw_parent,
            strict,
            "\{path}.parentSpanID",
          )
        }
      }

      let span_attrs = parse_jaeger_tags(obj.get("tags"), "\{path}.tags")
      let mut kind : SpanKind = Internal
      match span_attrs.get("span.kind") {
        Some(Str(k)) =>
          match SpanKind::from_str(k) {
            Some(parsed_k) => kind = parsed_k
            None => ()
          }
        _ => ()
      }

      let mut status : SpanStatus = Unset
      let mut status_message = ""
      match span_attrs.get("otel.status_code") {
        Some(Str(sc)) =>
          match SpanStatus::from_str(sc) {
            Some(st) => status = st
            None => ()
          }
        _ =>
          match span_attrs.get("error") {
            Some(Bool(true)) => status = Error
            Some(Str(s)) if s.to_lower() == "true" => status = Error
            _ => ()
          }
      }
      match span_attrs.get("otel.status_description") {
        Some(Str(msg)) => status_message = msg
        _ =>
          if status == Error {
            match span_attrs.get("error.message") {
              Some(Str(msg)) => status_message = msg
              _ => ()
            }
          }
      }

      let scope_name = match span_attrs.get("otel.scope.name") {
        Some(Str(s)) => s
        _ =>
          match span_attrs.get("otel.library.name") {
            Some(Str(s)) => s
            _ => ""
          }
      }
      let scope_version = match span_attrs.get("otel.scope.version") {
        Some(Str(s)) => s
        _ =>
          match span_attrs.get("otel.library.version") {
            Some(Str(s)) => s
            _ => ""
          }
      }

      let events : Array[SpanEvent] = []
      match obj.get("logs") {
        None | Some(Null) => ()
        Some(Array(logs)) =>
          for i = 0; i < logs.length(); i = i + 1 {
            let lp = "\{path}.logs[\{i}]"
            match logs[i] {
              Object(log_obj) => {
                let ts_ns = parse_micros_to_nanos(
                  log_obj.get("timestamp"),
                  "\{lp}.timestamp",
                )
                let fields = parse_jaeger_tags(
                  log_obj.get("fields"),
                  "\{lp}.fields",
                )
                let ev_name = match fields.get("event") {
                  Some(Str(s)) if s != "" => s
                  _ => "log"
                }
                if status == Error && status_message == "" {
                  match fields.get("message") {
                    Some(Str(m)) if m != "" => status_message = m
                    _ => ()
                  }
                }
                events.push({
                  name: ev_name,
                  time_unix_nano: ts_ns,
                  attributes: fields,
                })
              }
              _ =>
                raise InvalidSchema("\{lp}: Jaeger log must be a JSON object")
            }
          }
        _ => raise InvalidSchema("\{path}.logs: expected a JSON array")
      }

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
        events~,
        links~,
      )
    }
    _ => raise InvalidSchema("\{path}: Jaeger span entry must be a JSON object")
  }
}

///|
fn collect_zipkin_v2_json_spans(
  root : Json,
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match root {
    Array(items) =>
      for i = 0; i < items.length(); i = i + 1 {
        let ip = "\{path}[\{i}]"
        match items[i] {
          Array(trace_spans) =>
            for j = 0; j < trace_spans.length(); j = j + 1 {
              out.push(
                parse_zipkin_v2_span(trace_spans[j], strict, "\{ip}[\{j}]"),
              )
            }
          Object(_) => out.push(parse_zipkin_v2_span(items[i], strict, ip))
          _ =>
            raise InvalidSchema(
              "\{ip}: Zipkin v2 entry must be a span object or trace span array",
            )
        }
      }
    _ =>
      raise InvalidSchema(
        "\{path}: Zipkin v2 payload must be a JSON array of spans or trace arrays",
      )
  }
}

///|
fn parse_zipkin_endpoint(
  node : Json?,
  target_attrs : Map[String, AttrValue],
  is_local : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match node {
    None | Some(Null) => ()
    Some(Object(ep)) => {
      let svc = get_opt_string(ep, "serviceName", "", path)
      if svc != "" {
        if is_local {
          target_attrs["service.name"] = Str(svc)
        } else {
          target_attrs["peer.service"] = Str(svc)
        }
      }
      let ipv4 = get_opt_string(ep, "ipv4", "", path)
      let ipv6 = get_opt_string(ep, "ipv6", "", path)
      let ip_key = if is_local { "net.host.ip" } else { "net.peer.ip" }
      let ipv6_key = if is_local { "net.host.ipv6" } else { "net.peer.ipv6" }
      if ipv4 != "" {
        target_attrs[ip_key] = Str(ipv4)
      }
      if ipv6 != "" {
        if ipv4 == "" {
          target_attrs[ip_key] = Str(ipv6)
        } else {
          target_attrs[ipv6_key] = Str(ipv6)
        }
      }
      match ep.get("port") {
        None | Some(Null) => ()
        Some(v) => {
          let port = parse_exact_int64_json(v, "\{path}.port")
          if port < 0L || port > 65535L {
            raise InvalidSchema(
              "\{path}.port: port `\{port}` out of range [0, 65535]",
            )
          }
          let port_key = if is_local {
            "net.host.port"
          } else {
            "net.peer.port"
          }
          target_attrs[port_key] = Int(port)
        }
      }
    }
    _ => raise InvalidSchema("\{path}: expected a JSON object")
  }
}

///|
fn parse_zipkin_v2_span(
  node : Json,
  strict : Bool,
  path : String,
) -> Span raise OtlpParseError {
  match node {
    Object(obj) => {
      let raw_trace_id = get_opt_string(obj, "traceId", "", path)
      let raw_span_id = get_opt_string(obj, "id", "", path)
      let trace_id = validate_trace_id(raw_trace_id, strict, "\{path}.traceId")
      let span_id = validate_span_id(raw_span_id, strict, "\{path}.id")
      let raw_parent = get_opt_string(obj, "parentId", "", path)
      let parent_span_id = validate_parent_span_id(
        raw_parent,
        strict,
        "\{path}.parentId",
      )
      let name = get_opt_string(obj, "name", "", path)
      let kind : SpanKind = match obj.get("kind") {
        None | Some(Null) => Internal
        Some(String(s)) =>
          if s == "" {
            Internal
          } else {
            match SpanKind::from_str(s) {
              Some(k) => k
              None =>
                raise InvalidSchema(
                  "\{path}.kind: unknown Zipkin span kind `\{s}`",
                )
            }
          }
        _ => raise InvalidSchema("\{path}.kind: expected a JSON string")
      }
      let start_ns = parse_micros_to_nanos(
        obj.get("timestamp"),
        "\{path}.timestamp",
      )
      let dur_ns = parse_micros_to_nanos(
        obj.get("duration"),
        "\{path}.duration",
        non_negative=true,
      )
      let end_ns = checked_end_ns(start_ns, dur_ns, path)

      let resource_attrs : Map[String, AttrValue] = Map([])
      let span_attrs : Map[String, AttrValue] = Map([])
      parse_zipkin_endpoint(
        obj.get("localEndpoint"),
        resource_attrs,
        true,
        "\{path}.localEndpoint",
      )
      parse_zipkin_endpoint(
        obj.get("remoteEndpoint"),
        span_attrs,
        false,
        "\{path}.remoteEndpoint",
      )

      match obj.get("tags") {
        None | Some(Null) => ()
        Some(Object(tag_obj)) =>
          tag_obj.each(fn(k, v) { span_attrs[k] = parse_plain_json_value(v) })
        _ => raise InvalidSchema("\{path}.tags: expected a JSON object")
      }

      match obj.get("debug") {
        None | Some(Null) => ()
        Some(True) => span_attrs["zipkin.debug"] = Bool(true)
        Some(False) => ()
        _ => raise InvalidSchema("\{path}.debug: expected a JSON boolean")
      }
      match obj.get("shared") {
        None | Some(Null) => ()
        Some(True) => span_attrs["zipkin.shared"] = Bool(true)
        Some(False) => ()
        _ => raise InvalidSchema("\{path}.shared: expected a JSON boolean")
      }

      let mut status : SpanStatus = Unset
      let mut status_message = ""
      match span_attrs.get("otel.status_code") {
        Some(Str(sc)) =>
          match SpanStatus::from_str(sc) {
            Some(st) => status = st
            None => ()
          }
        _ =>
          match span_attrs.get("error") {
            Some(Bool(false)) | Some(Nil) | None => ()
            Some(Str(s)) if s.to_lower() == "false" => ()
            Some(Str(s)) => {
              status = Error
              if s != "" && s.to_lower() != "true" {
                status_message = s
              }
            }
            Some(_) => status = Error
          }
      }
      match span_attrs.get("otel.status_description") {
        Some(Str(msg)) => status_message = msg
        _ => ()
      }

      let scope_name = match span_attrs.get("otel.scope.name") {
        Some(Str(s)) => s
        _ =>
          match span_attrs.get("otel.library.name") {
            Some(Str(s)) => s
            _ => ""
          }
      }
      let scope_version = match span_attrs.get("otel.scope.version") {
        Some(Str(s)) => s
        _ =>
          match span_attrs.get("otel.library.version") {
            Some(Str(s)) => s
            _ => ""
          }
      }

      let events : Array[SpanEvent] = []
      match obj.get("annotations") {
        None | Some(Null) => ()
        Some(Array(anns)) =>
          for i = 0; i < anns.length(); i = i + 1 {
            let ap = "\{path}.annotations[\{i}]"
            match anns[i] {
              Object(ann_obj) => {
                let ts_ns = parse_micros_to_nanos(
                  ann_obj.get("timestamp"),
                  "\{ap}.timestamp",
                )
                let val = get_opt_string(ann_obj, "value", "", ap)
                events.push({
                  name: val,
                  time_unix_nano: ts_ns,
                  attributes: Map([]),
                })
              }
              _ =>
                raise InvalidSchema(
                  "\{ap}: Zipkin annotation must be a JSON object",
                )
            }
          }
        _ => raise InvalidSchema("\{path}.annotations: expected a JSON array")
      }

      let links = parse_links(obj.get("links"), strict, "\{path}.links")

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
        events~,
        links~,
      )
    }
    _ =>
      raise InvalidSchema("\{path}: Zipkin v2 span entry must be a JSON object")
  }
}
