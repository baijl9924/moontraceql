# MoonTraceQL (`baijl9924/moontraceql`, v0.2.0)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine targeting Grafana Tempo 2.9.x (`v2.9.5`) semantics, with a static semantic validator/linter, canonical formatter, bounded RE2-compatible Thompson NFA regex engine, OTLP JSON/NDJSON store, critical-path analyzer, trace latency diff tool, and cross-target CLI. Zero external dependencies, compiling to WasmGC, Wasm, JavaScript, and Native.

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

# Query an OpenTelemetry Collector NDJSON export
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1'

# Two-stage TraceQL Metrics with topk and exemplars hint
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{} | count_over_time() by (resource.service.name) | topk(3) with (exemplars = true)'

# Validate a strict OTLP Collector export (32-hex traceId / 16-hex spanId / 64-bit intValue)
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json

# Static lint (exits non-zero on Error diagnostics) and canonical format
moon run cmd/main -- lint '{ .service.name =~ ".*" } >> {} >> { duration > "slow" }'
moon run cmd/main -- fmt '{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }'

# Critical-path bottleneck summary and ASCII waterfall
moon run cmd/main -- waterfall tr-checkout-502
```

## Library Usage (Executable Doc-Tests)

```mbt check
///|
test "readme: query microservices and AI agent OTLP traces with TraceQL v2 semantics" {
  // 1. Parse an OpenTelemetry OTLP/JSON payload into an indexed TraceStore
  let store = @moontraceql.parse_otlp_json(@moontraceql.sample_otlp_dataset())
  assert_eq(store.trace_count(), 3)

  // 2. Standard >> returns matching RHS spans only (`db-01`), so count() = 1 holds
  let res = @moontraceql.execute(
    store, "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && span:status = error } | count() = 1 | select(resource.service.name, name, span:duration)",
  )
  match res {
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

  // 4. Missing attributes return false under !=
  match @moontraceql.execute(store, "{ span.db.system != \"postgresql\" }") {
    TraceResults(traces) => assert_eq(traces.length(), 0)
    _ => fail("expected 0 matches for missing attribute !=")
  }

  // 5. Two-stage TraceQL Metrics with multi-quantile, topk, compare, and with(...) hints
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

  // 6. Canonical formatting (preserving exact durations and float literals) and static lint
  let formatted = @moontraceql.format_query(
    "{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }",
  )
  assert_eq(formatted, "{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }")
  let diags = @moontraceql.lint_query("{ .service.name =~ \".*\" }")
  assert_eq(diags.length(), 2)

  // 7. Time-bucketed range metrics (2s step with Auto vs Null empty-bucket policy)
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
}
```

## Conformance, Known Differences & Benchmarks

See [README.md](./README.md) for the compatibility matrix, intentional extensions, license attribution, and [BENCHMARKS.md](./BENCHMARKS.md) for reproducible performance measurements.
