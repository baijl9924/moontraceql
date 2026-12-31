///|
/// Properties checked on random traces and queries. The seeds are fixed, so a
/// failure repeats.
priv struct Rng {
  mut state : UInt64
}

///|
fn Rng::below(self : Rng, bound : Int32) -> Int32 {
  // xorshift64*
  let mut x = self.state
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state = x
  ((x * 2685821657736338717UL) >> 33).to_int() % bound
}

///|
fn[T] Rng::pick(self : Rng, items : Array[T]) -> T {
  items[self.below(items.length())]
}

///|
/// One trace with parents before and after their children, second roots and
/// orphans. Every span may carry the marks `.l` and `.r`.
fn random_tree(rng : Rng, size : Int32) -> @model.Trace {
  let spans : Array[@model.Span] = []
  for i = 0; i < size; i = i + 1 {
    let roll = rng.below(10)
    let parent = if i == 0 || roll == 0 {
      ""
    } else if roll == 1 {
      "missing-\{i}"
    } else {
      "s\{rng.below(i)}"
    }
    spans.push(
      @model.Span::new(
        trace_id="t",
        span_id="s\{i}",
        parent_span_id=parent,
        name="op\{rng.below(3)}",
        start_time_unix_nano=1_000L + rng.below(50).to_int64(),
        end_time_unix_nano=2_000L + rng.below(50).to_int64(),
        span_attrs={
          "l": Bool(rng.below(2) == 0),
          "r": Bool(rng.below(2) == 0),
          "n": Int(rng.below(5).to_int64()),
        },
      ),
    )
  }
  if rng.below(2) == 0 {
    spans.rev_in_place()
  }
  let store = @model.TraceStore::new()
  store.add_spans(spans)
  store.traces[0]
}

///|
/// Follows parent IDs from `span`, nearest ancestor first, and tells whether
/// that leads to a root rather than to a span that was never recorded.
fn ancestors(trace : @model.Trace, span : @model.Span) -> (Array[String], Bool) {
  let out : Array[String] = []
  let mut current = span
  while current.parent_span_id != "" {
    let parent_id = current.parent_span_id
    out.push(parent_id)
    guard trace.spans.iter().find_first(s => s.span_id == parent_id)
      is Some(parent) else {
      return (out, false)
    }
    current = parent
  }
  (out, true)
}

///|
/// Each relation as its documentation words it, tested on one pair. In Tempo a
/// span that does not hang from a root has no place in the tree, so it is
/// related to nothing.
fn related(
  trace : @model.Trace,
  dialect : @moontraceql.Dialect,
  op : String,
  left : @model.Span,
  right : @model.Span,
) -> Bool {
  let (above_left, left_is_rooted) = ancestors(trace, left)
  let (above_right, right_is_rooted) = ancestors(trace, right)
  if dialect == Tempo295 && !(left_is_rooted && right_is_rooted) {
    return false
  }
  match op {
    ">>" => above_right.contains(left.span_id)
    ">" => above_right.get(0) == Some(left.span_id)
    "<<" => above_left.contains(right.span_id)
    "<" => above_left.get(0) == Some(right.span_id)
    // Two roots of a trace are siblings, in Tempo too
    _ =>
      left.span_id != right.span_id &&
      left.parent_span_id == right.parent_span_id
  }
}

///|
fn is_marked(span : @model.Span, mark : String) -> Bool {
  span.span_attrs.get(mark) is Some(Bool(true))
}

///|
fn matched_ids(
  store : @model.TraceStore,
  query : String,
  dialect : @moontraceql.Dialect,
) -> Array[String] raise {
  match @moontraceql.execute(store, query, dialect~) {
    TraceResults([]) => []
    TraceResults([one]) => {
      let ids = one.matched_span_ids.copy()
      ids.sort()
      ids
    }
    _ => fail("expected the spans of one trace")
  }
}

///|
test "structural operators agree with a walk along parent IDs" {
  let rng : Rng = { state: 20261230UL, }
  for _round = 0; _round < 60; _round = _round + 1 {
    let trace = random_tree(rng, 2 + rng.below(16))
    let store = @model.TraceStore::new()
    store.add_spans(trace.spans)
    let lefts = trace.spans.filter(s => is_marked(s, "l"))
    let rights = trace.spans.filter(s => is_marked(s, "r"))
    fn ids(keep : (@model.Span) -> Bool) -> Array[String] {
      let out = trace.spans.filter(keep).map(s => s.span_id)
      out.sort()
      out
    }

    for op in [">>", ">", "<<", "<", "~"] {
      for dialect in [@moontraceql.Dialect::Tempo295, Extended] {
        let has_left = fn(r) {
          lefts.iter().any(l => related(trace, dialect, op, l, r))
        }
        let has_right = fn(l) {
          rights.iter().any(r => related(trace, dialect, op, l, r))
        }
        assert_eq(
          matched_ids(store, "{ .l = true } \{op} { .r = true }", dialect),
          ids(s => is_marked(s, "r") && has_left(s)),
        )
        assert_eq(
          matched_ids(store, "{ .l = true } !\{op} { .r = true }", dialect),
          ids(s => is_marked(s, "r") && !has_left(s)),
        )
        // Tempo leaves out some of the left-hand spans in this form, which
        // conformance/ checks against Tempo itself
        if dialect == Extended {
          assert_eq(
            matched_ids(store, "{ .l = true } &\{op} { .r = true }", dialect),
            ids(s => {
              (is_marked(s, "r") && has_left(s)) ||
              (is_marked(s, "l") && has_right(s))
            }),
          )
        }
      }
    }
  }
}

///|
fn random_field(rng : Rng, depth : Int32) -> String {
  if depth == 0 || rng.below(3) == 0 {
    return rng.pick([
      ".n", "span.n", "span.\"a b\"", "resource.app.kubernetes.io/name", ".l", "duration",
      "name", "status", "kind", "span:id", "event:name", "nestedSetLeft", "1", "2.50",
      "-3", "1h30m", "1500us", "\"x\\n\\\"y\"", "`a\\b`", "true", "false", "ok",
      "server",
    ])
  }
  let left = random_field(rng, depth - 1)
  let right = random_field(rng, depth - 1)
  match rng.below(6) {
    0 => "(\{left})"
    1 => "!(\{left})"
    2 => "-(\{left})"
    3 => "\{left} != nil"
    _ => {
      let op = rng.pick([
        "+", "-", "*", "/", "%", "^", "=", "!=", "<", "<=", ">", ">=", "&&", "||",
      ])
      "\{left} \{op} \{right}"
    }
  }
}

///|
fn random_query(rng : Rng, depth : Int32) -> String {
  if depth == 0 {
    return "{ \{random_field(rng, 3)} }"
  }
  match rng.below(7) {
    0 => "(\{random_query(rng, depth - 1)})"
    1 | 2 => {
      let op = rng.pick([">>", "!>", "&<<", "~", "&&", "||", "<"])
      "\{random_query(rng, depth - 1)} \{op} \{random_query(rng, depth - 1)}"
    }
    3 =>
      "\{random_query(rng, depth - 1)} | by(\{random_field(rng, 1)}) | count() > \{rng.below(4)}"
    4 =>
      "\{random_query(rng, depth - 1)} | select(.n, span.\"a b\") | avg(\{random_field(rng, 1)}) <= 2.5"
    5 => "(\{random_query(rng, depth - 1)} | max(.n) != 1) >> { true }"
    _ => "\{random_query(rng, depth - 1)} | coalesce()"
  }
}

///|
test "formatting keeps the meaning of a query and is stable" {
  let rng : Rng = { state: 7UL, }
  let store = @model.TraceStore::new()
  store.add_spans(random_tree(rng, 14).spans)
  let mut parsed = 0
  let mut answered = 0
  for _round = 0; _round < 3000; _round = _round + 1 {
    let source = random_query(rng, rng.below(4))
    let formatted = @moontraceql.format_query(source) catch { _ => continue }
    parsed = parsed + 1
    assert_eq(@moontraceql.format_query(formatted), formatted)
    let answer = Ok(@moontraceql.execute(store, source)) catch { e => Err(e) }
    let again = Ok(@moontraceql.execute(store, formatted)) catch { e => Err(e) }
    match (answer, again) {
      (Ok(a), Ok(b)) => {
        answered = answered + 1
        assert_eq(a, b)
      }
      (Err(_), Err(_)) => ()
      _ => fail("only one of these runs: \{source} and \{formatted}")
    }
  }
  // Many of these queries are nonsense, but enough of them run
  assert_true(parsed > 1500 && answered > 300)
}
