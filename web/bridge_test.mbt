///|
test "web bridge: inspect, cache hit, analyze, waterfall, format, diff, and ReDoS probe return valid JSON" {
  let data = @web.sample_dataset()
  let inspected = @web.inspect_store_json(data)
  assert_true(inspected.contains("\"ok\":true"))
  assert_true(inspected.contains("\"trace_count\":5"))

  let analyzed = @web.analyze_query_json(
    data, "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && span:status = error } | count() = 1",
  )
  assert_true(analyzed.contains("\"ok\":true"))
  assert_true(analyzed.contains("\"cache_hit\":true"))
  assert_true(analyzed.contains("tr-checkout-502"))
  assert_true(analyzed.contains("\"db-01\""))

  let wf = @web.trace_waterfall_json(data, "tr-checkout-502", "[\"db-01\"]")
  assert_true(wf.contains("\"ok\":true"))
  assert_true(wf.contains("\"is_matched\":true"))

  let lint_blocked = @web.analyze_query_json(data, "{ duration > \"slow\" }")
  assert_true(lint_blocked.contains("\"has_lint_errors\":true"))
  assert_true(lint_blocked.contains("E003"))

  let formatted = @web.format_query_json("{ duration > 619999us }")
  assert_true(formatted.contains("\"ok\":true"))
  assert_true(formatted.contains("619999us"))

  let diffed = @web.diff_traces_json(
    data, "tr-agent-fast", "tr-agent-n-plus-one",
  )
  assert_true(diffed.contains("\"ok\":true"))
  assert_true(diffed.contains("mcp-search-server"))

  let probe = @web.run_redos_probe_json(25)
  assert_true(probe.contains("\"ok\":true"))
  assert_true(probe.contains("\"matched_positive\":true"))
  assert_true(probe.contains("\"matched_negative\":false"))
}
