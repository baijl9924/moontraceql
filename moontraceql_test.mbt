///|
test "end-to-end sample OTLP dataset: microservices structural error query" {
  let res = @moontraceql.query_otlp(
    @moontraceql.sample_otlp_dataset(),
    "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && status = error } | select(resource.service.name, name, duration)",
  )
  match res {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].trace_id, "tr-checkout-502")
      assert_eq(traces[0].matched_span_ids, ["gw-01", "db-01"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "end-to-end sample OTLP dataset: AI agent GenAI MCP tool guardrail query" {
  let res = @moontraceql.query_otlp(
    @moontraceql.sample_otlp_dataset(),
    "{ resource.service.name = \"agent-orchestrator\" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ \"^sql_.*\" && status = error } | select(span.gen_ai.tool.name, statusMessage)",
  )
  match res {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].trace_id, "tr-agent-guardrail")
      assert_eq(traces[0].matched_span_ids, ["ag-root", "ag-tool-1"])
      let rendered = @moontraceql.render_eval_output(res)
      assert_true(rendered.contains("sql_readonly_query"))
      assert_true(rendered.contains("permission denied on table payroll"))
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "end-to-end TraceQL metrics p95 latency and histogram rendering" {
  let store = @moontraceql.parse_otlp_json(@moontraceql.sample_otlp_dataset())
  let p95 = @moontraceql.execute(
    store, "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
  )
  match p95 {
    MetricResults(m) => assert_eq(m.series.length(), 6)
    _ => fail("Expected MetricResults")
  }
  let hist = @moontraceql.execute(
    store, "{ resource.service.name = \"payment-svc\" } | histogram_over_time(duration)",
  )
  let rendered = @moontraceql.render_eval_output(hist)
  assert_true(rendered.contains("2 samples"))
  assert_true(rendered.contains("le<=100ms: 1"))
  assert_true(rendered.contains("le<=+Inf: 2"))
}

///|
test "end-to-end critical path and waterfall rendering on checkout trace" {
  let store = @moontraceql.parse_otlp_json(@moontraceql.sample_otlp_dataset())
  let trace = store.get_trace("tr-checkout-502").unwrap()
  let report = @moontraceql.critical_path(trace)
  assert_eq(report.service_breakdown[0].service_name, "postgres-ledger")
  assert_eq(report.service_breakdown[0].self_time_ns, 440_000_000L)
  let summary = @moontraceql.render_critical_path(report)
  assert_true(summary.contains("postgres-ledger: 440ms"))
  let wf = @moontraceql.render_waterfall(trace, matched_span_ids=["db-01"])
  assert_true(wf.contains("Trace tr-checkout-502"))
  assert_true(wf.contains("postgres-ledger:SELECT"))
}

///|
test "end-to-end format_query and lint_query facade helpers" {
  let formatted = @moontraceql.format_query(
    "{resource.service.name=\"api\"&&duration>250ms}>>{status=error}|count()>=1",
  )
  assert_eq(
    formatted, "{ resource.service.name = \"api\" && duration > 250ms } >> { status = error } | count() >= 1",
  )
  let diags = @moontraceql.lint_query("{ .service.name =~ \".*\" }")
  assert_eq(diags.length(), 2)
}

///|
test "end-to-end flat JSON spans format and Unicode attributes" {
  let flat =
    #|{
    #|  "spans": [
    #|    {
    #|      "traceId": "tr-cn-1",
    #|      "spanId": "sp-1",
    #|      "name": "订单创建",
    #|      "kind": "SPAN_KIND_SERVER",
    #|      "startTimeUnixNano": 1000000000,
    #|      "endTimeUnixNano": 1150000000,
    #|      "status": { "code": "STATUS_CODE_OK" },
    #|      "resourceAttributes": { "service.name": "交易中心" },
    #|      "attributes": { "order.region": "深圳" }
    #|    }
    #|  ]
    #|}
  let res = @moontraceql.query_otlp(
    flat, "{ resource.service.name = \"交易中心\" && span.order.region =~ \"深.*\" && duration = 150ms }",
  )
  match res {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].root_name, "订单创建")
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "end-to-end incremental trace merging across multiple OTLP batches" {
  let j1 =
    #|{
    #|  "spans": [
    #|    { "traceId": "tr-m", "spanId": "r1", "name": "root", "startTimeUnixNano": 0, "endTimeUnixNano": 200000000, "resourceAttributes": { "service.name": "edge" } }
    #|  ]
    #|}
  let j2 =
    #|{
    #|  "spans": [
    #|    { "traceId": "tr-m", "spanId": "c1", "parentSpanId": "r1", "name": "child", "startTimeUnixNano": 20000000, "endTimeUnixNano": 180000000, "status": { "code": 2 }, "resourceAttributes": { "service.name": "core" } }
    #|  ]
    #|}
  let store = @moontraceql.parse_otlp_json(j1)
  let batch2 = @moontraceql.parse_otlp_json(j2)
  store.add_trace(batch2.get_trace("tr-m").unwrap())
  assert_eq(store.trace_count(), 1)
  assert_eq(store.span_count(), 2)
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"edge\" } > { resource.service.name = \"core\" && status = error }",
    ) {
    TraceResults(traces) => assert_eq(traces.length(), 1)
    _ => fail("Expected TraceResults")
  }
}
