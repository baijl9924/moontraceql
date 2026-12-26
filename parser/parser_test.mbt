///|
test "parse and format complex structural + pipeline query roundtrip" {
  let src =
    #|{ resource.service.name = "agent-orchestrator" && span.gen_ai.usage.output_tokens > 500 } >> { span.gen_ai.tool.name =~ "sql_.*" && status = error } | count() >= 1 | select(resource.service.name, name, duration, span.gen_ai.tool.name)
  let q1 = @parser.parse(src)
  let formatted = @ast.format_query(q1)
  let q2 = @parser.parse(formatted)
  assert_eq(q1.spanset, q2.spanset)
  assert_eq(q1.pipeline, q2.pipeline)
}

///|
test "parse spanset operator precedence: structural binds tighter than && and ||" {
  let q = @parser.parse(
    "{ name = \"a\" } > { name = \"b\" } && { status = error } || { duration > 1s }",
  )
  assert_eq(
    @ast.format_query(q),
    "{ name = \"a\" } > { name = \"b\" } && { status = error } || { duration > 1s }",
  )
}

///|
test "parse arithmetic, unary, parent attributes, and intrinsics" {
  let q = @parser.parse(
    "{ parent.duration - duration > 100ms && !(span.retries + 1 < 3) && parent.resource.service.name = \"api\" && event:name = \"exception\" }",
  )
  let formatted = @ast.format_query(q)
  let reparsed = @parser.parse(formatted)
  assert_eq(q.spanset, reparsed.spanset)
}

///|
test "parse TraceQL metrics queries with by(...) grouping" {
  let q1 = @parser.parse(
    "{ resource.service.name = \"checkout\" } | quantile_over_time(duration, 0.99) by (resource.service.name, status)",
  )
  assert_eq(
    @ast.format_query(q1),
    "{ resource.service.name = \"checkout\" } | quantile_over_time(duration, 0.99) by (resource.service.name, status)",
  )
  let q2 = @parser.parse(
    "{ status = error } | rate() by (resource.service.name)",
  )
  assert_eq(
    @ast.format_query(q2),
    "{ status = error } | rate() by (resource.service.name)",
  )
}

///|
test "parse negated structural operators and coalesce/by stages" {
  let q = @parser.parse(
    "{ resource.service.name = \"gateway\" } !>> { status = error } | by(resource.service.name) | coalesce()",
  )
  assert_eq(
    @ast.format_query(q),
    "{ resource.service.name = \"gateway\" } !>> { status = error } | by(resource.service.name) | coalesce()",
  )
}

///|
test "parser produces caret diagnostic on syntax error" {
  let res = Ok(@parser.parse("{ resource.service.name = }")) catch {
    e => Err(Show::to_string(e))
  }
  match res {
    Err(msg) => {
      assert_true(msg.contains("error[line 1"))
      assert_true(msg.contains("^"))
    }
    Ok(_) => fail("Expected parse error")
  }
}

///|
test "parse all 18 TraceQL intrinsics and 6 attribute scopes" {
  let q = @parser.parse(
    "{ duration > 1ms && name != \"\" && status = ok && statusMessage = \"\" && kind = server && rootName = \"r\" && rootServiceName = \"s\" && traceDuration > 0s && nestedSetLeft >= 1 && nestedSetRight <= 99 && childCount >= 0 && parent != nil && event:name = \"e\" && event:timeSinceStart >= 0s && link:traceID != \"\" && link:spanID != \"\" && instrumentation:name = \"otel\" && instrumentation:version = \"1.0\" }",
  )
  let f = @ast.format_query(q)
  assert_true(f.contains("instrumentation:version"))
  assert_true(f.contains("event:timeSinceStart"))
  let q2 = @parser.parse(
    "{ .a = 1 && span.b = 2 && resource.c = 3 && event.d = 4 && link.e = 5 && instrumentation.f = 6 }",
  )
  assert_eq(
    @ast.format_query(q2),
    "{ .a = 1 && span.b = 2 && resource.c = 3 && event.d = 4 && link.e = 5 && instrumentation.f = 6 }",
  )
}

///|
test "parse quoted attribute keys and arithmetic precedence including right-assoc ^" {
  let q = @parser.parse(
    "{ span.\"custom-key\" = \"v\" && 2 ^ 3 ^ 2 = 512 && 1 + 2 * 3 - 4 / 2 % 2 > 0 }",
  )
  let formatted = @ast.format_query(q)
  let reparsed = @parser.parse(formatted)
  assert_eq(@ast.format_query(reparsed), formatted)
}

///|
test "parse all aggregate filters and all 8 metrics operators" {
  let queries : Array[String] = [
    "{} | count() > 2", "{} | avg(duration) >= 100ms", "{} | min(duration) < 5ms",
    "{} | max(span.retries) = 3", "{} | sum(span.tokens) > 1000", "{} | rate()",
    "{} | count_over_time() by (status)", "{} | avg_over_time(duration) by (resource.service.name)",
    "{} | min_over_time(duration)", "{} | max_over_time(duration)", "{} | sum_over_time(span.tokens)",
    "{} | quantile_over_time(duration, 0.95) by (resource.service.name)", "{} | histogram_over_time(duration) by (status)",
  ]
  for i = 0; i < queries.length(); i = i + 1 {
    let parsed = @parser.parse(queries[i])
    assert_eq(@ast.format_query(parsed), queries[i])
  }
}

///|
test "parser rejects invalid pipeline stage, unknown intrinsic, and trailing junk" {
  let r1 = Ok(@parser.parse("{} | unknown_op()")) catch { e => Err(e) }
  assert_true(r1 is Err(_))
  let r2 = Ok(@parser.parse("{ bogus_intrinsic = 1 }")) catch { e => Err(e) }
  assert_true(r2 is Err(_))
  let r3 = Ok(@parser.parse("{ status = error } trailing")) catch {
    e => Err(e)
  }
  assert_true(r3 is Err(_))
}
