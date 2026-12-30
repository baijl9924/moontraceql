///|
test "resolve_trace_links resolves cross-trace outgoing, incoming, and unresolved external links" {
  let jaeger =
    #|{
    #|  "data": [
    #|    {
    #|      "traceID": "4bf92f3577b34da6a3ce929d0e0e4736",
    #|      "spans": [
    #|        {
    #|          "traceID": "4bf92f3577b34da6a3ce929d0e0e4736",
    #|          "spanID": "a1b2c3d4e5f60001",
    #|          "operationName": "POST /orders",
    #|          "startTime": 1000000,
    #|          "duration": 100000,
    #|          "processID": "p1"
    #|        },
    #|        {
    #|          "traceID": "4bf92f3577b34da6a3ce929d0e0e4736",
    #|          "spanID": "a1b2c3d4e5f60002",
    #|          "operationName": "orders.publish",
    #|          "references": [{ "refType": "CHILD_OF", "traceID": "4bf92f3577b34da6a3ce929d0e0e4736", "spanID": "a1b2c3d4e5f60001" }],
    #|          "startTime": 1020000,
    #|          "duration": 60000,
    #|          "tags": [{ "key": "otel.status_code", "type": "string", "value": "OK" }],
    #|          "processID": "p2"
    #|        }
    #|      ],
    #|      "processes": {
    #|        "p1": { "serviceName": "order-api", "tags": [] },
    #|        "p2": { "serviceName": "kafka-producer", "tags": [] }
    #|      }
    #|    },
    #|    {
    #|      "traceID": "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
    #|      "spans": [
    #|        {
    #|          "traceID": "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
    #|          "spanID": "b1c2d3e4f5a60001",
    #|          "operationName": "orders.consume",
    #|          "references": [
    #|            { "refType": "FOLLOWS_FROM", "traceID": "4BF92F3577B34DA6A3CE929D0E0E4736", "spanID": "A1B2C3D4E5F60002" },
    #|            { "refType": "FOLLOWS_FROM", "traceID": "deadbeef000000000000000000000001", "spanID": "1111222233334444" }
    #|          ],
    #|          "startTime": 1200000,
    #|          "duration": 250000,
    #|          "tags": [{ "key": "error", "type": "bool", "value": true }],
    #|          "processID": "p1"
    #|        }
    #|      ],
    #|      "processes": {
    #|        "p1": { "serviceName": "fulfillment-worker", "tags": [] }
    #|      }
    #|    }
    #|  ]
    #|}
  let store = @model.parse_jaeger_json(jaeger, strict=true)

  // Consumer trace has 2 outgoing links (1 resolved, 1 external unresolved) and 0 incoming
  let cons_report = @engine.resolve_trace_links(
    store, "7A8B9C0D1E2F3A4B5C6D7E8F9A0B1C2D",
  ).unwrap()
  assert_eq(cons_report.outgoing.length(), 2)
  assert_eq(cons_report.resolved_outgoing_count, 1)
  assert_eq(cons_report.unresolved_outgoing_count, 1)
  assert_eq(cons_report.incoming_count, 0)
  assert_true(cons_report.outgoing[0].resolved)
  assert_eq(cons_report.outgoing[0].target_service_name, Some("kafka-producer"))
  assert_eq(cons_report.outgoing[0].target_span_name, Some("orders.publish"))
  assert_eq(cons_report.outgoing[0].target_status, Some(Ok))
  assert_eq(cons_report.outgoing[0].target_duration_ns, Some(60_000_000L))
  assert_true(!cons_report.outgoing[1].resolved)
  assert_eq(cons_report.outgoing[1].target_service_name, None)

  // Producer trace sees 1 incoming link from fulfillment-worker
  let prod_report = @engine.resolve_trace_links(
    store, "4bf92f3577b34da6a3ce929d0e0e4736",
  ).unwrap()
  assert_eq(prod_report.outgoing.length(), 0)
  assert_eq(prod_report.incoming_count, 1)
  assert_eq(prod_report.incoming[0].source_service_name, "fulfillment-worker")
  assert_eq(prod_report.incoming[0].source_span_id, "b1c2d3e4f5a60001")

  // lookup_linked_traces works bidirectionally
  assert_eq(
    @engine.lookup_linked_traces(store, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d"),
    ["4bf92f3577b34da6a3ce929d0e0e4736"],
  )
  assert_eq(
    @engine.lookup_linked_traces(store, "4bf92f3577b34da6a3ce929d0e0e4736"),
    ["7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d"],
  )

  // Missing trace returns None / []
  assert_eq(@engine.resolve_trace_links(store, "nonexistent"), None)
  assert_eq(@engine.lookup_linked_traces(store, "nonexistent"), [])

  // Store-wide link resolution and terminal rendering
  let all = @engine.resolve_all_links(store)
  assert_eq(all.length(), 2)
  let rendered_trace = @engine.render_trace_links(cons_report)
  assert_true(rendered_trace.contains("kafka-producer:orders.publish"))
  assert_true(rendered_trace.contains("unresolved (external)"))
  let rendered_all = @engine.render_all_links(all)
  assert_true(rendered_all.contains("2 total (resolved=1, unresolved=1)"))

  // TraceQL link intrinsics work directly over Jaeger FOLLOWS_FROM links
  let q = @parser.parse(
    "{ link:traceID = \"4bf92f3577b34da6a3ce929d0e0e4736\" && link.jaeger.ref_type = \"FOLLOWS_FROM\" }",
  )
  match @engine.eval(store, q) {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].trace_id, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d")
    }
    _ => fail("expected TraceResults")
  }
}

///|
test "resolve_span_link handles trace-level links without spanId and missing target spanId" {
  let payload =
    #|{
    #|  "spans": [
    #|    { "traceId": "t-up", "spanId": "s-root", "name": "producer", "startTimeUnixNano": 0, "endTimeUnixNano": 50000000, "resourceAttributes": { "service.name": "svc-up" } },
    #|    {
    #|      "traceId": "t-down",
    #|      "spanId": "s-cons",
    #|      "name": "consumer",
    #|      "startTimeUnixNano": 60000000,
    #|      "endTimeUnixNano": 90000000,
    #|      "resourceAttributes": { "service.name": "svc-down" },
    #|      "links": [
    #|        { "traceId": "t-up", "spanId": "" },
    #|        { "traceId": "t-up", "spanId": "missing-span" }
    #|      ]
    #|    }
    #|  ]
    #|}
  let store = @model.parse_otlp_json(payload)
  let rep = @engine.resolve_trace_links(store, "t-down").unwrap()
  assert_eq(rep.resolved_outgoing_count, 1)
  assert_eq(rep.unresolved_outgoing_count, 1)
  assert_eq(rep.outgoing[0].target_span_id, "s-root")
  assert_eq(rep.outgoing[0].target_service_name, Some("svc-up"))
  assert_true(!rep.outgoing[1].resolved)
}
