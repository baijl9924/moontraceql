///|
let cached_payload : Ref[String] = Ref("")

///|
let cached_strict : Ref[Bool] = Ref(false)

///|
let cached_store : Ref[@model.TraceStore?] = Ref(None)

///|
fn j_obj(entries : Array[(String, Json)]) -> Json {
  let m : Map[String, Json] = Map([])
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    m[k] = v
  }
  Json::object(m)
}

///|
fn round2(val : Double) -> Double {
  (val * 100.0).round() / 100.0
}

///|
fn get_or_parse_store(
  otlp_input : String,
  strict : Bool,
) -> Result[(@model.TraceStore, Double, Bool), String] {
  match cached_store.val {
    Some(s) if cached_strict.val == strict && cached_payload.val == otlp_input =>
      return Ok((s, 0.0, true))
    _ => ()
  }
  let t0 = @bench.monotonic_clock_start()
  let parsed : Result[@model.TraceStore, String] = Ok(
    @tql.parse_otlp_auto(otlp_input, strict~),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let parse_us = @bench.monotonic_clock_end(t0)
  match parsed {
    Ok(s) => {
      cached_payload.val = otlp_input
      cached_strict.val = strict
      cached_store.val = Some(s)
      Ok((s, parse_us / 1000.0, false))
    }
    Err(msg) => Err(msg)
  }
}

///|
/// Returns the built-in 5-trace OpenTelemetry Collector NDJSON dataset.
#export_name("sample_dataset")
pub fn sample_dataset() -> String {
  @tql.extended_otlp_ndjson_dataset()
}

///|
/// Returns the built-in 2-trace Jaeger Query API JSON sample with cross-trace links.
#export_name("sample_jaeger_dataset")
pub fn sample_jaeger_dataset() -> String {
  @tql.sample_jaeger_dataset()
}

///|
/// Returns the built-in 2-trace Zipkin v2 JSON span array sample.
#export_name("sample_zipkin_dataset")
pub fn sample_zipkin_dataset() -> String {
  @tql.sample_zipkin_dataset()
}

///|
/// Parses (or reuses cached) OTLP JSON or NDJSON payload and returns store stats.
/// Individual waterfalls are fetched on demand via `trace_waterfall_json`.
#export_name("inspect_store_json")
pub fn inspect_store_json(otlp_input : String) -> String {
  inspect_store_with_mode_json(otlp_input, false)
}

///|
/// Parses (or reuses cached) OTLP JSON/NDJSON with optional strict 32/16-hex ID validation.
#export_name("inspect_store_with_mode_json")
pub fn inspect_store_with_mode_json(
  otlp_input : String,
  strict : Bool,
) -> String {
  match get_or_parse_store(otlp_input, strict) {
    Err(msg) =>
      j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
    Ok((store, parse_ms, cache_hit)) =>
      j_obj([
        ("ok", Json::boolean(true)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("stats", @tql.store_stats_to_json(store)),
      ]).stringify()
  }
}

///|
/// Builds a waterfall using the default lenient OTLP ID policy.
#export_name("trace_waterfall_json")
pub fn trace_waterfall_json(
  otlp_input : String,
  trace_id : String,
  matched_ids_json : String,
) -> String {
  trace_waterfall_with_mode_json(otlp_input, trace_id, matched_ids_json, false)
}

///|
/// Builds waterfall and critical-path JSON with explicit OTLP ID validation.
#export_name("trace_waterfall_with_mode_json")
pub fn trace_waterfall_with_mode_json(
  otlp_input : String,
  trace_id : String,
  matched_ids_json : String,
  strict : Bool,
) -> String {
  match get_or_parse_store(otlp_input, strict) {
    Err(msg) =>
      j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
    Ok((store, _, _)) =>
      match store.get_trace(trace_id) {
        None =>
          j_obj([
            ("ok", Json::boolean(false)),
            ("error", Json::string("Trace `\{trace_id}` not found")),
          ]).stringify()
        Some(tr) => {
          let matched : Array[String] = []
          let parsed_ids : Result[Json, Error] = Ok(
            @json.parse(matched_ids_json),
          ) catch {
            e => Err(e)
          }
          match parsed_ids {
            Ok(Array(items)) =>
              for i = 0; i < items.length(); i = i + 1 {
                match items[i] {
                  String(s) => matched.push(s)
                  _ => ()
                }
              }
            _ => ()
          }
          j_obj([
            ("ok", Json::boolean(true)),
            (
              "waterfall",
              @tql.trace_waterfall_to_json(tr, matched_span_ids=matched),
            ),
          ]).stringify()
        }
      }
  }
}

///|
/// Parses and canonically formats a TraceQL query string.
#export_name("format_query_json")
pub fn format_query_json(query : String) -> String {
  let res : Result[String, String] = Ok(@tql.format_query(query)) catch {
    err => Err(Show::to_string(err))
  }
  match res {
    Ok(formatted) =>
      j_obj([
        ("ok", Json::boolean(true)),
        ("formatted", Json::string(formatted)),
      ]).stringify()
    Err(msg) =>
      j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
  }
}

///|
/// Executes the MoonTraceQL pipeline (cached OTLP store -> single TraceQL AST
/// parse -> canonical format + static lint -> query evaluation) and returns JSON.
/// Waterfalls are built on demand via `trace_waterfall_json` (only the first
/// matched trace's waterfall is eager-included when matching traces).
#export_name("analyze_query_json")
pub fn analyze_query_json(otlp_input : String, query : String) -> String {
  analyze_query_with_mode_json(otlp_input, query, false)
}

///|
/// Same as `analyze_query_json`, with explicit `strict` OTLP ID validation flag.
#export_name("analyze_query_with_mode_json")
pub fn analyze_query_with_mode_json(
  otlp_input : String,
  query : String,
  strict : Bool,
) -> String {
  analyze_query(otlp_input, query, strict, Tempo295)
}

///|
fn analyze_query(
  otlp_input : String,
  query : String,
  strict : Bool,
  dialect : @tql.Dialect,
) -> String {
  let t_total = @bench.monotonic_clock_start()
  let (store, parse_ms, cache_hit) = match
    get_or_parse_store(otlp_input, strict) {
    Ok(v) => v
    Err(msg) =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("otlp")),
        ("error", Json::string(msg)),
      ]).stringify()
  }

  // Parse TraceQL query ONCE and reuse AST for formatting, linting, and execution.
  let parsed_query : Result[@ast.Query, String] = Ok(@tql.parse_query(query)) catch {
    err => Err(Show::to_string(err))
  }
  let ast_query = match parsed_query {
    Ok(q) => q
    Err(msg) => {
      let total_us = @bench.monotonic_clock_end(t_total)
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("syntax")),
        ("error", Json::string(msg)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    }
  }

  let formatted = @ast.format_query(ast_query)
  let diags = @linter.lint(ast_query, dialect~)
  let has_errors = @linter.has_errors(diags)
  if has_errors {
    let total_us = @bench.monotonic_clock_end(t_total)
    return j_obj([
      ("ok", Json::boolean(true)),
      ("parse_ms", Json::number(round2(parse_ms))),
      ("eval_ms", Json::number(0.0)),
      ("total_ms", Json::number(round2(total_us / 1000.0))),
      ("cache_hit", Json::boolean(cache_hit)),
      ("formatted_query", Json::string(formatted)),
      ("has_lint_errors", Json::boolean(true)),
      ("diagnostics", @tql.diagnostics_to_json(diags)),
      ("result", Json::null()),
      ("waterfalls", Json::array([])),
      ("store_stats", @tql.store_stats_to_json(store)),
    ]).stringify()
  }

  let t_eval = @bench.monotonic_clock_start()
  let eval_res : Result[@engine.EvalOutput, String] = Ok(
    @engine.eval(store, ast_query, dialect~),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let eval_us = @bench.monotonic_clock_end(t_eval)

  match eval_res {
    Err(msg) => {
      let total_us = @bench.monotonic_clock_end(t_total)
      j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("eval")),
        ("error", Json::string(msg)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("eval_ms", Json::number(round2(eval_us / 1000.0))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("formatted_query", Json::string(formatted)),
        ("diagnostics", @tql.diagnostics_to_json(diags)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    }
    Ok(output) => {
      // Only build the primary waterfall eagerly for TraceResults; metrics queries
      // skip waterfall generation until the user opens the Waterfall tab.
      let waterfalls : Array[Json] = []
      match output {
        TraceResults(matched) =>
          if matched.length() > 0 {
            let mt = matched[0]
            match store.get_trace(mt.trace_id) {
              Some(tr) =>
                waterfalls.push(
                  @tql.trace_waterfall_to_json(
                    tr,
                    matched_span_ids=mt.matched_span_ids,
                  ),
                )
              None => ()
            }
          }
        MetricResults(_) => ()
      }
      let total_us = @bench.monotonic_clock_end(t_total)
      j_obj([
        ("ok", Json::boolean(true)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("eval_ms", Json::number(round2(eval_us / 1000.0))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        (
          "explanation",
          match dialect {
            Tempo295 => @tql.explain_json(store, query)
            Extended => Json::null()
          },
        ),
        ("formatted_query", Json::string(formatted)),
        ("has_lint_errors", Json::boolean(false)),
        ("diagnostics", @tql.diagnostics_to_json(diags)),
        ("result", @tql.eval_output_to_json(output)),
        ("waterfalls", Json::array(waterfalls)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    }
  }
}

///|
/// Evaluates a time-bucketed TraceQL range metrics query against the cached store.
/// `step_str` accepts TraceQL duration literals (e.g. `"5s"`, `"10s"`, `"1m"`).
/// `empty_policy_str` accepts `"auto"`, `"null"`, or `"zero"`.
#export_name("analyze_range_query_json")
pub fn analyze_range_query_json(
  otlp_input : String,
  query : String,
  step_str : String,
  empty_policy_str : String,
  strict : Bool,
) -> String {
  analyze_range_query(
    otlp_input,
    query,
    step_str,
    empty_policy_str,
    strict,
    Tempo295,
    None,
    None,
  )
}

///|
fn analyze_range_query(
  otlp_input : String,
  query : String,
  step_str : String,
  empty_policy_str : String,
  strict : Bool,
  dialect : @tql.Dialect,
  start_ns : Int64?,
  end_ns : Int64?,
) -> String {
  let t_total = @bench.monotonic_clock_start()
  let (store, parse_ms, cache_hit) = match
    get_or_parse_store(otlp_input, strict) {
    Ok(v) => v
    Err(msg) =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("otlp")),
        ("error", Json::string(msg)),
      ]).stringify()
  }

  let step_ns = match
    (Ok(@tql.parse_duration_ns(step_str)) catch {
      e => Err(Show::to_string(e))
    }) {
    Ok(ns) => ns
    Err(msg) =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("step")),
        ("error", Json::string(msg)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
  }

  let empty_policy = match
    @engine.EmptyBucketPolicy::from_str(empty_policy_str) {
    Some(p) => p
    None =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("step")),
        (
          "error",
          Json::string(
            "Invalid empty bucket policy `\{empty_policy_str}` (expected `auto`, `null`, or `zero`)",
          ),
        ),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
  }

  let parsed_query : Result[@ast.Query, String] = Ok(@tql.parse_query(query)) catch {
    err => Err(Show::to_string(err))
  }
  let ast_query = match parsed_query {
    Ok(q) => q
    Err(msg) => {
      let total_us = @bench.monotonic_clock_end(t_total)
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("syntax")),
        ("error", Json::string(msg)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    }
  }

  let formatted = @ast.format_query(ast_query)
  let diags = @linter.lint(ast_query, dialect~)
  if @linter.has_errors(diags) {
    let total_us = @bench.monotonic_clock_end(t_total)
    return j_obj([
      ("ok", Json::boolean(true)),
      ("parse_ms", Json::number(round2(parse_ms))),
      ("eval_ms", Json::number(0.0)),
      ("total_ms", Json::number(round2(total_us / 1000.0))),
      ("cache_hit", Json::boolean(cache_hit)),
      ("formatted_query", Json::string(formatted)),
      ("has_lint_errors", Json::boolean(true)),
      ("diagnostics", @tql.diagnostics_to_json(diags)),
      ("result", Json::null()),
      ("waterfalls", Json::array([])),
      ("store_stats", @tql.store_stats_to_json(store)),
    ]).stringify()
  }

  let t_eval = @bench.monotonic_clock_start()
  let range_res : Result[@engine.RangeMetricsResult, String] = Ok(
    @engine.eval_range_metrics(
      store,
      ast_query,
      step_ns~,
      start_ns~,
      end_ns~,
      empty_policy~,
      dialect~,
    ),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let eval_us = @bench.monotonic_clock_end(t_eval)
  let total_us = @bench.monotonic_clock_end(t_total)

  match range_res {
    Err(msg) =>
      j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("eval")),
        ("error", Json::string(msg)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("eval_ms", Json::number(round2(eval_us / 1000.0))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("formatted_query", Json::string(formatted)),
        ("diagnostics", @tql.diagnostics_to_json(diags)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    Ok(range_out) =>
      j_obj([
        ("ok", Json::boolean(true)),
        ("parse_ms", Json::number(round2(parse_ms))),
        ("eval_ms", Json::number(round2(eval_us / 1000.0))),
        ("total_ms", Json::number(round2(total_us / 1000.0))),
        ("cache_hit", Json::boolean(cache_hit)),
        ("formatted_query", Json::string(formatted)),
        ("has_lint_errors", Json::boolean(false)),
        ("diagnostics", @tql.diagnostics_to_json(diags)),
        ("result", @tql.range_metrics_to_json(range_out)),
        ("waterfalls", Json::array([])),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
  }
}

///|
/// Resolves outgoing and incoming cross-trace `span.links` using lenient ID policy.
/// Pass an empty `trace_id` to resolve all span links across the entire store.
#export_name("trace_links_json")
pub fn trace_links_json(otlp_input : String, trace_id : String) -> String {
  trace_links_with_mode_json(otlp_input, trace_id, false)
}

///|
/// Resolves cross-trace `span.links` with explicit strict 32/16-hex ID validation.
/// Pass an empty `trace_id` to resolve all span links across the entire store.
#export_name("trace_links_with_mode_json")
pub fn trace_links_with_mode_json(
  otlp_input : String,
  trace_id : String,
  strict : Bool,
) -> String {
  let (store, _, _) = match get_or_parse_store(otlp_input, strict) {
    Ok(v) => v
    Err(msg) =>
      return j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
  }
  let trimmed = trace_id.trim().to_owned()
  if trimmed.is_empty() {
    let links = @tql.resolve_all_links(store)
    return j_obj([
      ("ok", Json::boolean(true)),
      ("all_links", @tql.all_links_to_json(links)),
    ]).stringify()
  }
  match @tql.resolve_trace_links(store, trimmed) {
    Some(report) =>
      j_obj([
        ("ok", Json::boolean(true)),
        ("links", @tql.trace_links_to_json(report)),
      ]).stringify()
    None =>
      j_obj([
        ("ok", Json::boolean(false)),
        ("error", Json::string("Trace `\{trimmed}` not found")),
      ]).stringify()
  }
}

///|
/// Compares two traces using the default lenient OTLP ID policy.
#export_name("diff_traces_json")
pub fn diff_traces_json(
  otlp_input : String,
  baseline_id : String,
  candidate_id : String,
) -> String {
  diff_traces_with_mode_json(otlp_input, baseline_id, candidate_id, false)
}

///|
/// Computes a trace latency diff with explicit OTLP ID validation.
#export_name("diff_traces_with_mode_json")
pub fn diff_traces_with_mode_json(
  otlp_input : String,
  baseline_id : String,
  candidate_id : String,
  strict : Bool,
) -> String {
  let (store, _, _) = match get_or_parse_store(otlp_input, strict) {
    Ok(v) => v
    Err(msg) =>
      return j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
  }
  match (store.get_trace(baseline_id), store.get_trace(candidate_id)) {
    (Some(base), Some(cand)) => {
      let report = @tql.diff_traces(base, cand)
      j_obj([
        ("ok", Json::boolean(true)),
        ("diff", @tql.trace_diff_to_json(report)),
      ]).stringify()
    }
    (None, _) =>
      j_obj([
        ("ok", Json::boolean(false)),
        ("error", Json::string("Baseline trace `\{baseline_id}` not found")),
      ]).stringify()
    (_, None) =>
      j_obj([
        ("ok", Json::boolean(false)),
        ("error", Json::string("Candidate trace `\{candidate_id}` not found")),
      ]).stringify()
  }
}

///|
/// Runs the classic Cox ReDoS torture pattern `(a?){n}a{n}` on `a^n` and `a^(n-1)b`
/// live in MoonTraceQL's bounded Thompson NFA engine.
#export_name("run_redos_probe_json")
pub fn run_redos_probe_json(repeat_n : Int32) -> String {
  let n = if repeat_n < 5 { 5 } else if repeat_n > 45 { 45 } else { repeat_n }
  let buf = StringBuilder()
  for _i = 0; _i < n; _i = _i + 1 {
    buf.write_string("a?")
  }
  for _i = 0; _i < n; _i = _i + 1 {
    buf.write_char('a')
  }
  let pat = buf.to_string()
  let t_compile = @bench.monotonic_clock_start()
  let re_res : Result[@regex.Regex, String] = Ok(@regex.Regex::compile(pat)) catch {
    err => Err(Show::to_string(err))
  }
  let compile_us = @bench.monotonic_clock_end(t_compile)
  match re_res {
    Err(msg) =>
      j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
    Ok(re) => {
      let pos_input = String::make(n, 'a')
      let neg_input = String::make(n - 1, 'a') + "b"
      let t_pos = @bench.monotonic_clock_start()
      let matched_pos = re.is_full_match(pos_input)
      let pos_us = @bench.monotonic_clock_end(t_pos)
      let t_neg = @bench.monotonic_clock_start()
      let matched_neg = re.is_full_match(neg_input)
      let neg_us = @bench.monotonic_clock_end(t_neg)
      j_obj([
        ("ok", Json::boolean(true)),
        ("n", Json::number(n.to_double())),
        ("pattern_summary", Json::string("(a?){\{n}}a{\{n}}")),
        ("instruction_count", Json::number(re.instruction_count().to_double())),
        ("matched_positive", Json::boolean(matched_pos)),
        ("matched_negative", Json::boolean(matched_neg)),
        ("compile_ms", Json::number(round2(compile_us / 1000.0))),
        ("match_ms", Json::number(round2(pos_us / 1000.0))),
        ("reject_ms", Json::number(round2(neg_us / 1000.0))),
      ]).stringify()
    }
  }
}

///|
fn option_string(options : Json, name : String) -> String? {
  match options {
    Object(m) =>
      match m.get(name) {
        Some(String(s)) => Some(s)
        _ => None
      }
    _ => None
  }
}

///|
fn option_bool(options : Json, name : String) -> Bool {
  match options {
    Object(m) => m.get(name) is Some(True)
    _ => false
  }
}

///|
/// Runs a query with options given as a JSON object. All members are optional:
/// `dialect` (`"tempo-2.9.5"` or `"extended"`), `strict`, `step` (a duration,
/// which selects range evaluation), `empty` (`"auto"`, `"null"`, `"zero"`), and
/// `start_ns` / `end_ns` (decimal strings).
#export_name("analyze_with_options_json")
pub fn analyze_with_options_json(
  otlp_input : String,
  query : String,
  options_json : String,
) -> String {
  fn fail(msg : String) -> String {
    j_obj([
      ("ok", Json::boolean(false)),
      ("stage", Json::string("options")),
      ("error", Json::string(msg)),
    ]).stringify()
  }

  let options = @json.parse(options_json) catch {
    err => return fail("Invalid options JSON: \{err}")
  }
  let dialect = match
    @tql.Dialect::from_str(option_string(options, "dialect").unwrap_or("")) {
    Some(d) => d
    None => return fail("Unknown dialect (use `tempo-2.9.5` or `extended`)")
  }
  let strict = option_bool(options, "strict")
  let step = match option_string(options, "step") {
    Some(s) if s != "" => s
    _ => return analyze_query(otlp_input, query, strict, dialect)
  }
  let bounds : Array[Int64?] = []
  let names = ["start_ns", "end_ns"]
  for i = 0; i < names.length(); i = i + 1 {
    bounds.push(
      match option_string(options, names[i]) {
        Some(raw) =>
          Some(
            @string.parse_int64(raw) catch {
              _ => return fail("`\{names[i]}` must be a decimal string")
            },
          )
        None => None
      },
    )
  }
  analyze_range_query(
    otlp_input,
    query,
    step,
    option_string(options, "empty").unwrap_or("auto"),
    strict,
    dialect,
    bounds[0],
    bounds[1],
  )
}
