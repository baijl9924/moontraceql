# Third-Party Notices and Provenance

MoonTraceQL is licensed under the Apache License, Version 2.0 ([LICENSE](./LICENSE)).

## Dependencies

- `moonbitlang/core` (MoonBit standard library, Apache-2.0): sole library dependency. MoonTraceQL has zero third-party Mooncakes package dependencies and zero C FFI bindings.

## Clean-Room Authorship Attestation and Historical Note

All source files and test suites in the current repository tree and in every published `mooncakes.io` release (`0.2.0`, `0.3.0`, `0.3.1`) are original MoonBit implementations written under the Apache-2.0 license. No source code or test files from Grafana Tempo are present in the current source tree or published packages, and no AGPL-3.0 code was translated into the MoonBit engine; query grammar, intrinsic semantics, and logarithmic bucketing/quantile behavior were implemented clean-room from public TraceQL documentation and verified via external black-box differential runs against a compiled Tempo `v2.9.5` binary kept outside this repository.

Historical note: repository commits `db9ab32` and `941f6c3` previously contained a test file ported from Grafana Tempo `v2.9.5` (`AGPL-3.0-only`). That file was deleted in commit `7133233` and is not part of the current source tree or any published package; git history was intentionally left unrewritten and those historical revisions remain under their original `AGPL-3.0-only` license.

## External Specifications Referenced

- OpenTelemetry Protocol (OTLP) Specification (Apache-2.0): https://opentelemetry.io/docs/specs/otlp/ and https://github.com/open-telemetry/opentelemetry-proto. Referenced for OTLP/JSON `ExportTraceServiceRequest`, span, resource, event, link, and `AnyValue` wire schemas.
- Grafana Tempo 2.9 TraceQL Documentation (upstream repository https://github.com/grafana/tempo, `AGPL-3.0-only`): https://grafana.com/docs/tempo/v2.9.x/traceql/. Referenced for public TraceQL syntax, operator precedence, intrinsic names, metrics specifications, query hints, and external black-box differential behavioral validation.
- Jaeger JSON Query API Schema (Apache-2.0): https://github.com/jaegertracing/jaeger. Referenced for `data[]`, `processes`, `references` (`CHILD_OF`/`FOLLOWS_FROM`), and tag/log decoding in `model/importers.mbt`.
- Zipkin v2 Span Model Specification (Apache-2.0): https://zipkin.io/zipkin-api/ and https://github.com/openzipkin/zipkin-api. Referenced for v2 span arrays, `localEndpoint`/`remoteEndpoint`, `annotations`, and `tags` decoding in `model/importers.mbt`.
- Go `regexp/syntax` (RE2) Reference (BSD-3-Clause): https://pkg.go.dev/regexp/syntax. Referenced for RE2 regular expression syntax and external black-box differential verification of MoonTraceQL's Thompson NFA engine.
