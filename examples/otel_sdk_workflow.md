# End-to-End Workflow: MoonBit OpenTelemetry SDK -> Collector -> MoonTraceQL

This walkthrough verifies how an external MoonBit project consumes `baijl9924/moontraceql` and analyzes OTLP/JSON traces produced by [`moonbit-community/opentelemetry.mbt`](https://github.com/moonbit-community/opentelemetry.mbt) (or an OpenTelemetry Collector file exporter).

## 1. OTLP/JSON Wire Compatibility

`moonbit-community/opentelemetry.mbt` exports spans via OTLP/HTTP JSON (`ExportTraceServiceRequest`) with 32-character lowercase hex `traceId`, 16-character lowercase hex `spanId`, empty `""` for root `parentSpanId`, nanosecond string timestamps, and typed `AnyValue` attributes.

Verify the strict fixture locally with MoonTraceQL's `--strict` flag:

```bash
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json
moon run --target native cmd/cli -- query --strict --file examples/otel_collector_strict.json \
  '{ resource.service.name = "edge-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1'
```

## 2. Collector File Exporter Pipeline

Point `OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318` from an application instrumented with `moonbit-community/opentelemetry/otlp` at an OpenTelemetry Collector configured with the `file` exporter (writing OTLP NDJSON):

```yaml
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
exporters:
  file:
    path: ./collector_export.ndjson
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [file]
```

Then run offline structural queries, latency diffs, or time-bucketed range metrics directly against the exported NDJSON file:

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  --step 2s --empty-buckets auto '{} | count_over_time() by (span:status)'
```

## 3. External MoonBit Module Consumption (`moon.work`)

In MoonBit v1.0+, consume a local checkout of `baijl9924/moontraceql` from an outside module via a workspace `moon.work`:

```text
# moon.work
members = [
  "/path/to/moontraceql",
  "consumer",
]
```

```text
# consumer/moon.mod
name = "demo/otel-consumer"
version = "0.1.0"

import {
  "baijl9924/moontraceql@0.4.0",
}
```

```text
# consumer/moon.pkg
import {
  "baijl9924/moontraceql" @tql,
} for "test"
```

Inside `consumer/consumer_test.mbt`, call `@tql.parse_otlp_json(otlp, strict=true)`, `@tql.execute(store, query)`, and `@tql.execute_range(store, query, step_ns=100_000_000L)`, then run `moon test --deny-warn --target wasm-gc` and `moon test --deny-warn --target native`.

## 4. Packaging Check (`mooncakes.io`)

Validate archive contents before publishing:

```bash
moon package --list
```
