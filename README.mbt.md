# MoonTraceQL (`baijl9924/moontraceql`, v0.2.0)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine (Tempo 2.9.x reference subset), static semantic validator/linter, lossless canonical formatter, bounded Thompson NFA regex engine, OTLP JSON/NDJSON store, critical-path analyzer, trace latency diff tool, and cross-target CLI. Zero external dependencies, compiling to WasmGC, Wasm, JavaScript, and Native.

Live browser playground: https://baijl9924.github.io/moontraceql/

## Quick Start

```bash
# Run the built-in 8-scenario showcase (microservices + AI Agent MCP traces)
moon run cmd/main -- demo

# Query an OpenTelemetry Collector NDJSON export
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1'

# Validate a strict OTLP Collector export (32-hex traceId / 16-hex spanId / 64-bit intValue)
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json

# Static lint (exits non-zero on Error diagnostics) and lossless format
moon run cmd/main -- lint '{ .service.name =~ ".*" } >> {} >> { duration > "slow" }'
moon run cmd/main -- fmt '{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }'

# Critical-path bottleneck summary and ASCII waterfall
moon run cmd/main -- waterfall tr-checkout-502
```

## Library Usage (Executable Doc-Tests)

```mbt check
///|
test "readme: query microservices and AI agent OTLP traces with Tempo 2.9.x semantics" {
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

  // 3. Bilateral &>> returns both participating LHS and RHS spans (`gw-01`, `db-01`)
  let both = @moontraceql.execute(
    store, "{ resource.service.name = \"api-gateway\" } &>> { span.db.system = \"postgresql\" && span:status = error }",
  )
  match both {
    TraceResults(traces) =>
      assert_eq(traces[0].matched_span_ids, ["gw-01", "db-01"])
    _ => fail("expected bilateral trace results")
  }

  // 4. Snapshot TraceQL Metrics with multi-quantile support
  let metrics = @moontraceql.execute(
    store, "{} | quantile_over_time(span:duration, 0.5, 0.95) by (resource.service.name)",
  )
  match metrics {
    MetricResults(m) => assert_eq(m.series.length(), 12)
    _ => fail("expected metric results")
  }

  // 5. Lossless canonical formatting and static lint
  let formatted = @moontraceql.format_query(
    "{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }",
  )
  assert_eq(formatted, "{ duration > 619999us && (2 ^ 3) ^ 2 = 64 }")
  let diags = @moontraceql.lint_query("{ .service.name =~ \".*\" }")
  assert_eq(diags.length(), 2)

  // 6. Time-bucketed range metrics (2s step with Auto vs Null empty-bucket policy)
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

## Scope & Known Limitations

See [README.md](./README.md) for the full Tempo 2.9.x compatibility matrix, OTLP strict vs lenient ID rules, snapshot vs time-bucketed metrics boundary, and [BENCHMARKS.md](./BENCHMARKS.md) for reproducible performance measurements.
