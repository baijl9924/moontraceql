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
///
/// Pass `strict=true` to enforce 32-hex `traceId` and 16-hex `spanId` rules
/// (W3C Trace Context / OTLP specification). Both lenient and strict modes
/// normalize hex IDs to lowercase, reject all-zero trace/span IDs, preserve
/// exact 64-bit integers and structured `AnyValue`s, and report malformed known
/// fields with field paths instead of silently defaulting to 0.
pub fn parse_otlp_json(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let root = @json.parse(input, preserve_number_repr=true) catch {
    err => raise InvalidJson(err.to_string())
  }
  let all_spans : Array[Span] = []
  collect_otlp_json_spans(root, all_spans, strict, "$")
  let store = TraceStore::new()
  store.add_spans(all_spans)
  store
}

///|
/// Parses newline-delimited OpenTelemetry OTLP JSON (NDJSON, as written by the
/// OpenTelemetry Collector file exporter). Blank lines are skipped and spans
/// sharing a `traceId` across lines are batched once and deduplicated by `spanId`.
pub fn parse_otlp_ndjson(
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
    collect_otlp_json_spans(root, all_spans, strict, "$") catch {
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
pub fn parse_otlp_auto(
  input : String,
  strict~ : Bool = false,
) -> TraceStore raise OtlpParseError {
  let trimmed = input.trim().to_owned()
  if trimmed.is_empty() {
    raise InvalidSchema("Empty OTLP input")
  }
  let parsed_single : Result[TraceStore, OtlpParseError] = Ok(
    parse_otlp_json(trimmed, strict~),
  ) catch {
    err => Err(err)
  }
  match parsed_single {
    Ok(store) => store
    Err(InvalidSchema(_) as schema_err) => raise schema_err
    Err(InvalidJson(_) as json_err) =>
      if trimmed.contains("\n") {
        parse_otlp_ndjson(trimmed, strict~)
      } else {
        raise json_err
      }
  }
}

///|
fn collect_otlp_json_spans(
  root : Json,
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match root {
    Array(batches) => {
      if batches.length() == 0 {
        return
      }
      for i = 0; i < batches.length(); i = i + 1 {
        collect_otlp_json_spans(batches[i], out, strict, "\{path}[\{i}]")
      }
    }
    Object(obj) =>
      match obj.get("resourceSpans") {
        Some(Array(resource_spans)) =>
          for i = 0; i < resource_spans.length(); i = i + 1 {
            parse_resource_span(
              resource_spans[i],
              out,
              strict,
              "\{path}.resourceSpans[\{i}]",
            )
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
                  strict,
                  "\{path}.spans[\{i}]",
                )
                out.push(sp)
              }
            _ =>
              raise InvalidSchema(
                "\{path}: expected top-level `resourceSpans` or `spans` array",
              )
          }
        _ => raise InvalidSchema("\{path}.resourceSpans: expected a JSON array")
      }
    _ =>
      raise InvalidSchema(
        "\{path}: OTLP root payload must be a JSON object or array of OTLP batches",
      )
  }
}

///|
fn parse_resource_span(
  node : Json,
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match node {
    Object(rs) => {
      let resource_attrs : Map[String, AttrValue] = match rs.get("resource") {
        Some(Object(res_obj)) =>
          match res_obj.get("attributes") {
            Some(attr_json) =>
              parse_attributes(attr_json, "\{path}.resource.attributes")
            None => Map([])
          }
        Some(Null) | None => Map([])
        _ => raise InvalidSchema("\{path}.resource: expected a JSON object")
      }
      let (scope_key, scope_list_json) = match rs.get("scopeSpans") {
        Some(v) => ("scopeSpans", Some(v))
        None =>
          ("instrumentationLibrarySpans", rs.get("instrumentationLibrarySpans"))
      }
      match scope_list_json {
        Some(Array(scope_spans)) =>
          for i = 0; i < scope_spans.length(); i = i + 1 {
            parse_scope_span(
              scope_spans[i],
              resource_attrs,
              out,
              strict,
              "\{path}.\{scope_key}[\{i}]",
            )
          }
        Some(Null) | None => ()
        _ => raise InvalidSchema("\{path}.\{scope_key}: expected a JSON array")
      }
    }
    _ =>
      raise InvalidSchema(
        "\{path}: each entry in `resourceSpans` must be an object",
      )
  }
}

///|
fn parse_scope_span(
  node : Json,
  resource_attrs : Map[String, AttrValue],
  out : Array[Span],
  strict : Bool,
  path : String,
) -> Unit raise OtlpParseError {
  match node {
    Object(ss) => {
      let mut scope_name = ""
      let mut scope_version = ""
      let mut scope_attrs : Map[String, AttrValue] = Map([])
      let (sc_key, scope_json) = match ss.get("scope") {
        Some(v) => ("scope", Some(v))
        None => ("instrumentationLibrary", ss.get("instrumentationLibrary"))
      }
      match scope_json {
        Some(Object(sc)) => {
          scope_name = get_opt_string(sc, "name", "", "\{path}.\{sc_key}")
          scope_version = get_opt_string(sc, "version", "", "\{path}.\{sc_key}")
          match sc.get("attributes") {
            Some(a) =>
              scope_attrs = parse_attributes(a, "\{path}.\{sc_key}.attributes")
            None => ()
          }
        }
        Some(Null) | None => ()
        _ => raise InvalidSchema("\{path}.\{sc_key}: expected a JSON object")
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
              strict,
              "\{path}.spans[\{i}]",
            )
            out.push(sp)
          }
        Some(Null) | None => ()
        _ => raise InvalidSchema("\{path}.spans: expected a JSON array")
      }
    }
    _ =>
      raise InvalidSchema(
        "\{path}: each entry in `scopeSpans` must be an object",
      )
  }
}

///|
fn validate_trace_id(
  raw : String,
  strict : Bool,
  path : String,
) -> String raise OtlpParseError {
  let id = normalize_id(raw)
  if id == "" {
    raise InvalidSchema("\{path}: `traceId` must be a non-empty string")
  }
  if is_all_zero_id(id) {
    raise InvalidSchema(
      "\{path}: all-zero `traceId` `\{raw}` is invalid per OTLP",
    )
  }
  if strict && !is_valid_hex_id(id, 32) {
    raise InvalidSchema(
      "\{path}: strict OTLP requires a 32-character non-zero hex `traceId`, got `\{raw}`",
    )
  }
  id
}

///|
fn validate_span_id(
  raw : String,
  strict : Bool,
  path : String,
) -> String raise OtlpParseError {
  let id = normalize_id(raw)
  if id == "" {
    raise InvalidSchema("\{path}: `spanId` must be a non-empty string")
  }
  if is_all_zero_id(id) {
    raise InvalidSchema(
      "\{path}: all-zero `spanId` `\{raw}` is invalid per OTLP",
    )
  }
  if strict && !is_valid_hex_id(id, 16) {
    raise InvalidSchema(
      "\{path}: strict OTLP requires a 16-character non-zero hex `spanId`, got `\{raw}`",
    )
  }
  id
}

///|
fn validate_parent_span_id(
  raw : String,
  strict : Bool,
  path : String,
) -> String raise OtlpParseError {
  let id = normalize_id(raw)
  if id == "" || is_all_zero_id(id) {
    return ""
  }
  if strict && !is_valid_hex_id(id, 16) {
    raise InvalidSchema(
      "\{path}: strict OTLP requires a 16-character hex `parentSpanId`, got `\{raw}`",
    )
  }
  id
}

///|
fn parse_span_object(
  node : Json,
  resource_attrs : Map[String, AttrValue],
  scope_name : String,
  scope_version : String,
  scope_attrs : Map[String, AttrValue],
  strict : Bool,
  path : String,
) -> Span raise OtlpParseError {
  match node {
    Object(obj) => {
      let raw_trace_id = get_opt_string(obj, "traceId", "", path)
      let raw_span_id = get_opt_string(obj, "spanId", "", path)
      let trace_id = validate_trace_id(raw_trace_id, strict, "\{path}.traceId")
      let span_id = validate_span_id(raw_span_id, strict, "\{path}.spanId")
      let raw_parent = get_opt_string(obj, "parentSpanId", "", path)
      let parent_span_id = validate_parent_span_id(
        raw_parent,
        strict,
        "\{path}.parentSpanId",
      )
      let name = get_opt_string(obj, "name", "", path)
      let kind = parse_kind(obj.get("kind"), "\{path}.kind")
      let start_ns = parse_int64_field(
        obj.get("startTimeUnixNano"),
        "\{path}.startTimeUnixNano",
      )
      let end_ns = parse_int64_field(
        obj.get("endTimeUnixNano"),
        "\{path}.endTimeUnixNano",
      )
      let (status, status_message) = parse_status(
        obj.get("status"),
        "\{path}.status",
      )
      let span_attrs = match obj.get("attributes") {
        Some(a) => parse_attributes(a, "\{path}.attributes")
        None => Map([])
      }
      // Allow inline `resourceAttributes` in simplified flat format
      match obj.get("resourceAttributes") {
        Some(ra) => {
          let extra = parse_attributes(ra, "\{path}.resourceAttributes")
          extra.each(fn(k, v) { resource_attrs[k] = v })
        }
        None => ()
      }
      let events = parse_events(obj.get("events"), "\{path}.events")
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
        instrumentation_attrs=scope_attrs,
        events~,
        links~,
      )
    }
    _ => raise InvalidSchema("\{path}: each span entry must be a JSON object")
  }
}

///|
fn parse_attributes(
  node : Json,
  path : String,
) -> Map[String, AttrValue] raise OtlpParseError {
  let map : Map[String, AttrValue] = Map([])
  match node {
    Array(items) =>
      for i = 0; i < items.length(); i = i + 1 {
        let item_path = "\{path}[\{i}]"
        match items[i] {
          Object(kv) => {
            let key = get_opt_string(kv, "key", "", item_path)
            if key != "" {
              match kv.get("value") {
                Some(v) => map[key] = parse_any_value(v, "\{item_path}.value")
                None => map[key] = Nil
              }
            }
          }
          _ =>
            raise InvalidSchema(
              "\{item_path}: attribute item must be a JSON object",
            )
        }
      }
    Object(obj) =>
      // Also support flat `{ "http.method": "GET", "http.status_code": 200 }` maps
      obj.each(fn(k, v) { map[k] = parse_plain_json_value(v) })
    Null => ()
    _ =>
      raise InvalidSchema(
        "\{path}: attributes must be an OTLP KeyValue array or a JSON object",
      )
  }
  map
}

///|
fn parse_exact_int64_json(
  node : Json,
  path : String,
) -> Int64 raise OtlpParseError {
  match node {
    String(s) =>
      @string.parse_int64(s) catch {
        _ => raise InvalidSchema("\{path}: invalid int64 string `\{s}`")
      }
    Number(n, repr~) =>
      match repr {
        Some(r) =>
          if r.contains(".") || r.contains("e") || r.contains("E") {
            raise InvalidSchema(
              "\{path}: expected integer int64 value, got `\{r}`",
            )
          } else {
            @string.parse_int64(r) catch {
              _ =>
                raise InvalidSchema(
                  "\{path}: int64 value out of range or malformed `\{r}`",
                )
            }
          }
        None =>
          if n.floor() != n {
            raise InvalidSchema(
              "\{path}: expected integer int64 value, got `\{n}`",
            )
          } else {
            n.to_int64()
          }
      }
    _ => raise InvalidSchema("\{path}: expected int64 number or decimal string")
  }
}

///|
fn parse_any_value(
  node : Json,
  path : String,
) -> AttrValue raise OtlpParseError {
  match node {
    Object(obj) =>
      if obj.contains("stringValue") {
        match obj.get("stringValue") {
          Some(String(s)) => Str(s)
          Some(Null) => Nil
          _ =>
            raise InvalidSchema("\{path}.stringValue: expected a JSON string")
        }
      } else if obj.contains("intValue") {
        match obj.get("intValue") {
          Some(v) => Int(parse_exact_int64_json(v, "\{path}.intValue"))
          None => Nil
        }
      } else if obj.contains("doubleValue") {
        match obj.get("doubleValue") {
          Some(Number(n, ..)) => Float(n)
          Some(String(s)) => {
            let f = @string.parse_double(s) catch {
              _ =>
                raise InvalidSchema(
                  "\{path}.doubleValue: invalid double string `\{s}`",
                )
            }
            Float(f)
          }
          _ =>
            raise InvalidSchema(
              "\{path}.doubleValue: expected a JSON number or numeric string",
            )
        }
      } else if obj.contains("boolValue") {
        match obj.get("boolValue") {
          Some(True) => Bool(true)
          Some(False) => Bool(false)
          _ => raise InvalidSchema("\{path}.boolValue: expected a JSON boolean")
        }
      } else if obj.contains("arrayValue") {
        match obj.get("arrayValue") {
          Some(Object(arr_obj)) =>
            match arr_obj.get("values") {
              Some(Array(vals)) => {
                let parsed : Array[AttrValue] = []
                for i = 0; i < vals.length(); i = i + 1 {
                  parsed.push(
                    parse_any_value(vals[i], "\{path}.arrayValue.values[\{i}]"),
                  )
                }
                Array(parsed)
              }
              Some(Null) | None => Array([])
              _ =>
                raise InvalidSchema(
                  "\{path}.arrayValue.values: expected a JSON array",
                )
            }
          Some(Null) => Array([])
          _ =>
            raise InvalidSchema(
              "\{path}.arrayValue: expected a JSON object with `values`",
            )
        }
      } else if obj.contains("kvlistValue") {
        match obj.get("kvlistValue") {
          Some(Object(kv_obj)) =>
            match kv_obj.get("values") {
              Some(Array(entries)) => {
                let parsed : Array[(String, AttrValue)] = []
                for i = 0; i < entries.length(); i = i + 1 {
                  let ep = "\{path}.kvlistValue.values[\{i}]"
                  match entries[i] {
                    Object(item) => {
                      let k = get_opt_string(item, "key", "", ep)
                      let v = match item.get("value") {
                        Some(raw_v) => parse_any_value(raw_v, "\{ep}.value")
                        None => Nil
                      }
                      parsed.push((k, v))
                    }
                    _ =>
                      raise InvalidSchema(
                        "\{ep}: expected KeyValue JSON object",
                      )
                  }
                }
                KvList(parsed)
              }
              Some(Null) | None => KvList([])
              _ =>
                raise InvalidSchema(
                  "\{path}.kvlistValue.values: expected a JSON array",
                )
            }
          Some(Null) => KvList([])
          _ =>
            raise InvalidSchema(
              "\{path}.kvlistValue: expected a JSON object with `values`",
            )
        }
      } else if obj.contains("bytesValue") {
        match obj.get("bytesValue") {
          Some(String(b64)) => Bytes(b64)
          Some(Null) => Nil
          _ =>
            raise InvalidSchema(
              "\{path}.bytesValue: expected a base64 JSON string",
            )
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
    Array(items) => {
      let out : Array[AttrValue] = []
      for i = 0; i < items.length(); i = i + 1 {
        out.push(parse_plain_json_value(items[i]))
      }
      Array(out)
    }
    Object(obj) => {
      let keys : Array[String] = []
      obj.each(fn(k, _) { keys.push(k) })
      keys.sort()
      let pairs : Array[(String, AttrValue)] = []
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        match obj.get(k) {
          Some(v) => pairs.push((k, parse_plain_json_value(v)))
          None => ()
        }
      }
      KvList(pairs)
    }
  }
}

///|
fn parse_kind(node : Json?, path : String) -> SpanKind raise OtlpParseError {
  match node {
    None | Some(Null) => Internal
    Some(Number(n, repr~)) => {
      let code = match repr {
        Some(r) =>
          @string.parse_int(r) catch {
            _ => raise InvalidSchema("\{path}: invalid span kind `\{r}`")
          }
        None =>
          if n.floor() != n {
            raise InvalidSchema("\{path}: invalid span kind `\{n}`")
          } else {
            n.to_int()
          }
      }
      if code < 0 || code > 5 {
        raise InvalidSchema(
          "\{path}: span kind code `\{code}` out of range [0, 5]",
        )
      }
      SpanKind::from_otlp_int(code)
    }
    Some(String(s)) =>
      match SpanKind::from_str(s) {
        Some(k) => k
        None => raise InvalidSchema("\{path}: unknown span kind `\{s}`")
      }
    _ =>
      raise InvalidSchema("\{path}: expected span kind integer or enum string")
  }
}

///|
fn parse_status(
  node : Json?,
  path : String,
) -> (SpanStatus, String) raise OtlpParseError {
  match node {
    None | Some(Null) => (Unset, "")
    Some(Object(st)) => {
      let code = match st.get("code") {
        None | Some(Null) => Unset
        Some(Number(n, repr~)) => {
          let c = match repr {
            Some(r) =>
              @string.parse_int(r) catch {
                _ =>
                  raise InvalidSchema(
                    "\{path}.code: invalid status code `\{r}`",
                  )
              }
            None =>
              if n.floor() != n {
                raise InvalidSchema("\{path}.code: invalid status code `\{n}`")
              } else {
                n.to_int()
              }
          }
          if c < 0 || c > 2 {
            raise InvalidSchema(
              "\{path}.code: status code `\{c}` out of range [0, 2]",
            )
          }
          SpanStatus::from_otlp_int(c)
        }
        Some(String(s)) =>
          match SpanStatus::from_str(s) {
            Some(c) => c
            None =>
              raise InvalidSchema("\{path}.code: unknown status code `\{s}`")
          }
        _ =>
          raise InvalidSchema(
            "\{path}.code: expected status code integer or enum string",
          )
      }
      let message = get_opt_string(st, "message", "", path)
      (code, message)
    }
    Some(String(s)) =>
      match SpanStatus::from_str(s) {
        Some(c) => (c, "")
        None => raise InvalidSchema("\{path}: unknown status `\{s}`")
      }
    _ => raise InvalidSchema("\{path}: expected status object or enum string")
  }
}

///|
fn parse_events(
  node : Json?,
  path : String,
) -> Array[SpanEvent] raise OtlpParseError {
  let out : Array[SpanEvent] = []
  match node {
    None | Some(Null) => ()
    Some(Array(items)) =>
      for i = 0; i < items.length(); i = i + 1 {
        let ep = "\{path}[\{i}]"
        match items[i] {
          Object(ev) => {
            let name = get_opt_string(ev, "name", "", ep)
            let time_unix_nano = parse_int64_field(
              ev.get("timeUnixNano"),
              "\{ep}.timeUnixNano",
            )
            let attributes = match ev.get("attributes") {
              Some(a) => parse_attributes(a, "\{ep}.attributes")
              None => Map([])
            }
            out.push({ name, time_unix_nano, attributes, })
          }
          _ => raise InvalidSchema("\{ep}: event entry must be a JSON object")
        }
      }
    _ => raise InvalidSchema("\{path}: `events` must be a JSON array")
  }
  out
}

///|
fn parse_links(
  node : Json?,
  strict : Bool,
  path : String,
) -> Array[SpanLink] raise OtlpParseError {
  let out : Array[SpanLink] = []
  match node {
    None | Some(Null) => ()
    Some(Array(items)) =>
      for i = 0; i < items.length(); i = i + 1 {
        let lp = "\{path}[\{i}]"
        match items[i] {
          Object(lk) => {
            let raw_tid = get_opt_string(lk, "traceId", "", lp)
            let raw_sid = get_opt_string(lk, "spanId", "", lp)
            let trace_id = if raw_tid == "" {
              ""
            } else {
              validate_trace_id(raw_tid, strict, "\{lp}.traceId")
            }
            let span_id = if raw_sid == "" {
              ""
            } else {
              validate_span_id(raw_sid, strict, "\{lp}.spanId")
            }
            let attributes = match lk.get("attributes") {
              Some(a) => parse_attributes(a, "\{lp}.attributes")
              None => Map([])
            }
            out.push({ trace_id, span_id, attributes, })
          }
          _ => raise InvalidSchema("\{lp}: link entry must be a JSON object")
        }
      }
    _ => raise InvalidSchema("\{path}: `links` must be a JSON array")
  }
  out
}

///|
fn parse_int64_field(node : Json?, path : String) -> Int64 raise OtlpParseError {
  match node {
    None | Some(Null) => 0L
    Some(v) => parse_exact_int64_json(v, path)
  }
}

///|
fn get_opt_string(
  obj : Map[String, Json],
  key : String,
  default : String,
  path : String,
) -> String raise OtlpParseError {
  match obj.get(key) {
    None | Some(Null) => default
    Some(String(s)) => s
    _ => raise InvalidSchema("\{path}.\{key}: expected a JSON string")
  }
}

///|
fn clone_attr_map(src : Map[String, AttrValue]) -> Map[String, AttrValue] {
  let out : Map[String, AttrValue] = Map([])
  src.each(fn(k, v) { out[k] = v })
  out
}
