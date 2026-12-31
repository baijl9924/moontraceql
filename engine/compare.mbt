///|
/// Intrinsics that `compare()` reports.
let compared_intrinsics : Array[@ast.Intrinsic] = [
  Name,
  Status,
  StatusMessage,
  Kind,
  RootName,
  RootServiceName,
  InstrumentationName,
  InstrumentationVersion,
]

///|
/// Value under which `compare()` counts an attribute, `Nil` if it does not.
/// Arrays are told apart here and reported as `nil`.
fn compared_value(v : @model.AttrValue) -> @model.AttrValue {
  match v {
    Status(s) => Str(s.to_string())
    Kind(k) => Str(k.to_string())
    _ => v
  }
}

///|
/// Attributes that `compare()` counts for a span: descriptive intrinsics, then
/// every resource, instrumentation and span attribute.
fn comparable_attributes(
  trace : @model.Trace,
  span : @model.Span,
  plan : FetchPlan,
  selected : Array[@ast.Intrinsic],
) -> Array[(String, @model.AttrValue)] raise EvalError {
  let out : Array[(String, @model.AttrValue)] = []
  fn add(name : String, value : @model.AttrValue) -> Unit {
    let counted = compared_value(value)
    if !(counted is Nil) {
      out.push((name, counted))
    }
  }

  fn add_all(
    scope : @ast.AttrScope,
    attrs : Map[String, @model.AttrValue],
  ) -> Unit {
    for key, value in attrs {
      let readable : @model.AttrValue = match stored_value(value) {
        // Values that no query can read are counted without a value
        Nil => Array([])
        v => v
      }
      add("\{@ast.format_scope_prefix(scope)}\{key}", readable)
    }
  }

  for intr in compared_intrinsics {
    add(@ast.format_intrinsic(intr), resolve_intrinsic(trace, span, intr))
  }
  add_all(Resource, span.resource_attrs)
  add_all(Instrumentation, span.instrumentation_attrs)
  add_all(Span, span.span_attrs)
  if plan.dialect == Extended {
    return out
  }
  if !(span.resource_attrs.get("service.name") is Some(Str(_))) {
    add("resource.service.name", Str(""))
  }
  // v2.9.5 counts whatever the filters of the query returned once more, and
  // values that are looked up separately once per condition
  for intr in compared_intrinsics {
    guard plan.intrinsic_filter(intr) is Some(filter) else { continue }
    let value = resolve_intrinsic(trace, span, intr)
    if looked_up_separately(intr) {
      for _i = 0; _i < plan.passing_conditions(filter, value); _i = _i + 1 {
        add(@ast.format_intrinsic(intr), value)
      }
    } else {
      add(
        @ast.format_intrinsic(intr),
        plan.read(trace, span, IntrinsicRef(intr)),
      )
    }
  }
  if !(plan.intrinsic_filter(SpanId) is None) {
    add("span:id", plan.read(trace, span, IntrinsicRef(SpanId)))
  }
  if selected.contains(SpanId) {
    add("span:id", Str(span.span_id))
  }
  for intr in selected {
    if intr is (InstrumentationName | InstrumentationVersion) {
      add(@ast.format_intrinsic(intr), resolve_intrinsic(trace, span, intr))
    }
  }
  let scopes : Array[@ast.AttrScope] = [Resource, Instrumentation, Span]
  for scope in scopes {
    let pool = plan.pool(scope)
    for key, _ in pool.keys {
      let name = "\{@ast.format_scope_prefix(scope)}\{key}"
      let value = plan.fetched_attr(span, scope, key)
      if scope is Resource &&
        pool.dedicated.get(key) is Some(column) &&
        (
          in_own_column(span, scope, key, value) ||
          (key == "service.name" && value == Str(""))
        ) {
        // However many names ask for the bare value, it is returned once
        let bare = column.conditions - column.tests.length()
        let repeats = plan.passing_conditions(column, value) -
          (if bare > 1 { bare - 1 } else { 0 })
        for _i = 0; _i < repeats; _i = _i + 1 {
          add(name, value)
        }
        continue
      }
      if !(value is Nil) {
        add(name, value)
      } else if plan.found_without_value(span, scope, key) {
        add(name, Array([]))
      }
    }
  }
  out
}

///|
/// Occurrences per step of every value of one attribute.
priv struct ValueCounts {
  values : Map[String, (@model.AttrValue, Array[Int32])]
  totals : Array[Int32]
}

///|
fn count_into(
  groups : Map[String, ValueCounts],
  name : String,
  value : @model.AttrValue,
  step : Int32,
  steps : Int32,
) -> Unit {
  let group = match groups.get(name) {
    Some(g) => g
    None => {
      let g : ValueCounts = { values: Map([]), totals: Array::make(steps, 0), }
      groups[name] = g
      g
    }
  }
  let key = typed_key(value)
  let counts = match group.values.get(key) {
    Some((_, c)) => c
    None => {
      let c = Array::make(steps, 0)
      group.values[key] = (value, c)
      c
    }
  }
  counts[step] = counts[step] + 1
  group.totals[step] = group.totals[step] + 1
}

///|
fn counted_series(
  labels : Array[(String, @model.AttrValue)],
  counts : Array[Int32],
  scale_up : Double,
) -> FinishedSeries {
  {
    labels,
    values: counts.map(fn(c) { Some(c.to_double() * scale_up) }),
    samples: counts,
    spans: counts,
    exemplars: [],
  }
}

///|
fn sum_counts(counts : Array[Int32]) -> Int32 {
  counts.fold(init=0, fn(acc, c) { acc + c })
}

///|
/// `compare({...})`: splits the matched spans into a selection and a baseline
/// and counts attribute values in both. With timestamps, only spans that start
/// in `(start, end]` can join the selection.
fn evaluate_compare(
  store : @model.TraceStore,
  compiled : BoundQuery,
  filter : @ast.FieldExpr,
  top_n : Int32,
  start_ns : Int64,
  end_ns : Int64,
  grid : TimeGrid,
  scale_up : Double,
) -> Array[FinishedSeries] raise EvalError {
  let plan = compiled.plan
  let reader = FetchPlan::new(plan.dialect, plan.cache)
  // An intrinsic counts as often as the first `select()` with it repeats it
  let selected_intrinsics : Array[@ast.Intrinsic] = []
  for stage in compiled.stages {
    if stage is Select(attrs, _) {
      let earlier = selected_intrinsics.copy()
      for attr in attrs {
        reader.add_condition(attr, None, Nil)
        if attr is IntrinsicRef(intr) && !earlier.contains(intr) {
          selected_intrinsics.push(intr)
        }
      }
    }
  }
  // Events and links are only at hand if `select()` names something of theirs
  let row_scopes : Array[@ast.AttrScope] = [Event, Link]
  let rows = row_scopes.filter(scope => reader.has_row_conditions(scope))
  reader.collect_whole_spans(filter, rows)
  reader.outer = Some(plan)
  let selection : Map[String, ValueCounts] = Map([])
  let baseline : Map[String, ValueCounts] = Map([])
  for_each_matched_span(store, compiled, (trace, span) => {
    let ts = span.start_time_unix_nano
    match grid.index_of(ts) {
      None => ()
      Some(step) => {
        let in_window = end_ns == 0L || (ts > start_ns && ts <= end_ns)
        // A filter that cannot be evaluated on a span leaves it in the baseline
        let selected = in_window &&
          (try reader.eval_expr(trace, span, filter) catch {
            _ if plan.dialect == Tempo295 => false
            e => raise e
          } noraise {
            v => v is Bool(true)
          })
        let side = if selected { selection } else { baseline }
        let attrs = comparable_attributes(
          trace, span, plan, selected_intrinsics,
        )
        for i = 0; i < attrs.length(); i = i + 1 {
          count_into(side, attrs[i].0, attrs[i].1, step, grid.count)
        }
      }
    }
  })
  let out : Array[FinishedSeries] = []
  let sides = [("baseline", baseline), ("selection", selection)]
  for s = 0; s < sides.length(); s = s + 1 {
    let (side, groups) = sides[s]
    let names = groups.keys().collect()
    names.sort_by(fn(a, b) { @semantics.compare_text(a, b) })
    for i = 0; i < names.length(); i = i + 1 {
      let group = groups.get(names[i]).unwrap()
      let entries = group.values.values().collect()
      entries.sort_by(fn(a, b) {
        let by_count = sum_counts(b.1).compare(sum_counts(a.1))
        if by_count != 0 {
          by_count
        } else {
          compare_labels([(names[i], a.0)], [(names[i], b.0)])
        }
      })
      // The arrays that made the cut are reported together, as `nil`
      let shown : Array[(@model.AttrValue, Array[Int32])] = []
      let mut arrays_at = -1
      for k = 0; k < entries.length() && k < top_n; k = k + 1 {
        let (value, counts) = entries[k]
        if !(value is Array(_)) {
          shown.push((value, counts))
        } else if arrays_at < 0 {
          arrays_at = shown.length()
          shown.push((Str("nil"), counts.copy()))
        } else {
          let total = shown[arrays_at].1
          for step = 0; step < counts.length(); step = step + 1 {
            total[step] = total[step] + counts[step]
          }
        }
      }
      for k = 0; k < shown.length(); k = k + 1 {
        out.push(
          counted_series(
            [("__meta_type", Str(side)), (names[i], shown[k].0)],
            shown[k].1,
            scale_up,
          ),
        )
      }
    }
    for i = 0; i < names.length(); i = i + 1 {
      out.push(
        counted_series(
          [("__meta_type", Str("\{side}_total")), (names[i], Str("nil"))],
          groups.get(names[i]).unwrap().totals,
          scale_up,
        ),
      )
    }
  }
  compiled.limits.check_series(out.length())
  out
}
