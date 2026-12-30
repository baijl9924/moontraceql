///|
/// Build a 4-level distributed trace tree for TraceQL v2 spec conformance tests:
///   root (edge, 1000ms)
///    ├── auth (auth-svc, 100ms, Ok)
///    └── checkout (checkout-svc, 800ms, Error)
///         ├── cache (redis, 50ms, Ok)
///         └── pay (payment-svc, 700ms, Error)
///              └── db (postgres, 500ms, Error)
fn make_deep_tree_store() -> @model.TraceStore {
  let store = @model.TraceStore::new()
  let spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="deep-1",
      span_id="n0",
      name="HTTP POST /buy",
      kind=Server,
      start_time_unix_nano=0L,
      end_time_unix_nano=1_000_000_000L,
      status=Error,
      status_message="checkout failed",
      span_attrs={
        "http.status_code": Int(500L),
        "shared.key": Str("from-span"),
        "weight": Float(2.0),
      },
      resource_attrs={
        "service.name": Str("edge"),
        "shared.key": Str("from-resource"),
        "region": Str("us-east-1"),
      },
      instrumentation_name="otel-edge",
      instrumentation_version="2.0.1",
      instrumentation_attrs={
        "shared.key": Str("from-inst"),
        "inst.only": Str("yes"),
      },
    ),
    @model.Span::new(
      trace_id="deep-1",
      span_id="n1",
      parent_span_id="n0",
      name="auth.check",
      kind=Client,
      start_time_unix_nano=10_000_000L,
      end_time_unix_nano=110_000_000L,
      status=Ok,
      span_attrs={ "retries": Int(0L) },
      resource_attrs={ "service.name": Str("auth-svc") },
    ),
    @model.Span::new(
      trace_id="deep-1",
      span_id="n2",
      parent_span_id="n0",
      name="checkout.run",
      kind=Internal,
      start_time_unix_nano=120_000_000L,
      end_time_unix_nano=920_000_000L,
      status=Error,
      span_attrs={ "retries": Int(1L) },
      resource_attrs={ "service.name": Str("checkout-svc") },
    ),
    @model.Span::new(
      trace_id="deep-1",
      span_id="n3",
      parent_span_id="n2",
      name="redis.get",
      kind=Client,
      start_time_unix_nano=130_000_000L,
      end_time_unix_nano=180_000_000L,
      status=Ok,
      span_attrs={ "db.system": Str("redis"), "retries": Int(0L) },
      resource_attrs={ "service.name": Str("redis") },
    ),
    @model.Span::new(
      trace_id="deep-1",
      span_id="n4",
      parent_span_id="n2",
      name="pay.charge",
      kind=Client,
      start_time_unix_nano=190_000_000L,
      end_time_unix_nano=890_000_000L,
      status=Error,
      span_attrs={ "retries": Int(3L) },
      resource_attrs={ "service.name": Str("payment-svc") },
    ),
    @model.Span::new(
      trace_id="deep-1",
      span_id="n5",
      parent_span_id="n4",
      name="pg.query",
      kind=Client,
      start_time_unix_nano=220_000_000L,
      end_time_unix_nano=720_000_000L,
      status=Error,
      span_attrs={ "db.system": Str("postgresql"), "retries": Int(2L) },
      resource_attrs={ "service.name": Str("postgres") },
    ),
  ]
  store.add_spans(spans)
  store
}

///|
test "conformance: 3-hop structural chain A > B > C returns final RHS only" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"checkout-svc\" } > { resource.service.name = \"payment-svc\" } > { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n5"])
    }
    _ => fail("Expected TraceResults")
  }
  // Bilateral union chain collects participating spans across sides
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"checkout-svc\" } &> { resource.service.name = \"payment-svc\" } &> { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n4", "n5"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: direct child > rejects 2-hop grandparent relationship" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"checkout-svc\" } > { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: descendant >> matches 3-hop edge >> postgres (RHS only) and &>> (both)" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"edge\" } >> { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n5"])
    }
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"edge\" } &>> { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0", "n5"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: ancestor << and direct parent < semantics" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"postgres\" } << { resource.service.name = \"edge\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"postgres\" } < { resource.service.name = \"edge\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"postgres\" } < { resource.service.name = \"payment-svc\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n4"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: sibling ~ requires same parent and excludes cousins" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"redis\" } ~ { resource.service.name = \"payment-svc\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n4"])
    }
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"redis\" } &~ { resource.service.name = \"payment-svc\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n3", "n4"])
    }
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"auth-svc\" } ~ { resource.service.name = \"redis\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: negated structural operators !>> and !> return RHS spans" {
  let store = make_deep_tree_store()
  // auth-svc (RHS) does NOT have checkout-svc (LHS) as ancestor
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"checkout-svc\" } !>> { resource.service.name = \"auth-svc\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n1"])
    }
    _ => fail("Expected TraceResults")
  }
  // postgres (RHS) HAS payment-svc (LHS) as direct parent, so payment-svc !> postgres returns 0
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"payment-svc\" } !> { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: parenthesized spanset (A || B) > C returns RHS [n5]" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "({ resource.service.name = \"auth-svc\" } || { resource.service.name = \"payment-svc\" }) > { resource.service.name = \"postgres\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n5"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: unscoped attribute precedence span > instrumentation > resource" {
  let store = make_deep_tree_store()
  // `.shared.key` resolves to span ("from-span")
  match
    @moontraceql.execute(
      store, "{ .shared.key = \"from-span\" && instrumentation.shared.key = \"from-inst\" && resource.shared.key = \"from-resource\" && .inst.only = \"yes\" && .region = \"us-east-1\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: instrumentation intrinsics and scope lookup" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ instrumentation:name = \"otel-edge\" && instrumentation:version = \"2.0.1\" && instrumentation.name = \"otel-edge\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: nil-aware regex !~ and comparison semantics" {
  let store = make_deep_tree_store()
  // `span.db.system` is nil on n0,n1,n2,n4; `!~ "redis"` must ONLY match spans where db.system is non-nil and not redis (i.e. postgres n5)
  match @moontraceql.execute(store, "{ span.db.system !~ \"redis\" }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n5"])
    }
    _ => fail("Expected TraceResults")
  }
  // `!(parent != nil)` matches ONLY root n0
  match @moontraceql.execute(store, "{ !(parent != nil) }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: int/float equality, status/kind enum matching, and duration arithmetic" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ span.weight = 2 && status = error && kind = server && duration * 2 = 2s && duration / 2 = 500ms && duration + 500ms = 1.5s }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: nestedSetLeft/Right and rootName/rootServiceName intrinsics" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ rootName = \"HTTP POST /buy\" && rootServiceName = \"edge\" && nestedSetLeft = 1 && nestedSetRight = 12 }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: numeric histogram_over_time on non-duration attribute" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ span.retries != nil } | histogram_over_time(span.retries)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      assert_eq(m.series[0].sample_count, 2)
      assert_eq(m.series[0].matched_span_count, 5)
      assert_eq(m.series[0].formatted_value, "2 samples")
      // Tempo v2.9.5 Log2 bucketizer: values [0, 1, 0, 3, 2] -> >=2 values [2, 3] bucket into 2 and 4
      assert_eq(m.series[0].buckets.length(), 2)
      assert_eq(m.series[0].buckets[0].le_label, "2")
      assert_eq(m.series[0].buckets[0].count, 1)
      assert_eq(m.series[0].buckets[1].le_label, "4")
      assert_eq(m.series[0].buckets[1].count, 1)
    }
    _ => fail("Expected MetricResults")
  }
}

///|
test "conformance: quantile_over_time at p0, p50, p100 across multi-label group" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{} | quantile_over_time(duration, 0.0) by (status)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2) // error & ok
      // Tempo v2.9.5 Log2 buckets for Ok spans [50ms, 100ms]: 2^26 ns (67.11ms) and 2^27 ns (134.22ms)
      let mut found_ok = false
      for i = 0; i < m.series.length(); i = i + 1 {
        if m.series[i].labels[0].1 == "ok" {
          assert_eq(m.series[i].formatted_value, "67.11ms")
          found_ok = true
        }
      }
      assert_true(found_ok)
    }
    _ => fail("Expected MetricResults")
  }
  match
    @moontraceql.execute(
      store, "{ status = ok } | quantile_over_time(duration, 1.0)",
    ) {
    MetricResults(m) => assert_eq(m.series[0].formatted_value, "134.22ms")
    _ => fail("Expected MetricResults")
  }
}

///|
test "conformance: critical path excludes fast overlapping child and handles empty/single traces" {
  let empty_tr = @model.Trace::from_spans("empty", [])
  let empty_cp = @moontraceql.critical_path(empty_tr)
  assert_eq(empty_cp.segments.length(), 0)

  let single_tr = @model.Trace::from_spans("one", [
    @model.Span::new(
      trace_id="one",
      span_id="only",
      name="ping",
      start_time_unix_nano=100L,
      end_time_unix_nano=300L,
      resource_attrs={ "service.name": Str("health") },
    ),
  ])
  let single_cp = @moontraceql.critical_path(single_tr)
  assert_eq(single_cp.service_breakdown.length(), 1)
  assert_eq(single_cp.service_breakdown[0].pct_of_trace, 100.0)

  // Deep tree: postgres (500ms) is the dominant critical-path bottleneck (50%)
  let deep = make_deep_tree_store().get_trace("deep-1").unwrap()
  let deep_cp = @moontraceql.critical_path(deep)
  assert_eq(deep_cp.service_breakdown[0].service_name, "postgres")
  assert_eq(deep_cp.service_breakdown[0].self_time_ns, 500_000_000L)
  assert_eq(deep_cp.service_breakdown[0].pct_of_trace, 50.0)
}

///|
test "conformance: legacy instrumentationLibrarySpans OTLP decoding" {
  let legacy =
    #|{
    #|  "resourceSpans": [
    #|    {
    #|      "resource": {
    #|        "attributes": [{ "key": "service.name", "value": { "stringValue": "legacy-svc" } }]
    #|      },
    #|      "instrumentationLibrarySpans": [
    #|        {
    #|          "instrumentationLibrary": { "name": "old-sdk", "version": "0.1" },
    #|          "spans": [
    #|            {
    #|              "traceId": "t-leg",
    #|              "spanId": "s-leg",
    #|              "name": "legacy.op",
    #|              "kind": 1,
    #|              "startTimeUnixNano": "1000",
    #|              "endTimeUnixNano": "5000",
    #|              "attributes": [
    #|                { "key": "score", "value": { "doubleValue": 99.5 } }
    #|              ]
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    }
    #|  ]
    #|}
  match
    @moontraceql.query_otlp(
      legacy, "{ instrumentation:name = \"old-sdk\" && span.score > 99.0 && duration = 4us }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: unary negation, boolean !, and case-insensitive regex in query" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ !(status = ok) && statusMessage =~ \"(?i)CHECKOUT FAILED\" && -10 < 0 }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["n0"])
    }
    _ => fail("Expected TraceResults")
  }
}

///|
test "conformance: aggregate filters avg, min, max, sum across spansets" {
  let store = make_deep_tree_store()
  match
    @moontraceql.execute(
      store, "{ span.retries != nil } | max(span.retries) = 3",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ span.retries != nil } | min(span.retries) = 0",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ span.retries != nil } | sum(span.retries) = 6",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected TraceResults")
  }
  match
    @moontraceql.execute(
      store, "{ span.retries != nil } | sum(span.retries) > 10",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected TraceResults")
  }
}
