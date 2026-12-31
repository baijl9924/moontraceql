///|
/// Runs a few queries and analyses on the built-in traces.
fn demo() -> String raise {
  let store = @tql.parse_traces_auto(@tql.extended_otlp_ndjson_dataset())
  let out = StringBuilder()
  let section = (title : String, body : String) => {
    out.write_string("--- \{title} ---\n\{body.trim_end()}\n\n")
  }
  section("Built-in traces", @tql.render_store_stats(store))
  for example in demo_queries {
    let (title, query) = example
    section(title, "\{query}\n\{@tql.query_report(store, query)}")
  }
  let trace = id => store.get_trace(id).unwrap()
  section(
    "What changed between a good and a failed checkout",
    @tql.render_trace_diff(
      @tql.diff_traces(trace("tr-checkout-200"), trace("tr-checkout-502")),
    ),
  )
  let failed = trace("tr-checkout-502")
  section(
    "Where the failed checkout spent its time",
    @tql.render_critical_path(@tql.critical_path(failed)) +
    "\n" +
    @tql.render_waterfall(failed, matched_span_ids=["db-01"]),
  )
  let invalid = "{ .service.name =~ \".*\" } >> {} >> { duration > \"slow\" } | select(name, name)"
  section(
    "What the linter says about a careless query",
    invalid + "\n" + @tql.lint_query(invalid).map(d => "\{d}").join("\n"),
  )
  out.to_string()
}

///|
let demo_queries : Array[(String, String)] = [
  (
    "The database error below the gateway", "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && span:status = error } | select(name, span:duration)",
  ),
  (
    "An agent with many output tokens whose SQL tool failed", "{ resource.service.name = \"agent-orchestrator\" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ \"sql_.*\" && span:status = error } | select(span.gen_ai.tool.name, statusMessage)",
  ),
  (
    "Traces that call the search tool three times or more", "{ resource.service.name = \"mcp-search-server\" } | count() >= 3 | select(span:duration, span:status)",
  ),
  (
    "Gateway spans without an error below them", "{ span:status = error } !<< { resource.service.name = \"api-gateway\" } | select(span.http.status_code)",
  ),
  (
    "95th percentile per service", "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
  ),
  (
    "A query that Tempo reads differently than it looks", "{ !(span:status = ok) && 400 <= span.http.status_code }",
  ),
]
