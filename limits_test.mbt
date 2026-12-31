///|
fn sample_store() -> @model.TraceStore raise {
  @moontraceql.parse_traces_auto(@moontraceql.extended_otlp_ndjson_dataset())
}

///|
/// The message of the limit that `run` hits.
fn hit_limit(run : () -> Unit raise @moontraceql.QueryError) -> String? {
  try {
    run()
    None
  } catch {
    EvalFailure(LimitExceeded(message)) => Some(message)
    e => Some("other error: \{e}")
  }
}

///|
test "limits stop an evaluation and say which one was hit" {
  let store = sample_store()
  let defaults = @engine.EvalLimits::default()
  let by_service = "{} | count_over_time() by (resource.service.name)"
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute(store, "{}", limits={ ..defaults, max_traces: 2, }),
      )
    }),
    content=(
      #|Some("the store holds 5 traces (max 2)")
    ),
  )
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute(store, "{}", limits={
          ..defaults,
          max_spans_per_trace: 2,
        }),
      )
    }),
    content=(
      #|Some("trace tr-checkout-502 has 4 spans (max 2)")
    ),
  )
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute(store, by_service, limits={
          ..defaults,
          max_metric_series: 2,
        }),
      )
    }),
    content=(
      #|Some("the query returns more than 2 series; group by fewer attributes")
    ),
  )
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute(store, "{} | compare({ status = error })", limits={
          ..defaults,
          max_metric_series: 2,
        }),
      )
    }),
    content=(
      #|Some("the query returns more than 2 series; group by fewer attributes")
    ),
  )
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute_range(store, by_service, step_ns=100_000_000L, limits={
          ..defaults,
          max_range_buckets: 3,
        }),
      )
    }),
    content=(
      #|Some("the range has 125 steps (max 3); choose a larger step")
    ),
  )
  // 0 switches a limit off
  debug_inspect(
    hit_limit(() => {
      ignore(
        @moontraceql.execute(store, by_service, limits={
          max_traces: 0,
          max_spans_per_trace: 0,
          max_metric_series: 0,
          max_range_buckets: 0,
        }),
      )
    }),
    content="None",
  )
}

///|
test "a compiled query gives the same answers on every store" {
  let small = @model.TraceStore::new()
  small.add_spans([
    @model.Span::new(
      trace_id="t",
      span_id="s",
      name="only",
      start_time_unix_nano=0L,
      end_time_unix_nano=5_000_000L,
      status=Error,
      events=[{ name: "zz", time_unix_nano: 1L, attributes: {}, }],
    ),
  ])
  let stores = [sample_store(), small, @model.TraceStore::new(), sample_store()]
  for
    source in [
      "{ status = error } | select(name)", "{ event:name < \"m\" }", "{ name =~ \"(?i)o.*\" } | by(status)",
      "{} | rate() by (status)", "{} | quantile_over_time(duration, 0.5, 0.9)",
    ] {
    for dialect in [@moontraceql.Dialect::Tempo295, Extended] {
      let compiled = @moontraceql.compile_query(source, dialect~)
      for store in stores {
        assert_eq(
          @moontraceql.execute_compiled(store, compiled),
          @moontraceql.execute(store, source, dialect~),
        )
        if source.contains("over_time") && store.traces.length() > 0 {
          assert_eq(
            @moontraceql.execute_range_compiled(
              store,
              compiled,
              step_ns=50_000_000L,
            ),
            @moontraceql.execute_range(
              store,
              source,
              step_ns=50_000_000L,
              dialect~,
            ),
          )
        }
      }
    }
  }
}

///|
test "compiling a query reports its errors before any trace is loaded" {
  for
    source in [
      "{ status = }", "{ name = 5 }", "{ name =~ \"(\" }", "{ name =~ \"(a)\\\\1\" }",
      "{} | topk(3)", "{ parent.name = \"x\" }",
    ] {
    let failed = try {
      ignore(@moontraceql.compile_query(source))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}

///|
test "queries of any size are answered or refused, never crash" {
  let store = sample_store()
  fn answers(query : String) -> Bool raise @moontraceql.QueryError {
    let _ = @moontraceql.execute(store, query)
    let _ = @moontraceql.format_query(query) catch {
      e => raise ParseFailure(e)
    }
    true
  }

  // Each shape with the largest size that is still accepted
  let shapes : Array[(Int32, (Int32) -> String)] = [
    (255, n => "{ " + "(".repeat(n) + "1" + ")".repeat(n) + " = 1 }"),
    (255, n => "{ " + "-(".repeat(n) + "1" + ")".repeat(n) + " != 7 }"),
    (255, n => "(".repeat(n) + "{}" + ")".repeat(n)),
    (1000, n => "{ " + "!".repeat(n) + "true }"),
    (999, n => "{ " + "1 ^ ".repeat(n) + "1 = 1 }"),
    (999, n => "{ " + "1 + ".repeat(n) + "1 = 7 }"),
    (500, n => "{ " + ".n = 1 && ".repeat(n) + "true }"),
    (1000, n => "{} >> ".repeat(n) + "{}"),
    (1000, n => "{} || ".repeat(n) + "{}"),
  ]
  for shape in shapes {
    let (most, build) = shape
    assert_true(answers(build(most)))
    // One more is refused by the parser; so is far more
    for n in [most + 1, 5_000] {
      let refused = try {
        ignore(answers(build(n)))
        false
      } catch {
        ParseFailure(SyntaxError(message, _, _)) =>
          message.contains("nests deeper") || message.contains("operators")
        _ => false
      }
      assert_true(refused)
    }
  }
}
