///|
/// Unified error type returned by high-level `moontraceql` operations.
#derive(Eq, Debug)
pub(all) suberror QueryError {
  OtlpError(@model.OtlpParseError)
  ParseFailure(@parser.ParseError)
  ValidationFailure(Array[@linter.Diagnostic])
  EvalFailure(@engine.EvalError)
}

///|
pub impl Show for QueryError with fn output(self, logger) {
  match self {
    OtlpError(e) => Show::output(e, logger)
    ParseFailure(e) => Show::output(e, logger)
    ValidationFailure(diags) => {
      logger.write_string("Static validation error(s):")
      for i = 0; i < diags.length(); i = i + 1 {
        if diags[i].severity == Error {
          logger.write_string("\n  ")
          Show::output(diags[i], logger)
        }
      }
    }
    EvalFailure(e) => Show::output(e, logger)
  }
}

///|
/// Parses a TraceQL v2 query string into an AST.
pub fn parse_query(source : String) -> @ast.Query raise @parser.ParseError {
  @parser.parse(source)
}

///|
/// Parses and canonically formats a TraceQL v2 query string.
pub fn format_query(source : String) -> String raise @parser.ParseError {
  @ast.format_query(@parser.parse(source))
}

///|
/// A parsed, lint-validated, and plan-compiled TraceQL v2 query with pre-compiled
/// Thompson NFA regex patterns ready for repeated execution across trace stores.
pub struct CompiledQuery {
  source : String
  formatted : String
  ast : @ast.Query
  diagnostics : Array[@linter.Diagnostic]
  strict_tempo : Bool
  priv prepared : @engine.PreparedQuery
}

///|
/// Returns the number of pre-compiled Thompson NFA regexes cached inside this query.
pub fn CompiledQuery::cached_regex_count(self : CompiledQuery) -> Int32 {
  self.prepared.cached_regex_count()
}

///|
/// Parses a TraceQL v2 query and runs static semantic validation and performance linting.
/// Set `strict_tempo=true` to also reject MoonTraceQL extensions not implemented in
/// Grafana Tempo v2.9.5 (`parent`, `parent.*`, `childCount`, scalar pipelines/arithmetic,
/// and metrics `by(...)` with more than 7 attributes).
pub fn lint_query(
  source : String,
  strict_tempo~ : Bool = false,
) -> Array[@linter.Diagnostic] raise @parser.ParseError {
  @linter.lint(@parser.parse(source), strict_tempo~)
}

///|
/// Parses, validates, and compiles a TraceQL v2 query once for repeated execution.
pub fn compile_query(
  source : String,
  strict_tempo~ : Bool = false,
) -> CompiledQuery raise QueryError {
  let ast = @parser.parse(source) catch { e => raise ParseFailure(e) }
  let diagnostics = @linter.lint(ast, strict_tempo~)
  if @linter.has_errors(diagnostics) {
    raise ValidationFailure(diagnostics)
  }
  let prepared = @engine.compile(ast) catch { e => raise EvalFailure(e) }
  {
    source,
    formatted: @ast.format_query(ast),
    ast,
    diagnostics,
    strict_tempo,
    prepared,
  }
}

///|
/// Executes a pre-compiled `CompiledQuery` against an in-memory `TraceStore`.
pub fn execute_compiled(
  store : @model.TraceStore,
  compiled : CompiledQuery,
  limits~ : @engine.EvalLimits = @engine.EvalLimits::default(),
) -> @engine.EvalOutput raise QueryError {
  @engine.eval_prepared(store, compiled.prepared, limits~) catch {
    e => raise EvalFailure(e)
  }
}

///|
/// Evaluates a pre-compiled `CompiledQuery` over evenly spaced time buckets.
pub fn execute_range_compiled(
  store : @model.TraceStore,
  compiled : CompiledQuery,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : @engine.EmptyBucketPolicy = Auto,
  limits~ : @engine.EvalLimits = @engine.EvalLimits::default(),
) -> @engine.RangeMetricsResult raise QueryError {
  @engine.eval_range_prepared(
    store,
    compiled.prepared,
    step_ns~,
    start_ns~,
    end_ns~,
    empty_policy~,
    limits~,
  ) catch {
    e => raise EvalFailure(e)
  }
}

///|
/// Parses an OpenTelemetry OTLP/JSON `ExportTraceServiceRequest` payload into an indexed `TraceStore`.
pub fn parse_otlp_json(
  json_text : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_otlp_json(json_text, strict~)
}

///|
/// Parses newline-delimited OpenTelemetry OTLP JSON (Collector file exporter format).
pub fn parse_otlp_ndjson(
  ndjson_text : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_otlp_ndjson(ndjson_text, strict~)
}

///|
/// Parses a Jaeger Query API JSON payload (`{ "data": [...] }` or single trace object).
pub fn parse_jaeger_json(
  json_text : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_jaeger_json(json_text, strict~)
}

///|
/// Parses a Zipkin v2 JSON span array (flat `[span, ...]` or nested `[[span, ...], ...]`).
pub fn parse_zipkin_v2_json(
  json_text : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_zipkin_v2_json(json_text, strict~)
}

///|
/// Auto-detects and parses OTLP JSON, OTLP batch arrays, OTLP NDJSON, Jaeger JSON,
/// or Zipkin v2 JSON span arrays into an indexed `TraceStore`.
pub fn parse_traces_auto(
  payload : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_traces_auto(payload, strict~)
}

///|
/// Auto-detects and parses OTLP JSON, OTLP batch arrays, OTLP NDJSON, Jaeger JSON,
/// or Zipkin v2 JSON span arrays. Alias of `parse_traces_auto`.
pub fn parse_otlp_auto(
  payload : String,
  strict~ : Bool = false,
) -> @model.TraceStore raise @model.OtlpParseError {
  @model.parse_otlp_auto(payload, strict~)
}

///|
/// Compiles, validates (rejecting Error-severity static diagnostics), and executes
/// a TraceQL v2 query string against an existing `TraceStore`.
pub fn execute(
  store : @model.TraceStore,
  query_source : String,
  strict_tempo~ : Bool = false,
  limits~ : @engine.EvalLimits = @engine.EvalLimits::default(),
) -> @engine.EvalOutput raise QueryError {
  let compiled = compile_query(query_source, strict_tempo~)
  execute_compiled(store, compiled, limits~)
}

///|
/// Low-level execution entry point that skips static linter validation (engine
/// runtime invariants such as post-metrics and quantile bounds still apply).
pub fn execute_unchecked(
  store : @model.TraceStore,
  query_source : String,
) -> @engine.EvalOutput raise QueryError {
  let query = @parser.parse(query_source) catch { e => raise ParseFailure(e) }
  @engine.eval(store, query) catch {
    e => raise EvalFailure(e)
  }
}

///|
/// Parses a TraceQL duration literal string (such as `"500ms"`, `"1s"`, `"1m30s"`)
/// into nanoseconds using the TraceQL lexer.
pub fn parse_duration_ns(raw : String) -> Int64 raise @parser.ParseError {
  let tokens = @lexer.tokenize(raw) catch {
    err => raise @parser.LexFailure(err, raw)
  }
  if tokens.length() == 2 {
    match (tokens[0].kind, tokens[1].kind) {
      (DurationLit(ns), Eof) => return ns
      _ => ()
    }
  }
  raise @parser.SyntaxError(
    "Expected a positive duration literal such as `500ms`, `1s`, or `1m`",
    tokens[0].span,
    raw,
  )
}

///|
/// Compiles, validates, and evaluates a time-bucketed TraceQL range metrics query.
pub fn execute_range(
  store : @model.TraceStore,
  query_source : String,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : @engine.EmptyBucketPolicy = Auto,
  strict_tempo~ : Bool = false,
  limits~ : @engine.EvalLimits = @engine.EvalLimits::default(),
) -> @engine.RangeMetricsResult raise QueryError {
  let compiled = compile_query(query_source, strict_tempo~)
  execute_range_compiled(
    store,
    compiled,
    step_ns~,
    start_ns~,
    end_ns~,
    empty_policy~,
    limits~,
  )
}

///|
/// Formats a `RangeMetricsResult` into readable terminal text with an ASCII sparkline.
pub fn render_range_metrics(result : @engine.RangeMetricsResult) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "Metric (range): \{result.metric_name} (series=\{result.series.length()}, buckets=\{result.bucket_count}, step=\{@model.format_duration_ns(result.step_ns)}, empty=\{result.empty_policy.to_string()}):\n",
  )
  let bars : Array[Char] = ['.', ':', '-', '=', '+', '*', '#', '@']
  for i = 0; i < result.series.length(); i = i + 1 {
    let s = result.series[i]
    let lbl = StringBuilder()
    lbl.write_char('{')
    for j = 0; j < s.labels.length(); j = j + 1 {
      if j > 0 {
        lbl.write_string(", ")
      }
      let (k, v) = s.labels[j]
      lbl.write_string("\{k}=\"\{v}\"")
    }
    lbl.write_char('}')
    let mut max_v = 0.0
    for b = 0; b < s.points.length(); b = b + 1 {
      match s.points[b].value {
        Some(v) if v > max_v => max_v = v
        _ => ()
      }
    }
    let spark = StringBuilder()
    for b = 0; b < s.points.length(); b = b + 1 {
      match s.points[b].value {
        None => spark.write_char('_')
        Some(v) =>
          if max_v <= 0.0 || v <= 0.0 {
            spark.write_char('.')
          } else {
            let idx_f = (v / max_v * (bars.length() - 1).to_double()).round()
            let mut idx = idx_f.to_int()
            if idx < 0 {
              idx = 0
            } else if idx >= bars.length() {
              idx = bars.length() - 1
            }
            spark.write_char(bars[idx])
          }
      }
    }
    buf.write_string("  \{lbl.to_string()} [\{spark.to_string()}]\n")
    for b = 0; b < s.points.length(); b = b + 1 {
      let pt = s.points[b]
      let rel = @model.format_duration_ns(pt.timestamp_ns - result.start_ns)
      buf.write_string(
        "      +\{rel}: \{pt.formatted_value} (samples=\{pt.sample_count}/\{pt.matched_span_count})\n",
      )
    }
  }
  buf.to_string()
}

///|
/// One-shot convenience helper: decodes OTLP/JSON traces and evaluates a TraceQL v2 query.
pub fn query_otlp(
  otlp_json : String,
  query_source : String,
  strict~ : Bool = false,
  strict_tempo~ : Bool = false,
) -> @engine.EvalOutput raise QueryError {
  let store = @model.parse_otlp_json(otlp_json, strict~) catch {
    e => raise OtlpError(e)
  }
  execute(store, query_source, strict_tempo~)
}

///|
/// Computes the wall-clock critical path and per-service self-time breakdown for a trace.
pub fn critical_path(trace : @model.Trace) -> @engine.CriticalPathReport {
  @engine.compute_critical_path(trace)
}

///|
/// Compares two traces to surface critical-path shifts, latency regressions, and N+1 call loops.
pub fn diff_traces(
  baseline : @model.Trace,
  candidate : @model.Trace,
) -> @engine.TraceDiffReport {
  @engine.diff_traces(baseline, candidate)
}

///|
/// Resolves outgoing and incoming cross-trace `span.links` for a single trace in `store`.
pub fn resolve_trace_links(
  store : @model.TraceStore,
  trace_id : String,
) -> @engine.TraceLinksReport? {
  @engine.resolve_trace_links(store, trace_id)
}

///|
/// Resolves every `span.link` across all traces in `store`.
pub fn resolve_all_links(
  store : @model.TraceStore,
) -> Array[@engine.ResolvedSpanLink] {
  @engine.resolve_all_links(store)
}

///|
/// Returns deduplicated trace IDs in `store` linked to `trace_id` via `span.links`.
pub fn lookup_linked_traces(
  store : @model.TraceStore,
  trace_id : String,
) -> Array[String] {
  @engine.lookup_linked_traces(store, trace_id)
}

///|
/// Formats a `TraceLinksReport` into readable terminal text.
pub fn render_trace_links(report : @engine.TraceLinksReport) -> String {
  @engine.render_trace_links(report)
}

///|
/// Formats a store-wide list of resolved span links into readable terminal text.
pub fn render_all_links(links : Array[@engine.ResolvedSpanLink]) -> String {
  @engine.render_all_links(links)
}

///|
/// Formats a `TraceDiffReport` into a readable terminal regression summary.
pub fn render_trace_diff(report : @engine.TraceDiffReport) -> String {
  @engine.render_trace_diff(report)
}

///|
/// Renders an OpenTelemetry trace as an ASCII waterfall timeline.
pub fn render_waterfall(
  trace : @model.Trace,
  matched_span_ids~ : Array[String] = [],
  highlight_critical_path~ : Bool = true,
  bar_width~ : Int32 = 36,
) -> String {
  @engine.render_waterfall(
    trace,
    matched_span_ids~,
    highlight_critical_path~,
    bar_width~,
  )
}

///|
/// Formats a `CriticalPathReport` into a readable terminal summary.
pub fn render_critical_path(report : @engine.CriticalPathReport) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "Critical Path for trace \{report.trace_id} (total \{@model.format_duration_ns(report.total_duration_ns)}):\n",
  )
  buf.write_string("  Service Bottleneck Breakdown:\n")
  for i = 0; i < report.service_breakdown.length(); i = i + 1 {
    let svc = report.service_breakdown[i]
    let bar_len = (svc.pct_of_trace / 4.0).round().to_int()
    let clamped = if bar_len < 1 && svc.self_time_ns > 0L {
      1
    } else if bar_len > 25 {
      25
    } else {
      bar_len
    }
    let bar = String::make(clamped, '#')
    buf.write_string(
      "    - \{svc.service_name}: \{@model.format_duration_ns(svc.self_time_ns)} (\{svc.pct_of_trace}%) [\{bar}]\n",
    )
  }
  if report.unattributed_duration_ns > 0L {
    buf.write_string(
      "    - (unattributed outside selected root): \{@model.format_duration_ns(report.unattributed_duration_ns)}\n",
    )
  }
  for i = 0; i < report.data_quality_notes.length(); i = i + 1 {
    buf.write_string("  Note: \{report.data_quality_notes[i]}\n")
  }
  buf.to_string()
}

///|
/// Renders `EvalOutput` (matched traces or TraceQL metrics) into clean terminal text.
pub fn render_eval_output(output : @engine.EvalOutput) -> String {
  let buf = StringBuilder()
  match output {
    TraceResults(traces) => {
      buf.write_string("Matched \{traces.length()} trace(s):\n")
      for i = 0; i < traces.length(); i = i + 1 {
        let t = traces[i]
        buf.write_string(
          "  [\{i + 1}] trace=\{t.trace_id} root=\{t.root_service_name}:\{t.root_name} total=\{@model.format_duration_ns(t.trace_duration_ns)} matched_spans=\{t.matched_span_ids.length()}\n",
        )
        for j = 0; j < t.rows.length(); j = j + 1 {
          let row = t.rows[j]
          buf.write_string(
            "      - span=\{row.span_id} (\{row.service_name}:\{row.span_name}) dur=\{@model.format_duration_ns(row.duration_ns)} status=\{row.status.to_string()}",
          )
          if row.fields.length() > 0 {
            buf.write_string(" | ")
            for k = 0; k < row.fields.length(); k = k + 1 {
              if k > 0 {
                buf.write_string(", ")
              }
              let (fname, fval) = row.fields[k]
              buf.write_string("\{fname}=\{fval.to_display_string()}")
            }
          }
          buf.write_char('\n')
        }
      }
    }
    MetricResults(m) => {
      buf.write_string(
        "Metric (snapshot): \{m.metric_name} (series=\{m.series.length()}, window=\{((m.window_secs * 100.0).round() / 100.0)}s):\n",
      )
      for i = 0; i < m.series.length(); i = i + 1 {
        let s = m.series[i]
        let lbl = StringBuilder()
        lbl.write_char('{')
        for j = 0; j < s.labels.length(); j = j + 1 {
          if j > 0 {
            lbl.write_string(", ")
          }
          let (k, v) = s.labels[j]
          lbl.write_string("\{k}=\"\{v}\"")
        }
        lbl.write_char('}')
        let sample_note = if s.sample_count == s.matched_span_count {
          "samples=\{s.sample_count}"
        } else {
          "samples=\{s.sample_count}/\{s.matched_span_count} matched"
        }
        buf.write_string(
          "  \{lbl.to_string()} => \{s.formatted_value} (\{sample_note})\n",
        )
        if s.buckets.length() > 0 {
          for b = 0; b < s.buckets.length(); b = b + 1 {
            let bkt = s.buckets[b]
            let bar = String::make(bkt.count * 3, '#')
            buf.write_string("      le<=\{bkt.le_label}: \{bkt.count} \{bar}\n")
          }
        }
      }
    }
  }
  buf.to_string()
}
