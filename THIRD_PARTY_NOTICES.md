# Third-Party Notices and Provenance

MoonTraceQL is licensed under the Apache License, Version 2.0 ([LICENSE](./LICENSE)).

## Dependencies

- `moonbitlang/core` (MoonBit standard library, Apache-2.0): sole library dependency. MoonTraceQL has zero third-party Mooncakes package dependencies and zero C FFI bindings.

## Original Implementation and Historical Note

All source files and test suites in the current repository tree and in every published `mooncakes.io` release (`0.2.0`, `0.3.0`) are original MoonBit code written under the Apache-2.0 license. No source code or test files copied from Grafana Tempo are present in the current source tree or published packages.

Historical note: repository commits `db9ab32` and `941f6c3` previously contained a test file ported from Grafana Tempo `v2.9.5` (`AGPL-3.0-only`). That file was deleted in commit `7133233` and is not part of the current source tree or any published package; it remains under its original `AGPL-3.0-only` license in those historical git revisions.

## External Specifications Referenced

- OpenTelemetry Protocol (OTLP) Specification (Apache-2.0): https://opentelemetry.io/docs/specs/otlp/ and https://github.com/open-telemetry/opentelemetry-proto. Referenced for OTLP/JSON `ExportTraceServiceRequest`, span, resource, event, link, and `AnyValue` wire schemas.
- Grafana Tempo 2.9 TraceQL Documentation (upstream repository https://github.com/grafana/tempo, `AGPL-3.0-only`): https://grafana.com/docs/tempo/v2.9.x/traceql/. Referenced for public TraceQL v2 syntax, operator precedence, intrinsic names, metrics specifications, query hints, and black-box differential behavioral validation run externally outside this repository.
