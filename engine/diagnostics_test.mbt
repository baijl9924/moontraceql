///|
test "compute_critical_path identifies bottleneck service and self-time breakdown" {
  let root = @model.Span::new(
    trace_id="t-cp",
    span_id="r",
    name="POST /checkout",
    kind=Server,
    start_time_unix_nano=0L,
    end_time_unix_nano=500_000_000L, // 500ms total
    resource_attrs={ "service.name": Str("gateway") },
  )
  // Fast parallel span (not blocking end)
  let fast = @model.Span::new(
    trace_id="t-cp",
    span_id="c1",
    parent_span_id="r",
    name="cache.get",
    start_time_unix_nano=10_000_000L,
    end_time_unix_nano=60_000_000L, // 50ms
    resource_attrs={ "service.name": Str("redis") },
  )
  // Dominant slow span
  let slow = @model.Span::new(
    trace_id="t-cp",
    span_id="c2",
    parent_span_id="r",
    name="payment.charge",
    start_time_unix_nano=70_000_000L,
    end_time_unix_nano=470_000_000L, // 400ms
    status=Error,
    resource_attrs={ "service.name": Str("payment-svc") },
  )
  let db = @model.Span::new(
    trace_id="t-cp",
    span_id="c3",
    parent_span_id="c2",
    name="SELECT accounts",
    start_time_unix_nano=100_000_000L,
    end_time_unix_nano=450_000_000L, // 350ms -> biggest bottleneck (70%)
    resource_attrs={ "service.name": Str("postgres") },
  )
  let trace = @model.Trace::from_spans("t-cp", [root, fast, slow, db])
  let report = @engine.compute_critical_path(trace)
  assert_eq(report.total_duration_ns, 500_000_000L)
  // Top bottleneck service must be postgres (350ms = 70.0%)
  assert_eq(report.service_breakdown[0].service_name, "postgres")
  assert_eq(report.service_breakdown[0].self_time_ns, 350_000_000L)
  assert_eq(report.service_breakdown[0].pct_of_trace, 70.0)
  assert_true(report.critical_span_ids.contains("c3"))
  assert_true(report.critical_span_ids.contains("c2"))
}

///|
test "render_waterfall renders formatted ASCII timeline with markers" {
  let store = build_fixture_store()
  let trace = store.get_trace("trace-checkout-err").unwrap()
  let out = @engine.render_waterfall(trace, matched_span_ids=["s3", "s4"])
  assert_true(out.contains("Trace trace-checkout-err"))
  assert_true(out.contains("*!"))
  assert_true(out.contains("==="))
  assert_true(out.contains("Legend:"))
}
