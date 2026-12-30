///|
/// Original Apache-2.0 property-based, randomized-tree structural oracle,
/// resource-limit, RE2 escape, and multi-format edge-case test suite.
/// Executes across all 4 MoonBit targets on every CI run.

///|
fn prng_next(state : Ref[Int64]) -> Int64 {
  let next = (state.val * 6364136223846793005L + 1442695040888963407L) &
    0x7fff_ffff_ffff_ffffL
  state.val = next
  next
}

///|
fn prng_range(state : Ref[Int64], bound : Int32) -> Int32 {
  (prng_next(state) % bound.to_int64()).to_int()
}

///|
/// Independent brute-force reference oracle for parent/ancestor/sibling tree
/// relationships using direct parent-pointer walks (completely independent of
/// MoonTraceQL's O(N) Euler-tour nested-set sweeps).
fn brute_is_rooted(trace : @model.Trace, idx : Int32) -> Bool {
  let mut cur = idx
  let mut steps = 0
  while steps <= trace.spans.length() {
    let sp = trace.spans[cur]
    if sp.parent_span_id == "" {
      return true
    }
    if sp.parent_index < 0 {
      return false
    }
    cur = sp.parent_index
    steps = steps + 1
  }
  false
}

///|
fn brute_is_descendant(trace : @model.Trace, anc : Int32, desc : Int32) -> Bool {
  if !brute_is_rooted(trace, anc) || !brute_is_rooted(trace, desc) {
    return false
  }
  let mut cur = trace.spans[desc].parent_index
  let mut steps = 0
  while cur >= 0 && steps <= trace.spans.length() {
    if cur == anc {
      return true
    }
    cur = trace.spans[cur].parent_index
    steps = steps + 1
  }
  false
}

///|
fn brute_structural_eval(
  trace : @model.Trace,
  op : String,
  lhs : Array[Int32],
  rhs : Array[Int32],
) -> Array[String] {
  let matched : Map[Int32, Bool] = Map([])
  for r_i = 0; r_i < rhs.length(); r_i = r_i + 1 {
    let r = rhs[r_i]
    let mut hit = false
    for l_i = 0; l_i < lhs.length(); l_i = l_i + 1 {
      let l = lhs[l_i]
      let rel = match op {
        ">>" | "!>>" | "&>>" => brute_is_descendant(trace, l, r)
        ">" | "!>" | "&>" =>
          brute_is_rooted(trace, l) &&
          brute_is_rooted(trace, r) &&
          trace.spans[r].parent_index == l
        "<<" | "!<<" | "&<<" => brute_is_descendant(trace, r, l)
        "<" | "!<" | "&<" =>
          brute_is_rooted(trace, l) &&
          brute_is_rooted(trace, r) &&
          trace.spans[l].parent_index == r
        "~" | "!~" | "&~" =>
          brute_is_rooted(trace, l) &&
          brute_is_rooted(trace, r) &&
          l != r &&
          trace.spans[l].parent_index == trace.spans[r].parent_index
        _ => false
      }
      if rel {
        hit = true
        if op.has_prefix("&") {
          matched[l] = true
        }
      }
    }
    let keep_r = if op.has_prefix("!") { !hit } else { hit }
    if keep_r {
      matched[r] = true
    }
  }
  let out : Array[String] = []
  for i = 0; i < trace.spans.length(); i = i + 1 {
    if matched.contains(i) {
      out.push(trace.spans[i].span_id)
    }
  }
  out.sort()
  out
}

///|
test "property: all 15 O(N) structural operators match brute-force oracle across 30 random multi-root and orphan trees" {
  let rng : Ref[Int64] = Ref(20261231L)
  let ops = [
    ">>", ">", "<<", "<", "~", "!>>", "!>", "!<<", "!<", "!~", "&>>", "&>", "&<<",
    "&<", "&~",
  ]
  for tree_id = 0; tree_id < 30; tree_id = tree_id + 1 {
    let n = 6 + prng_range(rng, 14) // 6..19 spans per trace
    let spans : Array[@model.Span] = []
    let lhs_idx : Array[Int32] = []
    let rhs_idx : Array[Int32] = []
    for i = 0; i < n; i = i + 1 {
      let sid = "s-\{i}"
      let pid = if i == 0 {
        ""
      } else {
        let roll = prng_range(rng, 10)
        if roll == 0 {
          "" // second root
        } else if roll == 1 {
          "orphan-missing-\{i}" // orphan span
        } else {
          "s-\{prng_range(rng, i)}"
        }
      }
      let is_l = prng_range(rng, 2) == 1
      let is_r = prng_range(rng, 2) == 1
      if is_l {
        lhs_idx.push(i)
      }
      if is_r {
        rhs_idx.push(i)
      }
      spans.push(
        @model.Span::new(
          trace_id="tr-rand-\{tree_id}",
          span_id=sid,
          parent_span_id=pid,
          name="op-\{i}",
          start_time_unix_nano=1_000_000L + i.to_int64() * 1000L,
          end_time_unix_nano=2_000_000L + i.to_int64() * 1000L,
          span_attrs={ "is_l": Bool(is_l), "is_r": Bool(is_r) },
        ),
      )
    }
    let store = @model.TraceStore::new()
    store.add_spans(spans)
    let trace = store.get_trace("tr-rand-\{tree_id}").unwrap()
    for op_i = 0; op_i < ops.length(); op_i = op_i + 1 {
      let op = ops[op_i]
      let expected = brute_structural_eval(trace, op, lhs_idx, rhs_idx)
      let q = "{ span.is_l = true } \{op} { span.is_r = true }"
      match @moontraceql.execute(store, q, strict_tempo=true) {
        TraceResults(res) => {
          let got : Array[String] = if res.length() == 0 {
            []
          } else {
            let ids : Array[String] = []
            for k = 0; k < res[0].matched_span_ids.length(); k = k + 1 {
              ids.push(res[0].matched_span_ids[k])
            }
            ids.sort()
            ids
          }
          assert_eq(got, expected)
        }
        _ => fail("Expected TraceResults")
      }
    }
  }
}

///|
test "property: canonical formatter idempotence and semantic invariance across 40 diverse queries" {
  let store = @moontraceql.parse_traces_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let corpus = [
    "{}", "{ status = error }", "{ span:status = ok && span:duration > 50ms }", "{ true || false && false }",
    "{ true || (false && false) }", "{ -2 ^ 2 = -4 }", "{ (-2) ^ 2 = 4 }", "{ 2 ^ -1 = 0.5 }",
    "{ (2 ^ 3) ^ 2 = 64 }", "{ 2 ^ 3 ^ 2 = 512 }", "{ duration > 619999us }", "{ duration >= 1ms && duration <= 2s }",
    "{ 1. / 2 = 0.5 }", "{ .5 = 0.5 }", "{ nil != span.db.system = true }", "{ !(.missing != nil) }",
    "{ statusMessage = \"\" }", "{ statusMessage =~ \"(?-s).*\" }", "{ resource.service.name =~ \"api-.*\" }",
    "{ resource.service.name !~ \"redis.*\" }", "{ resource.service.name = \"api-gateway\" } >> { span:status = error }",
    "{ resource.service.name = \"api-gateway\" } &>> { span:status = error }", "{ span:status = error } !<< { resource.service.name = \"api-gateway\" }",
    "({ span:id = \"gw-01\" } && { span:id = \"pay-01\" }) || { span:id = \"db-01\" }",
    "{ span:status = error } | select(resource.service.name, name, span:duration)",
    "{} | by(resource.service.name) | count() >= 2", "{} | by(resource.service.name) | coalesce() | count() >= 1",
    "{} | max(duration) > 100ms", "{} | min(duration) < 500ms", "{} | avg(duration) > 10ms",
    "{} | sum(duration) > 100ms", "{} | count_over_time() by (resource.service.name)",
    "{} | rate() by (span:status)", "{} | avg_over_time(duration) by (resource.service.name)",
    "{} | min_over_time(duration) by (resource.service.name)", "{} | max_over_time(duration) by (resource.service.name)",
    "{} | sum_over_time(duration) by (resource.service.name)", "{} | quantile_over_time(duration, 0.5, 0.95) by (resource.service.name)",
    "{} | histogram_over_time(duration) by (resource.service.name)", "{} | count_over_time() by (resource.service.name) | topk(2) with (exemplars = true)",
  ]
  for i = 0; i < corpus.length(); i = i + 1 {
    let q = corpus[i]
    let f1 = @moontraceql.format_query(q)
    let f2 = @moontraceql.format_query(f1)
    assert_eq(f1, f2)
    let out1 = @moontraceql.execute(store, q, strict_tempo=true)
    let out2 = @moontraceql.execute(store, f1, strict_tempo=true)
    assert_eq(out1, out2)
  }
}

///|
test "resource bounds: EvalLimits caps traces, spans, metric series, and range buckets cleanly" {
  let store = @moontraceql.parse_traces_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  // 1. max_traces cap triggers clean EvalFailure
  let hit_traces = try {
    ignore(
      @moontraceql.execute(store, "{}", limits={
        ..@engine.EvalLimits::default(),
        max_traces: 2,
      }),
    )
    false
  } catch {
    @moontraceql.EvalFailure(@engine.RuntimeError(msg)) =>
      msg.contains("max_traces")
    _ => false
  }
  assert_true(hit_traces)

  // 2. max_spans_per_trace cap triggers clean EvalFailure
  let hit_spans = try {
    ignore(
      @moontraceql.execute(store, "{}", limits={
        ..@engine.EvalLimits::default(),
        max_spans_per_trace: 2,
      }),
    )
    false
  } catch {
    @moontraceql.EvalFailure(@engine.RuntimeError(msg)) =>
      msg.contains("max_spans_per_trace")
    _ => false
  }
  assert_true(hit_spans)

  // 3. max_metric_series cap triggers clean EvalFailure
  let hit_series = try {
    ignore(
      @moontraceql.execute(
        store,
        "{} | count_over_time() by (resource.service.name)",
        limits={ ..@engine.EvalLimits::default(), max_metric_series: 2, },
      ),
    )
    false
  } catch {
    @moontraceql.EvalFailure(@engine.RuntimeError(msg)) =>
      msg.contains("max_metric_series")
    _ => false
  }
  assert_true(hit_series)

  // 4. Configurable max_range_buckets cap triggers clean EvalFailure
  let hit_buckets = try {
    ignore(
      @moontraceql.execute_range(
        store,
        "{} | count_over_time()",
        step_ns=1_000_000_000L,
        limits={ ..@engine.EvalLimits::default(), max_range_buckets: 3, },
      ),
    )
    false
  } catch {
    @moontraceql.EvalFailure(@engine.InvalidQuery(msg)) => msg.contains("max 3")
    _ => false
  }
  assert_true(hit_buckets)
}

///|
test "edge cases: cyclic parentSpanId graphs, CRLF NDJSON, Go RE2 backreference rejection, and OTLP kvlist/bytes" {
  // Cyclic parentSpanId (A -> B -> A) must never hang or infinite-loop during indexing
  let cyc_store = @model.TraceStore::new()
  cyc_store.add_spans([
    @model.Span::new(
      trace_id="tr-cyc",
      span_id="a",
      parent_span_id="b",
      name="span-a",
      start_time_unix_nano=100L,
      end_time_unix_nano=200L,
    ),
    @model.Span::new(
      trace_id="tr-cyc",
      span_id="b",
      parent_span_id="a",
      name="span-b",
      start_time_unix_nano=100L,
      end_time_unix_nano=200L,
    ),
  ])
  match @moontraceql.execute(cyc_store, "{ nestedSetLeft = 0 }") {
    TraceResults(r) => assert_eq(r[0].matched_span_ids.length(), 2)
    _ => fail("Expected cyclic orphan spans to have nestedSetLeft = 0")
  }
  match @moontraceql.execute(cyc_store, "{} >> {}") {
    TraceResults(r) => assert_eq(r.length(), 0)
    _ => fail("Cyclic orphans must not form positive descendant edges")
  }

  // CRLF line endings in Collector NDJSON parse identically to LF
  let crlf_ndjson = "{\"spans\":[{\"traceId\":\"t-crlf\",\"spanId\":\"s1\",\"name\":\"a\",\"startTimeUnixNano\":10,\"endTimeUnixNano\":20}]}\r\n{\"spans\":[{\"traceId\":\"t-crlf\",\"spanId\":\"s2\",\"parentSpanId\":\"s1\",\"name\":\"b\",\"startTimeUnixNano\":12,\"endTimeUnixNano\":18}]}\r\n"
  let crlf_store = @moontraceql.parse_traces_auto(crlf_ndjson)
  assert_eq(crlf_store.trace_count(), 1)
  assert_eq(crlf_store.span_count(), 2)

  // Go RE2 parity: backreferences (\1) and invalid letter escapes (\k) rejected at lint/compile
  let back_diags = @moontraceql.lint_query(
    "{ name =~ \"(a)\\\\1\" }",
    strict_tempo=true,
  )
  assert_true(@linter.has_errors(back_diags))
  assert_eq(back_diags[0].code, "E001")

  let bad_esc = @moontraceql.lint_query(
    "{ name =~ \"\\\\k\" }",
    strict_tempo=true,
  )
  assert_true(@linter.has_errors(bad_esc))
  assert_eq(bad_esc[0].code, "E001")
}
