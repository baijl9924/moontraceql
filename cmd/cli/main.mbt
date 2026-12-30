///|
fn print_cli_usage() -> Unit {
  println("MoonTraceQL Native/WASM File CLI (stdlib moonbitlang/core/async/fs)")
  println("")
  println("Usage:")
  println(
    "  moon run --target native cmd/cli -- stats [--file <otlp|jaeger|zipkin.json|ndjson>] [--strict] [--json]",
  )
  println(
    "  moon run --target native cmd/cli -- query [--file <path>] [--strict] [--strict-tempo] [--step <dur>] [--empty-buckets <auto|null|zero>] [--json] '<traceql>'",
  )
  println(
    "  moon run --target native cmd/cli -- links [--file <path>] [--strict] [--json] [trace_id]",
  )
  println(
    "  moon run --target native cmd/cli -- diff [--file <path>] [--json] <baseline_id> <candidate_id>",
  )
  println(
    "  moon run --target native cmd/cli -- waterfall [--file <path>] [--json] [trace_id]",
  )
  println(
    "  moon run --target native cmd/cli -- lint [--strict-tempo] [--json] '<traceql>'",
  )
  println("  moon run --target native cmd/cli -- fmt '<traceql>'")
}

///|
priv struct NativeFlags {
  mut file_path : String?
  mut step_str : String?
  mut empty_policy_str : String?
  mut json_mode : Bool
  mut strict_mode : Bool
  mut strict_tempo : Bool
  mut flag_error : String?
  positionals : Array[String]
}

///|
fn fail_native_cli(json_mode : Bool, msg : String) -> Unit {
  if json_mode {
    let m : Map[String, Json] = Map([])
    m["ok"] = Json::boolean(false)
    m["error"] = Json::string(msg)
    println(Json::object(m).stringify())
  } else {
    println("Error: \{msg}")
  }
  @env.exit(1)
}

///|
fn parse_native_flags(args : Array[String], start : Int32) -> NativeFlags {
  let flags : NativeFlags = {
    file_path: None,
    step_str: None,
    empty_policy_str: None,
    json_mode: false,
    strict_mode: false,
    strict_tempo: false,
    flag_error: None,
    positionals: [],
  }
  let mut i = start
  let mut end_of_flags = false
  while i < args.length() {
    let a = args[i]
    if end_of_flags {
      flags.positionals.push(a)
      i = i + 1
    } else if a == "--" {
      end_of_flags = true
      i = i + 1
    } else if a == "--json" {
      flags.json_mode = true
      i = i + 1
    } else if a == "--strict" {
      flags.strict_mode = true
      i = i + 1
    } else if a == "--strict-tempo" {
      flags.strict_tempo = true
      i = i + 1
    } else if a == "--step" {
      if i + 1 < args.length() && !args[i + 1].has_prefix("-") {
        flags.step_str = Some(args[i + 1])
        i = i + 2
      } else {
        flags.flag_error = Some(
          "Flag `--step` requires a duration argument (e.g. `1s`, `500ms`)",
        )
        break
      }
    } else if a == "--empty-buckets" {
      if i + 1 < args.length() && !args[i + 1].has_prefix("-") {
        flags.empty_policy_str = Some(args[i + 1])
        i = i + 2
      } else {
        flags.flag_error = Some(
          "Flag `--empty-buckets` requires `auto`, `null`, or `zero`",
        )
        break
      }
    } else if a == "--file" || a == "-f" {
      if i + 1 < args.length() && !args[i + 1].has_prefix("-") {
        flags.file_path = Some(args[i + 1])
        i = i + 2
      } else {
        flags.flag_error = Some("Flag `\{a}` requires a file path argument")
        break
      }
    } else if a.has_prefix("-") {
      flags.flag_error = Some(
        "Unknown flag `\{a}` (run with `--help` for usage)",
      )
      break
    } else {
      flags.positionals.push(a)
      i = i + 1
    }
  }
  flags
}

///|
async fn load_store_async(
  file_path : String?,
  strict : Bool,
) -> Result[@model.TraceStore, String] {
  let payload = match file_path {
    Some(path) => {
      let text = @fs.read_text(path) catch {
        err => return Err("Failed to read `\{path}`: \{err}")
      }
      text
    }
    None => @tql.extended_otlp_ndjson_dataset()
  }
  let parsed = Ok(@tql.parse_otlp_auto(payload, strict~)) catch {
    err => Err(Show::to_string(err))
  }
  parsed
}

///|
async fn main {
  let args = @env.args()
  let mut idx = 0
  if args.length() > 0 {
    let first = args[0]
    if first != "stats" &&
      first != "query" &&
      first != "links" &&
      first != "diff" &&
      first != "lint" &&
      first != "fmt" &&
      first != "waterfall" &&
      first != "help" &&
      first != "--help" &&
      first != "-h" {
      idx = 1
    }
  }
  if idx >= args.length() {
    print_cli_usage()
    return
  }
  let cmd = args[idx]
  let flags = parse_native_flags(args, idx + 1)
  match flags.flag_error {
    Some(err_msg) => {
      fail_native_cli(flags.json_mode, err_msg)
      return
    }
    None => ()
  }
  match cmd {
    "help" | "--help" | "-h" => print_cli_usage()
    "stats" =>
      match load_store_async(flags.file_path, flags.strict_mode) {
        Err(msg) => fail_native_cli(flags.json_mode, msg)
        Ok(store) =>
          if flags.json_mode {
            println(@tql.store_stats_to_json(store).stringify())
          } else {
            println(@tql.render_store_stats(store))
          }
      }
    "fmt" => {
      if flags.positionals.length() == 0 {
        fail_native_cli(flags.json_mode, "Missing query argument.")
        return
      }
      let formatted = Ok(@tql.format_query(flags.positionals[0])) catch {
        e => Err(Show::to_string(e))
      }
      match formatted {
        Ok(s) => println(s)
        Err(msg) => fail_native_cli(flags.json_mode, msg)
      }
    }
    "lint" => {
      if flags.positionals.length() == 0 {
        fail_native_cli(flags.json_mode, "Missing query argument.")
        return
      }
      let diags = Ok(
        @tql.lint_query(flags.positionals[0], strict_tempo=flags.strict_tempo),
      ) catch {
        e => Err(Show::to_string(e))
      }
      match diags {
        Ok(list) => {
          if flags.json_mode {
            println(@tql.diagnostics_to_json(list).stringify())
          } else if list.length() == 0 {
            println("OK: 0 diagnostics found.")
          } else {
            for i = 0; i < list.length(); i = i + 1 {
              println(Show::to_string(list[i]))
            }
          }
          if @linter.has_errors(list) {
            @env.exit(1)
          }
        }
        Err(msg) => fail_native_cli(flags.json_mode, msg)
      }
    }
    "query" => {
      if flags.positionals.length() == 0 {
        fail_native_cli(flags.json_mode, "Missing query argument.")
        return
      }
      let q = flags.positionals[0]
      let store = match load_store_async(flags.file_path, flags.strict_mode) {
        Ok(s) => s
        Err(msg) => {
          fail_native_cli(flags.json_mode, msg)
          return
        }
      }
      let diags : Array[@linter.Diagnostic]? = Some(
        @tql.lint_query(q, strict_tempo=flags.strict_tempo),
      ) catch {
        err => {
          fail_native_cli(flags.json_mode, Show::to_string(err))
          return
        }
      }
      match diags {
        Some(list) =>
          if @linter.has_errors(list) {
            if flags.json_mode {
              let m : Map[String, Json] = Map([])
              m["ok"] = Json::boolean(false)
              m["diagnostics"] = @tql.diagnostics_to_json(list)
              println(Json::object(m).stringify())
            } else {
              println("Static lint errors:")
              for i = 0; i < list.length(); i = i + 1 {
                println("  \{Show::to_string(list[i])}")
              }
            }
            @env.exit(1)
            return
          }
        None => ()
      }
      match flags.step_str {
        Some(raw_step) => {
          let step_ns = match
            (Ok(@tql.parse_duration_ns(raw_step)) catch {
              e => Err(Show::to_string(e))
            }) {
            Ok(ns) => ns
            Err(msg) => {
              fail_native_cli(flags.json_mode, msg)
              return
            }
          }
          let policy : @engine.EmptyBucketPolicy = match
            flags.empty_policy_str {
            Some(pstr) =>
              match @engine.EmptyBucketPolicy::from_str(pstr) {
                Some(p) => p
                None => {
                  fail_native_cli(
                    flags.json_mode,
                    "Invalid `--empty-buckets` value `\{pstr}` (expected `auto`, `null`, or `zero`)",
                  )
                  return
                }
              }
            None => Auto
          }
          let range_res = Ok(
            @tql.execute_range(
              store,
              q,
              step_ns~,
              empty_policy=policy,
              strict_tempo=flags.strict_tempo,
            ),
          ) catch {
            err => Err(Show::to_string(err))
          }
          match range_res {
            Ok(out) =>
              if flags.json_mode {
                println(@tql.range_metrics_to_json(out).stringify())
              } else {
                println(@tql.render_range_metrics(out))
              }
            Err(msg) => fail_native_cli(flags.json_mode, msg)
          }
        }
        None => {
          let res = Ok(@tql.execute(store, q, strict_tempo=flags.strict_tempo)) catch {
            err => Err(Show::to_string(err))
          }
          match res {
            Ok(out) =>
              if flags.json_mode {
                println(@tql.eval_output_to_json(out).stringify())
              } else {
                println(@tql.render_eval_output(out))
              }
            Err(msg) => fail_native_cli(flags.json_mode, msg)
          }
        }
      }
    }
    "links" => {
      let store = match load_store_async(flags.file_path, flags.strict_mode) {
        Ok(s) => s
        Err(msg) => {
          fail_native_cli(flags.json_mode, msg)
          return
        }
      }
      if flags.positionals.length() > 0 {
        let target_id = flags.positionals[0]
        match @tql.resolve_trace_links(store, target_id) {
          Some(report) =>
            if flags.json_mode {
              println(@tql.trace_links_to_json(report).stringify())
            } else {
              println(@tql.render_trace_links(report))
            }
          None =>
            fail_native_cli(flags.json_mode, "Trace `\{target_id}` not found.")
        }
      } else {
        let links = @tql.resolve_all_links(store)
        if flags.json_mode {
          println(@tql.all_links_to_json(links).stringify())
        } else {
          println(@tql.render_all_links(links))
        }
      }
    }
    "diff" => {
      if flags.positionals.length() < 2 {
        fail_native_cli(
          flags.json_mode,
          "Usage: diff [--file <path>] [--json] <baseline_trace_id> <candidate_trace_id>",
        )
        return
      }
      let store = match load_store_async(flags.file_path, flags.strict_mode) {
        Ok(s) => s
        Err(msg) => {
          fail_native_cli(flags.json_mode, msg)
          return
        }
      }
      let base_id = flags.positionals[0]
      let cand_id = flags.positionals[1]
      match (store.get_trace(base_id), store.get_trace(cand_id)) {
        (Some(base), Some(cand)) => {
          let report = @tql.diff_traces(base, cand)
          if flags.json_mode {
            println(@tql.trace_diff_to_json(report).stringify())
          } else {
            println(@tql.render_trace_diff(report))
          }
        }
        (None, _) =>
          fail_native_cli(
            flags.json_mode,
            "Baseline trace `\{base_id}` not found.",
          )
        (_, None) =>
          fail_native_cli(
            flags.json_mode,
            "Candidate trace `\{cand_id}` not found.",
          )
      }
    }
    "waterfall" => {
      let store = match load_store_async(flags.file_path, flags.strict_mode) {
        Ok(s) => s
        Err(msg) => {
          fail_native_cli(flags.json_mode, msg)
          return
        }
      }
      let target_id = if flags.positionals.length() > 0 {
        flags.positionals[0]
      } else if store.traces.length() > 0 {
        store.traces[0].trace_id
      } else {
        "tr-checkout-502"
      }
      match store.get_trace(target_id) {
        Some(tr) =>
          if flags.json_mode {
            println(@tql.trace_waterfall_to_json(tr).stringify())
          } else {
            println(@tql.render_critical_path(@tql.critical_path(tr)))
            println(@tql.render_waterfall(tr))
          }
        None =>
          fail_native_cli(flags.json_mode, "Trace `\{target_id}` not found.")
      }
    }
    other => fail_native_cli(flags.json_mode, "Unknown subcommand: \{other}")
  }
}
