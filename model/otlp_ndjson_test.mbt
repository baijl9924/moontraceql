///|
test "parse_otlp_ndjson merges multi-line collector batches and deduplicates spanId" {
  let ndjson =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"edge-gw"}}]},"scopeSpans":[{"spans":[{"traceId":"tr-nd-1","spanId":"s1","name":"GET /items","kind":2,"startTimeUnixNano":"1000000000","endTimeUnixNano":"1300000000","status":{"code":1}}]}]}]}
    #|
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"catalog-svc"}}]},"scopeSpans":[{"spans":[{"traceId":"tr-nd-1","spanId":"s2","parentSpanId":"s1","name":"db.fetch","kind":3,"startTimeUnixNano":"1050000000","endTimeUnixNano":"1250000000","status":{"code":2,"message":"timeout"}}]}]}]}
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"edge-gw"}}]},"scopeSpans":[{"spans":[{"traceId":"tr-nd-1","spanId":"s1","name":"GET /items","kind":2,"startTimeUnixNano":"1000000000","endTimeUnixNano":"1300000000","status":{"code":2,"message":"replayed"}}]}]}]}
  let store = @model.parse_otlp_ndjson(ndjson)
  assert_eq(store.trace_count(), 1)
  // Duplicate spanId `s1` across lines must deduplicate cleanly (latest wins)
  assert_eq(store.span_count(), 2)
  let tr = store.get_trace("tr-nd-1").unwrap()
  assert_eq(tr.spans[0].status, Error)
  assert_eq(tr.spans[0].status_message, "replayed")
  assert_true(tr.spans[0].is_parent_of(tr.spans[1]))
}

///|
test "parse_otlp_auto supports JSON batch array and NDJSON seamlessly" {
  let batch_array =
    #|[
    #|  {"spans":[{"traceId":"t-arr","spanId":"r","name":"root","startTimeUnixNano":0,"endTimeUnixNano":100000000,"resourceAttributes":{"service.name":"web"}}]},
    #|  {"spans":[{"traceId":"t-arr","spanId":"c","parentSpanId":"r","name":"leaf","startTimeUnixNano":10000000,"endTimeUnixNano":80000000,"resourceAttributes":{"service.name":"db"}}]}
    #|]
  let store = @model.parse_otlp_auto(batch_array)
  assert_eq(store.trace_count(), 1)
  assert_eq(store.span_count(), 2)
  let tr = store.get_trace("t-arr").unwrap()
  assert_true(tr.spans[0].is_ancestor_of(tr.spans[1]))

  let nd =
    #|{"spans":[{"traceId":"t-nd","spanId":"r","name":"root","startTimeUnixNano":0,"endTimeUnixNano":50000000,"resourceAttributes":{"service.name":"svc-a"}}]}
    #|{"spans":[{"traceId":"t-nd","spanId":"c","parentSpanId":"r","name":"child","startTimeUnixNano":5000000,"endTimeUnixNano":40000000,"resourceAttributes":{"service.name":"svc-b"}}]}
  let store2 = @model.parse_otlp_auto(nd)
  assert_eq(store2.trace_count(), 1)
  assert_eq(store2.span_count(), 2)
}

///|
test "parse_otlp_ndjson reports exact failing line number" {
  let bad =
    #|{"spans":[{"traceId":"ok","spanId":"1","name":"a","startTimeUnixNano":0,"endTimeUnixNano":10}]}
    #|{not valid json}
  let res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @model.parse_otlp_ndjson(bad),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(InvalidJson(msg)) => assert_true(msg.contains("line 2"))
    _ => fail("Expected InvalidJson with line 2")
  }
}

///|
test "parse_otlp_json isolates per-span resourceAttributes in flat spans array" {
  let flat =
    #|{
    #|  "spans": [
    #|    { "traceId": "t1", "spanId": "s1", "name": "root", "startTimeUnixNano": 0, "endTimeUnixNano": 100, "resourceAttributes": { "service.name": "web" } },
    #|    { "traceId": "t1", "spanId": "s2", "parentSpanId": "s1", "name": "db", "startTimeUnixNano": 10, "endTimeUnixNano": 90, "resourceAttributes": { "service.name": "postgres" } }
    #|  ]
    #|}
  let store = @model.parse_otlp_json(flat)
  let tr = store.get_trace("t1").unwrap()
  assert_eq(tr.spans[0].service_name(), "web")
  assert_eq(tr.spans[1].service_name(), "postgres")
}

///|
test "parse_otlp_auto preserves InvalidSchema error on pretty-printed JSON" {
  let bad_schema =
    #|{
    #|  "wrongKey": []
    #|}
  let res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @model.parse_otlp_auto(bad_schema),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(InvalidSchema(msg)) => assert_true(msg.contains("resourceSpans"))
    _ => fail("Expected InvalidSchema, not InvalidJson fallback")
  }
}
