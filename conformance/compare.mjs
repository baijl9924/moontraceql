// Normalizes answers from Tempo and MoonTraceQL into one shape and compares them.

export const sortKey = (v) => JSON.stringify(v);

/** Numbers within one part in 10^9 are equal; everything else must match exactly. */
export function sameNumber(a, b) {
  if (a === b) return true;
  if (typeof a !== "number" || typeof b !== "number") return false;
  if (Number.isNaN(a) && Number.isNaN(b)) return true;
  return Math.abs(a - b) <= Math.max(1e-12, 1e-9 * Math.max(Math.abs(a), Math.abs(b)));
}

/** Tempo writes int64 as a string and leaves out zero values. */
function anyValue(v) {
  if (!v) return null;
  if ("stringValue" in v) return v.stringValue;
  if ("intValue" in v) return Number.isSafeInteger(Number(v.intValue)) ? Number(v.intValue) : v.intValue;
  if ("doubleValue" in v) return special(v.doubleValue);
  if ("boolValue" in v) return v.boolValue;
  if ("arrayValue" in v) return (v.arrayValue.values || []).map(anyValue);
  return null;
}

function special(v) {
  if (v === "NaN") return NaN;
  if (v === "Infinity" || v === "+Inf") return Infinity;
  if (v === "-Infinity" || v === "-Inf") return -Infinity;
  return typeof v === "string" ? Number(v) : v;
}

const attrList = (attrs) => (attrs || []).map((a) => [a.key, anyValue(a.value)]);

// Tempo sometimes leaves `traceID` out of a result, for example after
// `{ trace:id != "aa" } | coalesce()`, and then merges all such traces into one.
// Span IDs are unique in the data set, so `traceOfSpan` recovers the trace, and
// `merged` says that the others are missing. In the same way a query can lose the
// span IDs: they come back as zeros.
export function normalizeTempoSearch(body, traceOfSpan = () => undefined) {
  const traces = {};
  let merged = false;
  for (const t of body.traces || []) {
    const firstSpan = t.spanSets?.[0]?.spans?.[0]?.spanID ?? "";
    if (t.traceID === undefined) merged = true;
    const id = t.traceID ?? traceOfSpan(firstSpan.padStart(16, "0"));
    traces[(id ?? "missing").padStart(32, "0")] = (t.spanSets || [])
      .map((ss) => ({
        spans: (ss.spans || []).map((s) => (s.spanID ?? "").padStart(16, "0")).sort(),
        attrs: attrList(ss.attributes),
      }))
      .sort((a, b) => (sortKey(a) < sortKey(b) ? -1 : 1));
  }
  return { kind: "traces", traces, merged };
}

export function normalizeMoonSearch(result) {
  const traces = {};
  for (const t of result.traces) {
    traces[t.trace_id] = t.spansets
      .map((ss) => ({ spans: [...ss.span_ids].sort(), attrs: ss.attributes.map((a) => [a.key, a.value]) }))
      .sort((a, b) => (sortKey(a) < sortKey(b) ? -1 : 1));
  }
  return { kind: "traces", traces };
}

export function normalizeTempoRange(body) {
  return {
    kind: "series",
    series: (body.series || []).map((s) => ({
      labels: attrList(s.labels),
      points: (s.samples || []).map((p) => [Number(p.timestampMs || 0), special(p.value ?? 0)]),
    })),
  };
}

export function normalizeMoonRange(result) {
  return {
    kind: "series",
    series: result.series.map((s) => ({
      labels: s.labels.map((l) => [l.key, l.value]),
      points: s.points
        .filter((p) => p.value !== null)
        .map((p) => [Number(BigInt(p.timestamp_ns) / 1000000n), special(p.value)]),
    })),
  };
}

function sameValue(v, w) {
  return sameNumber(v, w) || sortKey(v) === sortKey(w) || String(v) === String(w);
}

/** Group attributes and labels compare in order; names may repeat. */
function sameAttrs(a, b) {
  return a.length === b.length && a.every(([k, v], i) => k === b[i][0] && sameValue(v, b[i][1]));
}

const NO_SPAN = "0".repeat(16);

function sameSpansets(a, b) {
  if (a.length !== b.length) return false;
  if (a.some((x) => x.spans.includes(NO_SPAN))) {
    const sizes = (sets) => sets.map((s) => s.spans.length).sort().join();
    return sizes(a) === sizes(b);
  }
  const rest = [...b];
  for (const x of a) {
    const at = rest.findIndex((y) => sortKey(x.spans) === sortKey(y.spans) && sameAttrs(x.attrs, y.attrs));
    if (at < 0) return false;
    rest.splice(at, 1);
  }
  return true;
}

function samePoints(a, b) {
  return a.length === b.length && a.every(([ts, v], i) => ts === b[i][0] && sameNumber(v, b[i][1]));
}

function sameSeries(a, b) {
  if (a.length !== b.length) return false;
  const rest = [...b];
  for (const s of a) {
    const at = rest.findIndex((o) => sameAttrs(s.labels, o.labels) && samePoints(s.points, o.points));
    if (at < 0) return false;
    rest.splice(at, 1);
  }
  return true;
}

/**
 * `compare()` keeps the most frequent values of each attribute and picks among
 * equally frequent ones at random. `all` is our answer without that cut: every
 * series of `a` must appear in it, and the kept values must be as frequent.
 * Distinct arrays share the label `nil`, so for attributes that hold any only
 * the totals are compared.
 */
export function sameCompare(a, b, all) {
  const isTotal = (s) => s.labels[0][1].endsWith("_total");
  const withArrays = new Set(all.filter((s) => !isTotal(s) && s.labels[1][1] === "nil").map((s) => s.labels[1][0]));
  const comparable = (series) => series.filter((s) => isTotal(s) || !withArrays.has(s.labels[1][0]));
  const frequency = (series) =>
    series
      .map((s) => JSON.stringify([s.labels[0][1], s.labels[1][0], s.points.reduce((n, p) => n + p[1], 0)]))
      .sort()
      .join();
  const kept = comparable(a);
  if (frequency(kept) !== frequency(comparable(b))) return false;
  return kept.every((s) => all.some((o) => sameAttrs(s.labels, o.labels) && samePoints(s.points, o.points)));
}

/**
 * Ranked series: Tempo picks among equal values at random, so compare the sorted
 * values kept at each timestamp instead of which series kept them.
 */
function sameRanking(a, b) {
  const collect = (series) => {
    const at = new Map();
    for (const s of series) for (const [ts, v] of s.points) at.set(ts, [...(at.get(ts) || []), v]);
    return at;
  };
  const ma = collect(a);
  const mb = collect(b);
  if (ma.size !== mb.size) return false;
  for (const [ts, va] of ma) {
    const vb = mb.get(ts);
    if (!vb || vb.length !== va.length) return false;
    va.sort((x, y) => x - y);
    vb.sort((x, y) => x - y);
    if (!va.every((v, i) => sameNumber(v, vb[i]))) return false;
  }
  return true;
}

/** Splits a query at the `|` between its stages, dropping quoted text. */
function stages(query) {
  const bare = query.replace(/"(\\.|[^"\\])*"|`[^`]*`/g, '""');
  const out = [""];
  let depth = 0;
  for (let i = 0; i < bare.length; i++) {
    if ("({".includes(bare[i])) depth++;
    if (")}".includes(bare[i])) depth--;
    if (depth === 0 && bare[i] === "|" && bare[i + 1] === "|") {
      out[out.length - 1] += "||";
      i++;
    } else if (depth === 0 && bare[i] === "|") {
      out.push("");
    } else {
      out[out.length - 1] += bare[i];
    }
  }
  return out.map((s) => s.trim());
}

/** Whether a structural join reads spansets that `by()` split and nothing merged. */
export function joinsGroups(query) {
  let grouped = false;
  for (const stage of stages(query)) {
    if (/^by\s*\(/.test(stage)) grouped = true;
    else if (/^coalesce\s*\(/.test(stage)) grouped = false;
    else if (grouped && /[<>~]/.test(stage.replace(/\{[^{}]*\}/g, "")) && /\{/.test(stage)) return true;
  }
  return false;
}

/** For each trace, the distinct spans of all its spansets. */
const spansOnly = (traces) =>
  sortKey(
    Object.entries(traces)
      .map(([id, sets]) => [id, [...new Set(sets.flatMap((s) => s.spans))].sort()])
      .sort((x, y) => (x[0] < y[0] ? -1 : 1)),
  );

/**
 * Compares Tempo's answer `a` with ours `b`. The options loosen the comparison
 * only where Tempo itself does not repeat its answer:
 * - `ranked`: `topk`/`bottomk` pick among equal values at random;
 * - `uncut`: our answer to a `compare()` without its cut, for the same reason;
 * - `grouped`: a structural join over groups returns varying groups, so only the
 *   spans of each trace are compared.
 */
export function sameAnswer(a, b, { ranked = false, uncut, grouped = false } = {}) {
  if (a.error || b.error) return Boolean(a.error) === Boolean(b.error);
  if (a.kind !== b.kind) return false;
  if (a.kind === "series" && uncut) return sameCompare(a.series, b.series, uncut.series);
  if (a.kind === "series") return ranked ? sameRanking(a.series, b.series) : sameSeries(a.series, b.series);
  if (grouped) return spansOnly(a.traces) === spansOnly(b.traces);
  const ids = new Set(Object.keys(a.traces));
  if (!a.merged) Object.keys(b.traces).forEach((id) => ids.add(id));
  for (const id of ids) {
    if (!a.traces[id] || !b.traces[id] || !sameSpansets(a.traces[id], b.traces[id])) return false;
  }
  return true;
}

function sameTraceEntry(a, b) {
  if (!a && !b) return true;
  if (!a || !b) return false;
  return sameSpansets(a, b);
}

/**
 * Checks whether `actual` is a valid combination of per-trace answers seen in
 * `samples` when Tempo varies independently per trace (for example `by()` map
 * iteration order before `coalesce() | sum()` on mixed attribute types).
 * Returns true only if Tempo actually varies on every trace where `actual`
 * differs from `samples[0]`, and every trace of `actual` matches at least one
 * sample from Tempo.
 */
export function sameVaryingTraces(samples, actual, options = {}) {
  if (options.grouped || actual.error || actual.kind !== "traces") return false;
  if (samples.some((s) => s.error || s.kind !== "traces" || s.merged)) return false;
  const ids = new Set(Object.keys(actual.traces));
  for (const s of samples) for (const id of Object.keys(s.traces)) ids.add(id);
  let anyVaries = false;
  for (const id of ids) {
    const first = samples[0].traces[id];
    const variesHere = samples.some((s) => !sameTraceEntry(first, s.traces[id]));
    if (variesHere) anyVaries = true;
    if (!samples.some((s) => sameTraceEntry(s.traces[id], actual.traces[id]))) return false;
    if (!sameTraceEntry(first, actual.traces[id]) && !variesHere) return false;
  }
  return anyVaries;
}

/** Comparison options for a query; `moon` answers `(query, mode)`. */
export function optionsFor(query, moon) {
  return {
    ranked: /\b(topk|bottomk)\s*\(/.test(query),
    grouped: joinsGroups(query),
    uncut: /\bcompare\s*\(/.test(query)
      ? moon(query.replace(/(compare\(\s*\{[^{}]*\})(\s*,\s*\d+)?/, "$1, 1000"), "metrics")
      : undefined,
  };
}
