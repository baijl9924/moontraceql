///|
fn print_usage() -> Unit {
  println(
    "MoonTraceQL — Pure-MoonBit OpenTelemetry TraceQL v2 Query Engine & CLI",
  )
  println("")
  println("Usage:")
  println(
    "  moon run cmd/main -- demo                 Run full Microservices + AI Agent observability showcase",
  )
  println(
    "  moon run cmd/main -- query '<traceql>'    Execute a TraceQL v2 query against the sample OTLP store",
  )
  println(
    "  moon run cmd/main -- lint  '<traceql>'    Run static semantic checks & performance linter",
  )
  println(
    "  moon run cmd/main -- fmt   '<traceql>'    Pretty-print a TraceQL query in canonical form",
  )
  println(
    "  moon run cmd/main -- waterfall [trace_id] Render critical-path report & ASCII waterfall",
  )
  println("  moon run cmd/main -- help                 Show this usage guide")
}

///|
fn run_demo() -> Unit {
  println(
    "==========================================================================",
  )
  println(
    " MoonTraceQL v0.1.0 — Pure-MoonBit OpenTelemetry TraceQL v2 Engine Demo",
  )
  println(
    "==========================================================================",
  )
  let store = @tql.parse_otlp_json(@tql.sample_otlp_dataset()) catch {
    err => {
      println("Failed to parse OTLP dataset: \{Show::to_string(err)}")
      return
    }
  }
  println(
    "Loaded OTLP/JSON store: \{store.trace_count()} traces, \{store.span_count()} spans\n",
  )

  let showcase_queries : Array[(String, String)] = [
    (
      "1. Structural Descendant Query (Gateway -> Postgres Error)", "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && status = error } | select(resource.service.name, name, duration, status)",
    ),
    (
      "2. AI Agent GenAI Guardrail Query (High-token agent calling failing sql_* MCP tool)",
      "{ resource.service.name = \"agent-orchestrator\" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ \"^sql_.*\" && status = error } | select(resource.service.name, span.gen_ai.tool.name, statusMessage)",
    ),
    (
      "3. Negated Structural Health Check (Gateway traces with NO error descendants)",
      "{ resource.service.name = \"api-gateway\" } !>> { status = error } | select(resource.service.name, span.http.status_code, duration)",
    ),
    (
      "4. Event + Parent-Scope Correlation (Exception inside slow Stripe charge)",
      "{ event:name = \"exception\" && parent.resource.service.name = \"api-gateway\" } | select(resource.service.name, event.exception.type, span.retries)",
    ),
    (
      "5. TraceQL Metrics: P95 Latency by Service", "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
    ),
    (
      "6. TraceQL Metrics: Error Count by Service", "{ status = error } | count_over_time() by (resource.service.name)",
    ),
    (
      "7. TraceQL Metrics: Payment Service Latency Histogram", "{ resource.service.name = \"payment-svc\" } | histogram_over_time(duration)",
    ),
  ]

  for i = 0; i < showcase_queries.length(); i = i + 1 {
    let (title, q) = showcase_queries[i]
    println("--- \{title} ---")
    println("Query: \{q}")
    let output = Ok(@tql.execute(store, q)) catch {
      err => Err(Show::to_string(err))
    }
    match output {
      Ok(res) => println(@tql.render_eval_output(res))
      Err(msg) => println("Error: \{msg}\n")
    }
  }

  println("--- 8. Static Linter Showcase (Detecting Anti-Patterns & Bugs) ---")
  let messy_query = "{ .service.name =~ \".*\" } >> {} >> { duration > \"slow\" } | select(name, name)"
  println("Query: \{messy_query}")
  let lint_res = Ok(@tql.lint_query(messy_query)) catch {
    err => Err(Show::to_string(err))
  }
  match lint_res {
    Ok(diags) =>
      for i = 0; i < diags.length(); i = i + 1 {
        println("  \{Show::to_string(diags[i])}")
      }
    Err(msg) => println(msg)
  }
  println("")

  println("--- 9. Critical-Path Bottleneck Analysis & ASCII Waterfall ---")
  match store.get_trace("tr-checkout-502") {
    Some(tr) => {
      let cp = @tql.critical_path(tr)
      println(@tql.render_critical_path(cp))
      println(@tql.render_waterfall(tr, matched_span_ids=["pay-01", "db-01"]))
    }
    None => ()
  }
  println("")
  match store.get_trace("tr-agent-guardrail") {
    Some(tr) => {
      let cp = @tql.critical_path(tr)
      println(@tql.render_critical_path(cp))
      println(
        @tql.render_waterfall(tr, matched_span_ids=["ag-root", "ag-tool-1"]),
      )
    }
    None => ()
  }
}

///|
fn main {
  let args = @env.args()
  // Normalize CLI args across targets (some targets pass program name at index 0)
  let mut idx = 0
  if args.length() > 0 {
    let first = args[0]
    if first != "demo" &&
      first != "query" &&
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
    run_demo()
    return
  }
  let cmd = args[idx]
  match cmd {
    "demo" => run_demo()
    "help" | "--help" | "-h" => print_usage()
    "fmt" => {
      if idx + 1 >= args.length() {
        println(
          "Missing query argument. Example: moon run cmd/main -- fmt '{ status = error }'",
        )
        return
      }
      let q = args[idx + 1]
      let formatted = Ok(@tql.format_query(q)) catch {
        e => Err(Show::to_string(e))
      }
      match formatted {
        Ok(s) => println(s)
        Err(msg) => println(msg)
      }
    }
    "lint" => {
      if idx + 1 >= args.length() {
        println(
          "Missing query argument. Example: moon run cmd/main -- lint '{ .service.name =~ \".*\" }'",
        )
        return
      }
      let q = args[idx + 1]
      let diags = Ok(@tql.lint_query(q)) catch { e => Err(Show::to_string(e)) }
      match diags {
        Ok(list) =>
          if list.length() == 0 {
            println("OK: 0 diagnostics found.")
          } else {
            for i = 0; i < list.length(); i = i + 1 {
              println(Show::to_string(list[i]))
            }
          }
        Err(msg) => println(msg)
      }
    }
    "query" => {
      if idx + 1 >= args.length() {
        println(
          "Missing query argument. Example: moon run cmd/main -- query '{ status = error }'",
        )
        return
      }
      let q = args[idx + 1]
      let store = @tql.parse_otlp_json(@tql.sample_otlp_dataset()) catch {
        err => {
          println(Show::to_string(err))
          return
        }
      }
      let diags : Array[@linter.Diagnostic]? = Some(@tql.lint_query(q)) catch {
        err => {
          println(Show::to_string(err))
          return
        }
      }
      match diags {
        Some(list) =>
          if @linter.has_errors(list) {
            println("Static lint errors:")
            for i = 0; i < list.length(); i = i + 1 {
              println("  \{Show::to_string(list[i])}")
            }
            return
          }
        None => ()
      }
      let res = Ok(@tql.execute(store, q)) catch {
        err => Err(Show::to_string(err))
      }
      match res {
        Ok(out) => println(@tql.render_eval_output(out))
        Err(msg) => println(msg)
      }
    }
    "waterfall" => {
      let store = @tql.parse_otlp_json(@tql.sample_otlp_dataset()) catch {
        err => {
          println(Show::to_string(err))
          return
        }
      }
      let target_id = if idx + 1 < args.length() {
        args[idx + 1]
      } else {
        "tr-checkout-502"
      }
      match store.get_trace(target_id) {
        Some(tr) => {
          println(@tql.render_critical_path(@tql.critical_path(tr)))
          println(@tql.render_waterfall(tr))
        }
        None => {
          println("Trace `\{target_id}` not found. Available traces:")
          for i = 0; i < store.traces.length(); i = i + 1 {
            println("  - \{store.traces[i].trace_id}")
          }
        }
      }
    }
    other => {
      println("Unknown subcommand: \{other}")
      print_usage()
    }
  }
}
