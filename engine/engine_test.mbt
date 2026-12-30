///|
fn build_fixture_store() -> @model.TraceStore {
  let store = @model.TraceStore::new()
  // Trace 1: Checkout trace with slow payment error
  let t1_spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="trace-checkout-err",
      span_id="s1",
      name="POST /checkout",
      kind=Server,
      start_time_unix_nano=1_000_000_000L,
      end_time_unix_nano=1_420_000_000L,
      status=Error,
      status_message="checkout failed",
      span_attrs={ "http.method": Str("POST"), "http.status_code": Int(502L) },
      resource_attrs={ "service.name": Str("api-gateway") },
    ),
    @model.Span::new(
      trace_id="trace-checkout-err",
      span_id="s2",
      parent_span_id="s1",
      name="auth.verify",
      kind=Client,
      start_time_unix_nano=1_010_000_000L,
      end_time_unix_nano=1_050_000_000L,
      status=Ok,
      resource_attrs={ "service.name": Str("auth-svc") },
    ),
    @model.Span::new(
      trace_id="trace-checkout-err",
      span_id="s3",
      parent_span_id="s1",
      name="payment.charge",
      kind=Client,
      start_time_unix_nano=1_060_000_000L,
      end_time_unix_nano=1_400_000_000L,
      status=Error,
      status_message="stripe timeout",
      span_attrs={ "payment.provider": Str("stripe"), "retries": Int(3L) },
      resource_attrs={ "service.name": Str("payment-svc") },
      events=[
        {
          name: "exception",
          time_unix_nano: 1_395_000_000L,
          attributes: { "exception.type": Str("TimeoutError") },
        },
      ],
    ),
    @model.Span::new(
      trace_id="trace-checkout-err",
      span_id="s4",
      parent_span_id="s3",
      name="SELECT ledger",
      kind=Client,
      start_time_unix_nano=1_080_000_000L,
      end_time_unix_nano=1_380_000_000L,
      status=Error,
      span_attrs={ "db.system": Str("postgresql") },
      resource_attrs={ "service.name": Str("postgres") },
    ),
  ]
  // Trace 2: Healthy fast checkout
  let t2_spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="trace-checkout-ok",
      span_id="b1",
      name="POST /checkout",
      kind=Server,
      start_time_unix_nano=2_000_000_000L,
      end_time_unix_nano=2_090_000_000L,
      status=Ok,
      span_attrs={ "http.method": Str("POST"), "http.status_code": Int(200L) },
      resource_attrs={ "service.name": Str("api-gateway") },
    ),
    @model.Span::new(
      trace_id="trace-checkout-ok",
      span_id="b2",
      parent_span_id="b1",
      name="payment.charge",
      kind=Client,
      start_time_unix_nano=2_020_000_000L,
      end_time_unix_nano=2_080_000_000L,
      status=Ok,
      span_attrs={ "payment.provider": Str("stripe"), "retries": Int(0L) },
      resource_attrs={ "service.name": Str("payment-svc") },
    ),
  ]
  // Trace 3: AI Agent multi-tool trace
  let t3_spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="trace-agent-1",
      span_id="a1",
      name="agent.run",
      kind=Server,
      start_time_unix_nano=3_000_000_000L,
      end_time_unix_nano=3_900_000_000L,
      status=Ok,
      span_attrs={
        "gen_ai.system": Str("gemini"),
        "gen_ai.usage.total_tokens": Int(3200L),
      },
      resource_attrs={ "service.name": Str("agent-orchestrator") },
    ),
    @model.Span::new(
      trace_id="trace-agent-1",
      span_id="a2",
      parent_span_id="a1",
      name="tool.sql_query",
      kind=Client,
      start_time_unix_nano=3_100_000_000L,
      end_time_unix_nano=3_400_000_000L,
      status=Error,
      span_attrs={ "gen_ai.tool.name": Str("sql_query") },
      resource_attrs={ "service.name": Str("mcp-postgres") },
    ),
    @model.Span::new(
      trace_id="trace-agent-1",
      span_id="a3",
      parent_span_id="a1",
      name="tool.sql_retry",
      kind=Client,
      start_time_unix_nano=3_450_000_000L,
      end_time_unix_nano=3_700_000_000L,
      status=Ok,
      span_attrs={ "gen_ai.tool.name": Str("sql_retry") },
      resource_attrs={ "service.name": Str("mcp-postgres") },
    ),
  ]
  store.add_spans(t1_spans)
  store.add_spans(t2_spans)
  store.add_spans(t3_spans)
  store
}

///|
test "evaluate basic selector, intrinsics, events, and parent scope" {
  let store = build_fixture_store()
  let q = @parser.parse(
    "{ event:name = \"exception\" && event.exception.type = \"TimeoutError\" && parent.resource.service.name = \"api-gateway\" }",
  )
  match @engine.eval(store, q) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-err")
      assert_eq(res[0].matched_span_ids, ["s3"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate structural operators >>, >, ~, and negated !>>" {
  let store = build_fixture_store()

  // Descendant >> across 2 hops (api-gateway >> postgres): returns RHS [s4] only
  let q_desc = @parser.parse(
    "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" }",
  )
  match @engine.eval(store, q_desc) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-err")
      assert_eq(res[0].matched_span_ids, ["s4"])
    }
    _ => fail("Expected TraceResults")
  }

  // Bilateral union &>> returns both participating LHS and RHS spans [s1, s4]
  let q_union_desc = @parser.parse(
    "{ resource.service.name = \"api-gateway\" } &>> { span.db.system = \"postgresql\" }",
  )
  match @engine.eval(store, q_union_desc) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-err")
      assert_eq(res[0].matched_span_ids, ["s1", "s4"])
    }
    _ => fail("Expected TraceResults")
  }

  // Direct child > should NOT match 2 hops (api-gateway > postgres)
  let q_child = @parser.parse(
    "{ resource.service.name = \"api-gateway\" } > { span.db.system = \"postgresql\" }",
  )
  match @engine.eval(store, q_child) {
    TraceResults(res) => assert_eq(res.length(), 0)
    _ => fail("Expected TraceResults")
  }

  // Sibling ~ (auth-svc ~ payment-svc under api-gateway): returns RHS [s3] only
  let q_sib = @parser.parse(
    "{ resource.service.name = \"auth-svc\" } ~ { resource.service.name = \"payment-svc\" && status = error }",
  )
  match @engine.eval(store, q_sib) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].matched_span_ids, ["s3"])
    }
    _ => fail("Expected TraceResults")
  }

  // Negated ancestor !<< finds healthy gateway spans (RHS) with NO error descendant (LHS)
  let q_neg = @parser.parse(
    "{ status = error } !<< { resource.service.name = \"api-gateway\" }",
  )
  match @engine.eval(store, q_neg) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-ok")
      assert_eq(res[0].matched_span_ids, ["b1"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate regex matcher, aggregates, and select projection on AI agent trace" {
  let store = build_fixture_store()
  let q = @parser.parse(
    "{ resource.service.name = \"agent-orchestrator\" } > { span.gen_ai.tool.name =~ \"^sql_.*\" } | count() >= 2 | select(resource.service.name, span.gen_ai.tool.name, status)",
  )
  match @engine.eval(store, q) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-agent-1")
      assert_true(res[0].rows.length() >= 2)
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate TraceQL metrics: count_over_time, quantile_over_time, and histogram_over_time" {
  let store = build_fixture_store()
  let q_cnt = @parser.parse(
    "{ status = error } | count_over_time() by (resource.service.name)",
  )
  match @engine.eval(store, q_cnt) {
    MetricResults(m) => {
      assert_eq(m.metric_name, "count_over_time")
      assert_eq(m.series.length(), 4) // api-gateway, mcp-postgres, payment-svc, postgres
    }
    _ => fail("Expected MetricResults")
  }

  let q_p95 = @parser.parse(
    "{ resource.service.name = \"payment-svc\" } | quantile_over_time(duration, 0.5) by (resource.service.name)",
  )
  match @engine.eval(store, q_p95) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      // payment-svc durations: 60ms (bucket 2^26 ns = 67.108864ms) and 340ms (bucket 2^29 ns = 536.870912ms)
      // Tempo v2.9.5 Log2 quantile at p=0.5: rank = ceil(0.5 * 2) = 1 -> 67.108864ms
      assert_eq(m.series[0].formatted_value, "67.11ms")
    }
    _ => fail("Expected MetricResults")
  }

  let q_hist = @parser.parse(
    "{ resource.service.name = \"payment-svc\" } | histogram_over_time(duration)",
  )
  match @engine.eval(store, q_hist) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      assert_eq(m.series[0].buckets.length(), 2)
      assert_eq(m.series[0].buckets[0].le_label, "0.067108864")
      assert_eq(m.series[0].buckets[0].count, 1)
      assert_eq(m.series[0].buckets[1].le_label, "0.536870912")
      assert_eq(m.series[0].buckets[1].count, 1)
    }
    _ => fail("Expected MetricResults")
  }
}

///|
test "evaluate ancestor <<, parent <, negated !>, !<<, !<, !~, and spanset && / ||" {
  let store = build_fixture_store()

  // Ancestor <<: postgres << api-gateway returns RHS [s1]
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ span.db.system = \"postgresql\" } << { resource.service.name = \"api-gateway\" }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].matched_span_ids, ["s1"])
    }
    _ => fail("Expected TraceResults")
  }

  // Direct parent <: postgres < payment-svc returns RHS [s3]
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ span.db.system = \"postgresql\" } < { resource.service.name = \"payment-svc\" }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].matched_span_ids, ["s3"])
    }
    _ => fail("Expected TraceResults")
  }

  // Negated direct parent !<: api-gateway spans (RHS) with NO error direct child (LHS)
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ status = error } !< { resource.service.name = \"api-gateway\" }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-ok")
      assert_eq(res[0].matched_span_ids, ["b1"])
    }
    _ => fail("Expected TraceResults")
  }

  // Negated sibling !~: payment-svc spans (RHS) with NO sibling auth-svc (LHS)
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"auth-svc\" } !~ { resource.service.name = \"payment-svc\" }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-ok")
      assert_eq(res[0].matched_span_ids, ["b2"])
    }
    _ => fail("Expected TraceResults")
  }

  // Spanset && (union across trace)
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"auth-svc\" } && { span.db.system = \"postgresql\" }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-err")
    }
    _ => fail("Expected TraceResults")
  }

  // Spanset ||
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ span.db.system = \"postgresql\" } || { resource.service.name = \"agent-orchestrator\" }",
      ),
    ) {
    TraceResults(res) => assert_eq(res.length(), 2)
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate root intrinsics, childCount, arithmetic, unscoped lookup, and by/coalesce/aggregates" {
  let store = build_fixture_store()

  // Root spans only (`!(parent != nil)`) with childCount >= 2
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ !(parent != nil) && childCount >= 2 && traceDuration > 400ms }",
      ),
    ) {
    TraceResults(res) => assert_eq(res.length(), 2) // trace-checkout-err & trace-agent-1
    _ => fail("Expected TraceResults")
  }

  // Arithmetic: parent.duration - duration > 50ms & retries + 1 = 4
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ parent.duration - duration > 50ms && span.retries + 1 = 4 }",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].matched_span_ids, ["s3"])
    }
    _ => fail("Expected TraceResults")
  }

  // Pipeline: by(resource.service.name) | count() >= 2 matches mcp-postgres (2 tool spans in trace-agent-1)
  match
    @engine.eval(
      store,
      @parser.parse(
        "{} | by(resource.service.name) | count() >= 2 | coalesce()",
      ),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-agent-1")
      assert_eq(res[0].matched_span_ids, ["a2", "a3"])
    }
    _ => fail("Expected TraceResults")
  }

  // Aggregates: avg(duration), max(duration), min(duration), sum(span.retries)
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"mcp-postgres\" } | avg(duration) > 260ms",
      ),
    ) {
    TraceResults(res) => assert_eq(res.length(), 1)
    _ => fail("Expected TraceResults")
  }
  match
    @engine.eval(
      store,
      @parser.parse("{ span.retries != nil } | sum(span.retries) >= 3"),
    ) {
    TraceResults(res) => {
      assert_eq(res.length(), 1)
      assert_eq(res[0].trace_id, "trace-checkout-err")
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate multi-event and span link attributes" {
  let sp = @model.Span::new(
    trace_id="t-ev",
    span_id="s-ev",
    name="job.process",
    kind=Consumer,
    start_time_unix_nano=1_000_000_000L,
    end_time_unix_nano=1_200_000_000L,
    status=Ok,
    resource_attrs={ "service.name": Str("worker") },
    events=[
      {
        name: "started",
        time_unix_nano: 1_010_000_000L,
        attributes: { "stage": Str("init") },
      },
      {
        name: "retry_scheduled",
        time_unix_nano: 1_150_000_000L,
        attributes: { "attempt": Int(2L) },
      },
    ],
    links=[
      {
        trace_id: "producer-trace-77",
        span_id: "producer-span-11",
        attributes: { "queue": Str("orders") },
      },
    ],
  )
  let store = @model.TraceStore::new()
  store.add_spans([sp])

  match
    @engine.eval(
      store,
      @parser.parse(
        "{ kind = consumer && event:name = \"retry_scheduled\" && event.attempt = 2 && link:traceID = \"producer-trace-77\" && link.queue = \"orders\" }",
      ),
    ) {
    TraceResults(res) => assert_eq(res.length(), 1)
    _ => fail("Expected TraceResults")
  }
}

///|
test "evaluate all TraceQL metrics functions: rate, avg, min, max, sum" {
  let store = build_fixture_store()
  match @engine.eval(store, @parser.parse("{} | rate() by (status)")) {
    MetricResults(m) => {
      assert_eq(m.metric_name, "rate")
      assert_eq(m.series.length(), 2) // error, ok
    }
    _ => fail("Expected MetricResults")
  }
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"payment-svc\" } | avg_over_time(duration)",
      ),
    ) {
    MetricResults(m) => assert_eq(m.series[0].formatted_value, "200ms")
    _ => fail("Expected MetricResults")
  }
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"payment-svc\" } | min_over_time(duration)",
      ),
    ) {
    MetricResults(m) => assert_eq(m.series[0].formatted_value, "60ms")
    _ => fail("Expected MetricResults")
  }
  match
    @engine.eval(
      store,
      @parser.parse(
        "{ resource.service.name = \"payment-svc\" } | max_over_time(duration)",
      ),
    ) {
    MetricResults(m) => assert_eq(m.series[0].formatted_value, "340ms")
    _ => fail("Expected MetricResults")
  }
  match
    @engine.eval(
      store,
      @parser.parse("{ span.retries != nil } | sum_over_time(span.retries)"),
    ) {
    MetricResults(m) => assert_eq(m.series[0].value, Some(3.0))
    _ => fail("Expected MetricResults")
  }
}
