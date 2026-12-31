///|
/// Original MoonTraceQL TraceQL specification test suite.
/// Covers grammar parsing, canonical formatting idempotence, static validation,
/// spanset pipeline evaluation, OTLP arrayValue matching, two-stage metrics,
/// query hints, and RE2-compatible Thompson NFA regular expressions.

///|
test "spec: valid query families parse, validate, and format idempotently" {
  let valid_queries : Array[String] = [
    // Boolean, numeric, duration, string, and attribute predicates
    "{ true }", "{ !false }", "{ span.http.method = \"POST\" && span.http.status_code >= 500 }",
    "{ resource.service.name = \"checkout-api\" || resource.service.name = \"billing-api\" }",
    "{ span.http.route =~ \"/v[0-9]+/orders/.*\" && span.http.route !~ \".*/health\" }",
    "{ .tenant.id != nil && !(.debug.disabled != nil) }", "{ -span.queue.offset = -4 && span.price * 1.5 + 2.0 >= 10.0 }",
    "{ span.retry.delay + 250ms <= 2s && duration < 1d && traceDuration < 1w }",
    "{ duration > 500ms && duration <= 1y }", "{ span.x-correlation-id = \"corr-99\" && resource.deployment.environment = \"prod\" }",
    // Typed intrinsics and scoped attributes across all 6 scopes
     "{ status = error && kind = server && statusMessage != \"\" }", "{ span:status = ok && span:kind = client && span:duration > 15ms }",
    "{ span:name = \"db.query\" && span:id = \"sp-101\" && span:parentID = \"sp-100\" }",
    "{ trace:id = \"tr-2026\" && trace:duration > 200ms && trace:rootName = \"POST /pay\" && trace:rootService = \"edge\" }",
    "{ nestedSetLeft >= 1 && nestedSetRight <= 50 && nestedSetParent < 0 }", "{ event:name = \"db.retry\" && event:timeSinceStart >= 10ms && event.attempt = 2 }",
    "{ link:traceID = \"upstream-tr\" && link:spanID = \"upstream-sp\" && link.queue = \"orders\" }",
    "{ instrumentation:name = \"otel-http\" && instrumentation:version = \"1.12.0\" && instrumentation.scope = \"edge\" }",
    "{ nil = nil }", "{ nil != nil }", "{ 1. = 1.0 && span.price >= 2. }", "{ .left_weight + .right_weight }",
    // All 17 spanset operators and parenthesized spanset pipelines
     "{ resource.service.name = \"edge\" } >> { span.db.system = \"postgres\" }",
    "{ resource.service.name = \"edge\" } > { span.rpc.service = \"auth\" }", "{ span.db.system = \"postgres\" } << { resource.service.name = \"edge\" }",
    "{ span.rpc.service = \"auth\" } < { resource.service.name = \"edge\" }", "{ span.rpc.service = \"auth\" } ~ { span.rpc.service = \"billing\" }",
    "{ resource.service.name = \"edge\" } !>> { status = error }", "{ resource.service.name = \"edge\" } !> { status = error }",
    "{ status = error } !<< { resource.service.name = \"edge\" }", "{ status = error } !< { resource.service.name = \"edge\" }",
    "{ span.cache.hit = true } !~ { span.db.system = \"postgres\" }", "{ resource.service.name = \"edge\" } &>> { status = error }",
    "{ resource.service.name = \"edge\" } &> { status = error }", "{ status = error } &<< { resource.service.name = \"edge\" }",
    "{ status = error } &< { resource.service.name = \"edge\" }", "{ span.rpc.service = \"auth\" } &~ { span.rpc.service = \"billing\" }",
    "{ span.db.system = \"postgres\" } && { span.cache.system = \"redis\" }", "{ span.db.system = \"postgres\" } || { span.cache.system = \"redis\" }",
    "({ resource.service.name = \"edge\" } | count() >= 1) >> ({ status = error } | count() >= 1)",
    "({ span.tier = \"web\" } | count() > 0) && ({ span.tier = \"db\" } | count() > 0)",
    // Grouping, coalescing, projection, implicit roots, and scalar pipelines
     "select(resource.service.name, span:name, span:duration)", "{ status = error } | select(span:id, span:parentID, nestedSetParent)",
    "by(resource.service.name) | count() >= 2", "{ span.http.status_code >= 400 } | by(span.http.status_code / 100) | coalesce()",
    "{ span.retries != nil } | max(span.retries * 2 + 1) >= 5", "{ duration > 0s } | avg(duration) < 2s | min(duration) >= 1ms | sum(duration) <= 30s",
    "max(duration) > 500ms | { status = error }",
    // Two-stage TraceQL metrics and trailing query hints
     "{} | rate() by (resource.service.name)", "{ status = error } | count_over_time() by (resource.service.name, span:name) with (sample = 0.25)",
    "{} | avg_over_time(span:duration) by (span.http.route) | topk(5)", "{} | min_over_time(span:duration) by (resource.service.name) | bottomk(3)",
    "{} | max_over_time(span:duration) by (resource.service.name) | topk(4) with (exemplars = true)",
    "{} | sum_over_time(span.gen_ai.usage.output_tokens) by (resource.service.name)",
    "{} | quantile_over_time(span:duration, 0.5, 0.9, 0.99) by (resource.service.name) | topk(3)",
    "{} | histogram_over_time(span:duration) by (resource.service.name)", "{} | compare({ status = error })",
    "{} | compare({ status = error }, 5)", "{} | compare({ status = error }, 5, 1735372800000000000, 1735372860000000000)",
    "{ nestedSetParent < 0 } with (most_recent = true)",
  ]
  for i = 0; i < valid_queries.length(); i = i + 1 {
    let q = valid_queries[i]
    let parsed = @moontraceql.parse_query(q) catch {
      err => fail("Expected valid query #\{i} `\{q}` to parse, got: \{err}")
    }
    let diags = @linter.lint(parsed)
    if @linter.has_errors(diags) {
      fail(
        "Expected valid query #\{i} `\{q}` to pass validation, got \{diags.length()} diag(s): \{Show::to_string(diags[0])}",
      )
    }
    let fmt1 = @ast.format_query(parsed)
    let reparsed = @moontraceql.parse_query(fmt1) catch {
      err =>
        fail("Formatted query `\{fmt1}` (from `\{q}`) failed reparse: \{err}")
    }
    let fmt2 = @ast.format_query(reparsed)
    assert_eq(fmt1, fmt2)
  }
}

///|
test "spec: parser grammar rejection matrix by layer" {
  let rejected_grammar : Array[(String, String)] = [
    // Layer 1: second-stage metrics ranking syntax
    ("ranking-without-first-stage", "{} | topk(3)"),
    ("ranking-bottomk-standalone", "{ kind = server } | bottomk(2)"),
    ("ranking-negative-topk", "{} | count_over_time() | topk(-3)"),
    ("ranking-negative-bottomk", "{} | rate() | bottomk(-5)"),
    ("ranking-chained-twice", "{} | rate() | bottomk(4) | topk(2)"),
    // Layer 2: pipeline & stage grammar
    ("stage-leading-coalesce", "coalesce() | { kind = client }"),
    ("stage-empty-select", "{ kind = client } | select()"),
    ("stage-unclosed-select", "select(resource.service.name"),
    ("stage-empty-by", "{ kind = client } | by()"),
    ("stage-bare-count", "{ kind = client } | count()"),
    ("stage-empty-avg-arg", "{ kind = client } | avg() > 1ms"),
    ("stage-unknown-agg", "{ kind = client } | median(duration) > 10ms"),
    ("stage-trailing-pipe", "{ kind = client } |"),
    // Layer 3: nil existence-only grammar
    ("nil-eq-attr", "{ span.tenant.id = nil }"),
    ("nil-eq-parent", "{ parent = nil }"),
    ("nil-lhs-eq-attr", "{ nil = resource.region }"),
    ("nil-bare-filter", "{ nil }"),
    ("nil-ordered-lt", "{ span.queue.depth < nil }"),
    ("nil-regex-rhs", "{ span.http.route =~ nil }"),
    // Layer 4: delimiters, paths, and spanset operators
    ("delim-unclosed-brace", "{ resource.service.name = \"edge\""),
    ("delim-square-brackets", "[ resource.service.name = \"edge\" ]"),
    ("delim-unbalanced-paren", "{ (duration > 5ms }"),
    ("path-dangling-resource", "{ resource. = \"edge\" }"),
    ("path-dangling-event", "{ event. = \"retry\" }"),
    ("op-double-equals", "{ span.http.status_code == 503 }"),
    ("op-arith-between-spansets", "{ kind = server } * { kind = client }"),
    ("op-eq-between-spansets", "{ kind = server } = { kind = client }"),
    ("ident-unprefixed-custom", "{ custom_metric > 10 }"),
    ("ident-invalid-trace-scope", "{ trace:kind = server }"),
    ("ident-invalid-span-root", "{ span:rootService = \"edge\" }"),
  ]
  for i = 0; i < rejected_grammar.length(); i = i + 1 {
    let (case_name, q) = rejected_grammar[i]
    let res : Result[@ast.Query, @parser.ParseError] = Ok(
      @moontraceql.parse_query(q),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(_) => ()
      Ok(_) => fail("Expected grammar rejection for `\{case_name}` (`\{q}`)")
    }
  }
}

///|
test "spec: linter operator-by-type static validation matrix" {
  // Programmatic matrix: incompatible binary comparisons across typed intrinsics
  let matrix_queries : Array[(String, String)] = []
  let ordered_ops = ["<", "<=", ">", ">="]
  for i = 0; i < ordered_ops.length(); i = i + 1 {
    let op = ordered_ops[i]
    matrix_queries.push(("order-status-\{op}", "{ status \{op} error }"))
    matrix_queries.push(("order-kind-\{op}", "{ kind \{op} client }"))
    matrix_queries.push(
      ("order-dur-vs-str-\{op}", "{ span:duration \{op} \"50ms\" }"),
    )
    matrix_queries.push(
      ("order-int-vs-str-\{op}", "{ nestedSetRight \{op} \"high\" }"),
    )
  }
  let arith_ops = ["+", "-", "*", "/"]
  for i = 0; i < arith_ops.length(); i = i + 1 {
    let op = arith_ops[i]
    matrix_queries.push(
      ("arith-str-dur-\{op}", "{ span:name \{op} span:duration = 1s }"),
    )
  }
  let extra_semantic_cases : Array[(String, String)] = [
    // Root filter must resolve to boolean across every non-boolean StaticType
    ("root-nonbool-string", "{ span:name }"),
    ("root-nonbool-duration", "{ trace:duration }"),
    ("root-nonbool-int", "{ nestedSetLeft }"),
    ("root-nonbool-status", "{ span:status }"),
    ("root-nonbool-kind", "{ span:kind }"),
    ("root-nonbool-parent", "{ parent }"),
    ("root-nonbool-arith", "{ 7 * 6 }"),
    // Unary operator operand type errors
    ("unary-not-string", "{ !rootName }"),
    ("unary-not-duration", "{ !trace:duration }"),
    ("unary-neg-string", "{ -span:name = \"x\" }"),
    ("unary-neg-kind", "{ -kind = client }"),
    // Equality & logical type mismatches
    ("eq-str-vs-int", "{ trace:rootService = 502 }"),
    ("logic-bool-vs-int", "{ true && 99 }"),
    // Regex operator type and pattern checks
    ("regex-nonstring-lhs", "{ nestedSetLeft =~ \"[0-9]+\" }"),
    ("regex-nonstring-rhs", "{ span:name =~ 404 }"),
    ("regex-bad-class", "{ span.http.target =~ \"[a-z\" }"),
    ("regex-bad-quantifier", "{ resource.service.name !~ \"a{9,2}\" }"),
    // Aggregate, grouping, and metrics-stage constraints
    ("agg-nonnumeric-name", "{ kind = server } | min(span:name) = \"a\""),
    ("agg-nonnumeric-kind", "{ kind = server } | max(span:kind) = server"),
    ("agg-constant-int", "{ kind = server } | sum(42) = 42"),
    ("agg-constant-dur", "{ kind = server } | avg(25ms) > 10ms"),
    ("by-constant-str", "{ kind = server } | by(\"const-group\")"),
    ("by-constant-int", "{ kind = server } | by(123)"),
    ("metrics-topk-zero", "{} | count_over_time() | topk(0)"),
    ("metrics-bottomk-zero", "{} | rate() | bottomk(0)"),
    ("metrics-rank-compare-top", "{} | compare({ status = error }) | topk(2)"),
    (
      "metrics-rank-compare-bot", "{} | compare({ status = error }) | bottomk(2)",
    ),
    ("metrics-quantile-oob", "{} | quantile_over_time(span:duration, 1.5)"),
    (
      "metrics-stage-after-metrics", "{} | rate() | select(resource.service.name)",
    ),
  ]
  for i = 0; i < extra_semantic_cases.length(); i = i + 1 {
    matrix_queries.push(extra_semantic_cases[i])
  }
  for i = 0; i < matrix_queries.length(); i = i + 1 {
    let (case_name, q) = matrix_queries[i]
    let res : Result[Array[@linter.Diagnostic], @parser.ParseError] = Ok(
      @moontraceql.lint_query(q),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(_) => ()
      Ok(diags) =>
        if !@linter.has_errors(diags) {
          fail(
            "Expected semantic error for `\{case_name}` (`\{q}`), got \{diags.length()} non-error diagnostic(s)",
          )
        }
    }
  }
}

///|
test "spec: unified spanset && / ||, multi-level by, coalesce, and pipelines" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="tr-pipe-1",
      span_id="sp-root",
      name="gateway.handle",
      start_time_unix_nano=0L,
      end_time_unix_nano=120_000_000L,
      span_attrs={
        "role": Str("ingress"),
        "zone": Str("az-a"),
        "tier": Str("web"),
        "cost": Int(2L),
      },
    ),
    @model.Span::new(
      trace_id="tr-pipe-1",
      span_id="sp-auth",
      parent_span_id="sp-root",
      name="auth.verify",
      start_time_unix_nano=10_000_000L,
      end_time_unix_nano=40_000_000L,
      span_attrs={
        "role": Str("auth"),
        "zone": Str("az-a"),
        "tier": Str("app"),
        "cost": Int(4L),
      },
    ),
    @model.Span::new(
      trace_id="tr-pipe-1",
      span_id="sp-db",
      parent_span_id="sp-root",
      name="ledger.insert",
      start_time_unix_nano=45_000_000L,
      end_time_unix_nano=110_000_000L,
      span_attrs={
        "role": Str("storage"),
        "zone": Str("az-b"),
        "tier": Str("app"),
        "cost": Int(12L),
      },
    ),
    @model.Span::new(
      trace_id="tr-pipe-2",
      span_id="sp-only-auth",
      name="auth.standalone",
      start_time_unix_nano=200_000_000L,
      end_time_unix_nano=230_000_000L,
      span_attrs={
        "role": Str("auth"),
        "zone": Str("az-a"),
        "tier": Str("web"),
        "cost": Int(5L),
      },
    ),
  ])

  // Spanset `&&` merges deduplicated spans from both sides into a single spanset
  match
    @moontraceql.execute(
      store, "{ span.role = \"ingress\" } && { span.role = \"auth\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-pipe-1")
      assert_eq(r[0].matched_span_ids, ["sp-root", "sp-auth"])
      assert_eq(r[0].spansets.length(), 1)
    }
    _ => fail("Expected TraceResults")
  }

  // `({ingress} && {auth}) || {storage} | count() = 3` produces one unified 3-span set
  match
    @moontraceql.execute(
      store, "({ span.role = \"ingress\" } && { span.role = \"auth\" }) || { span.role = \"storage\" } | count() = 3",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-pipe-1")
      assert_eq(r[0].matched_span_ids, ["sp-root", "sp-auth", "sp-db"])
    }
    _ => fail("Expected unified 3-span spanset")
  }

  // Multi-level `by(...)` sub-groups each spanset independently
  match
    @moontraceql.execute(
      store, "{ trace:id = \"tr-pipe-1\" } | by(span.zone) | by(span.tier)",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].spansets.length(), 3)
    }
    _ => fail("Expected 3 sub-grouped spansets")
  }

  // Mid-pipeline spanset `&&` evaluates independently per grouped spanset
  match
    @moontraceql.execute(
      store, "{ trace:id = \"tr-pipe-1\" } | by(span.zone) | { span.role = \"ingress\" } && { span.role = \"auth\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["sp-root", "sp-auth"])
    }
    _ => fail("Expected per-group spanset && evaluation")
  }

  // Structural join on grouped spansets requires coalesce()
  let multi_err : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(
      store, "({ trace:id = \"tr-pipe-1\" } | by(span.zone)) >> ({ name = \"auth.verify\" })",
    ),
  ) catch {
    e => Err(e)
  }
  match multi_err {
    Err(EvalFailure(InvalidQuery(msg))) =>
      assert_true(msg.contains("coalesce()"))
    _ => fail("Expected coalesce() requirement error on multi-spanset join")
  }
  match
    @moontraceql.execute(
      store, "({ trace:id = \"tr-pipe-1\" } | by(span.zone) | coalesce()) >> ({ name = \"auth.verify\" })",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["sp-auth"])
    }
    _ => fail("Expected coalesced structural match")
  }

  // Parenthesized pipelines, expression aggregates, scalar pipelines, and implicit root
  match
    @moontraceql.execute(
      store, "({ trace:id = \"tr-pipe-1\" } | count() = 3) && ({ span.cost >= 12 })",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-pipe-1")
    }
    _ => fail("Expected parenthesized pipeline match")
  }
  match
    @moontraceql.execute(
      store, "{ trace:id = \"tr-pipe-1\" } | max(span.cost * 2 + 1) = 25",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected expression inside max(...)")
  }
  match
    @moontraceql.execute(
      store,
      "({ span.role = \"ingress\" } | count()) + ({ span.role = \"auth\" } | count()) = 2",
      dialect=Extended,
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-pipe-1")
    }
    _ => fail("Expected scalar pipeline sum = 2")
  }
  match @moontraceql.execute(store, "by(span.zone) | count() >= 2") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-pipe-1")
      assert_eq(r[0].matched_span_ids, ["sp-root", "sp-auth"])
    }
    _ => fail("Expected implicit-root by() query match")
  }
}

///|
test "spec: OTLP arrayValue forward and symmetric element matching" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="tr-arr",
      span_id="s-multi",
      name="router.dispatch",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={
        "regions": Array([Str("us-east-1"), Str("eu-west-1")]),
        "shards": Array([Int(1L), Int(4L)]),
        "weights": Array([Float(0.5), Float(2.5)]),
        "toggles": Array([Bool(true), Bool(false)]),
      },
    ),
    @model.Span::new(
      trace_id="tr-arr",
      span_id="s-single",
      name="router.fallback",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={
        "regions": Array([Str("eu-west-1")]),
        "shards": Array([Int(4L), Int(8L)]),
        "weights": Array([Float(2.5)]),
        "toggles": Array([Bool(true)]),
      },
    ),
    @model.Span::new(
      trace_id="tr-arr",
      span_id="s-empty",
      name="router.noop",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={ "regions": Array([]), "shards": Array([]) },
    ),
  ])

  // Forward array matching
  match @moontraceql.execute(store, "{ span.regions = \"us-east-1\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected s-multi")
  }
  match @moontraceql.execute(store, "{ span.regions != \"eu-west-1\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected s-multi only")
  }
  match @moontraceql.execute(store, "{ span.regions =~ \".*-1\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi", "s-single"])
    _ => fail("Expected s-multi and s-single")
  }
  match @moontraceql.execute(store, "{ span.regions !~ \"eu-.*\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected s-multi")
  }
  match @moontraceql.execute(store, "{ span.shards < 3 }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected s-multi")
  }
  match @moontraceql.execute(store, "{ span.toggles = false }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected s-multi")
  }

  // Symmetric array matching (scalar on LHS, array on RHS)
  match @moontraceql.execute(store, "{ \"us-east-1\" = span.regions }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected symmetric string =")
  }
  // `=~` is the exception: its pattern is always the right-hand side, so this
  // asks whether "us-east-1" or "eu-west-1" as a pattern matches ".*-1"
  match @moontraceql.execute(store, "{ \".*-1\" =~ span.regions }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected no match with pattern and subject swapped")
  }
  // Tempo looks spans up as if the operator were not mirrored (lint W008)
  match @moontraceql.execute(store, "{ 3 > span.shards }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected no match for 3 > span.shards")
  }
  match @moontraceql.execute(store, "{ 3 > span.shards }", dialect=Extended) {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-multi"])
    _ => fail("Expected symmetric 3 > span.shards")
  }

  // Arithmetic on array attributes is rejected
  let arith_err : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(store, "{ span.shards + 1 = 2 }"),
  ) catch {
    e => Err(e)
  }
  assert_true(arith_err is Err(EvalFailure(RuntimeError(_))))
}

///|
test "spec: span:parentID, nestedSetParent, and nil literal semantics" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  // Root spans carry nestedSetParent = -1
  match @moontraceql.execute(store, "{ nestedSetParent < 0 }") {
    TraceResults(r) => {
      assert_eq(r.length(), 5)
      for i = 0; i < r.length(); i = i + 1 {
        assert_eq(r[i].matched_span_ids.length(), 1)
      }
    }
    _ => fail("Expected 5 root spans via nestedSetParent < 0")
  }
  // Direct children of gw-01 carry span:parentID = "gw-01" and nestedSetParent = 1
  match
    @moontraceql.execute(
      store, "{ span:parentID = \"gw-01\" && nestedSetParent = 1 }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "tr-checkout-502")
      assert_true(r[0].matched_span_ids.contains("pay-01"))
    }
    _ => fail("Expected gw-01 children via span:parentID and nestedSetParent")
  }
  // Both `nil = nil` and `nil != nil` evaluate to false
  match @moontraceql.execute(store, "{ nil = nil }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 for nil = nil")
  }
  match @moontraceql.execute(store, "{ nil != nil }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 for nil != nil")
  }
}

///|
test "spec: missing attribute != returns false and &&/|| are equal-precedence left-associative" {
  let ext = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  // Only one span in extended_otlp_ndjson_dataset has span.db.system ("postgresql");
  // the other 20 spans omit span.db.system and MUST NOT match `!= "postgresql"`.
  match @moontraceql.execute(ext, "{ span.db.system != \"postgresql\" }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 matches when missing attributes are tested with !=")
  }

  // When a span DOES have the attribute with another value, `!=` matches only that span.
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="tr-neq",
      span_id="sp-pg",
      name="query-pg",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={ "db.system": Str("postgresql"), "role": Str("db") },
    ),
    @model.Span::new(
      trace_id="tr-neq",
      span_id="sp-redis",
      parent_span_id="sp-pg",
      name="query-redis",
      start_time_unix_nano=1L,
      end_time_unix_nano=5L,
      span_attrs={ "db.system": Str("redis"), "role": Str("cache") },
    ),
    @model.Span::new(
      trace_id="tr-neq",
      span_id="sp-web",
      parent_span_id="sp-pg",
      name="web-handler",
      start_time_unix_nano=5L,
      end_time_unix_nano=9L,
      span_attrs={ "role": Str("web") },
    ),
  ])
  match @moontraceql.execute(store, "{ span.db.system != \"postgresql\" }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["sp-redis"])
    }
    _ => fail("Expected only sp-redis to match db.system != postgresql")
  }
  // Comparing two missing attributes returns false for both `=` and `!=`
  match @moontraceql.execute(store, "{ span.missing_a = span.missing_b }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 for missing_a = missing_b")
  }
  match @moontraceql.execute(store, "{ span.missing_a != span.missing_b }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 for missing_a != missing_b")
  }

  // Field logical precedence: `&&` and `||` have equal precedence, left-associative:
  // `true || false && false` === `(true || false) && false` === false!
  match @moontraceql.execute(store, "{ true || false && false }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected (true || false) && false to evaluate to false")
  }
  match @moontraceql.execute(store, "{ true || (false && false) }") {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected true || (false && false) to evaluate to true")
  }
  match @moontraceql.execute(store, "{ false && false || true }") {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected (false && false) || true to evaluate to true")
  }
  match @moontraceql.execute(store, "{ false && (false || true) }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected false && (false || true) to evaluate to false")
  }

  // Spanset logical precedence: `&&` and `||` are also equal-precedence, left-associative:
  // `{db} || {cache} && {missing}` === `({db} || {cache}) && {missing}` === empty!
  match
    @moontraceql.execute(
      store, "{ span.role = \"db\" } || { span.role = \"cache\" } && { span.role = \"missing\" }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected ({db} || {cache}) && {missing} to match 0 traces")
  }
  match
    @moontraceql.execute(
      store, "{ span.role = \"db\" } || ({ span.role = \"cache\" } && { span.role = \"missing\" })",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["sp-pg"])
    }
    _ => fail("Expected {db} || ({cache} && {missing}) to match [sp-pg]")
  }

  // Canonical formatter preserves RHS grouping for equal-precedence `&&`/`||`
  assert_eq(
    @moontraceql.format_query("{ true || (false && false) }"),
    "{ true || (false && false) }",
  )
  assert_eq(
    @moontraceql.format_query("{ true || false && false }"),
    "{ true || false && false }",
  )
  assert_eq(
    @moontraceql.format_query(
      "{ span.role = \"db\" } || ({ span.role = \"cache\" } && { span.role = \"web\" })",
    ),
    "{ span.role = \"db\" } || ({ span.role = \"cache\" } && { span.role = \"web\" })",
  )
}

///|
test "spec: metrics topk, bottomk, compare, and with(...) query hints" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )

  // Snapshot topk(2) and bottomk(2)
  match
    @moontraceql.execute(
      store, "{} | count_over_time() by (resource.service.name) | topk(2)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_true(m.series[0].value.unwrap() >= m.series[1].value.unwrap())
      assert_eq(m.series[0].labels[0].1, Str("agent-orchestrator"))
      assert_eq(m.series[1].labels[0].1, Str("mcp-search-server"))
      assert_eq(m.series[0].value, Some(7.0))
      assert_eq(m.series[1].value, Some(5.0))
    }
    _ => fail("Expected topk(2) MetricResults")
  }
  match
    @moontraceql.execute(
      store, "{} | avg_over_time(span:duration) by (resource.service.name) | bottomk(2)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_true(m.series[0].value.unwrap() <= m.series[1].value.unwrap())
    }
    _ => fail("Expected bottomk(2) MetricResults")
  }

  // Range metrics topk(2)
  let range_top = @moontraceql.execute_range(
    store,
    "{} | count_over_time() by (resource.service.name) | topk(2)",
    step_ns=@moontraceql.parse_duration_ns("4s"),
  )
  assert_true(range_top.series.length() >= 1)
  for b = 0; b < range_top.bucket_count; b = b + 1 {
    let mut non_null = 0
    for s = 0; s < range_top.series.length(); s = s + 1 {
      if range_top.series[s].points[b].value is Some(_) {
        non_null = non_null + 1
      }
    }
    assert_true(non_null <= 2)
  }

  // compare({ status = error }, 3) in snapshot & range modes
  match @moontraceql.execute(store, "{} | compare({ status = error }, 3)") {
    MetricResults(m) => {
      assert_eq(m.metric_name, "compare")
      let mut has_baseline = false
      let mut has_selection = false
      let mut has_baseline_total = false
      let mut has_selection_total = false
      for i = 0; i < m.series.length(); i = i + 1 {
        let meta = m.series[i].labels[0].1
        if meta == Str("baseline") {
          has_baseline = true
        } else if meta == Str("selection") {
          has_selection = true
        } else if meta == Str("baseline_total") {
          has_baseline_total = true
        } else if meta == Str("selection_total") {
          has_selection_total = true
        }
      }
      assert_true(
        has_baseline &&
        has_selection &&
        has_baseline_total &&
        has_selection_total,
      )
    }
    _ => fail("Expected compare() MetricResults")
  }
  let cmp_range = @moontraceql.execute_range(
    store,
    "{} | compare({ status = error }, 3)",
    step_ns=@moontraceql.parse_duration_ns("4s"),
  )
  assert_eq(cmp_range.metric_name, "compare")
  assert_true(cmp_range.series.length() > 0)

  // with (exemplars = true) & with (most_recent = true) & with (sample = 0.5)
  match
    @moontraceql.execute(
      store, "{ status = error } | count_over_time() by (resource.service.name) with (exemplars = true)",
    ) {
    MetricResults(m) => {
      assert_true(m.series.length() >= 1)
      assert_true(m.series[0].exemplars.length() >= 1)
    }
    _ => fail("Expected exemplars in MetricResults")
  }
  match
    @moontraceql.execute(
      store, "{ nestedSetParent < 0 } with (most_recent = true)",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 5)
      for i = 1; i < r.length(); i = i + 1 {
        let prev = store.get_trace(r[i - 1].trace_id).unwrap().start_time_unix_nano
        let cur = store.get_trace(r[i].trace_id).unwrap().start_time_unix_nano
        assert_true(prev >= cur)
      }
    }
    _ => fail("Expected descending start_time order with most_recent")
  }
  match
    @moontraceql.execute(store, "{} | count_over_time() with (sample = 0.5)") {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      assert_eq(
        m.series[0].value,
        Some(m.series[0].matched_span_count.to_double() * 2.0),
      )
    }
    _ => fail("Expected sampled MetricResults with 2x scale factor")
  }

  // Hyphenated unquoted attribute key + Prometheus `1d` duration unit
  let hstore = @model.TraceStore::new()
  hstore.add_spans([
    @model.Span::new(
      trace_id="tr-hyph",
      span_id="sp-hyph",
      name="edge.req",
      start_time_unix_nano=0L,
      end_time_unix_nano=100_000_000L,
      span_attrs={ "x-request-id": Str("req-42") },
    ),
  ])
  match
    @moontraceql.execute(
      hstore, "{ span.x-request-id = \"req-42\" && duration < 1d }",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected hyphenated attribute + 1d match")
  }
}

///|
test "spec: RE2-compatible Thompson NFA flags, boundaries, POSIX, and Unicode" {
  let r_dot = @regex.Regex::compile("(?s)a.b")
  assert_true(r_dot.is_full_match("a\nb"))
  let r_nodot = @regex.Regex::compile("(?s)a(?-s:.)b")
  assert_true(!r_nodot.is_full_match("a\nb"))

  let r_ml = @regex.Regex::compile("(?m)^err$")
  assert_true(r_ml.is_match("ok\nerr\nok"))
  let r_az = @regex.Regex::compile("(?m)\\Aerr\\z")
  assert_true(!r_az.is_match("ok\nerr\nok"))
  assert_true(r_az.is_match("err"))

  let r_wb = @regex.Regex::compile("\\bpg\\b")
  assert_true(r_wb.is_match("select pg query"))
  assert_true(!r_wb.is_match("postgres"))
  let r_nwb = @regex.Regex::compile("\\Bpg\\B")
  assert_true(r_nwb.is_match("my_pg_db"))
  assert_true(!r_nwb.is_match("pg"))

  let r_named = @regex.Regex::compile("(?P<svc>[a-z]+)-(?P<id>[0-9]+)")
  assert_true(r_named.is_full_match("api-42"))
  assert_true(!r_named.is_full_match("api-xx"))

  let r_posix = @regex.Regex::compile("[[:alpha:]]+[[:xdigit:]]{2}\\x21")
  assert_true(r_posix.is_full_match("traceAF!"))
  assert_true(!r_posix.is_full_match("traceZZ!"))

  let r_lit = @regex.Regex::compile("\\Qa.b[0]+\\E")
  assert_true(r_lit.is_full_match("a.b[0]+"))
  assert_true(!r_lit.is_full_match("axb0"))

  let r_han = @regex.Regex::compile("\\p{Han}+-\\p{Nd}+")
  assert_true(r_han.is_full_match("订单-42"))
  assert_true(!r_han.is_full_match("order-42"))
  let r_ci_uni = @regex.Regex::compile("(?i)über-ωmega-дом")
  assert_true(r_ci_uni.is_full_match("ÜBER-ΩMEGA-ДОМ"))
}

///|
test "spec: float format execution invariance, runtime type checks, strict bools, leading-dot floats, and search sample" {
  let ext = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )

  // Float literals with integral values must retain `.0` when formatted so float division never turns into integer division
  let float_fmt_cases : Array[(String, Int32)] = [
    ("{ span.http.status_code / 100. > 5 }", 1),
    ("{ span.http.status_code / 100.0 > 5 }", 1),
    ("{ 1. / 2 = 0.5 }", 21),
    ("{ 1.0 / 2 = 0.5 }", 21),
  ]
  for i = 0; i < float_fmt_cases.length(); i = i + 1 {
    let (q, expected_spans) = float_fmt_cases[i]
    let formatted = @moontraceql.format_query(q)
    let count_spans = fn(src : String) -> Int32 raise {
      match @moontraceql.execute(ext, src) {
        TraceResults(trs) => {
          let mut n = 0
          for k = 0; k < trs.length(); k = k + 1 {
            n = n + trs[k].matched_span_ids.length()
          }
          n
        }
        _ => -1
      }
    }
    let before = count_spans(q)
    let after = count_spans(formatted)
    assert_eq(before, expected_spans)
    assert_eq(after, expected_spans)
  }

  // Runtime type mismatches on !=, !~, =~ return 0 matches instead of false positives or runtime errors
  let mismatch_zero = [
    "{ span.http.status_code != \"200\" }", "{ resource.service.name != 1 }", "{ span.db.system != 1 }",
    "{ span.http.status_code !~ \"foo\" }", "{ name =~ span.retries }",
  ]
  for i = 0; i < mismatch_zero.length(); i = i + 1 {
    match @moontraceql.execute(ext, mismatch_zero[i]) {
      TraceResults(r) => assert_eq(r.length(), 0)
      _ => fail("Expected 0 matches for `\{mismatch_zero[i]}`")
    }
  }

  // Strict boolean truthiness: non-boolean span attributes do not match as truthy predicates
  match @moontraceql.execute(ext, "{ span.db.system }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 matches for non-boolean { span.db.system }")
  }
  match @moontraceql.execute(ext, "{ span.http.status_code }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected 0 matches for non-boolean { span.http.status_code }")
  }

  // Leading-dot floats & durations (.5, .95, .5s)
  match @moontraceql.execute(ext, "{ .5 = 0.5 && duration > .5s }") {
    TraceResults(r) => assert_true(r.length() >= 1)
    _ => fail("Expected leading-dot float and duration to match")
  }
  match @moontraceql.execute(ext, "{} | quantile_over_time(duration, .95)") {
    MetricResults(m) => assert_eq(m.series.length(), 1)
    _ => fail("Expected leading-dot quantile .95 to succeed")
  }

  // Plain trace search ignores `with (sample = ...)` instead of silently dropping traces
  match @moontraceql.execute(ext, "{} with (sample = 0.3)") {
    TraceResults(r) => {
      let mut total = 0
      for i = 0; i < r.length(); i = i + 1 {
        total = total + r[i].matched_span_ids.length()
      }
      assert_eq(total, 21)
    }
    _ =>
      fail("Expected plain search with (sample = 0.3) to return all 21 spans")
  }
}
