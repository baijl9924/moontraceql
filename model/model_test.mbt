///|
test "format_duration_ns formats across units" {
  assert_eq(@model.format_duration_ns(0L), "0s")
  assert_eq(@model.format_duration_ns(42L), "42ns")
  assert_eq(@model.format_duration_ns(500_000L), "500us")
  assert_eq(@model.format_duration_ns(250_000_000L), "250ms")
  assert_eq(@model.format_duration_ns(1_500_000_000L), "1.5s")
  assert_eq(@model.format_duration_ns(120_000_000_000L), "2m")
  assert_eq(@model.format_duration_ns(3_600_000_000_000L), "1h")
}

///|
test "trace tree indexing computes euler tour and structural relations" {
  let root = @model.Span::new(
    trace_id="t1",
    span_id="s1",
    name="GET /checkout",
    kind=Server,
    start_time_unix_nano=1_000_000_000L,
    end_time_unix_nano=1_500_000_000L,
    status=Ok,
    resource_attrs={ "service.name": Str("api-gateway") },
  )
  let c1 = @model.Span::new(
    trace_id="t1",
    span_id="s2",
    parent_span_id="s1",
    name="auth.verify",
    kind=Client,
    start_time_unix_nano=1_010_000_000L,
    end_time_unix_nano=1_060_000_000L,
    resource_attrs={ "service.name": Str("auth-svc") },
  )
  let c2 = @model.Span::new(
    trace_id="t1",
    span_id="s3",
    parent_span_id="s1",
    name="payment.charge",
    kind=Client,
    start_time_unix_nano=1_070_000_000L,
    end_time_unix_nano=1_480_000_000L,
    status=Error,
    status_message="gateway timeout",
    resource_attrs={ "service.name": Str("payment-svc") },
  )
  let gc = @model.Span::new(
    trace_id="t1",
    span_id="s4",
    parent_span_id="s3",
    name="SELECT ledger",
    kind=Client,
    start_time_unix_nano=1_100_000_000L,
    end_time_unix_nano=1_450_000_000L,
    resource_attrs={ "service.name": Str("postgres") },
  )
  let trace = @model.Trace::from_spans("t1", [root, c1, c2, gc])
  assert_eq(trace.root_name, "GET /checkout")
  assert_eq(trace.root_service_name, "api-gateway")
  assert_eq(trace.trace_duration_ns, 500_000_000L)
  let r = trace.spans[0]
  let a = trace.spans[1]
  let p = trace.spans[2]
  let db = trace.spans[3]
  assert_eq(r.depth, 0)
  assert_eq(a.depth, 1)
  assert_eq(p.depth, 1)
  assert_eq(db.depth, 2)
  assert_true(r.is_parent_of(a))
  assert_true(r.is_parent_of(p))
  assert_true(!r.is_parent_of(db))
  assert_true(r.is_ancestor_of(db))
  assert_true(db.is_descendant_of(r))
  assert_true(db.is_child_of(p))
  assert_true(a.is_sibling_of(p))
  assert_true(!a.is_sibling_of(db))
  assert_true(!a.is_sibling_of(a))
}

///|
test "parse_otlp_json decodes full OpenTelemetry ExportTraceServiceRequest" {
  let otlp =
    #|{
    #|  "resourceSpans": [
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "checkout-api" } },
    #|          { "key": "deployment.environment", "value": { "stringValue": "prod" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.http", "version": "1.2.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "abc123",
    #|              "spanId": "root1",
    #|              "name": "POST /orders",
    #|              "kind": 2,
    #|              "startTimeUnixNano": "1700000000000000000",
    #|              "endTimeUnixNano": "1700000000350000000",
    #|              "attributes": [
    #|                { "key": "http.method", "value": { "stringValue": "POST" } },
    #|                { "key": "http.status_code", "value": { "intValue": "502" } },
    #|                { "key": "retry.enabled", "value": { "boolValue": true } }
    #|              ],
    #|              "status": { "code": 2, "message": "upstream bad gateway" },
    #|              "events": [
    #|                {
    #|                  "name": "exception",
    #|                  "timeUnixNano": "1700000000340000000",
    #|                  "attributes": [
    #|                    { "key": "exception.type", "value": { "stringValue": "TimeoutError" } }
    #|                  ]
    #|                }
    #|              ],
    #|              "links": [
    #|                { "traceId": "prev999", "spanId": "span888" }
    #|              ]
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    }
    #|  ]
    #|}
  let store = @model.parse_otlp_json(otlp)
  assert_eq(store.trace_count(), 1)
  assert_eq(store.span_count(), 1)
  let trace = store.get_trace("abc123").unwrap()
  assert_eq(trace.root_service_name, "checkout-api")
  assert_eq(trace.trace_duration_ns, 350_000_000L)
  let sp = trace.spans[0]
  assert_eq(sp.kind, Server)
  assert_eq(sp.status, Error)
  assert_eq(sp.status_message, "upstream bad gateway")
  assert_eq(sp.instrumentation_name, "otel.http")
  assert_eq(sp.span_attrs.get("http.status_code"), Some(Int(502L)))
  assert_eq(sp.span_attrs.get("retry.enabled"), Some(Bool(true)))
  assert_eq(sp.events.length(), 1)
  assert_eq(sp.events[0].name, "exception")
  assert_eq(sp.links.length(), 1)
  assert_eq(sp.links[0].trace_id, "prev999")
}

///|
test "parse_otlp_json rejects malformed input" {
  let bad = Ok(@model.parse_otlp_json("{invalid")) catch { e => Err(e) }
  assert_true(bad is Err(_))
  let bad_schema = Ok(@model.parse_otlp_json("{}")) catch { e => Err(e) }
  assert_true(bad_schema is Err(_))
}
