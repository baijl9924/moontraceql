///|
/// Original Apache-2.0 conformance tests verifying full Grafana Tempo v2.9.5
/// language parity across lexing, grammar, precedence, regex flags, empty
/// intrinsics, existential multi-event/link matching, strict Nil boolean logic,
/// orphan nested-set coordinates, Log2 histogram/quantile metrics in seconds,
/// strict_tempo mode, CompiledQuery reuse, and recursion depth guards.
fn make_v295_parity_store() -> @model.TraceStore {
  let store = @model.TraceStore::new()
  let t0 = 1_700_000_000_000_000_000L
  let spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="tr-v295",
      span_id="s-root",
      name="POST /k8s",
      kind=Server,
      start_time_unix_nano=t0,
      end_time_unix_nano=t0 + 60_000_000L,
      status=Ok,
      status_message="",
      resource_attrs={
        "service.name": Str("api-gw"),
        "app.kubernetes.io/name": Str("checkout-gw"),
        "app.kubernetes.io/part-of": Str("commerce"),
      },
      span_attrs={
        "k/v": Str("slash-val"),
        "a+1": Int(99L),
        "a-1": Int(88L),
        "1abc": Int(7L),
        "a*b": Int(6L),
        "a%b": Int(5L),
        "a": Int(10L),
        "b": Int(5L),
        "flag_t": Bool(true),
        "flag_f": Bool(false),
        "bytes": Int(100L),
      },
      instrumentation_name="",
      instrumentation_version="",
      events=[
        {
          name: "ev1",
          time_unix_nano: t0 + 5_000_000L,
          attributes: { "code": Int(1L) },
        },
        {
          name: "ev2",
          time_unix_nano: t0 + 10_000_000L,
          attributes: { "code": Int(2L) },
        },
      ],
      links=[
        {
          trace_id: "000000000000000000000000000000aa",
          span_id: "00000000000000aa",
          attributes: { "lk": Str("v1") },
        },
        {
          trace_id: "000000000000000000000000000000bb",
          span_id: "00000000000000bb",
          attributes: { "lk": Str("v2") },
        },
      ],
    ),
    @model.Span::new(
      trace_id="tr-v295",
      span_id="s-child",
      parent_span_id="s-root",
      name="db.exec",
      kind=Client,
      start_time_unix_nano=t0 + 10_000_000L,
      end_time_unix_nano=t0 + 350_000_000L,
      status=Error,
      status_message="line1\nline2",
      resource_attrs={ "service.name": Str("api-gw") },
      span_attrs={ "bytes": Int(500L), "a": Int(4L) },
      instrumentation_name="otel-go",
      instrumentation_version="1.2.3",
      events=[
        {
          name: "ev1",
          time_unix_nano: t0 + 20_000_000L,
          attributes: { "code": Int(1L) },
        },
      ],
    ),
    // Orphan span: non-empty parentSpanId that does not exist in trace
    @model.Span::new(
      trace_id="tr-v295",
      span_id="s-orphan",
      parent_span_id="missing-parent-id",
      name="orphan.job",
      kind=Internal,
      start_time_unix_nano=t0 + 50_000_000L,
      end_time_unix_nano=t0 + 100_000_000L,
      status=Unset,
      status_message="",
      resource_attrs={ "service.name": Str("worker") },
      span_attrs={ "bytes": Int(1000L) },
    ),
  ]
  store.add_spans(spans)
  store
}

///|
test "Tempo v2.9.5: unquoted attribute keys with /, +, -, *, %, leading digits" {
  let store = make_v295_parity_store()
  for
    pair in [
      ("{ resource.app.kubernetes.io/name = \"checkout-gw\" }", ["s-root"]),
      ("{ span.k/v = \"slash-val\" }", ["s-root"]),
      ("{ .a+1 = 99 }", ["s-root"]),
      ("{ .a-1 = 88 }", ["s-root"]),
      ("{ .a + 1 = 11 }", ["s-root"]),
      ("{ .a - 1 = 9 }", ["s-root"]),
      ("{ span.1abc = 7 }", ["s-root"]),
      ("{ .a*b = 6 }", ["s-root"]),
      ("{ .a%b = 5 }", ["s-root"]),
      ("{ parent.span.1abc = 7 }", ["s-child"]),
    ] {
    let (q, expected) = pair
    match @moontraceql.execute(store, q) {
      TraceResults(r) => {
        assert_eq(r.length(), 1)
        assert_eq(r[0].matched_span_ids, expected)
      }
      _ => fail("Expected TraceResults for \{q}")
    }
    // Formatter round-trip must preserve semantics and idempotence
    let f1 = @moontraceql.format_query(q)
    let f2 = @moontraceql.format_query(f1)
    assert_eq(f1, f2)
    match @moontraceql.execute(store, f1) {
      TraceResults(r) => assert_eq(r[0].matched_span_ids, expected)
      _ => fail("Expected TraceResults after formatting \{q}")
    }
  }
}

///|
test "Tempo v2.9.5: unary negation vs exponentiation precedence and formatting" {
  let store = make_v295_parity_store()
  for
    q in [
      "{ -2 ^ 2 = -4 }", "{ (-2) ^ 2 = 4 }", "{ 2 ^ -1 = 0.5 }", "{ 2 ^ 3 ^ 2 = 512 }",
      "{ (2 ^ 3) ^ 2 = 64 }", "{ -2 ^ 2 != 4 }",
    ] {
    match @moontraceql.execute(store, q) {
      TraceResults(r) => {
        assert_eq(r.length(), 1)
        assert_eq(r[0].matched_span_ids.length(), 3)
      }
      _ => fail("Expected all 3 spans to match \{q}")
    }
    let f1 = @moontraceql.format_query(q)
    assert_eq(@moontraceql.format_query(f1), f1)
    match @moontraceql.execute(store, f1) {
      TraceResults(r) => assert_eq(r[0].matched_span_ids.length(), 3)
      _ => fail("Expected formatted \{f1} to preserve semantics")
    }
  }
}

///|
test "Tempo v2.9.5: chained nil != comparisons and numeric-only scalar filter grammar" {
  let store = make_v295_parity_store()
  match @moontraceql.execute(store, "{ nil != .a = true }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root", "s-child"])
    _ => fail("Expected 2 spans with .a")
  }
  match @moontraceql.execute(store, "{ nil != .missing = false }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids.length(), 3)
    _ => fail("Expected all 3 spans")
  }
  match @moontraceql.execute(store, "{ nil != (.a + .b) }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected only s-root to have both .a and .b")
  }
  // Non-numeric scalar filter literals must be rejected at parse time
  for
    bad in [
      "{} | max(name) = \"foo\"", "{} | avg(\"foo\") = \"bar\"", "{} | min(1) = \"foo\"",
      "{} | count() > \"many\"", "{} | count() = true",
    ] {
    let ok = try {
      ignore(@moontraceql.parse_query(bad))
      true
    } catch {
      _ => false
    }
    assert_eq(ok, false)
  }
}

///|
test "Tempo v2.9.5: regex (?s) default dot-newline, empty intrinsics, and strict Nil booleans" {
  let store = make_v295_parity_store()
  // Default regex `.` matches newline (`(?s)`), while `(?-s)` disables it
  match @moontraceql.execute(store, "{ statusMessage =~ \"line1.*line2\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-child"])
    _ => fail("Expected s-child to match multiline statusMessage with (?s)")
  }
  match
    @moontraceql.execute(store, "{ statusMessage =~ \"(?-s)line1.*line2\" }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected (?-s) to stop `.` from matching newline")
  }
  // Empty string intrinsics resolve to "" instead of nil
  match
    @moontraceql.execute(
      store, "{ statusMessage = \"\" && instrumentation:name = \"\" && instrumentation:version = \"\" }",
    ) {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root", "s-orphan"])
    _ => fail("Expected empty string intrinsics to equal empty string")
  }
  // Strict Nil boolean semantics: Nil || true => false; (Nil || Nil) || true => true; !(Nil || true) => true
  match @moontraceql.execute(store, "{ .missing || true }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Expected Nil || true to be false")
  }
  match @moontraceql.execute(store, "{ (.missing || .missing) || true }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids.length(), 3)
    _ =>
      fail("Expected (Nil || Nil) || true to evaluate to false || true = true")
  }
  match @moontraceql.execute(store, "{ !(.missing || true) }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids.length(), 3)
    _ => fail("Expected !(.missing || true) = !(false) = true")
  }
  match @moontraceql.execute(store, "{ !.flag_f }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected !.flag_f to match s-root")
  }
}

///|
test "Tempo v2.9.5: existential event/link matching and empty-array Nil semantics" {
  let store = make_v295_parity_store()
  // Existential != on multi-event span s-root (events: ev1, ev2) matches because ev2 != ev1
  // Single-event span s-child (events: ev1) does not match; 0-event s-orphan does not match
  match @moontraceql.execute(store, "{ event:name != \"ev1\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected only s-root")
  }
  // !(event:name != "ev1"): s-root -> !(true)=false, s-child -> !(false)=true, s-orphan -> !(Nil)=Nil
  match @moontraceql.execute(store, "{ !(event:name != \"ev1\") }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-child"])
    _ => fail("Expected only s-child (0-event s-orphan evaluates to Nil)")
  }
  // (event:name = "ev1") || true: 0-event s-orphan has empty StringArray -> Nil || true = false
  match @moontraceql.execute(store, "{ event:name = \"ev1\" || true }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root", "s-child"])
    _ => fail("Expected only spans with events")
  }
  // Multi-link existential != and !~
  match @moontraceql.execute(store, "{ link.lk != \"v1\" }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected s-root via second link lk=v2")
  }
  match @moontraceql.execute(store, "{ \"v2\" = link.lk }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected symmetric RHS multi-link match")
  }
}

///|
test "Tempo v2.9.5: orphan span nestedSet coordinates (0, 0, 0) and structural isolation" {
  let store = make_v295_parity_store()
  match
    @moontraceql.execute(
      store, "{ nestedSetLeft = 0 && nestedSetRight = 0 && nestedSetParent = 0 }",
    ) {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-orphan"])
    _ => fail("Expected s-orphan to have nestedSet coordinates (0, 0, 0)")
  }
  match @moontraceql.execute(store, "{ nestedSetParent < 0 }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-root"])
    _ => fail("Expected only true root s-root to have nestedSetParent < 0")
  }
  // Orphan must not participate in positive structural edges, and is kept by negated !>>
  match @moontraceql.execute(store, "{} >> { nestedSetLeft = 0 }") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Orphan must not be a descendant of any span")
  }
  match @moontraceql.execute(store, "{ nestedSetLeft = 0 } ~ {}") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Orphan must not be a sibling of any span")
  }
  match @moontraceql.execute(store, "{} !>> { nestedSetLeft = 0 }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids, ["s-orphan"])
    _ => fail("Orphan must match negated !>>")
  }
}

///|
test "Tempo v2.9.5: metrics duration in seconds and exact Log2 histogram/quantile parity" {
  let store = make_v295_parity_store()
  // api-gw spans: 60ms (0.06s) and 340ms (0.34s) -> avg = 0.2s
  match
    @moontraceql.execute(
      store, "{ resource.service.name = \"api-gw\" } | avg_over_time(duration)",
    ) {
    MetricResults(m) => {
      assert_eq(m.is_duration, true)
      assert_eq(m.series.length(), 1)
      let v = m.series[0].value.unwrap()
      assert_true((v - 0.2).abs() < 0.000000001)
      assert_eq(m.series[0].formatted_value, "200ms")
    }
    _ => fail("Expected MetricResults")
  }
  // Intra-bucket quantile p=0.0 matches Tempo v2.9.5 clamping rank to 1.0:
  // 4 samples [5, 6, 7, 8] all in bucket 8 -> (8/2) * 2^(1/4) = 4.756828460010884
  let q_store = @model.TraceStore::new()
  let q_spans : Array[@model.Span] = []
  for i = 0; i < 4; i = i + 1 {
    q_spans.push(
      @model.Span::new(
        trace_id="tr-q",
        span_id="sq-\{i}",
        parent_span_id=if i == 0 { "" } else { "sq-0" },
        name="op",
        start_time_unix_nano=1_000_000_000L,
        end_time_unix_nano=1_010_000_000L,
        span_attrs={ "v": Int((5 + i).to_int64()) },
      ),
    )
  }
  q_store.add_spans(q_spans)
  match @moontraceql.execute(q_store, "{} | quantile_over_time(span.v, 0.0)") {
    MetricResults(m) => {
      let got = m.series[0].value.unwrap()
      assert_true((got - 4.756828460010884).abs() < 0.000000001)
    }
    _ => fail("Expected MetricResults")
  }
  match @moontraceql.execute(q_store, "{} | quantile_over_time(span.v, 0.5)") {
    MetricResults(m) => {
      let got = m.series[0].value.unwrap()
      assert_true((got - 5.65685424949238).abs() < 0.000000001)
    }
    _ => fail("Expected MetricResults")
  }
  // Non-adjacent power-of-2 buckets [100ms (2^27), 340ms (2^29), 500ms (2^29)] skip empty 2^28:
  // Tempo v2.9.5 interpolates from prev non-empty bucket 2^27 to 2^29: 2^27 * (2^29 / 2^27)^0.5 = 2^28 = 0.268435456s
  let gap_store = @model.TraceStore::new()
  let t0 = 1_700_000_000_000_000_000L
  gap_store.add_spans([
    @model.Span::new(
      trace_id="tr-gap",
      span_id="g1",
      name="op1",
      start_time_unix_nano=t0,
      end_time_unix_nano=t0 + 100_000_000L,
    ),
    @model.Span::new(
      trace_id="tr-gap",
      span_id="g2",
      parent_span_id="g1",
      name="op2",
      start_time_unix_nano=t0,
      end_time_unix_nano=t0 + 340_000_000L,
    ),
    @model.Span::new(
      trace_id="tr-gap",
      span_id="g3",
      parent_span_id="g1",
      name="op3",
      start_time_unix_nano=t0,
      end_time_unix_nano=t0 + 500_000_000L,
    ),
  ])
  match
    @moontraceql.execute(
      gap_store,
      "{} | quantile_over_time(duration, 0.5)",
      strict_tempo=true,
    ) {
    MetricResults(m) => {
      let got = m.series[0].value.unwrap()
      assert_true((got - 0.268435456).abs() < 0.000000001)
    }
    _ => fail("Expected MetricResults")
  }
}

///|
test "CompiledQuery reuse, strict_tempo E007 enforcement, and parser depth limit" {
  let store = make_v295_parity_store()
  // CompiledQuery pre-compiles Thompson NFA regexes once and executes across stores
  let compiled = @moontraceql.compile_query(
    "{ resource.app.kubernetes.io/name =~ \"checkout-.*\" } >> { statusMessage =~ \"line1.*line2\" }",
    strict_tempo=true,
  )
  assert_eq(compiled.strict_tempo, true)
  assert_eq(compiled.cached_regex_count(), 2)
  match @moontraceql.execute_compiled(store, compiled) {
    TraceResults(r) => {
      assert_eq(r.length(), 1)
      assert_eq(r[0].matched_span_ids, ["s-child"])
    }
    _ => fail("Expected compiled query match")
  }
  // Range execution via compiled query
  let range_compiled = @moontraceql.compile_query(
    "{} | count_over_time() by (resource.service.name)",
    strict_tempo=true,
  )
  let range_res = @moontraceql.execute_range_compiled(
    store,
    range_compiled,
    step_ns=100_000_000L,
  )
  assert_eq(range_res.series.length(), 2)
  let rendered_range = @moontraceql.render_range_metrics(range_res)
  assert_true(rendered_range.contains("Metric (range): count_over_time"))

  // strict_tempo=true rejects MoonTraceQL extensions with E007 while default mode accepts them
  for
    ext_q in [
      "{ parent != nil }", "{ parent.duration > 10ms }", "{ parent.resource.service.name = \"api-gw\" }",
      "{ childCount > 0 }", "{} | count() + 1 > 1", "({ status = ok } | count()) = 1",
      "{} | count_over_time() by (.a, .b, .c, .d, .e, .f, .g, .h)",
    ] {
    let default_diags = @moontraceql.lint_query(ext_q)
    assert_eq(@linter.has_errors(default_diags), false)
    let strict_diags = @moontraceql.lint_query(ext_q, strict_tempo=true)
    assert_eq(@linter.has_errors(strict_diags), true)
    let mut found_e007 = false
    for i = 0; i < strict_diags.length(); i = i + 1 {
      if strict_diags[i].code == "E007" {
        found_e007 = true
      }
    }
    assert_true(found_e007)
    let strict_exec_ok = try {
      ignore(@moontraceql.execute(store, ext_q, strict_tempo=true))
      true
    } catch {
      @moontraceql.ValidationFailure(_) => false
      _ => true
    }
    assert_eq(strict_exec_ok, false)
  }

  // Parser recursion guard rejects excessively nested parentheses cleanly (no stack overflow)
  let deep = StringBuilder()
  deep.write_string("{ ")
  for _i = 0; _i < 160; _i = _i + 1 {
    deep.write_char('(')
  }
  deep.write_string("true")
  for _i = 0; _i < 160; _i = _i + 1 {
    deep.write_char(')')
  }
  deep.write_string(" }")
  let deep_ok = try {
    ignore(@moontraceql.parse_query(deep.to_string()))
    true
  } catch {
    _ => false
  }
  assert_eq(deep_ok, false)
}

///|
test "JSON export, QueryError formatting, and AST formatter edge coverage" {
  let store = make_v295_parity_store()
  let out = @moontraceql.execute(
    store, "{ resource.service.name = \"api-gw\" } | select(resource.app.kubernetes.io/name, span.1abc, status, kind, duration)",
  )
  let j = @moontraceql.eval_output_to_json(out).stringify()
  assert_true(j.contains("checkout-gw"))
  assert_true(j.contains("s-root"))

  let m_out = @moontraceql.execute(
    store, "{} | histogram_over_time(duration) by (resource.service.name)",
  )
  let mj = @moontraceql.eval_output_to_json(m_out).stringify()
  assert_true(mj.contains("histogram_over_time"))
  assert_true(mj.contains("0.067108864"))

  let r_out = @moontraceql.execute_range(
    store,
    "{} | quantile_over_time(duration, 0.5, 0.95) by (resource.service.name)",
    step_ns=100_000_000L,
    empty_policy=Null,
    strict_tempo=true,
  )
  let rj = @moontraceql.range_metrics_to_json(r_out).stringify()
  assert_true(rj.contains("quantile_over_time"))
  assert_true(rj.contains("null"))

  // Verify QueryError Show formatting across ParseFailure, ValidationFailure, OtlpError
  let err_parse = try {
    ignore(@moontraceql.execute(store, "{ duration > }"))
    ""
  } catch {
    e => Show::to_string(e)
  }
  assert_true(err_parse.contains("error[line"))
  let err_val = try {
    ignore(@moontraceql.execute(store, "{ childCount > 0 }", strict_tempo=true))
    ""
  } catch {
    e => Show::to_string(e)
  }
  assert_true(err_val.contains("E007"))
  let err_otlp = try {
    ignore(@moontraceql.query_otlp("not-json", "{}"))
    ""
  } catch {
    e => Show::to_string(e)
  }
  assert_true(err_otlp.length() > 0)

  // Formatter edge cases: quoted attr segments, durations in m/ns, double negation
  assert_eq(
    @moontraceql.format_query(
      "{ span.\"my key\" = \"a\\nb\" && duration > 2m }",
    ),
    "{ span.\"my key\" = \"a\\nb\" && duration > 2m }",
  )
  assert_eq(
    @moontraceql.format_query("{ duration = 42ns }"),
    "{ duration = 42ns }",
  )
  assert_eq(@moontraceql.format_query("{ -(-2) = 2 }"), "{ -(-2) = 2 }")
}
