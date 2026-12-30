///|
test "clean idiomatic query produces zero diagnostics" {
  let q = @parser.parse(
    "{ resource.service.name = \"checkout\" && duration > 150ms } > { status = error } | select(resource.service.name, name, duration)",
  )
  let diags = @linter.lint(q)
  assert_eq(diags.length(), 0)
  assert_true(!@linter.has_errors(diags))
}

///|
test "linter catches invalid regex, type mismatch, and out-of-range quantile" {
  let q1 = @parser.parse("{ name =~ \"[unclosed\" }")
  let d1 = @linter.lint(q1)
  assert_true(@linter.has_errors(d1))
  assert_eq(d1[0].code, "E001")

  let q2 = @parser.parse("{ duration > \"slow\" }")
  let d2 = @linter.lint(q2)
  assert_true(@linter.has_errors(d2))
  assert_eq(d2[0].code, "E003")

  let q3 = @parser.parse(
    "{ resource.service.name = \"api\" } | quantile_over_time(duration, 1.5)",
  )
  let d3 = @linter.lint(q3)
  assert_true(@linter.has_errors(d3))
  assert_eq(d3[0].code, "E004")

  let q4 = @parser.parse("{ resource.service.name = \"api\" } | avg(name) > 10")
  let d4 = @linter.lint(q4)
  assert_true(@linter.has_errors(d4))
  assert_eq(d4[0].code, "E006")
}

///|
test "linter emits actionable performance warnings and suggestions" {
  let q = @parser.parse(
    "{ .service.name =~ \".*\" } >> {} >> { .http.method = \"GET\" } | select(name, name)",
  )
  let diags = @linter.lint(q)
  let codes : Array[String] = []
  for i = 0; i < diags.length(); i = i + 1 {
    codes.push(diags[i].code)
  }
  assert_true(codes.contains("W001")) // empty spanset {}
  assert_true(codes.contains("W002")) // unscoped .service.name & .http.method
  assert_true(codes.contains("W004")) // always-true regex .*
  assert_true(codes.contains("W005")) // duplicate select
  assert_true(codes.contains("W006")) // chained >>
  // Check smart OTel scope suggestion for .service.name -> resource.service.name
  let mut suggested_resource = false
  for i = 0; i < diags.length(); i = i + 1 {
    match diags[i].suggestion {
      Some(s) if s.contains("resource.service.name") =>
        suggested_resource = true
      _ => ()
    }
  }
  assert_true(suggested_resource)
}

///|
test "linter catches E002 non-string regex, E005 post-metrics stage, H001 self-cmp, and W003 literal regex" {
  let d1 = @linter.lint(@parser.parse("{ name =~ 123 }"))
  assert_true(@linter.has_errors(d1))
  assert_eq(d1[0].code, "E002")

  let d2 = @linter.lint(
    @parser.parse("{ status = error } | rate() | select(name)"),
  )
  assert_true(@linter.has_errors(d2))
  assert_eq(d2[0].code, "E005")

  let d3 = @linter.lint(@parser.parse("{ duration = duration }"))
  assert_eq(d3[0].code, "H001")

  let d4 = @linter.lint(
    @parser.parse("{ resource.service.name =~ \"payment\" }"),
  )
  assert_eq(d4[0].code, "W003")

  let d5 = @linter.lint(@parser.parse("{ duration > \"slow\" }"))
  assert_true(@linter.has_errors(d5))
  assert_eq(d5[0].code, "E003")

  let parsed_bad_scalar = try {
    ignore(@parser.parse("{ status = error } | count() > \"many\""))
    true
  } catch {
    _ => false
  }
  assert_eq(parsed_bad_scalar, false)
}

///|
test "linter suggests resource scope for k8s/cloud/host and span scope for gen_ai/db" {
  let d = @linter.lint(
    @parser.parse(
      "{ .k8s.pod.name = \"web-1\" && .gen_ai.tool.name = \"sql\" }",
    ),
  )
  assert_eq(d.length(), 2)
  assert_true(d[0].suggestion.unwrap().contains("resource.k8s.pod.name"))
  assert_true(d[1].suggestion.unwrap().contains("span.gen_ai.tool.name"))
}

///|
test "linter catches unscoped parent attributes with W002 scope suggestions" {
  let d = @linter.lint(
    @parser.parse(
      "{ parent.service.name = \"gateway\" && parent..db.system = \"postgresql\" }",
    ),
  )
  assert_eq(d.length(), 2)
  assert_eq(d[0].code, "W002")
  assert_eq(d[1].code, "W002")
  assert_true(d[0].suggestion.unwrap().contains("parent.resource.service.name"))
  assert_true(d[1].suggestion.unwrap().contains("parent.span.db.system"))
}
