///|
/// Builds a synthetic 1,000-span hierarchical trace store (10 traces x 100 spans,
/// depth 4: gateway -> orchestrator -> workers -> db/tool leaves) for scale and
/// benchmark validation.
fn build_synthetic_scale_store(
  trace_count : Int32,
  fanout_workers : Int32,
  leaves_per_worker : Int32,
) -> @model.TraceStore {
  let store = @model.TraceStore::new()
  let spans : Array[@model.Span] = []
  for t = 0; t < trace_count; t = t + 1 {
    let tid = "tr-scale-\{t}"
    let base_ns = t.to_int64() * 2_000_000_000L
    let root_id = "r-\{t}"
    spans.push(
      @model.Span::new(
        trace_id=tid,
        span_id=root_id,
        name="POST /v1/workflow",
        kind=Server,
        start_time_unix_nano=base_ns,
        end_time_unix_nano=base_ns + 1_200_000_000L,
        status=if t % 3 == 0 { Error } else { Ok },
        resource_attrs={ "service.name": Str("api-gateway") },
      ),
    )
    let orch_id = "o-\{t}"
    spans.push(
      @model.Span::new(
        trace_id=tid,
        span_id=orch_id,
        parent_span_id=root_id,
        name="agent.dispatch",
        kind=Internal,
        start_time_unix_nano=base_ns + 20_000_000L,
        end_time_unix_nano=base_ns + 1_150_000_000L,
        status=Ok,
        resource_attrs={ "service.name": Str("agent-orchestrator") },
      ),
    )
    for w = 0; w < fanout_workers; w = w + 1 {
      let wid = "w-\{t}-\{w}"
      let w_start = base_ns + 40_000_000L + w.to_int64() * 90_000_000L
      let w_end = w_start + 85_000_000L
      spans.push(
        @model.Span::new(
          trace_id=tid,
          span_id=wid,
          parent_span_id=orch_id,
          name="worker.batch",
          kind=Client,
          start_time_unix_nano=w_start,
          end_time_unix_nano=w_end,
          status=if t % 3 == 0 && w == fanout_workers - 1 { Error } else { Ok },
          resource_attrs={ "service.name": Str("worker-pool") },
        ),
      )
      for l = 0; l < leaves_per_worker; l = l + 1 {
        let lid = "l-\{t}-\{w}-\{l}"
        let l_start = w_start + 5_000_000L + l.to_int64() * 8_000_000L
        let l_dur = (12 + (t * 7 + w * 3 + l * 5) % 45).to_int64() * 1_000_000L
        let is_err = t % 3 == 0 && w == fanout_workers - 1 && l == 0
        spans.push(
          @model.Span::new(
            trace_id=tid,
            span_id=lid,
            parent_span_id=wid,
            name="sql.query",
            kind=Client,
            start_time_unix_nano=l_start,
            end_time_unix_nano=l_start + l_dur,
            status=if is_err { Error } else { Ok },
            span_attrs={
              "db.system": Str("postgresql"),
              "rows": Int((l + 1).to_int64()),
            },
            resource_attrs={ "service.name": Str("postgres-shard") },
          ),
        )
      }
    }
  }
  store.add_spans(spans)
  store
}

///|
test "scale stress: 1,000+ spans structural queries, critical path, and metrics" {
  // 10 traces x (1 + 1 + 10 + 90) = 1,020 spans total
  let store = build_synthetic_scale_store(10, 10, 9)
  assert_eq(store.trace_count(), 10)
  assert_eq(store.span_count(), 1020)

  // Traces with t = 0, 3, 6, 9 have error leaf under api-gateway -> 4 traces, 1 RHS leaf each
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"api-gateway\" } >> { resource.service.name = \"postgres-shard\" && status = error } | count() = 1",
    ) {
    TraceResults(traces) => {
      assert_eq(traces.length(), 4)
      assert_eq(traces[0].matched_span_ids, ["l-0-9-0"])
    }
    _ => fail("Expected TraceResults")
  }

  // Negated structural !<< returns the remaining 6 healthy gateway spans (RHS) with NO error descendants
  match
    @moontraceql.execute(
      store, "{ status = error } !<< { resource.service.name = \"api-gateway\" }",
    ) {
    TraceResults(traces) => {
      assert_eq(traces.length(), 6)
      assert_eq(traces[0].matched_span_ids, ["r-1"])
    }
    _ => fail("Expected TraceResults")
  }

  // P95 duration across all 4 services, interpolated between powers of two
  match
    @moontraceql.execute(
      store, "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 4)
      let by_svc : Map[String, String] = Map([])
      for i = 0; i < m.series.length(); i = i + 1 {
        by_svc[m.series[i].labels[0].1.to_display_string()] = m.series[i].formatted_value
      }
      // 1.2s and 1.13s both fall in the (1.07s, 2.15s] bucket
      assert_eq(by_svc.get("api-gateway"), Some("2.15s"))
      assert_eq(by_svc.get("agent-orchestrator"), Some("2.15s"))
      assert_eq(by_svc.get("worker-pool"), Some("129.65ms"))
      assert_eq(by_svc.get("postgres-shard"), Some("62.71ms"))
    }
    _ => fail("Expected MetricResults")
  }

  // Critical path on a 102-span trace
  let cp = @moontraceql.critical_path(store.get_trace("tr-scale-0").unwrap())
  assert_eq(cp.total_duration_ns, 1_200_000_000L)
  assert_true(cp.segments.length() >= 4)
}

///|
test "multi-event span: = and != both ask whether any of 3 events qualifies" {
  let sp = @model.Span::new(
    trace_id="tr-ev",
    span_id="s-ev",
    name="rpc.call",
    start_time_unix_nano=1_000_000_000L,
    end_time_unix_nano=1_500_000_000L,
    resource_attrs={ "service.name": Str("rpc-svc") },
    events=[
      {
        name: "attempt",
        time_unix_nano: 1_050_000_000L,
        attributes: { "code": Int(200L) },
      },
      {
        name: "throttle",
        time_unix_nano: 1_200_000_000L,
        attributes: { "code": Int(429L) },
      },
      {
        name: "retry_ok",
        time_unix_nano: 1_400_000_000L,
        attributes: { "code": Int(200L) },
      },
    ],
  )
  let store = @model.TraceStore::new()
  store.add_spans([sp])
  match @moontraceql.execute(store, "{ event:name = \"retry_ok\" }") {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected match on 3rd event")
  }
  match @moontraceql.execute(store, "{ event.code = 429 }") {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected match on 2nd event attribute")
  }
  match @moontraceql.execute(store, "{ event:name != \"throttle\" }") {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected != to match on the other events")
  }
}

///|
test "a trace that is 5,000 spans deep does not exhaust the call stack" {
  let spans : Array[@model.Span] = []
  for i in 0..<5000 {
    spans.push(
      @model.Span::new(
        trace_id="deep",
        span_id="s\{i}",
        parent_span_id=if i == 0 { "" } else { "s\{i - 1}" },
        name=if i % 2 == 0 { "even" } else { "odd" },
        start_time_unix_nano=i.to_int64(),
        end_time_unix_nano=(10_000 - i).to_int64(),
      ),
    )
  }
  let store = @model.TraceStore::new()
  store.add_spans(spans)
  let trace = store.get_trace("deep").unwrap()
  let report = @moontraceql.critical_path(trace)
  assert_eq(report.segments.length(), 5000)
  assert_eq(report.attributed_duration_ns, 10_000L)
  assert_true(@moontraceql.render_waterfall(trace).contains("Trace deep"))
  guard @moontraceql.execute(
      store, "{ name = \"even\" } &>> { name = \"odd\" }",
    )
    is TraceResults(traces) else {
    fail("Expected traces")
  }
  assert_eq(traces.length(), 1)
}
