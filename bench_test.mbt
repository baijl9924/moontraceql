///|
test "bench: parse extended 5-trace OTLP NDJSON + Euler-tour indexing" (
  it : @bench.T,
) {
  let payload = @moontraceql.extended_otlp_ndjson_dataset()
  it.bench(fn() {
    let store = @moontraceql.parse_otlp_auto(payload) catch {
      _ => @model.TraceStore::new()
    }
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
