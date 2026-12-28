///|
/// Tempo 2.9.x semantic conformance, formatter round-trip invariants, OTLP data
/// fidelity, and unified pipeline regression suite.

///|
test "tempo 2.9: chained structural query rejects non-existent sibling edge" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  // payment.charge and jwt.verify are siblings under api-gateway; there is NO payment -> jwt edge.
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"api-gateway\" } > { name = \"payment.charge\" } > { name = \"jwt.verify\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected empty TraceResults")
  }
}

///|
test "tempo 2.9: standard >> returns RHS only and count() = 1 matches; &>> returns both sides" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && status = error } | count() = 1",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-checkout-502")
      assert_eq(r[0].matched_span_ids, ["db-01"])
    }
    _ => fail("Expected 1 trace with [db-01]")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"api-gateway\" } &>> { span.db.system = \"postgresql\" && status = error } | count() = 2",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-checkout-502")
      assert_eq(r[0].matched_span_ids, ["gw-01", "db-01"])
    }
    _ => fail("Expected 1 trace with [gw-01, db-01]")
  }
}

///|
test "tempo 2.9: negated structural !>> returns RHS span not descended from LHS" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="tr-sib",
      span_id="a",
      name="root",
      start_time_unix_nano=0L,
      end_time_unix_nano=100L,
      resource_attrs={ "service.name": Str("root-svc") },
    ),
    @model.Span::new(
      trace_id="tr-sib",
      span_id="b",
      parent_span_id="a",
      name="b",
      start_time_unix_nano=10L,
      end_time_unix_nano=40L,
      resource_attrs={ "service.name": Str("svc-b") },
    ),
    @model.Span::new(
      trace_id="tr-sib",
      span_id="c",
      parent_span_id="a",
      name="c",
      start_time_unix_nano=50L,
      end_time_unix_nano=90L,
      resource_attrs={ "service.name": Str("svc-c") },
    ),
  ])
  // b and c share parent a; c is NOT a descendant of b, so `{name="b"} !>> {name="c"}` returns [c]
  match @moontraceql.execute(store, "{ name = \"b\" } !>> { name = \"c\" }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["c"])
    }
    _ => fail("Expected RHS [c]")
  }
  // `{ status = error } !<< { resource.service.name = "api-gateway" }` finds healthy gateway spans
  let ext = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match
    @moontraceql.execute(
      ext, "{ status = error } !<< { resource.service.name = \"api-gateway\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-checkout-200")
      assert_eq(r[0].matched_span_ids, ["gw-02"])
    }
    _ => fail("Expected tr-checkout-200 [gw-200]")
  }
}

///|
test "tempo 2.9: full-string regex =~ requires explicit .* for substring matching" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match
    @moontraceql.execute(store, "{ resource.service.name =~ \"gateway\" }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 matches for unanchored substring pattern")
  }
  match
    @moontraceql.execute(store, "{ resource.service.name =~ \".*gateway.*\" }") {
    TraceResults(r) => assert_eq(r.length(), 2)
    _ => fail("Expected 2 matches for .*gateway.*")
  }
}

///|
test "tempo 2.9: span:* and trace:* scoped intrinsics map identically to bare intrinsics" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match
    @moontraceql.execute(
      store, "{ span:status = error && span:duration > 100ms && trace:duration > 500ms && trace:rootService = \"api-gateway\" && span:id = \"db-01\" && trace:id = \"tr-checkout-502\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["db-01"])
    }
    _ => fail("Expected exact match on scoped intrinsics")
  }
}

///|
test "tempo 2.9: multi-quantile quantile_over_time(span:duration, 0.5, 0.95)" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"payment-svc\" } | quantile_over_time(span:duration, 0.5, 0.95)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_eq(m.series[0].labels, [("quantile", "0.5")])
      assert_eq(m.series[1].labels, [("quantile", "0.95")])
      assert_true(m.series[0].value is Some(_))
      assert_true(m.series[1].value is Some(_))
      assert_true(m.series[1].value.unwrap() >= m.series[0].value.unwrap())
    }
    _ => fail("Expected MetricResults with 2 quantile series")
  }
}

///|
test "metrics: missing attribute separates matched_span_count from sample_count and yields None" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  match @moontraceql.execute(store, "{} | avg_over_time(span.does_not_exist)") {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      assert_eq(m.series[0].value, None)
      assert_eq(m.series[0].sample_count, 0)
      assert_eq(m.series[0].matched_span_count, 21)
      assert_true(m.series[0].formatted_value.contains("N/A"))
    }
    _ => fail("Expected MetricResults")
  }
}

///|
test "metrics: group-by label key encoding prevents delimiter collision" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="tr-col",
      span_id="s1",
      name="op1",
      start_time_unix_nano=0L,
      end_time_unix_nano=100L,
      span_attrs={ "foo": Str("a|span.bar=b"), "bar": Str("c") },
    ),
    @model.Span::new(
      trace_id="tr-col",
      span_id="s2",
      name="op2",
      start_time_unix_nano=0L,
      end_time_unix_nano=100L,
      span_attrs={ "foo": Str("a"), "bar": Str("b|span.bar=c") },
    ),
  ])
  match
    @moontraceql.execute(
      store, "{} | count_over_time() by (span.foo, span.bar)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_eq(m.series[0].value, Some(1.0))
      assert_eq(m.series[1].value, Some(1.0))
    }
    _ => fail("Expected 2 distinct groups of 1")
  }
}

///|
test "formatter invariants: lossless duration and right-associative ^ parentheses" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let queries = [
    "{ duration > 619999us }", "{ (2 ^ 3) ^ 2 = 64 }", "{ 2 ^ 3 ^ 2 = 512 }", "{ resource.service.name = \"api-gateway\" } &>> { span:status = error }",
    "{ span:status = error } !<< { resource.service.name = \"api-gateway\" }", "{} | quantile_over_time(span:duration, 0.5, 0.95) by (resource.service.name)",
  ]
  for i = 0; i < queries.length(); i = i + 1 {
    let orig = queries[i]
    let formatted = @moontraceql.format_query(orig)
    let formatted_twice = @moontraceql.format_query(formatted)
    assert_eq(formatted, formatted_twice)
    let out1 = @moontraceql.execute(store, orig)
    let out2 = @moontraceql.execute(store, formatted)
    assert_eq(out1, out2)
  }
  // Exact concrete checks from audit counterexamples:
  assert_eq(
    @moontraceql.format_query("{ duration > 619999us }"),
    "{ duration > 619999us }",
  )
  assert_eq(
    @moontraceql.format_query("{ (2 ^ 3) ^ 2 = 64 }"),
    "{ (2 ^ 3) ^ 2 = 64 }",
  )
  match @moontraceql.execute(store, "{ duration > 619999us }") {
    TraceResults(r) => {
      let mut total = 0
      for j = 0; j < r.length(); j = j + 1 {
        total = total + r[j].matched_span_ids.length()
      }
      assert_eq(total, 4)
    }
    _ => fail("Expected TraceResults")
  }
  match @moontraceql.execute(store, "{ (2 ^ 3) ^ 2 = 64 }") {
    TraceResults(r) => {
      let mut total = 0
      for j = 0; j < r.length(); j = j + 1 {
        total = total + r[j].matched_span_ids.length()
      }
      assert_eq(total, 21)
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "otlp fidelity: case-insensitive IDs, all-zero rejection, strict hex mode, int64 precision, structured AnyValue" {
  // 1. Mixed-case hex traceId/spanId/parentSpanId normalize and link cleanly
  let mixed =
    #|{
    #|  "resourceSpans": [{
    #|    "resource": { "attributes": [{ "key": "service.name", "value": { "stringValue": "edge" } }] },
    #|    "scopeSpans": [{
    #|      "spans": [
    #|        {
    #|          "traceId": "4BF92F3577B34DA6A3CE929D0E0E4736",
    #|          "spanId": "00F067AA0BA902B7",
    #|          "name": "root",
    #|          "startTimeUnixNano": "1735372800000000000",
    #|          "endTimeUnixNano": "1735372800200000000",
    #|          "attributes": [
    #|            { "key": "big.num", "value": { "intValue": 9007199254740993 } },
    #|            { "key": "tags", "value": { "arrayValue": { "values": [{ "stringValue": "a" }, { "intValue": "2" }] } } },
    #|            { "key": "meta", "value": { "kvlistValue": { "values": [{ "key": "env", "value": { "stringValue": "prod" } }] } } },
    #|            { "key": "raw", "value": { "bytesValue": "aGVsbG8=" } }
    #|          ],
    #|          "unknownFutureField": { "ignored": true }
    #|        },
    #|        {
    #|          "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
    #|          "spanId": "b7ad6b7169203331",
    #|          "parentSpanId": "00f067aa0ba902b7",
    #|          "name": "child",
    #|          "startTimeUnixNano": "1735372800050000000",
    #|          "endTimeUnixNano": "1735372800150000000"
    #|        }
    #|      ]
    #|    }]
    #|  }]
    #|}
  let store = @moontraceql.parse_otlp_json(mixed, strict=true)
  assert_eq(store.trace_count(), 1)
  assert_eq(store.span_count(), 2)
  let tr = store.get_trace("4BF92F3577B34DA6A3CE929D0E0E4736").unwrap()
  assert_true(tr.spans[0].is_parent_of(tr.spans[1]))
  assert_eq(tr.spans[0].span_attrs.get("big.num"), Some(Int(9007199254740993L)))
  assert_eq(
    tr.spans[0].span_attrs.get("tags"),
    Some(Array([Str("a"), Int(2L)])),
  )
  assert_eq(
    tr.spans[0].span_attrs.get("meta"),
    Some(KvList([("env", Str("prod"))])),
  )
  assert_eq(tr.spans[0].span_attrs.get("raw"), Some(Bytes("aGVsbG8=")))

  // Exact Int64 query comparison AND lossless string JSON export for > 2^53-1
  match
    @moontraceql.execute(
      store, "{ span.big.num = 9007199254740993 } | select(span.big.num)",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      let exported = @moontraceql.eval_output_to_json(TraceResults(r)).stringify()
      assert_true(exported.contains("\"9007199254740993\""))
    }
    _ => fail("Expected exact int64 match")
  }

  // 2. All-zero traceId rejected even in lenient mode
  let zero_id =
    #|{"spans":[{"traceId":"00000000000000000000000000000000","spanId":"00f067aa0ba902b7","name":"x","startTimeUnixNano":0,"endTimeUnixNano":10}]}
  let r_zero : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @moontraceql.parse_otlp_json(zero_id),
  ) catch {
    e => Err(e)
  }
  assert_true(r_zero is Err(InvalidSchema(_)))

  // 3. Strict mode rejects short non-hex demo IDs
  let r_short : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @moontraceql.parse_otlp_auto(
      @moontraceql.extended_otlp_ndjson_dataset(),
      strict=true,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(r_short is Err(InvalidSchema(_)))

  // 4. Malformed intValue and timestamp raise InvalidSchema with field path instead of defaulting to 0
  let bad_int =
    #|{"resourceSpans":[{"scopeSpans":[{"spans":[{"traceId":"t1","spanId":"s1","name":"op","startTimeUnixNano":"not-a-ts","endTimeUnixNano":"100"}]}]}]}
  let r_ts : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @moontraceql.parse_otlp_json(bad_int),
  ) catch {
    e => Err(e)
  }
  match r_ts {
    Err(InvalidSchema(msg)) => assert_true(msg.contains("startTimeUnixNano"))
    _ => fail("Expected InvalidSchema with field path for malformed timestamp")
  }

  let bad_attr =
    #|{"resourceSpans":[{"scopeSpans":[{"spans":[{"traceId":"t1","spanId":"s1","name":"op","startTimeUnixNano":"0","endTimeUnixNano":"100","attributes":[{"key":"k","value":{"intValue":"abc"}}]}]}]}]}
  let r_attr : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @moontraceql.parse_otlp_json(bad_attr),
  ) catch {
    e => Err(e)
  }
  match r_attr {
    Err(InvalidSchema(msg)) => assert_true(msg.contains("intValue"))
    _ => fail("Expected InvalidSchema with field path for malformed intValue")
  }
}

///|
test "unified pipeline validation rejects E003, E004, E005 in library execute()" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let r1 : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(store, "{} | rate() | count() > 999"),
  ) catch {
    e => Err(e)
  }
  assert_true(r1 is Err(ValidationFailure(_)))

  let r2 : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(store, "{} | quantile_over_time(duration, 1.3)"),
  ) catch {
    e => Err(e)
  }
  assert_true(r2 is Err(ValidationFailure(_)))

  let r3 : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(store, "{ duration > \"slow\" }"),
  ) catch {
    e => Err(e)
  }
  assert_true(r3 is Err(ValidationFailure(_)))

  // Defense-in-depth: execute_unchecked still blocks post-metrics and bad quantile at engine level
  let r4 : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute_unchecked(store, "{} | rate() | count() > 999"),
  ) catch {
    e => Err(e)
  }
  assert_true(r4 is Err(EvalFailure(InvalidQuery(_))))
}

///|
test "critical path reports multi-root unattributed duration and data quality notes" {
  let tr = @model.Trace::from_spans("multi-root", [
    @model.Span::new(
      trace_id="multi-root",
      span_id="r1",
      name="root-1",
      start_time_unix_nano=1_000_000_000L,
      end_time_unix_nano=2_000_000_000L,
      resource_attrs={ "service.name": Str("svc-a") },
    ),
    @model.Span::new(
      trace_id="multi-root",
      span_id="r2",
      name="root-2",
      start_time_unix_nano=2_100_000_000L,
      end_time_unix_nano=4_000_000_000L,
      resource_attrs={ "service.name": Str("svc-b") },
    ),
  ])
  let cp = @moontraceql.critical_path(tr)
  assert_eq(cp.root_count, 2)
  assert_eq(cp.total_duration_ns, 3_000_000_000L)
  assert_eq(cp.attributed_duration_ns, 1_000_000_000L)
  assert_eq(cp.unattributed_duration_ns, 2_000_000_000L)
  assert_true(cp.data_quality_notes.length() >= 1)
}

///|
test "wide star-tree structural join scales linearly and returns empty set" {
  let store = build_star_tree_store(4096)
  match
    @moontraceql.execute(store, "{ name = \"leaf\" } >> { name = \"leaf\" }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected empty TraceResults")
  }
  match
    @moontraceql.execute(store, "{ name = \"root\" } > { name = \"leaf\" }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids.length(), 4096)
    }
    _ => fail("Expected 4096 matched leaves")
  }
}

///|
test "regex compilation enforces pattern length and group nesting depth bounds" {
  let deep = String::make(70, '(') + "a" + String::make(70, ')')
  let r_depth : Result[@regex.Regex, @regex.RegexError] = Ok(
    @regex.Regex::compile(deep),
  ) catch {
    e => Err(e)
  }
  assert_true(r_depth is Err(_))

  let huge = String::make(5000, 'a')
  let r_len : Result[@regex.Regex, @regex.RegexError] = Ok(
    @regex.Regex::compile(huge),
  ) catch {
    e => Err(e)
  }
  assert_true(r_len is Err(_))
}
