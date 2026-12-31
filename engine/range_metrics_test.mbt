///|
fn build_range_fixture_store() -> @model.TraceStore {
  let store = @model.TraceStore::new()
  // 3 traces across [0s, 6s] with an empty gap in bucket [2s, 4s):
  //   t=0.5s: gw-1 (dur 100ms, ok, score 10.0)
  //   t=1.2s: gw-2 (dur 300ms, error, score 30.0)
  //   [2s, 4s): NO SPANS (tests Auto vs Null vs Zero empty-bucket policies)
  //   t=4.5s: gw-3 (dur 500ms, ok, score 50.0)
  //   t=6.0s: gw-4 (dur 200ms, error, boundary at end_ns = 6s)
  store.add_spans([
    @model.Span::new(
      trace_id="tr-r1",
      span_id="s1",
      name="op",
      start_time_unix_nano=500_000_000L,
      end_time_unix_nano=600_000_000L,
      status=Ok,
      span_attrs={ "score": Float(10.0) },
      resource_attrs={ "service.name": Str("gw") },
    ),
    @model.Span::new(
      trace_id="tr-r2",
      span_id="s2",
      name="op",
      start_time_unix_nano=1_200_000_000L,
      end_time_unix_nano=1_500_000_000L,
      status=Error,
      span_attrs={ "score": Float(30.0) },
      resource_attrs={ "service.name": Str("gw") },
    ),
    @model.Span::new(
      trace_id="tr-r3",
      span_id="s3",
      name="op",
      start_time_unix_nano=4_500_000_000L,
      end_time_unix_nano=5_000_000_000L,
      status=Ok,
      span_attrs={ "score": Float(50.0) },
      resource_attrs={ "service.name": Str("gw") },
    ),
    @model.Span::new(
      trace_id="tr-r4",
      span_id="s4",
      name="op",
      start_time_unix_nano=6_000_000_000L,
      end_time_unix_nano=6_200_000_000L,
      status=Error,
      span_attrs={ "score": Float(20.0) },
      resource_attrs={ "service.name": Str("gw") },
    ),
  ])
  store
}

///|
test "range metrics: count_over_time and rate with Auto vs Null empty-bucket policies" {
  let store = build_range_fixture_store()
  let q_cnt = @parser.parse("{} | count_over_time()")
  // Window [0s, 6s] with 2s step -> points at 0s, 2s, 4s, 6s. As in Tempo, each
  // covers the step that ends there: (-2..0], (0..2], (2..4], (4..6]
  let res_auto = @engine.eval_range_metrics(
    store,
    q_cnt,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
    empty_policy=Auto,
  )
  assert_eq(res_auto.bucket_count, 4)
  assert_eq(res_auto.series.length(), 1)
  let pts = res_auto.series[0].points
  assert_eq(pts[0].value, Some(0.0))
  assert_eq(pts[1].value, Some(2.0)) // s1, s2
  assert_eq(pts[1].sample_count, 2)
  assert_eq(pts[2].value, Some(0.0)) // Auto -> 0.0 for count_over_time
  assert_eq(pts[2].sample_count, 0)
  assert_eq(pts[3].value, Some(2.0)) // s3 (4.5s) + boundary s4 (6.0s)
  assert_eq(pts[3].sample_count, 2)

  // Null policy turns empty middle bucket into None ("null")
  let res_null = @engine.eval_range_metrics(
    store,
    q_cnt,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
    empty_policy=Null,
  )
  assert_eq(res_null.series[0].points[2].value, None)
  assert_eq(res_null.series[0].points[2].formatted_value, "null")

  // Rate over 2s buckets -> 2/2s = 1.0/s, empty = 0.0/s, 2/2s = 1.0/s
  let q_rate = @parser.parse("{} | rate()")
  let res_rate = @engine.eval_range_metrics(
    store,
    q_rate,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
    empty_policy=Auto,
  )
  assert_eq(res_rate.series[0].points[1].value, Some(1.0))
  assert_eq(res_rate.series[0].points[2].value, Some(0.0))
  assert_eq(res_rate.series[0].points[3].value, Some(1.0))
}

///|
test "range metrics: avg/min/max/sum/multi-quantile/histogram with Auto vs Zero policies" {
  let store = build_range_fixture_store()

  // avg_over_time(span.score): Auto -> middle empty bucket is None; Zero -> Some(0.0)
  let q_avg = @parser.parse("{} | avg_over_time(span.score)")
  let avg_auto = @engine.eval_range_metrics(
    store,
    q_avg,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
    empty_policy=Auto,
  )
  assert_eq(avg_auto.series[0].points[1].value, Some(20.0)) // (10 + 30) / 2
  assert_eq(avg_auto.series[0].points[2].value, None)
  assert_eq(avg_auto.series[0].points[3].value, Some(35.0)) // (50 + 20) / 2

  let avg_zero = @engine.eval_range_metrics(
    store,
    q_avg,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
    empty_policy=Zero,
  )
  assert_eq(avg_zero.series[0].points[2].value, Some(0.0))

  // min, max, sum on span.score
  let min_res = @engine.eval_range_metrics(
    store,
    @parser.parse("{} | min_over_time(span.score)"),
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
  )
  assert_eq(min_res.series[0].points[1].value, Some(10.0))
  assert_eq(min_res.series[0].points[3].value, Some(20.0))

  let max_res = @engine.eval_range_metrics(
    store,
    @parser.parse("{} | max_over_time(span.score)"),
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
  )
  assert_eq(max_res.series[0].points[1].value, Some(30.0))
  assert_eq(max_res.series[0].points[3].value, Some(50.0))

  let sum_res = @engine.eval_range_metrics(
    store,
    @parser.parse("{} | sum_over_time(span.score)"),
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
  )
  assert_eq(sum_res.series[0].points[1].value, Some(40.0))
  assert_eq(sum_res.series[0].points[3].value, Some(70.0))

  // Multi-quantile quantile_over_time(span:duration, 0.0, 1.0) grouped by status
  let q_multi = @parser.parse(
    "{} | quantile_over_time(span:duration, 0.0, 1.0) by (span:status)",
  )
  let mq = @engine.eval_range_metrics(
    store,
    q_multi,
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
  )
  assert_eq(mq.series.length(), 4) // 2 statuses x 2 quantiles
  assert_true(mq.is_duration)

  // Histogram buckets are powers of two, one series each
  let hist = @engine.eval_range_metrics(
    store,
    @parser.parse("{} | histogram_over_time(span:duration)"),
    step_ns=2_000_000_000L,
    start_ns=Some(0L),
    end_ns=Some(6_000_000_000L),
  )
  assert_eq(hist.series.map(s => s.labels), [
    [("__bucket", Float(0.134217728))],
    [("__bucket", Float(0.268435456))],
    [("__bucket", Float(0.536870912))],
  ])
  // 200ms (6.0s) is the only span between 134ms and 268ms
  assert_eq(hist.series[1].points.map(p => p.value), [
    Some(0.0),
    Some(0.0),
    Some(0.0),
    Some(1.0),
  ])
}

///|
test "range metrics: validates step, window bounds, bucket cap, and metrics stage" {
  let store = build_range_fixture_store()
  let q_rate = @parser.parse("{} | rate()")

  // step <= 0 rejected
  let r_zero_step : Result[@engine.RangeMetricsResult, @engine.EvalError] = Ok(
    @engine.eval_range_metrics(store, q_rate, step_ns=0L),
  ) catch {
    e => Err(e)
  }
  assert_true(r_zero_step is Err(InvalidQuery(_)))

  // end <= start rejected
  let r_bad_win : Result[@engine.RangeMetricsResult, @engine.EvalError] = Ok(
    @engine.eval_range_metrics(
      store,
      q_rate,
      step_ns=1_000_000_000L,
      start_ns=Some(5_000_000_000L),
      end_ns=Some(5_000_000_000L),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(r_bad_win is Err(InvalidQuery(_)))

  // Too many buckets (> 1024) rejected
  let r_too_many : Result[@engine.RangeMetricsResult, @engine.EvalError] = Ok(
    @engine.eval_range_metrics(
      store,
      q_rate,
      step_ns=1_000L,
      start_ns=Some(0L),
      end_ns=Some(6_000_000_000L),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(r_too_many is Err(LimitExceeded(_)))

  // Non-metrics query rejected
  let q_non = @parser.parse("{ span:status = error }")
  let r_no_metrics : Result[@engine.RangeMetricsResult, @engine.EvalError] = Ok(
    @engine.eval_range_metrics(store, q_non, step_ns=1_000_000_000L),
  ) catch {
    e => Err(e)
  }
  assert_true(r_no_metrics is Err(InvalidQuery(_)))

  // EmptyBucketPolicy::from_str parsing
  assert_eq(@engine.EmptyBucketPolicy::from_str("auto"), Some(Auto))
  assert_eq(@engine.EmptyBucketPolicy::from_str("null"), Some(Null))
  assert_eq(@engine.EmptyBucketPolicy::from_str("gap"), Some(Null))
  assert_eq(@engine.EmptyBucketPolicy::from_str("zero"), Some(Zero))
  assert_eq(@engine.EmptyBucketPolicy::from_str("bogus"), None)
}

///|
test "quantiles: power-of-two estimates like Tempo, exact in the extended dialect" {
  let store = build_range_fixture_store()
  fn quantiles(dialect : @semantics.Dialect) -> Array[String] raise {
    let query = @parser.parse(
      "{} | quantile_over_time(duration, 0.0, 0.5, 1.0)",
    )
    guard @engine.eval(store, query, dialect~) is MetricResults(m) else {
      fail("Expected metrics")
    }
    m.series.map(s => s.formatted_value)
  }

  // Durations are 100ms, 200ms, 300ms and 500ms
  assert_eq(quantiles(Tempo295), ["134.22ms", "268.44ms", "536.87ms"])
  assert_eq(quantiles(Extended), ["100ms", "250ms", "500ms"])
}
