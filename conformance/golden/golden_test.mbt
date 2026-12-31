// Replays recorded answers of Grafana Tempo v2.9.5. `answers_test.mbt` holds the
// data set, the queries and the answers; see conformance/README.md.

///|
/// 2026-01-01T00:00:00Z, where the recorded data set starts.
let base_ns : Int64 = 1_767_225_600_000_000_000L

///|
fn same_number(a : Double, b : Double) -> Bool {
  let larger = if a.abs() > b.abs() { a.abs() } else { b.abs() }
  a == b ||
  (a.is_nan() && b.is_nan()) ||
  (a - b).abs() <= 1.0e-9 * (if larger > 1.0e-9 { larger } else { 1.0e-9 })
}

///|
/// JSON has no NaN or infinities, so those were recorded as text.
fn recorded_number(json : Json) -> Double? {
  match json {
    Number(n, ..) => Some(n)
    String("NaN") => Some(0.0 / 0.0)
    String("Infinity") => Some(1.0 / 0.0)
    String("-Infinity") => Some(-1.0 / 0.0)
    _ => None
  }
}

///|
fn same_value(expected : Json, actual : @model.AttrValue) -> Bool {
  match actual {
    Int(n) => recorded_number(expected) is Some(m) && m == n.to_double()
    Float(f) => recorded_number(expected) is Some(m) && same_number(m, f)
    Bool(b) => expected == Json::boolean(b)
    Nil => expected is String("nil")
    Duration(ns) => expected == Json::string(@model.format_duration_clock(ns))
    Array(items) =>
      expected is Array(values) &&
      values.length() == items.length() &&
      values.iter().zip(items.iter()).all(pair => same_value(pair.0, pair.1))
    _ => expected == Json::string(actual.to_display_string())
  }
}

///|
fn same_attributes(
  expected : Json,
  actual : Array[(String, @model.AttrValue)],
) -> Bool {
  guard expected is Array(pairs) && pairs.length() == actual.length() else {
    return false
  }
  for i, pair in pairs {
    let (key, value) = actual[i]
    guard pair is [String(k), v] && k == key && same_value(v, value) else {
      return false
    }
  }
  true
}

///|
/// Pairs every expected item with a different actual one.
fn[T] same_set(
  expected : Array[Json],
  actual : Array[T],
  same : (Json, T) -> Bool raise,
) -> Bool raise {
  if expected.length() != actual.length() {
    return false
  }
  let left = actual.copy()
  for item in expected {
    let mut found = -1
    for i, candidate in left {
      if found < 0 && same(item, candidate) {
        found = i
      }
    }
    if found < 0 {
      return false
    }
    ignore(left.remove(found))
  }
  true
}

///|
fn number_of(id : String) -> Double {
  let digits = id[id.length() - 4:]
  let mut n = 0
  for c in digits {
    let digit = if c is ('0'..<='9') {
      c.to_int() - '0'.to_int()
    } else {
      c.to_int() - 'a'.to_int() + 10
    }
    n = n * 16 + digit
  } nobreak {
    n.to_double()
  }
}

///|
fn same_search(
  store : @model.TraceStore,
  expected : Json,
  actual : Array[@engine.MatchedTrace],
) -> Bool raise {
  guard expected is Array(traces) else { return false }
  same_set(traces, actual, (item, trace) => {
    guard item is [Number(id, ..), Array(sets)] &&
      store.get_trace(trace.trace_id) is Some(stored) else {
      return false
    }
    let spansets = trace.spansets.mapi((i, spans) => {
      (spans, trace.spanset_attrs[i])
    })
    id == number_of(trace.trace_id) &&
    same_set(sets, spansets, (set, spanset) => {
      guard set is [Array(spans), attributes] else { return false }
      let ids = spanset.0.map(at => number_of(stored.spans[at].span_id))
      ids.sort()
      spans == ids.map(n => Json::number(n)) &&
      same_attributes(attributes, spanset.1)
    })
  })
}

///|
fn same_metrics(
  expected : Json,
  actual : Array[@engine.RangeMetricSeries],
) -> Bool raise {
  guard expected is Array(series) else { return false }
  same_set(series, actual, (item, one) => {
    guard item is [labels, Array(points)] else { return false }
    let present = one.points.filter(p => !(p.value is None))
    guard same_attributes(labels, one.labels) &&
      points.length() == present.length() else {
      return false
    }
    for i, point in points {
      let seconds = ((present[i].timestamp_ns - base_ns) / 1_000_000_000L).to_double()
      guard point is [Number(at, ..), value] &&
        at == seconds &&
        recorded_number(value) is Some(v) &&
        same_number(v, present[i].value.unwrap()) else {
        return false
      }
    }
    true
  })
}

///|
/// Runs `matches(store, query, answer)` on every recorded line and reports the
/// queries whose answers differ. `matches` raises when the query is rejected.
fn replay(
  answers : String,
  matches : (@model.TraceStore, String, Json) -> Bool raise,
) -> Unit raise {
  let store = @tql.parse_otlp_json(dataset, strict=true)
  let different : Array[String] = []
  let mut count = 0
  for line in answers.split("\n") {
    guard @json.parse(line) is [String(query), expected] else {
      fail("Unreadable line: \{line}")
    }
    let same = matches(store, query, expected) catch { _ => expected is Null }
    count = count + 1
    if !same {
      different.push(query)
    }
  }
  assert_true(count > 300)
  if !different.is_empty() {
    fail(
      "\{different.length()} of \{count} answers differ from Tempo:\n\{different.join("\n")}",
    )
  }
}

///|
test "search answers equal those of Tempo v2.9.5" {
  replay(search_answers, (store, query, expected) => {
    guard @tql.execute(store, query) is TraceResults(traces) else {
      fail("Expected traces")
    }
    same_search(store, expected, traces)
  })
}

///|
test "query_range answers equal those of Tempo v2.9.5" {
  replay(metrics_answers, (store, query, expected) => {
    let result = @tql.execute_range(
      store,
      query,
      step_ns=10_000_000_000L,
      start_ns=Some(base_ns),
      end_ns=Some(base_ns + 40_000_000_000L),
    )
    same_metrics(expected, result.series)
  })
}
