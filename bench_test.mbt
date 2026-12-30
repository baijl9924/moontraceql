///|
fn build_star_tree_store(leaf_count : Int32) -> @model.TraceStore {
  let store = @model.TraceStore::new()
  let spans : Array[@model.Span] = [
    @model.Span::new(
      trace_id="tr-star",
      span_id="root",
      name="root",
      kind=Server,
      start_time_unix_nano=0L,
      end_time_unix_nano=1_000_000_000L,
      resource_attrs={ "service.name": Str("fanout-gw") },
    ),
  ]
  for i = 0; i < leaf_count; i = i + 1 {
    spans.push(
      @model.Span::new(
        trace_id="tr-star",
        span_id="leaf-\{i}",
        parent_span_id="root",
        name="leaf",
        kind=Client,
        start_time_unix_nano=i.to_int64() * 1000L,
        end_time_unix_nano=i.to_int64() * 1000L + 500L,
        resource_attrs={ "service.name": Str("leaf-svc") },
      ),
    )
  }
  store.add_spans(spans)
  store
}

///|
test "bench: parse extended 5-trace OTLP NDJSON + Euler-tour indexing" (
  it : @bench.T,
) {
  let payload = @moontraceql.extended_otlp_ndjson_dataset()
  // Sanity-check input before timing so parse errors can never silently return 0.
  let verify = @moontraceql.parse_otlp_auto(payload) catch { _ => panic() }
  if verify.span_count() != 21 {
    panic()
  }
  it.bench(fn() {
    let store = @moontraceql.parse_otlp_auto(payload) catch { _ => panic() }
    it.keep(store.span_count())
  })
}

///|
test "bench: structural >> descendant query on 1,020-span trace store" (
  it : @bench.T,
) {
  let store = build_synthetic_scale_store(10, 10, 9)
  let query = "{ resource.service.name = \"api-gateway\" } >> { resource.service.name = \"postgres-shard\" && status = error }"
  it.bench(fn() {
    let out = @moontraceql.execute(store, query) catch { _ => panic() }
    it.keep(out)
  })
}

///|
test "bench: wide structural >> on 4,096-leaf star tree (O(N) Euler sweep)" (
  it : @bench.T,
) {
  let store = build_star_tree_store(4096)
  let query = "{ name = \"leaf\" } >> { name = \"leaf\" }"
  // Verify exact empty result before timing
  match (@moontraceql.execute(store, query) catch { _ => panic() }) {
    TraceResults(r) if r.length() == 0 => ()
    _ => panic()
  }
  it.bench(fn() {
    let out = @moontraceql.execute(store, query) catch { _ => panic() }
    it.keep(out)
  })
}

///|
test "bench: TraceQL Metrics P95 quantile_over_time on 1,020 spans" (
  it : @bench.T,
) {
  let store = build_synthetic_scale_store(10, 10, 9)
  let query = "{} | quantile_over_time(duration, 0.95) by (resource.service.name)"
  it.bench(fn() {
    let out = @moontraceql.execute(store, query) catch { _ => panic() }
    it.keep(out)
  })
}

///|
test "bench: critical-path bottleneck analysis on 102-span trace" (
  it : @bench.T,
) {
  let store = build_synthetic_scale_store(1, 10, 9)
  let trace = store.get_trace("tr-scale-0").unwrap()
  it.bench(fn() { it.keep(@moontraceql.critical_path(trace)) })
}

///|
test "bench: compiled query reuse (pre-compiled regex + plan) on 1,020 spans" (
  it : @bench.T,
) {
  let store = build_synthetic_scale_store(10, 10, 9)
  let compiled = @moontraceql.compile_query(
    "{ resource.service.name =~ \"api-.*\" } >> { resource.service.name =~ \"postgres-.*\" && status = error }",
  ) catch {
    _ => panic()
  }
  it.bench(fn() {
    let out = @moontraceql.execute_compiled(store, compiled) catch {
      _ => panic()
    }
    it.keep(out)
  })
}

///|
test "bench: Thompson NFA ReDoS torture (a?){25}a{25} on a^25" (it : @bench.T) {
  let buf = StringBuilder()
  for _i = 0; _i < 25; _i = _i + 1 {
    buf.write_string("a?")
  }
  for _i = 0; _i < 25; _i = _i + 1 {
    buf.write_char('a')
  }
  let re = @regex.Regex::compile(buf.to_string()) catch { _ => panic() }
  let input = String::make(25, 'a')
  it.bench(fn() { it.keep(re.is_full_match(input)) })
}
