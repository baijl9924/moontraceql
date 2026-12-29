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

  let ranged = @web.analyze_range_query_json(
    data, "{} | count_over_time() by (span:status)", "2s", "auto", false,
  )
  assert_true(ranged.contains("\"ok\":true"))
  assert_true(ranged.contains("\"mode\":\"range\""))
  assert_true(ranged.contains("\"bucket_count\":7"))

  let ranged_null = @web.analyze_range_query_json(
    data, "{} | count_over_time()", "2s", "null", false,
  )
  assert_true(ranged_null.contains("\"ok\":true"))
  assert_true(ranged_null.contains("\"value\":null"))

  let bad_step = @web.analyze_range_query_json(
    data, "{} | rate()", "nope", "auto", false,
  )
  assert_true(bad_step.contains("\"ok\":false"))
  assert_true(bad_step.contains("\"stage\":\"step\""))
}

///|
test "web bridge: waterfall and diff validation is independent of store history" {
  let strict_data =
    #|{"spans":[{"traceId":"4bf92f3577b34da6a3ce929d0e0e4736","spanId":"00f067aa0ba902b7","name":"root"}]}
  let data = @web.sample_dataset()
  let trace_id = "tr-checkout-502"
  let baseline = "tr-checkout-200"
  let strict_store = @web.inspect_store_with_mode_json(strict_data, true)
  assert_true(strict_store.contains("\"ok\":true"))
  let wf = @web.trace_waterfall_json(data, trace_id, "[]")
  assert_true(wf.contains("\"ok\":true"))
  let rejected = @web.trace_waterfall_with_mode_json(data, trace_id, "[]", true)
  assert_true(rejected.contains("strict OTLP requires"))

  let reloaded = @web.inspect_store_with_mode_json(strict_data, true)
  assert_true(reloaded.contains("\"ok\":true"))
  let diff = @web.diff_traces_json(data, baseline, trace_id)
  assert_true(diff.contains("\"ok\":true"))
  let rejected = @web.diff_traces_with_mode_json(data, baseline, trace_id, true)
  assert_true(rejected.contains("strict OTLP requires"))
}
