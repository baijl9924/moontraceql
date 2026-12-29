///|
/// Grafana Tempo v2.9.5 (`pkg/traceql`) full conformance test suite.
/// Ports `test_examples.yaml` (valid, parse_fails, validate_fails),
/// `ast_execute_test.go` (spanset `&&`/`||`, `by`, `coalesce`, structural joins,
/// OTLP array element matching, scalar filters, parenthesized pipelines),
/// `engine_metrics_compare.go` (`compare`), `engine_metrics.go` (`topk`/`bottomk`),
/// `enum_hints.go` (`with(...)`), and RE2 regex compliance.

///|
test "tempo v2.9.5 test_examples.yaml: all valid queries parse, validate, and format idempotently" {
  let valid_queries : Array[String] = [
    // spanset filters
    "{ true }", "{ !true }", "{ true && false }", "{ true || false }", "{ 1 = 2 }",
    "{ 1 != 2 }", "{ 1 > 2 }", "{ 1 >= 2 }", "{ 1 < 2 }", "{ 1 <= 2 }", "{ -1 = 2 }",
    "{ \"test\" =~ \"test\" }", "{ \"test\" !~ \"test\" }", "{ \"test\" = \"test\" }",
    "{ \"test\" != \"test\" }", "{ .a }", "{ !.a }", "{ .a && false }", "{ .a || true }",
    "{ .a = 2 }", "{ .a != 2 }", "{ .a > 2 }", "{ .a >= 2 }", "{ .a < 2 }", "{ .a <= 2 }",
    "{ -.a = 2 }", "{ .a =~ \"test\" }", "{ .a !~ \"test\" }", "{ .a = \"test\" }",
    "{ .a != \"test\" }", "{ resource.a != 3 }", "{ span.a != 3 }", "{ !(\"test\" != .c || ((true && .b) || 3 < .a)) }",
    "{ status = ok }", "{ status = unset }", "{ status = error }", "{ status != error }",
    "{ statusMessage = \"status message\" }", "{ statusMessage = \"\" }", "{ statusMessage =~ \".*\" }",
    "{ statusMessage != \"\" }", "{ kind = internal }", "{ kind = client }", "{ kind = consumer }",
    "{ traceDuration > 1s }", "{ rootServiceName = \"foo\" }", "{ rootName != \"foo\" }",
    "{ duration > 1s }", "{ 1 < 1h }", "{ 1 <= 1.1 }", "{ event.foo = \"bar\" }",
    "{ link.foo = \"bar\" }", "{ instrumentation.foo = \"bar\" }", "{ span.foo != 3.0 }",
    // scoped intrinsics
     "{ trace:duration > 2s }", "{ trace:rootName = \"a\" }", "{ trace:rootService = \"a\" }",
    "{ trace:id = \"aasdf4ergf\" }", "{ span:duration > 2s }", "{ span:status = error }",
    "{ span:kind = client }", "{ span:statusMessage = \"status message\" }", "{ span:id = \"61626364656667\" }",
    "{ span:parentID = \"84737586494\" }", "{ event:name = \"exception\" }", "{ event:timeSinceStart > 1s }",
    "{ link:traceID = \"f1f1f1f1f1f1ff1f1f1f1f1f1f1f1f1\" }", "{ link:spanID = \"f1f1f1f1f1f1f1f1\" }",
    "{ instrumentation:name = \"grpc\" }", "{ instrumentation:version = \"v3.34\" }",
    // binary operations
     "{ 1 + 1 = 2 }", "{ 1 - 1 = 2 }", "{ 1 * 1 = 2 }", "{ 1 / 1 = 2 }", "{ 1 ^ 1 = 2 }",
    "{ .a + 1 = 2 }", "{ .a - 1 = 2 }", "{ .a * 1 = 2 }", "{ .a / 1 = 2 }", "{ .a ^ 1 = 2 }",
    "{ duration > 1s * 2s }", "{ 1 * 1h = 1 }", "{ 1 / 1.1 = 1 }", "{ .http.status >= \"200\" }",
    // spanset expressions (all 17 operators)
     "{ true } && { true }", "{ true } || { true }", "{ true } >> { true }", "{ true } << { true }",
    "{ true } > { true }", "{ true } < { true }", "{ true } ~ { true }", "{ true } !> { true }",
    "{ true } !< { true }", "{ true } !~ { true }", "{ true } !>> { true }", "{ true } !<< { true }",
    "{ true } &> { true }", "{ true } &< { true }", "{ true } &~ { true }", "{ true } &>> { true }",
    "{ true } &<< { true }", "({ true } | count() > 1 | { false }) >> ({ true } | count() > 1 | { false })",
    "({ true } | count() > 1 | { false }) > ({ true } | count() > 1 | { false })",
    "({ true } | count() > 1 | { false }) ~ ({ true } | count() > 1 | { false })",
    // scalar filters
     "avg(.field) > 1", "max(duration) >= 1s", "max(duration) > 1", "{ true } | max(duration) = 1h",
    "{ true } | min(duration) = 1h", "{ true } | sum(duration) = 1h", "{ true } | max(.a) = 1",
    "{ true } | max(span.a) = 1", "{ true } | max(resource.a) = 1", "{ true } | max(1 + .a) = 1",
    "{ true } | max((1 + .a) * 2) = 1", "max(duration) > 3s | { status = error || .http.status = 500 }",
    // select
     "select(.a)", "{} | select(.a,.b,.c)",
    // pipelines
     "{ true } | { .a }", "{ true } | count() = 1", "{ true } | avg(duration) = 1h",
    "count() = 1 | { true }", "{ true } | count() = 1 | { true }",
    // pipeline expressions
     "({ true } | count() > 1 | { false }) && ({ true } | count() > 1 | { false })",
    "({ true } | count() > 1 | { false }) || ({ true } | count() > 1 | { false })",
    // coalesce & by
     "{ true } | coalesce()", "{ true } | by(1 + .a) | coalesce()", "{ true } | by(.a)",
    "{ true } | by(1 + .a)", "by(.a) | { true }", "{ true } | by(name) | count() > 2",
    "{ true } | by(.field) | avg(.b) = 2", "{ true } | by(3 * .field - 2) | max(duration) < 1s",
    // metrics first stage + hints
     "{} | rate()", "{} | count_over_time() by (name) with(sample=0.1)", "{} | min_over_time(duration) by (span.http.path)",
    "{} | max_over_time(duration) by (span.http.path)", "{} | avg_over_time(duration) by (span.http.path)",
    "{} | sum_over_time(duration) by (span.http.path)", "{} | quantile_over_time(duration, 0, 0.9, 1) by (span.http.path)",
    "{} | compare({ status = error })", "{} | compare({ status = error }, 5)", "{} | compare({ status = error }, 5, 1000, 2000)",
    // second stage on metrics
     "{} | rate() | topk(10)", "{} | rate() by (span.client_ip) | topk(10)", "{} | count_over_time() by (name) | topk(10) with(sample=0.1)",
    "{} | quantile_over_time(duration, 0, 0.9, 1) by (span.http.path) | topk(10)",
    "{} | avg_over_time(duration) by (span:name) | topk(10)", "{} | rate() by (span.client_ip) | bottomk(10)",
    "{} | rate() | bottomk(10)", "{} | count_over_time() by (name) | bottomk(10) with(sample=0.1)",
    "{} | quantile_over_time(duration, 0, 0.9, 1) by (span.http.path) | bottomk(10)",
    "{} | avg_over_time(duration) by (span:name) | bottomk(10)",
    // nested set
     "{ nestedSetLeft > 3 }", "{ } >> { kind = server } | select(nestedSetLeft, nestedSetRight, nestedSetParent)",
    // nil comparisons
     "{ nil != nil }", "{ nil = nil }", "{ .foo != nil }",
    // Tempo 2.9.x grammar superset: scalar arithmetic & scalar pipelines
     "min(.field) < max(duration)", "sum(.field) = min(.field)", "min(.field) + max(.field) > 1",
    "{ .http.status = 200 } | max(.field) - min(.field) > 3", "{ true } | count() + count() = 1",
    "({ true } | count()) + ({ true } | count()) = 1",
  ]
  for i = 0; i < valid_queries.length(); i = i + 1 {
    let q = valid_queries[i]
    let parsed = @moontraceql.parse_query(q) catch {
      err => fail("Expected valid query #\{i} `\{q}` to parse, got: \{err}")
    }
    let diags = @linter.lint(parsed)
    if @linter.has_errors(diags) {
      fail(
        "Expected valid query #\{i} `\{q}` to have 0 lint errors, got \{diags.length()}: \{Show::to_string(diags[0])}",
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
test "tempo v2.9.5 test_examples.yaml: parse_fails queries are rejected" {
  let parse_fails : Array[String] = [
    "true", "[ true ]", "( true )", "{ . }", "{ < }", "{ .a < }", "{ .a < 3", "{ (.a < 3 }",
    "{ attribute = 4 }", "{ .attribute == 4 }", "{ span. }", "{ true } + { true }",
    "{ true } - { true }", "{ true } * { true }", "{ true } / { true }", "{ true } ^ { true }",
    "{ true } = { true }", "{ true } <= { true }", "{ true } >= { true }", "avg(.field) + 1",
    "sum(3) - 2", "min(childCount) && 2", "select(.a", "select()", "select(1 + \"string\")",
    "coalesce() | { true }", "count() > 3 && { true }", "{ true } | count()", "{ true } | notAnAggregate() = 1",
    "{ true } | count = 1", "{ true } | max() = 1", "{ true } | by()", "({ true }) + (count()) = 1",
    "({ true }) && (count())", "({ true } | count()) && ({ true } | count()) = 1",
    "({ true }) + ({ true }) = 1", "({ true } | count()) + ({ true } | count())",
    "(by(namespace) | count()) > 2 * 2", "(by(namespace) | count()) * 2 > 2", "2 < (by(namespace) | count())",
    "{ trace:status = error }", "{ trace:kind = server }", "{ trace:name = \"a\" }",
    "{ trace:rootServiceName = \"a\" }", "{ span:rootName = \"bar\" }", "{} | topk(10)",
    "{} | topk(10) with(sample=0.1)", "{} | bottomk(10)", "{} | bottomk(10) with(sample=0.1)",
    "{} | rate() | topk(-1)", "{} | rate() | bottomk(-1)",
  ]
  for i = 0; i < parse_fails.length(); i = i + 1 {
    let q = parse_fails[i]
    let res : Result[@ast.Query, @parser.ParseError] = Ok(
      @moontraceql.parse_query(q),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(_) => ()
      Ok(_) => fail("Expected parse_fails query #\{i} `\{q}` to fail parsing")
    }
  }
}

///|
test "tempo v2.9.5 test_examples.yaml: validate_fails queries fail static validation" {
  let validate_fails : Array[String] = [
    // span expressions must resolve to boolean
    "{ status }", "{ kind }", "{ ok }", "{ 1.1 }", "{ 1h }", "{ \"foo\" }", "{ 1 + 1 }",
    "{ parent }",
    // binary operators - incorrect types
     "{ 1 + \"foo\" = 1 }", "{ 1 - true = 1 }", "{ 1 / ok = 1 }", "{ 1 ^ name = 1 }",
    "{ 1 = \"foo\" }", "{ 1 != true }", "{ 1 > ok }", "{ 1 = name }", "{ 1 =~ 2 }",
    "{ 1 !~ 2 }", "{ 1 && \"foo\" }", "{ 1 || ok }", "{ true || 1.1 }", "{ status > ok }",
    "{ kind < consumer }", "{ traceDuration > \"test\" }", "{ rootServiceName = 1 }",
    "{ rootName != 3.2 }", "{ 1 % parent = 1 }", "{ 1 >= parent }", "{ \"foo\" = childCount }",
    // invalid regexes
     "{ span.foo =~ \"[\" }", "{ span.foo !~ \"[\" }",
    // unary operators - incorrect types
     "{ -true }", "{ -\"foo\" = \"bar\" }", "{ -ok = status }", "{ -name = \"foo\" }",
    "{ !\"foo\" = \"bar\" }", "{ !ok = status }", "{ !consumer = kind }", "{ !name = \"foo\" }",
    "{ !1 = 1 }", "{ !1h = 1 }", "{ !1.1 = 1.1 }", "{ -parent = nil }", "{ !parent = nil }",
    // scalar expressions must evaluate to number & reference span
     "max(name) = \"foo\"", "avg(\"foo\") = \"bar\"", "max(status) = ok", "max(kind) = consumer",
    "max(duration) < ok", "min(1) = \"foo\"", "min(parent) = nil", "avg(childCount) > \"foo\"",
    "min(1 = 3) = 1", "sum(3) = 2", "sum(3) = min(14)", "min(2h) < max(duration)",
    "min(3) = max(duration)", "min(1) = max(2) + 3", "min(1.1 - 3) > 1", "max(1h + 2h) > 1",
    // by() must reference span
     "{ true } | by(1)", "{ true } | by(\"foo\")",
    // nested set params are ints
     "{ nestedSetLeft = \"foo\" }", "{ nestedSetRight = false }", "{ nestedSetParent > \"foo\" }",
    // invalid metrics second stage
     "{} | rate() | topk(0)", "{} | rate() | topk(0) with(sample=0.1)", "{} | rate() | bottomk(0)",
    "{} | rate() | bottomk(0) with(sample=0.1)",
    // compare cannot be combined with second stage
     "{} | compare({ status = error }) | topk(10)", "{} | compare({ status = error }) | bottomk(10)",
  ]
  for i = 0; i < validate_fails.length(); i = i + 1 {
    let q = validate_fails[i]
    let res : Result[Array[@linter.Diagnostic], @parser.ParseError] = Ok(
      @moontraceql.lint_query(q),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(_) => () // also rejected at parse time (e.g., max(status) = ok)
      Ok(diags) =>
        if !@linter.has_errors(diags) {
          fail(
            "Expected validate_fails query #\{i} `\{q}` to fail validation, got \{diags.length()} diagnostics",
          )
        }
    }
  }
}

///|
test "tempo v2.9.5 spanset && / || / by / coalesce / pipeline semantics match ast_execute.go" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="t1",
      span_id="s1",
      name="root",
      start_time_unix_nano=0L,
      end_time_unix_nano=100_000_000L,
      span_attrs={
        "foo": Str("a"),
        "grp": Str("g1"),
        "sub": Str("x"),
        "v": Int(1L),
      },
    ),
    @model.Span::new(
      trace_id="t1",
      span_id="s2",
      parent_span_id="s1",
      name="child1",
      start_time_unix_nano=10_000_000L,
      end_time_unix_nano=50_000_000L,
      span_attrs={
        "foo": Str("b"),
        "grp": Str("g1"),
        "sub": Str("y"),
        "v": Int(2L),
      },
    ),
    @model.Span::new(
      trace_id="t1",
      span_id="s3",
      parent_span_id="s1",
      name="child2",
      start_time_unix_nano=50_000_000L,
      end_time_unix_nano=90_000_000L,
      span_attrs={
        "foo": Str("c"),
        "grp": Str("g2"),
        "sub": Str("y"),
        "v": Int(10L),
      },
    ),
    @model.Span::new(
      trace_id="t2",
      span_id="u1",
      name="only-b",
      start_time_unix_nano=200_000_000L,
      end_time_unix_nano=250_000_000L,
      span_attrs={
        "foo": Str("b"),
        "grp": Str("g1"),
        "sub": Str("x"),
        "v": Int(5L),
      },
    ),
  ])

  // 1. Spanset `&&`: returns uniqueSpans(lhs, rhs) as a single spanset iff BOTH sides match
  match
    @moontraceql.execute(store, "{ span.foo = \"a\" } && { span.foo = \"b\" }") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "t1")
      assert_eq(r[0].matched_span_ids, ["s1", "s2"])
      assert_eq(r[0].spansets.length(), 1)
    }
    _ => fail("Expected TraceResults")
  }

  // 2. Regression: `({a} && {b}) || {c} | count() = 3` produces 1 unified spanset of 3 spans
  match
    @moontraceql.execute(
      store, "({ span.foo = \"a\" } && { span.foo = \"b\" }) || { span.foo = \"c\" } | count() = 3",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "t1")
      assert_eq(r[0].matched_span_ids, ["s1", "s2", "s3"])
    }
    _ =>
      fail(
        "Expected unified 3-span spanset for ({a} && {b}) || {c} | count() = 3",
      )
  }

  // 3. Multi-level `by(...)` sub-groups each spanset independently (`by(span.grp) | by(span.sub)`)
  match
    @moontraceql.execute(
      store, "{ trace:id = \"t1\" } | by(span.grp) | by(span.sub)",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      // (g1,x)=[s1], (g1,y)=[s2], (g2,y)=[s3] => 3 distinct spansets
      assert_eq(r[0].spansets.length(), 3)
    }
    _ => fail("Expected 3 sub-grouped spansets")
  }

  // 4. `by(...)` followed by mid-pipeline `{ ... }` filters each group independently,
  // and `by(...)` followed by `&&` evaluates `&&` PER spanset (group)!
  match
    @moontraceql.execute(
      store, "{ trace:id = \"t1\" } | by(span.grp) | { span.foo = \"a\" } && { span.foo = \"b\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      // Only group g1 contains both a (s1) and b (s2); g2 is dropped
      assert_eq(r[0].matched_span_ids, ["s1", "s2"])
    }
    _ => fail("Expected per-group spanset && evaluation")
  }

  // 5. Structural op on multiple spansets raises Tempo's `coalesce()` error,
  // and inserting `| coalesce()` resolves it cleanly!
  let multi_err : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(
      store, "({ trace:id = \"t1\" } | by(span.grp)) >> { name = \"child1\" }",
    ),
  ) catch {
    e => Err(e)
  }
  match multi_err {
    Err(EvalFailure(InvalidQuery(msg))) =>
      assert_true(msg.contains("coalesce()"))
    _ => fail("Expected multiple-spanset coalesce() error")
  }
  match
    @moontraceql.execute(
      store, "({ trace:id = \"t1\" } | by(span.grp) | coalesce()) >> { name = \"child1\" }",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["s2"])
    }
    _ => fail("Expected coalesced structural match")
  }

  // 6. Parenthesized spanset pipelines, `by(fieldExpr)`, `max(fieldExpr)`, and scalar pipelines
  match
    @moontraceql.execute(
      store, "({ trace:id = \"t1\" } | count() = 3) && ({ span.v >= 10 })",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "t1")
    }
    _ => fail("Expected parenthesized pipeline && match")
  }
  match
    @moontraceql.execute(
      store, "{ trace:id = \"t1\" } | max(span.v * 2 + 1) = 21",
    ) {
    TraceResults(r) => assert_eq(r.length(), 1)
    _ => fail("Expected expression inside max(...)")
  }
  match
    @moontraceql.execute(
      store, "({ span.foo = \"a\" } | count()) + ({ span.foo = \"b\" } | count()) = 2",
    ) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "t1")
    }
    _ => fail("Expected scalar pipeline sum = 2 on t1")
  }
  // Implicit root `by(...) | count() >= 2`
  match @moontraceql.execute(store, "by(span.grp) | count() >= 2") {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].trace_id, "t1")
      assert_eq(r[0].matched_span_ids, ["s1", "s2"])
    }
    _ => fail("Expected implicit root by() query match")
  }
}

///|
test "tempo v2.9.5 OTLP arrayValue forward and symmetric element matching" {
  let store = @model.TraceStore::new()
  store.add_spans([
    @model.Span::new(
      trace_id="t-arr",
      span_id="s1",
      name="s1",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={
        "tags": Array([Str("bar"), Str("baz")]),
        "nums": Array([Int(1L), Int(3L)]),
        "floats": Array([Float(1.5), Float(3.5)]),
        "flags": Array([Bool(true), Bool(false)]),
      },
    ),
    @model.Span::new(
      trace_id="t-arr",
      span_id="s2",
      name="s2",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={
        "tags": Array([Str("baz")]),
        "nums": Array([Int(3L), Int(4L)]),
        "floats": Array([Float(3.5)]),
        "flags": Array([Bool(true), Bool(true)]),
      },
    ),
    @model.Span::new(
      trace_id="t-arr",
      span_id="s3",
      name="s3",
      start_time_unix_nano=0L,
      end_time_unix_nano=10L,
      span_attrs={ "tags": Array([]), "nums": Array([]) },
    ),
  ])

  // Forward array matching
  match @moontraceql.execute(store, "{ span.tags = \"bar\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected s1")
  }
  match @moontraceql.execute(store, "{ span.tags != \"baz\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected s1 only (s2 has only baz, s3 is empty)")
  }
  match @moontraceql.execute(store, "{ span.tags =~ \"ba.*\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1", "s2"])
    _ => fail("Expected s1, s2")
  }
  match @moontraceql.execute(store, "{ span.tags !~ \"baz\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected s1")
  }
  match @moontraceql.execute(store, "{ span.nums < 2 }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected s1")
  }
  match @moontraceql.execute(store, "{ span.flags = false }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected s1")
  }

  // Symmetric array matching (literal on LHS, array on RHS)
  match @moontraceql.execute(store, "{ \"bar\" = span.tags }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected symmetric string =")
  }
  match @moontraceql.execute(store, "{ \"ba.*\" =~ span.tags }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1", "s2"])
    _ => fail("Expected symmetric regex =~")
  }
  match @moontraceql.execute(store, "{ 2 > span.nums }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1"])
    _ => fail("Expected symmetric 2 > span.nums")
  }
  match @moontraceql.execute(store, "{ 3.5 <= span.floats }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s1", "s2"])
    _ => fail("Expected symmetric float <= match")
  }

  // Arithmetic on array raises EvalError
  let arith_err : Result[@engine.EvalOutput, @moontraceql.QueryError] = Ok(
    @moontraceql.execute(store, "{ span.nums + 1 = 2 }"),
  ) catch {
    e => Err(e)
  }
  assert_true(arith_err is Err(EvalFailure(InvalidQuery(_))))
}

///|
test "tempo v2.9.5 intrinsics span:parentID, nestedSetParent, and nil = nil / nil != nil" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  // Root spans have nestedSetParent = -1 (`{ nestedSetParent < 0 }`)
  match @moontraceql.execute(store, "{ nestedSetParent < 0 }") {
    TraceResults(r) => {
      assert_eq(r.length(), 5)
      for i = 0; i < r.length(); i = i + 1 {
        assert_eq(r[i].matched_span_ids.length(), 1)
      }
    }
    _ => fail("Expected 5 root spans via nestedSetParent < 0")
  }
  // Children of root gw-01 have span:parentID = "gw-01" and nestedSetParent = 1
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
  // Tempo 2.9.5: both `nil = nil` and `nil != nil` evaluate to false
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
test "tempo v2.9.5 metrics topk, bottomk, compare, and with(...) hints" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )

  // 1. Snapshot topk(2) and bottomk(2)
  match
    @moontraceql.execute(
      store, "{} | count_over_time() by (resource.service.name) | topk(2)",
    ) {
    MetricResults(m) => {
      assert_eq(m.series.length(), 2)
      assert_true(m.series[0].value.unwrap() >= m.series[1].value.unwrap())
      // Top two services by span count: agent-orchestrator (7) and mcp-search-server (5)
      assert_eq(m.series[0].labels[0].1, "agent-orchestrator")
      assert_eq(m.series[1].labels[0].1, "mcp-search-server")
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

  // 2. Range metrics topk(2)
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

  // 3. `compare({ status = error }, 3)` snapshot & range
  match @moontraceql.execute(store, "{} | compare({ status = error }, 3)") {
    MetricResults(m) => {
      assert_eq(m.metric_name, "compare")
      let mut has_baseline = false
      let mut has_selection = false
      let mut has_baseline_total = false
      let mut has_selection_total = false
      for i = 0; i < m.series.length(); i = i + 1 {
        let meta = m.series[i].labels[0].1
        if meta == "baseline" {
          has_baseline = true
        } else if meta == "selection" {
          has_selection = true
        } else if meta == "baseline_total" {
          has_baseline_total = true
        } else if meta == "selection_total" {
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

  // 4. `with (exemplars = true)` attaches span exemplars; `with (most_recent = true)` sorts traces descending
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
      // Verify descending start time order
      for i = 1; i < r.length(); i = i + 1 {
        let prev = store.get_trace(r[i - 1].trace_id).unwrap().start_time_unix_nano
        let cur = store.get_trace(r[i].trace_id).unwrap().start_time_unix_nano
        assert_true(prev >= cur)
      }
    }
    _ => fail("Expected most_recent sorted TraceResults")
  }

  // 5. `with (sample = 0.5)` deterministic trace sampling + metric multiplier,
  //    `compare` with explicit timestamp window, and hyphenated unquoted attributes
  match
    @moontraceql.execute(store, "{} | count_over_time() with (sample = 0.5)") {
    MetricResults(m) => {
      assert_eq(m.series.length(), 1)
      // Scaled value should be 2x matched_span_count
      assert_eq(
        m.series[0].value,
        Some(m.series[0].matched_span_count.to_double() * 2.0),
      )
    }
    _ => fail("Expected sampled MetricResults")
  }
  let cmp_win = @moontraceql.execute(
    store, "{} | compare({ status = error }, 3, 1735372800000000000, 1735372810000000000)",
  )
  match cmp_win {
    MetricResults(m) => assert_eq(m.metric_name, "compare")
    _ => fail("Expected compare() with time window")
  }
  // Hyphenated unquoted attribute key + Prometheus `1d` duration unit
  let hstore = @model.TraceStore::new()
  hstore.add_spans([
    @model.Span::new(
      trace_id="t-hyph",
      span_id="s-hyph",
      name="op",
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
test "RE2 regex compliance: flags (?imsU), named groups, boundaries, POSIX, Unicode props, \\Q..\\E" {
  // Dotall (?s) and scoped disable (?-s)
  let r_dot = @regex.Regex::compile("(?s)a.b")
  assert_true(r_dot.is_full_match("a\nb"))
  let r_nodot = @regex.Regex::compile("(?s)a(?-s:.)b")
  assert_true(!r_nodot.is_full_match("a\nb"))

  // Multiline (?m) vs \A / \z
  let r_ml = @regex.Regex::compile("(?m)^err$")
  assert_true(r_ml.is_match("ok\nerr\nok"))
  let r_az = @regex.Regex::compile("(?m)\\Aerr\\z")
  assert_true(!r_az.is_match("ok\nerr\nok"))
  assert_true(r_az.is_match("err"))

  // Word boundaries \b / \B
  let r_wb = @regex.Regex::compile("\\bpg\\b")
  assert_true(r_wb.is_match("select pg query"))
  assert_true(!r_wb.is_match("postgres"))
  let r_nwb = @regex.Regex::compile("\\Bpg\\B")
  assert_true(r_nwb.is_match("my_pg_db"))
  assert_true(!r_nwb.is_match("pg"))

  // Named capture group (?P<svc>...)
  let r_named = @regex.Regex::compile("(?P<svc>[a-z]+)-(?P<id>[0-9]+)")
  assert_true(r_named.is_full_match("api-42"))
  assert_true(!r_named.is_full_match("api-xx"))

  // POSIX classes and hex escapes
  let r_posix = @regex.Regex::compile("[[:alpha:]]+[[:xdigit:]]{2}\\x21")
  assert_true(r_posix.is_full_match("traceAF!"))
  assert_true(!r_posix.is_full_match("traceZZ!"))

  // Literal quote \Q...\E
  let r_lit = @regex.Regex::compile("\\Qa.b[0]+\\E")
  assert_true(r_lit.is_full_match("a.b[0]+"))
  assert_true(!r_lit.is_full_match("axb0"))

  // Unicode properties \p{Han}, \p{L}, \p{Nd}, \P{ASCII} and Unicode case folding
  let r_han = @regex.Regex::compile("\\p{Han}+-\\p{Nd}+")
  assert_true(r_han.is_full_match("订单-42"))
  assert_true(!r_han.is_full_match("order-42"))
  let r_ci_uni = @regex.Regex::compile("(?i)über-ωmega-дом")
  assert_true(r_ci_uni.is_full_match("ÜBER-ΩMEGA-ДОМ"))
}
