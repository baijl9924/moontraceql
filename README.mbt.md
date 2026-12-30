# MoonTraceQL (`baijl9924/moontraceql`, v0.3.1)

Pure-MoonBit TraceQL query engine aligned with Grafana Tempo `v2.9.5` language semantics for OpenTelemetry OTLP, Jaeger JSON, and Zipkin v2 traces, with a static semantic validator and linter (`--strict-tempo`), canonical formatter, reusable `CompiledQuery` API, configurable `EvalLimits`, bounded Go RE2-compatible Thompson NFA regex engine, cross-trace `span.links` lookup, critical-path analyzer, trace latency diff tool, and cross-target CLI. Zero external dependencies, compiling to WasmGC, Wasm, JavaScript, and Native.

Live browser playground: https://baijl9924.github.io/moontraceql/

## Quick Start

Install from `mooncakes.io`:

```bash
moon add baijl9924/moontraceql
```

Run CLI commands from the repository:

```bash
# Run the built-in 8-scenario showcase (microservices + AI Agent MCP traces)
moon run cmd/main -- demo

# Query an OpenTelemetry Collector NDJSON export in strict Tempo v2.9.5 mode
moon run --target native cmd/cli -- query --strict-tempo --file examples/collector_export.ndjson '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1'

# Two-stage TraceQL Metrics with Tempo v2.9.5 Log2 quantiles, topk, and exemplars hint
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{} | count_over_time() by (resource.service.name) | topk(3) with (exemplars = true)'

# Validate strict OTLP, Jaeger JSON, Zipkin v2, and cross-trace span links
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json
moon run --target native cmd/cli -- links --strict --file examples/jaeger_trace.json
moon run --target native cmd/cli -- query --strict --file examples/zipkin_v2_spans.json '{ span.peer.service = "redis-cache" && span:status = error }'

# Static lint (exits non-zero on Error diagnostics, including E007 in strict Tempo mode) and format
moon run cmd/main -- lint --strict-tempo '{ resource.app.kubernetes.io/name = "checkout-gw" }'
moon run cmd/main -- fmt '{ duration > 619999us && -2 ^ 2 = -4 }'

# Critical-path bottleneck summary and ASCII waterfall
moon run cmd/main -- waterfall tr-checkout-502
```

## Library Usage (Executable Doc-Tests)

```mbt check
///|
test "readme: query microservices and AI agent OTLP traces with Tempo v2.9.5 semantics" {
  // 1. Parse an OpenTelemetry OTLP/JSON payload into an indexed TraceStore
  let store = @moontraceql.parse_otlp_json(@moontraceql.sample_otlp_dataset())
  assert_eq(store.trace_count(), 3)

  // 2. Compile once with strict Tempo v2.9.5 validation and reuse across queries
  let compiled = @moontraceql.compile_query(
    "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && span:status = error } | count() = 1 | select(resource.service.name, name, span:duration)",
    strict_tempo=true,
  )
  match @moontraceql.execute_compiled(store, compiled) {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].trace_id, "tr-checkout-502")
      assert_eq(traces[0].matched_span_ids, ["db-01"])
    }
    _ => fail("expected trace results")
  }

  // 3. Bilateral &>> returns participating LHS and RHS spans; spanset && / ||
  //    merge deduplicated spans per spanset
  let both = @moontraceql.execute(
    store, "{ resource.service.name = \"api-gateway\" } &>> { span.db.system = \"postgresql\" && span:status = error }",
  )
  match both {
    TraceResults(traces) =>
      assert_eq(traces[0].matched_span_ids, ["gw-01", "db-01"])
    _ => fail("expected bilateral trace results")
  }
  let logical = @moontraceql.execute(
    store, "({ span:id = \"gw-01\" } && { span:id = \"pay-01\" }) || { span:id = \"db-01\" } | count() = 3",
  )
  match logical {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].matched_span_ids, ["gw-01", "pay-01", "db-01"])
    }
    _ => fail("expected unified spanset logical result")
  }

  // 4. Tempo v2.9.5 precedence (-2 ^ 2 = -4) and missing attribute != returning false
  match
    @moontraceql.execute(
      store, "{ -2 ^ 2 = -4 && span.db.system != \"postgresql\" }",
    ) {
    TraceResults(traces) => assert_eq(traces.length(), 0)
    _ => fail("expected 0 matches for missing attribute !=")
  }

  // 5. Two-stage TraceQL Metrics with Tempo v2.9.5 Log2 quantiles (seconds), topk, and exemplars
  let metrics = @moontraceql.execute(
    store, "{} | quantile_over_time(span:duration, 0.5, 0.95) by (resource.service.name)",
  )
  match metrics {
    MetricResults(m) => assert_eq(m.series.length(), 12)
    _ => fail("expected metric results")
  }
  let top2 = @moontraceql.execute(
    store, "{} | count_over_time() by (resource.service.name) | topk(2) with (exemplars = true)",
  )
  match top2 {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_true(m.series[0].exemplars.length() >= 1)
    }
    _ => fail("expected topk(2) with exemplars")
  }

  // 6. Canonical formatting and strict Tempo v2.9.5 static linting (E007 on extensions)
  let formatted = @moontraceql.format_query(
    "{ duration > 619999us && -2 ^ 2 = -4 && (2 ^ 3) ^ 2 = 64 }",
  )
  assert_eq(
    formatted, "{ duration > 619999us && -2 ^ 2 = -4 && (2 ^ 3) ^ 2 = 64 }",
  )
  let strict_diags = @moontraceql.lint_query(
    "{ childCount > 0 }",
    strict_tempo=true,
  )
  assert_eq(strict_diags[0].code, "E007")

  // 7. Time-bucketed range metrics (2s step) and two-trace latency diff
  let ext = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  assert_eq(ext.trace_count(), 5)
  let range = @moontraceql.execute_range(
    ext,
    "{} | count_over_time() by (span:status)",
    step_ns=@moontraceql.parse_duration_ns("2s"),
  )
  assert_eq(range.bucket_count, 7)
  let diff = @moontraceql.diff_traces(
    ext.get_trace("tr-agent-fast").unwrap(),
    ext.get_trace("tr-agent-n-plus-one").unwrap(),
  )
  assert_true(diff.delta_duration_ns > 1_000_000_000L)

  // 8. Jaeger JSON & Zipkin v2 auto-detected importers and cross-trace link lookup
  let jaeger_store = @moontraceql.parse_traces_auto(
    @moontraceql.sample_jaeger_dataset(),
    strict=true,
  )
  assert_eq(jaeger_store.trace_count(), 2)
  let links = @moontraceql.resolve_trace_links(
    jaeger_store, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
  ).unwrap()
  assert_eq(links.resolved_outgoing_count, 1)
  assert_eq(links.unresolved_outgoing_count, 1)
  let zipkin_store = @moontraceql.parse_zipkin_v2_json(
    @moontraceql.sample_zipkin_dataset(),
    strict=true,
  )
  assert_eq(zipkin_store.trace_count(), 2)
}
```

## Conformance, Benchmarks, and Releases

See [CONFORMANCE.md](./CONFORMANCE.md) for the Grafana Tempo `v2.9.5` clause-by-clause conformance report and differential audit ledger, [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md) for evaluation bounds, [BENCHMARKS.md](./BENCHMARKS.md) for release measurements, [CHANGELOG.md](./CHANGELOG.md) for release notes, and [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md) for license provenance.
