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
/// Returns the built-in 5-trace OpenTelemetry Collector NDJSON dataset.
#export_name("sample_dataset")
pub fn sample_dataset() -> String {
  @tql.extended_otlp_ndjson_dataset()
}

///|
/// Parses an OTLP JSON or NDJSON payload and returns store stats plus structured
/// waterfall data for every trace in the store.
#export_name("inspect_store_json")
pub fn inspect_store_json(otlp_input : String) -> String {
  let t0 = @bench.monotonic_clock_start()
  let parsed : Result[@model.TraceStore, String] = Ok(
    @tql.parse_otlp_auto(otlp_input),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let parse_us = @bench.monotonic_clock_end(t0)
  match parsed {
    Err(msg) =>
      j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
    Ok(store) => {
      let wf_map : Map[String, Json] = Map([])
      for i = 0; i < store.traces.length(); i = i + 1 {
        let tr = store.traces[i]
        wf_map[tr.trace_id] = @tql.trace_waterfall_to_json(tr)
      }
      j_obj([
        ("ok", Json::boolean(true)),
        ("parse_ms", Json::number(round2(parse_us / 1000.0))),
        ("stats", @tql.store_stats_to_json(store)),
        ("waterfalls", Json::object(wf_map)),
      ]).stringify()
    }
  }
}

///|
/// Parses and canonically formats a TraceQL v2 query string.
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
/// Executes the full MoonTraceQL pipeline (OTLP parse -> TraceQL parse -> static
/// lint -> query execution -> waterfall projection) and returns structured JSON.
#export_name("analyze_query_json")
pub fn analyze_query_json(otlp_input : String, query : String) -> String {
  let t_parse = @bench.monotonic_clock_start()
  let parsed_store : Result[@model.TraceStore, String] = Ok(
    @tql.parse_otlp_auto(otlp_input),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let parse_us = @bench.monotonic_clock_end(t_parse)
  let store = match parsed_store {
    Ok(s) => s
    Err(msg) =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("otlp")),
        ("error", Json::string(msg)),
      ]).stringify()
  }

  let formatted_res : Result[String, String] = Ok(@tql.format_query(query)) catch {
    err => Err(Show::to_string(err))
  }
  let formatted = match formatted_res {
    Ok(s) => s
    Err(msg) =>
      return j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("syntax")),
        ("error", Json::string(msg)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
  }

  let diags = @tql.lint_query(query) catch { _ => [] }
  let has_errors = @linter.has_errors(diags)
  if has_errors {
    return j_obj([
      ("ok", Json::boolean(true)),
      ("parse_ms", Json::number(round2(parse_us / 1000.0))),
      ("eval_ms", Json::number(0.0)),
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
    @tql.execute(store, query),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let eval_us = @bench.monotonic_clock_end(t_eval)

  match eval_res {
    Err(msg) =>
      j_obj([
        ("ok", Json::boolean(false)),
        ("stage", Json::string("eval")),
        ("error", Json::string(msg)),
        ("formatted_query", Json::string(formatted)),
        ("diagnostics", @tql.diagnostics_to_json(diags)),
        ("store_stats", @tql.store_stats_to_json(store)),
      ]).stringify()
    Ok(output) => {
      let waterfalls : Array[Json] = []
      match output {
        TraceResults(matched) =>
          for i = 0; i < matched.length(); i = i + 1 {
            let mt = matched[i]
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
        MetricResults(_) =>
          for i = 0; i < store.traces.length(); i = i + 1 {
            waterfalls.push(@tql.trace_waterfall_to_json(store.traces[i]))
          }
      }
      j_obj([
        ("ok", Json::boolean(true)),
        ("parse_ms", Json::number(round2(parse_us / 1000.0))),
        ("eval_ms", Json::number(round2(eval_us / 1000.0))),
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
/// Computes a distributed trace latency diff between two traces in the OTLP payload.
#export_name("diff_traces_json")
pub fn diff_traces_json(
  otlp_input : String,
  baseline_id : String,
  candidate_id : String,
) -> String {
  let parsed_store : Result[@model.TraceStore, String] = Ok(
    @tql.parse_otlp_auto(otlp_input),
  ) catch {
    err => Err(Show::to_string(err))
  }
  let store = match parsed_store {
    Ok(s) => s
    Err(msg) =>
      return j_obj([("ok", Json::boolean(false)), ("error", Json::string(msg))]).stringify()
  }
  match (store.get_trace(baseline_id), store.get_trace(candidate_id)) {
    (Some(base), Some(cand)) => {
      let report = @tql.diff_traces(base, cand)
      j_obj([
        ("ok", Json::boolean(true)),
        ("diff", @tql.trace_diff_to_json(report)),
        ("baseline_waterfall", @tql.trace_waterfall_to_json(base)),
        ("candidate_waterfall", @tql.trace_waterfall_to_json(cand)),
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
/// live in MoonTraceQL's linear-time Thompson NFA engine.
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
