///|
test "web bridge: inspect, analyze, format, diff, and ReDoS probe return valid JSON" {
  let data = @web.sample_dataset()
  let inspected = @web.inspect_store_json(data)
  assert_true(inspected.contains("\"ok\":true"))
  assert_true(inspected.contains("\"trace_count\":5"))

  let analyzed = @web.analyze_query_json(
    data, "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && status = error }",
  )
  assert_true(analyzed.contains("\"ok\":true"))
  assert_true(analyzed.contains("tr-checkout-502"))

  let lint_blocked = @web.analyze_query_json(data, "{ duration > \"slow\" }")
  assert_true(lint_blocked.contains("\"has_lint_errors\":true"))
  assert_true(lint_blocked.contains("E003"))

  let formatted = @web.format_query_json(
    "{resource.service.name=\"api\"}>>{status=error}",
  )
  assert_true(formatted.contains("\"ok\":true"))
  assert_true(
    formatted.contains(
      "{ resource.service.name = \\\"api\\\" } >> { status = error }",
    ),
  )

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
