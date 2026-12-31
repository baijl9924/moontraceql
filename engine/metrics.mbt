///|
/// Time steps of a metrics query. Step `i` covers the spans that start in
/// `(first + (i - 1) * step, first + i * step]`.
priv struct TimeGrid {
  first : Int64
  step : Int64
  count : Int32
  /// Seconds that `rate()` divides by
  rate_secs : Double
  /// A snapshot counts every loaded span, whatever its start time
  unbounded : Bool
}

///|
fn TimeGrid::index_of(self : TimeGrid, start_time : Int64) -> Int32? {
  if self.unbounded {
    return Some(0)
  }
  let offset = start_time - (self.first - self.step)
  if offset <= 0L {
    return None
  }
  let idx = (offset - 1L) / self.step
  if idx < self.count.to_int64() {
    Some(idx.to_int())
  } else {
    None
  }
}

///|
let not_a_number : Double = 0.0 / 0.0

///|
/// Compensated sum for `sum_over_time`.
///
/// v2.9.5 also adds spans without a value, as NaN, and starts over at the next
/// value. The compensation term never recovers, though, so from then on every
/// second value starts over again: 1, 2, missing, 3, 4, 5 add up to 5.
priv struct RunningTotal {
  mut sum : Double
  mut compensation : Double
}

///|
fn RunningTotal::new() -> RunningTotal {
  { sum: not_a_number, compensation: 0.0, }
}

///|
fn RunningTotal::add(self : RunningTotal, v : Double) -> Unit {
  if self.sum.is_nan() {
    self.sum = v
    return
  }
  let next = self.sum + v
  if !next.is_inf() {
    self.compensation = self.compensation +
      (if self.sum.abs() >= v.abs() {
        self.sum - next + v
      } else {
        v - next + self.sum
      })
  } else {
    self.compensation = 0.0
  }
  self.sum = if self.compensation.is_nan() { not_a_number } else { next }
}

///|
fn RunningTotal::value(self : RunningTotal) -> Double? {
  if self.sum.is_nan() {
    None
  } else if self.compensation.is_nan() {
    Some(self.sum)
  } else {
    Some(self.sum + self.compensation)
  }
}

///|
/// Running aggregates of one series in one step.
priv struct Accumulator {
  mut spans : Int32
  mut samples : Int32
  mut sum : Double
  total : RunningTotal
  mut min : Double
  mut max : Double
  /// Log2 histogram: exponent of the upper bound -> observations
  exponents : Map[Int32, Int32]
  /// Every observation, kept by the extended dialect for exact quantiles
  observed : Array[Double]
}

///|
fn Accumulator::new() -> Accumulator {
  {
    spans: 0,
    samples: 0,
    sum: 0.0,
    total: RunningTotal::new(),
    min: 0.0,
    max: 0.0,
    exponents: Map([]),
    observed: [],
  }
}

///|
fn Accumulator::add_value(self : Accumulator, v : Double) -> Unit {
  if self.samples == 0 || v < self.min {
    self.min = v
  }
  if self.samples == 0 || v > self.max {
    self.max = v
  }
  self.sum = self.sum + v
  self.total.add(v)
  self.samples = self.samples + 1
}

///|
fn Accumulator::merge(self : Accumulator, other : Accumulator) -> Unit {
  if other.samples > 0 {
    if self.samples == 0 || other.min < self.min {
      self.min = other.min
    }
    if self.samples == 0 || other.max > self.max {
      self.max = other.max
    }
  }
  if other.total.value() is Some(v) {
    self.total.compensation = 0.0
    self.total.add(v)
  }
  self.sum = self.sum + other.sum
  self.samples = self.samples + other.samples
  self.spans = self.spans + other.spans
  for exponent, count in other.exponents {
    self.exponents[exponent] = self.exponents.get(exponent).unwrap_or(0) + count
  }
  self.observed.append(other.observed)
}

///|
/// Smallest `k` with `2^k >= v`.
fn ceil_log2(v : Int64) -> Int32 {
  let mut k = 0
  let mut bound = 1L
  while bound < v && k < 62 {
    bound = bound * 2L
    k = k + 1
  }
  if bound < v {
    63
  } else {
    k
  }
}

///|
/// Records an observation in the log2 histogram. Values below 2 have no bucket.
fn Accumulator::add_to_histogram(self : Accumulator, v : Int64) -> Unit {
  if v < 2L {
    return
  }
  let k = ceil_log2(v)
  self.exponents[k] = self.exponents.get(k).unwrap_or(0) + 1
  self.samples = self.samples + 1
}

///|
/// Estimates a quantile from log2 buckets. The rank falls into a bucket, and
/// the value is interpolated on a log scale from the previous occupied bucket
/// (or half the bound, for the first one).
fn Accumulator::quantile(self : Accumulator, p : Double) -> Double {
  if self.samples == 0 {
    return 0.0
  }
  let keys : Array[Int32] = []
  for k, _ in self.exponents {
    keys.push(k)
  }
  keys.sort()
  let wanted = (p * self.samples.to_double()).ceil()
  let rank = if wanted < 1.0 { 1.0 } else { wanted }
  let mut below = 0.0
  let mut previous = (keys[0] - 1).to_double()
  for i = 0; i < keys.length(); i = i + 1 {
    let here = self.exponents.get(keys[i]).unwrap_or(0).to_double()
    let bound = keys[i].to_double()
    if below + here >= rank {
      let fraction = (rank - below) / here
      return @math.pow(2.0, previous + (bound - previous) * fraction)
    }
    below = below + here
    previous = bound
  }
  @math.pow(2.0, previous)
}

///|
/// The exact quantile, interpolated linearly between neighboring observations.
fn Accumulator::exact_quantile(self : Accumulator, p : Double) -> Double? {
  if self.observed.is_empty() {
    return None
  }
  let sorted = self.observed.copy()
  sorted.sort()
  let rank = p * (sorted.length() - 1).to_double()
  let below = rank.floor()
  let low = sorted[below.to_int()]
  let high = sorted[rank.ceil().to_int()]
  Some(low + (rank - below) * (high - low))
}

///|
/// All steps of one series, before the final value is chosen.
priv struct SeriesData {
  labels : Array[(String, @model.AttrValue)]
  steps : Array[Accumulator]
  exemplars : Array[MetricExemplar]
}

///|
/// A finished series: one optional value per step.
priv struct FinishedSeries {
  labels : Array[(String, @model.AttrValue)]
  values : Array[Double?]
  samples : Array[Int32]
  spans : Array[Int32]
  exemplars : Array[MetricExemplar]
}

///|
const MAX_EXEMPLARS_PER_SERIES : Int32 = 16

///|
/// Identity of a value including its type.
fn typed_key(v : @model.AttrValue) -> String {
  match v {
    Duration(ns) => "duration:\{ns}"
    // Negative zero is a group of its own
    Float(f) if f == 0.0 && 1.0 / f < 0.0 => "float:-0"
    _ => "\{@semantics.type_name(v)}:\{v.to_display_string()}"
  }
}

///|
/// Length-prefixed identity of a label set, so that no value can collide.
fn label_key(labels : Array[(String, @model.AttrValue)]) -> String {
  let buf = StringBuilder()
  for i = 0; i < labels.length(); i = i + 1 {
    let (name, v) = labels[i]
    let value = typed_key(v)
    buf.write_string("\{name.length()}:\{name}=\{value.length()}:\{value};")
  }
  buf.to_string()
}

///|
/// Orders label sets by name, then numbers by size and everything else as text.
fn compare_labels(
  a : Array[(String, @model.AttrValue)],
  b : Array[(String, @model.AttrValue)],
) -> Int32 {
  let shared = if a.length() < b.length() { a.length() } else { b.length() }
  for i = 0; i < shared; i = i + 1 {
    let by_name = @semantics.compare_text(a[i].0, b[i].0)
    if by_name != 0 {
      return by_name
    }
    let by_value = match (a[i].1.as_number(), b[i].1.as_number()) {
      (Some(x), Some(y)) => x.compare(y)
      _ => @semantics.compare_text(typed_key(a[i].1), typed_key(b[i].1))
    }
    if by_value != 0 {
      return by_value
    }
  }
  a.length().compare(b.length())
}

///|
/// Reads the measured and the grouping attributes of a metrics query.
///
/// Attributes that no filter mentions are read whole. For the others v2.9.5
/// keeps what the filters returned: in `{ .n > 5 || .m = 1 } | rate() by (.n)`
/// a span with `.n = 2` has no `.n`. Grouping by an intrinsic, or by an
/// attribute with a column of its own, reads the value again and sees it, except
/// under `avg_over_time` or when the filters are joined by `&&` only; naming it
/// in `select()` always does.
priv struct MetricReader {
  filtered : FetchPlan
  whole : FetchPlan
  /// Attributes that are read after filtering: every one that the filters do
  /// not name in the same way, and those that are read again
  read_later : Array[@ast.AttributeRef]
}

///|
/// The attribute that a metrics function reads for the one in the query, `None`
/// if it finds no value. In v2.9.5 these functions take attributes that a filter
/// would reject: `parent.n` reads `.n` of the span itself, the others nothing.
fn attribute_read_for(
  attr : @ast.AttributeRef,
  dialect : @semantics.Dialect,
) -> @ast.AttributeRef? {
  match attr {
    _ if dialect == Extended => Some(attr)
    ParentAttr(key) => Some(ScopedAttr(Unscoped, key))
    IntrinsicRef(Parent | ChildCount)
    | ParentIntrinsic(_, _)
    | ParentScopedAttr(_, _) => None
    _ => Some(attr)
  }
}

///|
fn MetricReader::new(
  compiled : BoundQuery,
  func : @ast.MetricFunc,
  attr : @ast.AttributeRef?,
  by : Array[@ast.AttributeRef],
) -> MetricReader {
  let whole = FetchPlan::new(compiled.plan.dialect, compiled.plan.cache)
  whole.conjunctive = false
  let selected : Array[@ast.AttributeRef] = []
  for stage in compiled.stages {
    if stage is Select(attrs, _) {
      selected.append(attrs)
    }
  }
  for attr in selected {
    whole.add_condition(attr, None, Nil)
  }
  let read_later = selected.copy()
  let rereads_groups = !(func is AvgOverTime) && !compiled.plan.conjunctive
  let dialect = compiled.plan.dialect
  if attr is Some(a) && attribute_read_for(a, dialect) is Some(a) {
    whole.add_condition(a, None, Nil)
    if !compiled.plan.names(a) {
      read_later.push(a)
    }
  }
  for a in by {
    guard attribute_read_for(a, dialect) is Some(a) else { continue }
    whole.add_condition(a, None, Nil)
    if rereads_groups || !compiled.plan.names(a) {
      read_later.push(a)
    }
  }
  { filtered: compiled.plan, whole, read_later, }
}

///|
fn names_attribute(
  attr : @ast.AttributeRef,
  scope : @ast.AttrScope,
  key : String,
) -> Bool {
  attr is ScopedAttr(named_scope, named_key) &&
  named_key == key &&
  (named_scope == scope || named_scope is Unscoped)
}

///|
fn MetricReader::read_scoped(
  self : MetricReader,
  span : @model.Span,
  scope : @ast.AttrScope,
  key : String,
) -> @model.AttrValue raise EvalError {
  let pool = self.filtered.pool(scope)
  let reread = self.read_later.iter().any(a => names_attribute(a, scope, key))
  if !pool.keys.contains(key) ||
    (reread && pool.shared.reads_nothing() && !pool.dedicated.contains(key)) {
    return self.whole.fetched_attr(span, scope, key)
  }
  if reread && !(dedicated_column(scope, key) is None) {
    let filtered = self.filtered.fetched_attr(span, scope, key)
    if !(filtered is Nil) && !in_own_column(span, scope, key, filtered) {
      return filtered
    }
    if self.filtered.found_without_value(span, scope, key) {
      return Nil
    }
    let own = self.whole.fetched_attr(span, scope, key)
    if !(own is Nil) {
      return own
    }
  }
  self.filtered.fetched_attr(span, scope, key)
}

///|
fn MetricReader::read(
  self : MetricReader,
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
  is_group : Bool,
) -> @model.AttrValue raise EvalError {
  if self.filtered.dialect == Extended {
    return resolve_attr(trace, span, attr)
  }
  guard attribute_read_for(attr, self.filtered.dialect) is Some(attr) else {
    return Nil
  }
  match attr {
    // A measured name is found in any scope that some part of the query asks
    // for, a grouping name only on the span or its resource
    ScopedAttr(Unscoped, key) => {
      match self.read_scoped(span, Span, key) {
        Nil =>
          if self.filtered.finds_generic(span, Span, key) ||
            self.whole.finds_generic(span, Span, key) {
            return Nil
          }
        v => return v
      }
      let others : Array[@ast.AttrScope] = [
        Resource,
        Event,
        Link,
        Instrumentation,
      ]
      for scope in others {
        if is_group && !(scope is Resource) {
          break
        }
        let v = self.read_scoped(span, scope, key)
        if !(v is Nil) {
          return v
        }
      }
      Nil
    }
    ScopedAttr(scope, key) => self.read_scoped(span, scope, key)
    IntrinsicRef(intr) => {
      let reread = self.read_later.contains(attr)
      if self.filtered.intrinsic_filter(intr) is None {
        // Next to a filter on events or links, the same row is read
        if self.filtered.all_required() &&
          !(self.filtered.requested is None) &&
          row_scope(intr) is Some(scope) &&
          self.filtered.has_row_conditions(scope) {
          for row = 0; row < row_count(span, scope); row = row + 1 {
            if self.filtered.row_satisfies_all(span, scope, row) {
              return row_intrinsic(span, intr, row)
            }
          }
        }
        return self.whole.read(trace, span, attr)
      }
      if reread && row_scope(intr) is None {
        return self.whole.read(trace, span, attr)
      }
      match self.filtered.read(trace, span, attr) {
        Nil if reread => self.whole.read(trace, span, attr)
        v => v
      }
    }
    ParentIntrinsic(_, _) | ParentScopedAttr(_, _) | ParentAttr(_) => Nil
  }
}

///|
fn MetricReader::read_group(
  self : MetricReader,
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> @model.AttrValue raise EvalError {
  self.read(trace, span, attr, true)
}

///|
/// The value that the metric function aggregates. A duration that the filters
/// did not return counts as zero.
fn MetricReader::measure(
  self : MetricReader,
  trace : @model.Trace,
  span : @model.Span,
  attr : @ast.AttributeRef,
) -> @model.AttrValue raise EvalError {
  match self.read(trace, span, attr, false) {
    Nil if attr is IntrinsicRef(Duration) => Duration(0L)
    v => v
  }
}

///|
/// Value of a label. Enums and durations are reported as text. An array has no
/// text of its own: it is reported as `nil`, but kept apart from a missing value
/// until then.
fn label_value(v : @model.AttrValue) -> @model.AttrValue {
  match v {
    Status(s) => Str(s.to_string())
    Kind(k) => Str(k.to_string())
    Duration(ns) => Str(@model.format_duration_clock(ns))
    Array(_) => Array([])
    KvList(_) | Bytes(_) => Nil
    other => other
  }
}

///|
/// Labels of the series a span belongs to. Missing values are left out, unless
/// all of them are missing: then the first label stays, without a value.
fn series_labels(
  reader : MetricReader,
  trace : @model.Trace,
  span : @model.Span,
  by : Array[@ast.AttributeRef],
  func : @ast.MetricFunc,
) -> Array[(String, @model.AttrValue)] raise EvalError {
  if by.length() == 0 {
    return [("__name__", Str(metric_func_name(func)))]
  }
  let labels : Array[(String, @model.AttrValue)] = []
  for i = 0; i < by.length(); i = i + 1 {
    let v = label_value(reader.read_group(trace, span, by[i]))
    if !(v is Nil) {
      labels.push((@ast.attr_label(by[i]), v))
    }
  }
  if labels.length() == 0 {
    [(@ast.attr_label(by[0]), Nil)]
  } else {
    labels
  }
}

///|
/// Labels as reported. `extra` is the label that a function adds itself; next
/// to it the `nil` that stands for missing group values is not needed.
fn reported_labels(
  labels : Array[(String, @model.AttrValue)],
  extra : (String, @model.AttrValue)?,
) -> Array[(String, @model.AttrValue)] {
  let out : Array[(String, @model.AttrValue)] = []
  match (labels, extra) {
    ([(_, Nil)] | [("__name__", _)], Some(_)) => ()
    _ =>
      for i = 0; i < labels.length(); i = i + 1 {
        let (name, value) = labels[i]
        out.push(
          (name, if value is (Nil | Array(_)) { Str("nil") } else { value }),
        )
      }
  }
  if extra is Some(label) {
    out.push(label)
  }
  out
}

///|
/// How `quantile_over_time` tells label sets apart. v2.9.5 goes by their text
/// there, in which `true` and `"true"` or `2.0` and `"2.0"` are the same. Which of
/// them it reports is random; here the first one stays.
fn quantile_label_key(labels : Array[(String, @model.AttrValue)]) -> String {
  label_key(
    labels.map(label => {
      let (name, value) = label
      match value {
        Float(_) | Bool(_) => (name, Str(@ast.expr_label(@ast.Literal(value))))
        Array(_) | Str("<nil>") => (name, Str("nil"))
        _ => label
      }
    }),
  )
}

///|
/// Joins series that are reported under the same labels.
fn merge_equal_series(all : Array[SeriesData]) -> Array[SeriesData] {
  merge_series(
    all.map(series => {
      ..series,
      labels: reported_labels(series.labels, None),
    }),
    label_key,
  )
}

///|
fn merge_series(
  all : Array[SeriesData],
  identity : (Array[(String, @model.AttrValue)]) -> String,
) -> Array[SeriesData] {
  let positions : Map[String, Int32] = Map([])
  let out : Array[SeriesData] = []
  for i = 0; i < all.length(); i = i + 1 {
    let key = identity(all[i].labels)
    match positions.get(key) {
      None => {
        positions[key] = out.length()
        out.push(all[i])
      }
      Some(at) => {
        for s = 0; s < all[i].steps.length(); s = s + 1 {
          out[at].steps[s].merge(all[i].steps[s])
        }
        for e in all[i].exemplars {
          if out[at].exemplars.length() < MAX_EXEMPLARS_PER_SERIES {
            out[at].exemplars.push(e)
          }
        }
      }
    }
  }
  out
}

///|
fn metric_func_name(func : @ast.MetricFunc) -> String {
  match func {
    Rate => "rate"
    CountOverTime => "count_over_time"
    AvgOverTime => "avg_over_time"
    MinOverTime => "min_over_time"
    MaxOverTime => "max_over_time"
    SumOverTime => "sum_over_time"
    QuantileOverTime(_) => "quantile_over_time"
    HistogramOverTime => "histogram_over_time"
    Compare(_, _, _, _) => "compare"
  }
}

///|
/// Only the `duration` intrinsic is converted to seconds; other durations stay
/// in nanoseconds.
fn is_duration_metric(attr : @ast.AttributeRef?) -> Bool {
  attr is Some(IntrinsicRef(Duration))
}

///|
/// Feeds one span into the accumulator that its metric function needs.
fn observe(
  acc : Accumulator,
  func : @ast.MetricFunc,
  attr : @ast.AttributeRef?,
  trace : @model.Trace,
  span : @model.Span,
  reader : MetricReader,
) -> Double? raise EvalError {
  acc.spans = acc.spans + 1
  let attr_ref = match attr {
    Some(a) => a
    None => {
      acc.samples = acc.samples + 1
      return None
    }
  }
  let v = reader.measure(trace, span, attr_ref)
  let number = match (attr_ref, v) {
    (IntrinsicRef(Duration), Duration(ns)) =>
      Some(ns.to_double() / 1_000_000_000.0)
    _ => v.as_number()
  }
  match func {
    QuantileOverTime(_) if reader.filtered.dialect == Extended =>
      if v.as_number() is Some(x) {
        acc.observed.push(x)
        acc.samples = acc.samples + 1
      }
    HistogramOverTime | QuantileOverTime(_) =>
      match v {
        Int(n) | Duration(n) => acc.add_to_histogram(n)
        _ => ()
      }
    _ =>
      match number {
        Some(x) => acc.add_value(x)
        None =>
          if func is SumOverTime && reader.filtered.dialect == Tempo295 {
            acc.total.add(not_a_number)
          }
      }
  }
  number
}

///|
/// Collects per-series accumulators over the grid for every matched span.
fn collect_series(
  store : @model.TraceStore,
  compiled : BoundQuery,
  func : @ast.MetricFunc,
  attr : @ast.AttributeRef?,
  by : Array[@ast.AttributeRef],
  grid : TimeGrid,
) -> Array[SeriesData] raise EvalError {
  let name = metric_func_name(func)
  let reader = MetricReader::new(compiled, func, attr, by)
  let positions : Map[String, Int32] = Map([])
  let all : Array[SeriesData] = []
  fn series_for(
    labels : Array[(String, @model.AttrValue)],
  ) -> SeriesData raise EvalError {
    let key = label_key(labels)
    match positions.get(key) {
      Some(at) => all[at]
      None => {
        let steps : Array[Accumulator] = []
        for _i = 0; _i < grid.count; _i = _i + 1 {
          steps.push(Accumulator::new())
        }
        compiled.limits.check_series(all.length() + 1)
        let created : SeriesData = { labels, steps, exemplars: [], }
        positions[key] = all.length()
        all.push(created)
        created
      }
    }
  }

  // An ungrouped count exists even when nothing matched
  if by.length() == 0 && func is (Rate | CountOverTime) {
    ignore(series_for([("__name__", Str(name))]))
  }
  for_each_matched_span(store, compiled, (trace, span) => {
    match grid.index_of(span.start_time_unix_nano) {
      None => ()
      Some(step) => {
        let series = series_for(series_labels(reader, trace, span, by, func))
        let value = observe(series.steps[step], func, attr, trace, span, reader)
        if compiled.hints.exemplars &&
          series.exemplars.length() < MAX_EXEMPLARS_PER_SERIES {
          series.exemplars.push({
            trace_id: trace.trace_id,
            span_id: span.span_id,
            timestamp_ns: span.start_time_unix_nano,
            value,
          })
        }
      }
    }
  })
  let reported = match func {
    HistogramOverTime => all
    QuantileOverTime(_) if compiled.plan.dialect == Tempo295 =>
      merge_series(all, quantile_label_key)
    QuantileOverTime(_) => all
    _ => merge_equal_series(all)
  }
  reported.sort_by(fn(a, b) { compare_labels(a.labels, b.labels) })
  reported
}

///|
/// Visits the spans matched by the pipeline, honoring the sampling hints.
fn for_each_matched_span(
  store : @model.TraceStore,
  compiled : BoundQuery,
  visit : (@model.Trace, @model.Span) -> Unit raise EvalError,
) -> Unit raise EvalError {
  // Blocks are sorted by trace ID, which `sum_over_time` depends on
  let traces = store.traces.copy()
  traces.sort_by(fn(a, b) { @semantics.compare_text(a.trace_id, b.trace_id) })
  for i = 0; i < traces.length(); i = i + 1 {
    let trace = traces[i]
    if !should_keep_sample(trace.trace_id, compiled.hints.trace_sample) {
      continue
    }
    let spans = if compiled.fetch_decides {
      compiled.fetch_spans(trace)
    } else {
      merge_spans([compiled.match_trace(trace).0])
    }
    for j = 0; j < spans.length(); j = j + 1 {
      let span = trace.spans[spans[j]]
      if should_keep_sample(
          "\{trace.trace_id}:\{span.span_id}",
          compiled.hints.span_sample,
        ) {
        visit(trace, span)
      }
    }
  }
}

///|
fn finish(
  labels : Array[(String, @model.AttrValue)],
  series : SeriesData,
  value_at : (Accumulator) -> (Double?, Int32),
) -> FinishedSeries {
  let values : Array[Double?] = []
  let samples : Array[Int32] = []
  let spans : Array[Int32] = []
  for i = 0; i < series.steps.length(); i = i + 1 {
    let (v, n) = value_at(series.steps[i])
    values.push(v)
    samples.push(n)
    spans.push(series.steps[i].spans)
  }
  { labels, values, samples, spans, exemplars: series.exemplars, }
}

///|
/// Turns accumulators into the series that the metric function reports.
fn finish_series(
  data : Array[SeriesData],
  func : @ast.MetricFunc,
  attr : @ast.AttributeRef?,
  grid : TimeGrid,
  scale_up : Double,
  dialect : @semantics.Dialect,
) -> Array[FinishedSeries] {
  // Bucket bounds of durations are powers of two in nanoseconds
  let bound_unit = match attr {
    Some(a) if @semantics.type_of_attr(a) == TDuration => 1_000_000_000.0
    _ => 1.0
  }
  let out : Array[FinishedSeries] = []
  for i = 0; i < data.length(); i = i + 1 {
    let series = data[i]
    let has_samples = series.steps
      .iter()
      .any(fn(s) {
        s.samples > 0 && !(func is SumOverTime && s.total.value() is None)
      })
    match func {
      Rate | CountOverTime => {
        let divisor = if func is Rate { grid.rate_secs } else { 1.0 }
        out.push(
          finish(series.labels, series, fn(s) {
            (Some(s.spans.to_double() * scale_up / divisor), s.spans)
          }),
        )
      }
      QuantileOverTime(ps) =>
        if has_samples {
          let seen : Map[String, Bool] = Map([])
          for q = 0; q < ps.length(); q = q + 1 {
            let label = ps[q].to_string()
            if !seen.contains(label) {
              seen[label] = true
              let labels = reported_labels(
                series.labels,
                Some(("p", Float(ps[q]))),
              )
              out.push(
                finish(labels, series, fn(s) {
                  let value = if dialect == Extended {
                    s.exact_quantile(ps[q])
                  } else {
                    Some(s.quantile(ps[q]))
                  }
                  (value.map(v => v / bound_unit), s.samples)
                }),
              )
            }
          }
        }
      HistogramOverTime => {
        let exponents : Map[Int32, Bool] = Map([])
        for s = 0; s < series.steps.length(); s = s + 1 {
          for k, _ in series.steps[s].exponents {
            exponents[k] = true
          }
        }
        let keys = exponents.keys().collect()
        keys.sort()
        for k = 0; k < keys.length(); k = k + 1 {
          let bound = @math.pow(2.0, keys[k].to_double()) / bound_unit
          let labels = reported_labels(
            series.labels,
            Some(("__bucket", Float(bound))),
          )
          out.push(
            finish(labels, series, fn(s) {
              let n = s.exponents.get(keys[k]).unwrap_or(0)
              (Some(n.to_double() * scale_up), n)
            }),
          )
        }
      }
      AvgOverTime | MinOverTime | MaxOverTime | SumOverTime =>
        if has_samples {
          out.push(
            finish(series.labels, series, fn(s) {
              let v = match func {
                _ if s.samples == 0 => None
                AvgOverTime => Some(s.sum / s.samples.to_double())
                MinOverTime => Some(s.min)
                MaxOverTime => Some(s.max)
                _ => s.total.value().map(fn(total) { total * scale_up })
              }
              (v, s.samples)
            }),
          )
        }
      Compare(_, _, _, _) => ()
    }
  }
  out
}

///|
/// Keeps the N largest or smallest series at every step. Tempo breaks ties
/// arbitrarily; here the smaller label set wins, so results are repeatable.
fn rank_series(
  series : Array[FinishedSeries],
  op : @ast.MetricsSecondStageOp,
  limit : Int32,
) -> Array[FinishedSeries] {
  if series.length() == 0 {
    return series
  }
  let steps = series[0].values.length()
  let kept : Array[Array[Double?]] = series.map(fn(_s) {
    Array::make(steps, None)
  })
  for step = 0; step < steps; step = step + 1 {
    let ranked : Array[(Double, Int32)] = []
    for i = 0; i < series.length(); i = i + 1 {
      match series[i].values[step] {
        Some(v) => ranked.push((v, i))
        None => ()
      }
    }
    ranked.sort_by(fn(a, b) {
      let by_value = match op {
        TopK => b.0.compare(a.0)
        BottomK => a.0.compare(b.0)
      }
      if by_value != 0 {
        by_value
      } else {
        a.1.compare(b.1)
      }
    })
    for r = 0; r < ranked.length() && r < limit; r = r + 1 {
      let (v, i) = ranked[r]
      kept[i][step] = Some(v)
    }
  }
  let out : Array[FinishedSeries] = []
  for i = 0; i < series.length(); i = i + 1 {
    if kept[i].iter().any(fn(v) { !(v is None) }) {
      out.push({ ..series[i], values: kept[i], })
    }
  }
  out
}

///|
/// Evaluates the metrics stage of a query over a time grid.
fn evaluate_metrics(
  store : @model.TraceStore,
  compiled : BoundQuery,
  grid : TimeGrid,
) -> (String, Bool, Array[FinishedSeries]) raise EvalError {
  let (func, attr, by) = match compiled.metrics {
    Some(m) => m
    None =>
      raise InvalidQuery(
        "Metrics query requires a metrics pipeline stage (e.g. `| rate()`, `| count_over_time()`, or `| quantile_over_time(duration, 0.95)`)",
      )
  }
  let scale_up = hint_metric_multiplier(compiled.hints)
  let series = match func {
    // Nothing is counted, not even as zero
    _ if compiled.never_matches => []
    Compare(filter, top_n, start_ns, end_ns) =>
      evaluate_compare(
        store, compiled, filter, top_n, start_ns, end_ns, grid, scale_up,
      )
    _ => {
      let data = collect_series(store, compiled, func, attr, by, grid)
      finish_series(data, func, attr, grid, scale_up, compiled.plan.dialect)
    }
  }
  let ranked = match compiled.second_stage {
    Some((op, limit)) => rank_series(series, op, limit)
    None => series
  }
  let reports_seconds = is_duration_metric(attr) && !(func is HistogramOverTime)
  (metric_func_name(func), reports_seconds, ranked)
}

///|
fn round_to_cents(v : Double) -> Double {
  (v * 100.0).round() / 100.0
}

///|
/// Short text for terminals and tooltips; the numeric field stays exact.
fn format_metric_value(
  metric_name : String,
  is_duration : Bool,
  value : Double?,
) -> String {
  match value {
    None => "N/A (no numeric samples)"
    Some(v) =>
      if is_duration {
        @model.format_duration_ns((v * 1_000_000_000.0).round().to_int64())
      } else if metric_name == "rate" {
        "\{round_to_cents(v)}/s"
      } else {
        round_to_cents(v).to_string()
      }
  }
}

///|
/// First and last instant covered by the spans of a store.
fn store_time_bounds(store : @model.TraceStore) -> (Int64, Int64) {
  let traces = store.traces
  if traces.length() == 0 {
    return (0L, 0L)
  }
  let mut low = traces[0].start_time_unix_nano
  let mut high = traces[0].end_time_unix_nano
  for i = 1; i < traces.length(); i = i + 1 {
    if traces[i].start_time_unix_nano < low {
      low = traces[i].start_time_unix_nano
    }
    if traces[i].end_time_unix_nano > high {
      high = traces[i].end_time_unix_nano
    }
  }
  (low, high)
}

///|
/// One value per series over the whole store, with the store's time span as
/// the window of `rate()`.
fn eval_snapshot_metrics(
  store : @model.TraceStore,
  compiled : BoundQuery,
) -> MetricsResult raise EvalError {
  let (low, high) = store_time_bounds(store)
  let window_secs = if high > low {
    (high - low).to_double() / 1_000_000_000.0
  } else {
    1.0
  }
  let grid : TimeGrid = {
    first: high,
    step: 1L,
    count: 1,
    rate_secs: window_secs,
    unbounded: true,
  }
  let (metric_name, is_duration, series) = evaluate_metrics(
    store, compiled, grid,
  )
  {
    metric_name,
    is_duration,
    window_secs,
    series: series.map(fn(s) {
      {
        labels: s.labels,
        value: s.values[0],
        sample_count: s.samples[0],
        matched_span_count: s.spans[0],
        formatted_value: format_metric_value(
          metric_name,
          is_duration,
          s.values[0],
        ),
        exemplars: s.exemplars,
      }
    }),
  }
}

///|
fn floor_to(value : Int64, unit : Int64) -> Int64 {
  let rest = value % unit
  if rest < 0L {
    value - rest - unit
  } else {
    value - rest
  }
}

///|
/// Lays out the steps of a range query. Step timestamps are multiples of
/// `step`; the first is at or before `start` and the last at or after `end`.
/// When the step equals the whole range there is a single point at `end`.
fn range_grid(
  start : Int64,
  end : Int64,
  step : Int64,
  limits : EvalLimits,
) -> TimeGrid raise EvalError {
  if step <= 0L {
    raise InvalidQuery("Range metric `step` must be greater than 0ns")
  }
  if end <= start {
    raise InvalidQuery("Range `end` must be strictly greater than `start`")
  }
  let (first, count) = if end - start == step {
    (end, 1L)
  } else {
    let first = floor_to(start, step)
    let last = floor_to(end + step - 1L, step)
    (first, (last - first) / step + 1L)
  }
  limits.check_buckets(count)
  {
    first,
    step,
    count: count.to_int(),
    rate_secs: step.to_double() / 1_000_000_000.0,
    unbounded: false,
  }
}

///|
/// Applies the caller's policy to a step without observations.
fn apply_empty_policy(
  value : Double?,
  samples : Int32,
  policy : EmptyBucketPolicy,
) -> Double? {
  match policy {
    Auto => value
    Null => if samples == 0 { None } else { value }
    Zero => Some(value.unwrap_or(0.0))
  }
}

///|
/// Evaluates a TraceQL metrics query over time steps of `step_ns` nanoseconds.
/// Without `start_ns` or `end_ns` the range spans the loaded traces.
pub fn eval_range_metrics(
  store : @model.TraceStore,
  query : @ast.Query,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : EmptyBucketPolicy = Auto,
  dialect~ : @semantics.Dialect = Tempo295,
  limits~ : EvalLimits = EvalLimits::default(),
) -> RangeMetricsResult raise EvalError {
  eval_range_prepared(
    store,
    compile(query, dialect~),
    step_ns~,
    start_ns~,
    end_ns~,
    empty_policy~,
    limits~,
  )
}

///|
/// Like `eval_range_metrics`, for a query prepared by `compile`.
pub fn eval_range_prepared(
  store : @model.TraceStore,
  prepared : PreparedQuery,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : EmptyBucketPolicy = Auto,
  limits~ : EvalLimits = EvalLimits::default(),
) -> RangeMetricsResult raise EvalError {
  let (low, high) = store_time_bounds(store)
  let start = start_ns.unwrap_or(low)
  let end = match end_ns {
    Some(e) => e
    None => if high > start { high } else { start + step_ns }
  }
  let grid = range_grid(start, end, step_ns, limits)
  let compiled = prepared.bind(store, limits)
  let (metric_name, is_duration, series) = evaluate_metrics(
    store, compiled, grid,
  )
  let out : Array[RangeMetricSeries] = []
  for i = 0; i < series.length(); i = i + 1 {
    let s = series[i]
    let points : Array[RangeBucketPoint] = []
    for b = 0; b < grid.count; b = b + 1 {
      let timestamp_ns = grid.first + b.to_int64() * grid.step
      let value = apply_empty_policy(s.values[b], s.samples[b], empty_policy)
      points.push({
        timestamp_ns,
        start_ns: timestamp_ns - grid.step,
        value,
        sample_count: s.samples[b],
        matched_span_count: s.spans[b],
        formatted_value: match value {
          None => "null"
          Some(_) => format_metric_value(metric_name, is_duration, value)
        },
      })
    }
    out.push({ labels: s.labels, points, })
  }
  {
    metric_name,
    is_duration,
    start_ns: grid.first,
    end_ns: grid.first + (grid.count - 1).to_int64() * grid.step,
    step_ns,
    empty_policy,
    bucket_count: grid.count,
    series: out,
  }
}
