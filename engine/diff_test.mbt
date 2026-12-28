///|
test "diff_traces identifies service regression, added db lock, and call amplification" {
  let base_root = @model.Span::new(
    trace_id="base",
    span_id="b-root",
    name="POST /checkout",
    kind=Server,
    start_time_unix_nano=0L,
    end_time_unix_nano=100_000_000L,
    status=Ok,
    resource_attrs={ "service.name": Str("api-gateway") },
  )
  let base_pay = @model.Span::new(
    trace_id="base",
    span_id="b-pay",
    parent_span_id="b-root",
    name="payment.charge",
    kind=Client,
    start_time_unix_nano=10_000_000L,
    end_time_unix_nano=80_000_000L,
    status=Ok,
    resource_attrs={ "service.name": Str("payment-svc") },
  )
  let cand_root = @model.Span::new(
    trace_id="cand",
    span_id="c-root",
    name="POST /checkout",
    kind=Server,
    start_time_unix_nano=0L,
    end_time_unix_nano=500_000_000L,
    status=Error,
    resource_attrs={ "service.name": Str("api-gateway") },
  )
  let cand_pay = @model.Span::new(
    trace_id="cand",
    span_id="c-pay",
    parent_span_id="c-root",
    name="payment.charge",
    kind=Client,
    start_time_unix_nano=10_000_000L,
    end_time_unix_nano=480_000_000L,
    status=Error,
    resource_attrs={ "service.name": Str("payment-svc") },
  )
  let cand_db1 = @model.Span::new(
    trace_id="cand",
    span_id="c-db1",
    parent_span_id="c-pay",
    name="SELECT ledger",
    kind=Client,
    start_time_unix_nano=20_000_000L,
    end_time_unix_nano=220_000_000L,
    status=Ok,
    resource_attrs={ "service.name": Str("postgres") },
  )
  let cand_db2 = @model.Span::new(
    trace_id="cand",
    span_id="c-db2",
    parent_span_id="c-pay",
    name="SELECT ledger",
    kind=Client,
    start_time_unix_nano=230_000_000L,
    end_time_unix_nano=460_000_000L,
    status=Error,
    resource_attrs={ "service.name": Str("postgres") },
  )

  let baseline = @model.Trace::from_spans("base", [base_root, base_pay])
  let candidate = @model.Trace::from_spans("cand", [
    cand_root, cand_pay, cand_db1, cand_db2,
  ])
  let report = @engine.diff_traces(baseline, candidate)
  assert_eq(report.delta_duration_ns, 400_000_000L)
  assert_eq(report.duration_ratio, 5.0)
  assert_eq(report.baseline_error_count, 0)
  assert_eq(report.candidate_error_count, 3)
  assert_eq(report.service_deltas[0].service_name, "postgres")
  assert_eq(report.service_deltas[0].delta_ns, 430_000_000L)

  let mut saw_added_db = false
  for i = 0; i < report.operation_deltas.length(); i = i + 1 {
    let op = report.operation_deltas[i]
    if op.service_name == "postgres" && op.span_name == "SELECT ledger" {
      assert_eq(op.status_tag, "added")
      assert_eq(op.baseline_count, 0)
      assert_eq(op.candidate_count, 2)
      assert_eq(op.candidate_errors, 1)
      saw_added_db = true
    }
  }
  assert_true(saw_added_db)

  let rendered = @engine.render_trace_diff(report)
  assert_true(rendered.contains("Trace Diff: base -> cand"))
  assert_true(rendered.contains("5x"))
  assert_true(rendered.contains("[added] postgres:SELECT ledger"))
}

///|
test "compute_critical_path is deterministic regardless of overlapping child order" {
  let root = @model.Span::new(
    trace_id="t-overlap",
    span_id="r",
    name="root",
    start_time_unix_nano=0L,
    end_time_unix_nano=400_000_000L,
    resource_attrs={ "service.name": Str("gateway") },
  )
  // Short earlier child finishes at 350ms
  let short_child = @model.Span::new(
    trace_id="t-overlap",
    span_id="c-short",
    parent_span_id="r",
    name="short.op",
    start_time_unix_nano=50_000_000L,
    end_time_unix_nano=350_000_000L,
    resource_attrs={ "service.name": Str("cache") },
  )
  // Overlapping longer child extends past root end (clamped to 400ms)
  let long_child = @model.Span::new(
    trace_id="t-overlap",
    span_id="c-long",
    parent_span_id="r",
    name="long.op",
    start_time_unix_nano=100_000_000L,
    end_time_unix_nano=450_000_000L,
    resource_attrs={ "service.name": Str("worker") },
  )
  let tr1 = @model.Trace::from_spans("t-overlap", [
    root, short_child, long_child,
  ])
  let tr2 = @model.Trace::from_spans("t-overlap", [
    root, long_child, short_child,
  ])
  let cp1 = @engine.compute_critical_path(tr1)
  let cp2 = @engine.compute_critical_path(tr2)
  assert_eq(cp1.service_breakdown, cp2.service_breakdown)
  assert_eq(cp1.service_breakdown[0].service_name, "worker")
  assert_eq(cp1.service_breakdown[0].self_time_ns, 300_000_000L)
}

///|
test "compute_critical_path handles cyclic parentSpanId graphs without stack overflow" {
  let a = @model.Span::new(
    trace_id="t-cyc",
    span_id="a",
    parent_span_id="b",
    name="op-a",
    start_time_unix_nano=0L,
    end_time_unix_nano=100_000_000L,
    resource_attrs={ "service.name": Str("svc-a") },
  )
  let b = @model.Span::new(
    trace_id="t-cyc",
    span_id="b",
    parent_span_id="a",
    name="op-b",
    start_time_unix_nano=10_000_000L,
    end_time_unix_nano=90_000_000L,
    resource_attrs={ "service.name": Str("svc-b") },
  )
  let tr = @model.Trace::from_spans("t-cyc", [a, b])
  let cp = @engine.compute_critical_path(tr)
  assert_eq(cp.trace_id, "t-cyc")
  assert_true(cp.critical_span_ids.length() >= 1)
}
