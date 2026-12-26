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
