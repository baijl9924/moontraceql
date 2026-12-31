///|
let usage : String =
  #|MoonTraceQL runs TraceQL on trace files as Grafana Tempo v2.9.5 would.
  #|
  #|Commands
  #|  query '<traceql>'          Search traces or compute metrics
  #|  lint '<traceql>'           Report errors and pitfalls; exits with 1 on errors
  #|  fmt '<traceql>'            Print the query in its canonical form
  #|  stats                      Count traces, spans, services and errors
  #|  waterfall [trace]          Show a trace and its critical path
  #|  diff <baseline> <trace>    Compare two traces service by service
  #|  links [trace]              Follow span links between traces
  #|  demo                       A tour on built-in traces
  #|
  #|Options
  #|  -f, --file <path>          OTLP/JSON, Collector NDJSON, Jaeger or Zipkin v2;
  #|                             built-in traces without it
  #|  --json                     Print JSON
  #|  --strict                   Require 32- and 16-digit hexadecimal IDs
  #|  --dialect <name>           tempo-2.9.5 (default) or extended
  #|  --expect <some|none|n>     query: exit with 1 unless that many traces match
  #|  --step <duration>          query: time series with this step
  #|  --empty-buckets <policy>   With --step: auto (default), null or zero
