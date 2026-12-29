///|
/// Targeted branch-coverage tests closing real uncovered edge cases audited with
/// `moon coverage analyze` across OTLP decoding, parser/formatter, regex NFA,
/// linter, evaluator, diagnostics, and range-metrics facade helpers.

///|
test "coverage: OTLP schema error paths for malformed fields, kinds, statuses, events, and links" {
  let bad_payloads : Array[(String, String)] = [
    ("123", "OTLP root"),
    ("{\"resourceSpans\": 42}", "resourceSpans"),
    ("{\"resourceSpans\": [123]}", "resourceSpans"),
    ("{\"resourceSpans\": [{\"resource\": 123}]}", "resource"),
    ("{\"resourceSpans\": [{\"scopeSpans\": 123}]}", "scopeSpans"),
    ("{\"resourceSpans\": [{\"scopeSpans\": [123]}]}", "scopeSpans"),
    ("{\"resourceSpans\": [{\"scopeSpans\": [{\"scope\": 123}]}]}", "scope"),
    ("{\"resourceSpans\": [{\"scopeSpans\": [{\"spans\": 123}]}]}", "spans"),
    ("{\"spans\": [123]}", "span entry"),
    ("{\"spans\": [{\"traceId\": \"\", \"spanId\": \"s1\"}]}", "traceId"),
    ("{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"\"}]}", "spanId"),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"0000000000000000\"}]}", "all-zero",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"kind\": 99}]}", "out of range",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"kind\": \"BOGUS\"}]}",
      "unknown span kind",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"kind\": true}]}",
      "span kind",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"status\": {\"code\": 9}}]}",
      "status code",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"status\": {\"code\": \"BAD\"}}]}",
      "unknown status",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"status\": 123}]}",
      "status",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": 123}]}",
      "attributes",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [123]}]}",
      "attribute item",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"stringValue\": 9}}]}]}",
      "stringValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"intValue\": 1.5}}]}]}",
      "intValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"doubleValue\": \"nan_bad\"}}]}]}",
      "doubleValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"boolValue\": \"yes\"}}]}]}",
      "boolValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"arrayValue\": 5}}]}]}",
      "arrayValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"kvlistValue\": {\"values\": [1]}}}]}]}",
      "kvlistValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"attributes\": [{\"key\": \"a\", \"value\": {\"bytesValue\": 9}}]}]}",
      "bytesValue",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"events\": 123}]}",
      "events",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"events\": [123]}]}",
      "event entry",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"links\": 123}]}",
      "links",
    ),
    (
      "{\"spans\": [{\"traceId\": \"t1\", \"spanId\": \"s1\", \"links\": [123]}]}",
      "link entry",
    ),
  ]
  for i = 0; i < bad_payloads.length(); i = i + 1 {
    let (payload, expected_sub) = bad_payloads[i]
    let res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
      @moontraceql.parse_otlp_json(payload),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(InvalidSchema(msg)) =>
        assert_true(msg.to_lower().contains(expected_sub.to_lower()))
      _ => fail("Expected InvalidSchema containing `\{expected_sub}` for #\{i}")
    }
  }

  // Strict mode checks for bad spanId and parentSpanId
  let bad_strict_parent =
    #|{"spans":[{"traceId":"4bf92f3577b34da6a3ce929d0e0e4736","spanId":"00f067aa0ba902b7","parentSpanId":"short","name":"x"}]}
  let r_sp : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @moontraceql.parse_otlp_json(bad_strict_parent, strict=true),
  ) catch {
    e => Err(e)
  }
  assert_true(r_sp is Err(InvalidSchema(_)))

  // Valid scope attributes, null fields, empty arrayValue/kvlistValue, and doubleValue string
  let rich_otlp =
    #|{
    #|  "resourceSpans": [{
    #|    "resource": null,
    #|    "scopeSpans": [{
    #|      "scope": { "name": "s", "version": "1.0", "attributes": [{"key": "lib.tier", "value": {"stringValue": "core"}}] },
    #|      "spans": [{
    #|        "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
    #|        "spanId": "00f067aa0ba902b7",
    #|        "parentSpanId": "0000000000000000",
    #|        "name": "op",
    #|        "kind": "SPAN_KIND_PRODUCER",
    #|        "status": "STATUS_CODE_UNSET",
    #|        "attributes": [
    #|          {"key": "dbl", "value": {"doubleValue": "3.25"}},
    #|          {"key": "arr_empty", "value": {"arrayValue": {}}},
    #|          {"key": "kv_empty", "value": {"kvlistValue": {}}},
    #|          {"key": "unset_val"}
    #|        ],
    #|        "events": null,
    #|        "links": null
    #|      }]
    #|    }]
    #|  }]
    #|}
  let st = @moontraceql.parse_otlp_json(rich_otlp, strict=true)
  let sp = st.traces[0].spans[0]
  assert_eq(sp.parent_span_id, "")
  assert_eq(sp.kind, Producer)
  assert_eq(sp.status, Unset)
  assert_eq(sp.span_attrs.get("dbl"), Some(Float(3.25)))
  assert_eq(sp.span_attrs.get("arr_empty"), Some(Array([])))
  assert_eq(sp.span_attrs.get("kv_empty"), Some(KvList([])))
  assert_eq(sp.span_attrs.get("unset_val"), Some(Nil))
  assert_eq(sp.instrumentation_attrs.get("lib.tier"), Some(Str("core")))
}

///|
test "coverage: formatter and parser all operators, intrinsics, escapes, and error diagnostics" {
  let all_forms = [
    "{ span:id = \"a\" || trace:id = \"b\" }", "{ parent..custom = \"x\" && span.\"k-1\" !~ \"y\" }",
    "{ status = unset && kind = client } << { kind = internal } !> { kind = producer } !< { kind = consumer } &> { kind = unspecified } &<< { name = \"r\" } &< { name = \"p\" } &~ { name = \"s\" }",
    "{ name = \"a\\rb\\tc\" && span.flag = true } | min(span.delta) > -5.5", "{ span.lat != nil } | avg(duration) >= -10ms",
    "{} | count() = 0",
  ]
  for i = 0; i < all_forms.length(); i = i + 1 {
    let f1 = @moontraceql.format_query(all_forms[i])
    let f2 = @moontraceql.format_query(f1)
    assert_eq(f1, f2)
  }

  // Verify LexFailure and SyntaxError Show formatting paths
  let bad_queries = [
    "{ name = \"unterminated", "/* unclosed comment", "{ name = \"bad\\q\" }", "{ span. = 1 }",
    "{ parent.123 = 1 }", "{ 1 + }", "{} | count() > ?",
  ]
  for i = 0; i < bad_queries.length(); i = i + 1 {
    let r : Result[@ast.Query, @parser.ParseError] = Ok(
      @moontraceql.parse_query(bad_queries[i]),
    ) catch {
      e => Err(e)
    }
    match r {
      Err(err) => assert_true(Show::to_string(err).contains("error[line"))
      Ok(_) => fail("Expected ParseError for `\{bad_queries[i]}`")
    }
  }
}

///|
test "coverage: regex NFA character classes, inline flags, lazy quantifiers, and invalid patterns" {
  let re_cls = @regex.Regex::compile("\\D+\\W\\S\\n\\r\\t")
  assert_eq(re_cls.pattern(), "\\D+\\W\\S\\n\\r\\t")
  assert_true(re_cls.is_full_match("ab-X\n\r\t"))
  assert_true(!re_cls.is_full_match("12-X\n\r\t"))

  let re_ci = @regex.Regex::compile("(?:(?i:ab))c")
  assert_true(re_ci.is_full_match("ABc"))
  assert_true(!re_ci.is_full_match("ABC"))

  let re_lazy = @regex.Regex::compile("a*?b+?c??d{1,2}?[a-]")
  assert_true(re_lazy.is_full_match("bbdd-"))

  let invalid_pats = [
    "a{2000}", "a{5,2}", "(?x)a", "(?i!)", "a)", "abc\\", "[z-a]", "[abc", "(abc",
  ]
  for i = 0; i < invalid_pats.length(); i = i + 1 {
    let res : Result[@regex.Regex, @regex.RegexError] = Ok(
      @regex.Regex::compile(invalid_pats[i]),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(e) => assert_true(Show::to_string(e).contains("Invalid regex"))
      Ok(_) => fail("Expected RegexError for `\{invalid_pats[i]}`")
    }
  }
}

///|
test "coverage: evaluator multi-values, string/bool/float ops, clock-skew diagnostics, and range facade" {
  let store = @model.TraceStore::new()
  // Trace with orphan span, clock-skewed child, events, links, bool/float attrs
  store.add_spans([
    @model.Span::new(
      trace_id="tr-cov",
      span_id="r1",
      name="alpha",
      start_time_unix_nano=1_000_000_000L,
      end_time_unix_nano=1_500_000_000L,
      status=Ok,
      span_attrs={ "ok_flag": Bool(true), "ratio": Float(2.5) },
      resource_attrs={ "service.name": Str("svc-a") },
      instrumentation_name="otel-cov",
      instrumentation_version="3.0.0",
      events=[
        {
          name: "tick",
          time_unix_nano: 1_100_000_000L,
          attributes: { "step": Int(1L) },
        },
      ],
      links=[
        {
          trace_id: "upstream-1",
          span_id: "up-sp-1",
          attributes: { "topic": Str("jobs") },
        },
      ],
    ),
    @model.Span::new(
      trace_id="tr-cov",
      span_id="c1",
      parent_span_id="r1",
      name="beta",
      // Starts before parent (clock skew) and ends after parent
      start_time_unix_nano=900_000_000L,
      end_time_unix_nano=1_600_000_000L,
      status=Ok,
      span_attrs={ "ok_flag": Bool(false), "ratio": Float(1.5) },
      resource_attrs={ "service.name": Str("svc-b") },
    ),
    @model.Span::new(
      trace_id="tr-cov",
      span_id="orp1",
      parent_span_id="missing-parent",
      name="gamma",
      start_time_unix_nano=1_700_000_000L,
      end_time_unix_nano=1_700_000_000L, // zero duration
      status=Ok,
      resource_attrs={ "service.name": Str("svc-c") },
    ),
  ])

  // Exercise event:timeSinceStart, link:spanID, instrumentation.version, bool/float eq, string ordering
  match
    @moontraceql.execute(
      store, "{ event:timeSinceStart = 100ms && link:spanID = \"up-sp-1\" && instrumentation.version = \"3.0.0\" && span.ok_flag = true && span.ratio = 2.5 && name < \"beta\" && !(parent.name != nil) } | select(event:name, event:timeSinceStart, link:traceID, link:spanID, event.step, link.topic)",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["r1"])
    }
    _ => fail("Expected r1 match")
  }

  // Float metric aggregation
  match @moontraceql.execute(store, "{} | avg_over_time(span.ratio)") {
    MetricResults(m) => {
      assert_eq(m.series[0].value, Some(2.0))
      assert_eq(m.series[0].sample_count, 2)
      assert_eq(m.series[0].matched_span_count, 3)
    }
    _ => fail("Expected float avg_over_time = 2.0")
  }

  // Critical path with orphan + clock skew + multi-root + narrow waterfall
  let tr = store.get_trace("tr-cov").unwrap()
  let cp = @moontraceql.critical_path(tr)
  assert_eq(cp.orphan_count, 1)
  assert_true(cp.clock_skew_count >= 1)
  assert_true(cp.data_quality_notes.length() >= 2)
  let cp_txt = @moontraceql.render_critical_path(cp)
  assert_true(cp_txt.contains("Note:"))
  let wf_txt = @moontraceql.render_waterfall(tr, bar_width=12)
  assert_true(wf_txt.contains("tr-cov"))

  // Facade range helpers: parse_duration_ns, execute_range, render_range_metrics, range_metrics_to_json
  let step_ns = @moontraceql.parse_duration_ns("500ms")
  assert_eq(step_ns, 500_000_000L)
  let range_out = @moontraceql.execute_range(
    store,
    "{} | count_over_time() by (resource.service.name)",
    step_ns~,
  )
  assert_true(range_out.bucket_count >= 2)
  let range_txt = @moontraceql.render_range_metrics(range_out)
  assert_true(range_txt.contains("Metric (range):"))
  let range_json = @moontraceql.range_metrics_to_json(range_out).stringify()
  assert_true(range_json.contains("\"mode\":\"range\""))

  // Invalid duration string rejected
  let bad_dur : Result[Int64, @parser.ParseError] = Ok(
    @moontraceql.parse_duration_ns("not-a-dur"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_dur is Err(_))
}
