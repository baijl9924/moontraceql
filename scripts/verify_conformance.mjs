#!/usr/bin/env node
// Differential & invariant conformance verifier against the compiled MoonBit ESM bundle.
// Usage: node scripts/verify_conformance.mjs ./_build/js/release/build/web/web.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const engineArg = process.argv[2] || "./_build/js/release/build/web/web.mjs";
const engineUrl = pathToFileURL(path.resolve(engineArg)).href;
const eng = await import(engineUrl);

const ds = eng.sample_dataset();
const strictJson = fs.readFileSync("examples/otel_collector_strict.json", "utf8");
let passed = 0;

function check(name, fn) {
  fn();
  passed += 1;
}

// 1. Chained structural false-edge regression
check("chained sibling false edge returns 0", () => {
  const out = JSON.parse(
    eng.analyze_query_json(
      ds,
      '{ resource.service.name = "api-gateway" } > { name = "payment.charge" } > { name = "jwt.verify" }',
    ),
  );
  assert.equal(out.ok, true);
  assert.equal(out.result.matched_count, 0);
});

// 2. Standard >> returns RHS only + count() = 1 matches; &>> returns both sides
check("standard >> returns RHS [db-01] and &>> returns [gw-01, db-01]", () => {
  const r1 = JSON.parse(
    eng.analyze_query_json(
      ds,
      '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && status = error } | count() = 1',
    ),
  );
  assert.equal(r1.ok, true);
  assert.equal(r1.result.matched_count, 1);
  assert.deepEqual(r1.result.traces[0].matched_span_ids, ["db-01"]);

  const r2 = JSON.parse(
    eng.analyze_query_json(
      ds,
      '{ resource.service.name = "api-gateway" } &>> { span.db.system = "postgresql" && status = error } | count() = 2',
    ),
  );
  assert.equal(r2.ok, true);
  assert.deepEqual(r2.result.traces[0].matched_span_ids, ["gw-01", "db-01"]);
});

// 3. Negated structural !>> and !<< return RHS spans
check("negated structural !>> returns RHS sibling and !<< finds healthy gateway", () => {
  const sib = JSON.stringify({
    spans: [
      { traceId: "t1", spanId: "a", name: "a", startTimeUnixNano: 0, endTimeUnixNano: 100 },
      { traceId: "t1", spanId: "b", parentSpanId: "a", name: "b", startTimeUnixNano: 10, endTimeUnixNano: 40 },
      { traceId: "t1", spanId: "c", parentSpanId: "a", name: "c", startTimeUnixNano: 50, endTimeUnixNano: 90 },
    ],
  });
  const r1 = JSON.parse(eng.analyze_query_json(sib, '{ name = "b" } !>> { name = "c" }'));
  assert.equal(r1.ok, true);
  assert.deepEqual(r1.result.traces[0].matched_span_ids, ["c"]);

  const r2 = JSON.parse(
    eng.analyze_query_json(ds, '{ span:status = error } !<< { resource.service.name = "api-gateway" }'),
  );
  assert.equal(r2.ok, true);
  assert.equal(r2.result.matched_count, 1);
  assert.equal(r2.result.trace_id || r2.result.traces[0].trace_id, "tr-checkout-200");
  assert.deepEqual(r2.result.traces[0].matched_span_ids, ["gw-02"]);
});

// 4. Full-string regex matching
check("regex =~ is full-string anchored by default", () => {
  const r0 = JSON.parse(eng.analyze_query_json(ds, '{ resource.service.name =~ "gateway" }'));
  assert.equal(r0.ok, true);
  assert.equal(r0.result.matched_count, 0);

  const r2 = JSON.parse(eng.analyze_query_json(ds, '{ resource.service.name =~ ".*gateway.*" }'));
  assert.equal(r2.ok, true);
  assert.equal(r2.result.matched_count, 2);
});

// 5. Scoped intrinsics span:* / trace:* and multi-quantile
check("span:status, span:duration, trace:duration and multi-quantile", () => {
  const r = JSON.parse(
    eng.analyze_query_json(
      ds,
      '{ span:status = error && span:duration > 100ms && trace:duration > 500ms }',
    ),
  );
  assert.equal(r.ok, true);
  assert.ok(r.result.matched_count >= 1);

  const mq = JSON.parse(
    eng.analyze_query_json(ds, '{} | quantile_over_time(span:duration, 0.5, 0.95)'),
  );
  assert.equal(mq.ok, true);
  assert.equal(mq.result.mode, "snapshot");
  assert.equal(mq.result.series.length, 2);
  assert.equal(mq.result.series[0].labels.quantile, "0.5");
  assert.equal(mq.result.series[1].labels.quantile, "0.95");
});

// 6. Missing attribute metrics yield null value and sample_count=0 (matched_span_count=21)
check("missing attribute metric returns null value and 0 numeric samples", () => {
  const r = JSON.parse(eng.analyze_query_json(ds, "{} | avg_over_time(span.missing_attr)"));
  assert.equal(r.ok, true);
  assert.equal(r.result.series.length, 1);
  assert.equal(r.result.series[0].value, null);
  assert.equal(r.result.series[0].sample_count, 0);
  assert.equal(r.result.series[0].matched_span_count, 21);
});

// 7. Label collision resistance
check("group-by labels with | and = do not collide", () => {
  const payload = JSON.stringify({
    spans: [
      { traceId: "tc", spanId: "s1", name: "a", startTimeUnixNano: 0, endTimeUnixNano: 10, attributes: { foo: "a|span.bar=b", bar: "c" } },
      { traceId: "tc", spanId: "s2", name: "b", startTimeUnixNano: 0, endTimeUnixNano: 10, attributes: { foo: "a", bar: "b|span.bar=c" } },
    ],
  });
  const r = JSON.parse(eng.analyze_query_json(payload, "{} | count_over_time() by (span.foo, span.bar)"));
  assert.equal(r.ok, true);
  assert.equal(r.result.series.length, 2);
  assert.equal(r.result.series[0].value, 1);
  assert.equal(r.result.series[1].value, 1);
});

// 8. Lossless formatter invariants
check("formatter preserves 619999us and (2 ^ 3) ^ 2 = 64 semantics", () => {
  const f1 = JSON.parse(eng.format_query_json("{ duration > 619999us }"));
  assert.equal(f1.formatted, "{ duration > 619999us }");
  const q1a = JSON.parse(eng.analyze_query_json(ds, "{ duration > 619999us }"));
  const q1b = JSON.parse(eng.analyze_query_json(ds, f1.formatted));
  const countSpans = (r) => r.result.traces.reduce((a, tr) => a + tr.matched_span_ids.length, 0);
  assert.equal(countSpans(q1a), 4);
  assert.equal(countSpans(q1b), 4);

  const f2 = JSON.parse(eng.format_query_json("{ (2 ^ 3) ^ 2 = 64 }"));
  assert.equal(f2.formatted, "{ (2 ^ 3) ^ 2 = 64 }");
  const q2 = JSON.parse(eng.analyze_query_json(ds, f2.formatted));
  assert.equal(countSpans(q2), 21);
});

// 9. Strict Collector fixture + int64 precision + structured AnyValue + all-zero rejection
check("strict OTLP Collector fixture preserves int64 > 2^53 and structured AnyValue", () => {
  const r = JSON.parse(
    eng.analyze_query_with_mode_json(
      strictJson,
      "{ span.request.snowflake_id = 9007199254740993 } | select(span.request.snowflake_id, resource.cloud.regions, span.request.meta, span.request.digest)",
      true,
    ),
  );
  assert.equal(r.ok, true);
  assert.equal(r.result.matched_count, 1);
  const fields = r.result.traces[0].rows[0].fields;
  assert.equal(fields["span.request.snowflake_id"], "9007199254740993");
  assert.deepEqual(fields["resource.cloud.regions"], ["cn-shenzhen", "ap-southeast-1"]);
  assert.deepEqual(fields["span.request.meta"], { tenant: "acme", priority: 1 });
  assert.equal(fields["span.request.digest"], "dHJhY2VxbA==");

  // All-zero traceId rejected
  const badZero = JSON.stringify({
    spans: [{ traceId: "00000000000000000000000000000000", spanId: "00f067aa0ba902b7", name: "x" }],
  });
  const rz = JSON.parse(eng.inspect_store_json(badZero));
  assert.equal(rz.ok, false);
});

// 10. Store cache hit + on-demand waterfall
check("store caching avoids re-parsing and trace_waterfall_json works on demand", () => {
  const first = JSON.parse(eng.analyze_query_json(ds, "{ span:status = error }"));
  const second = JSON.parse(eng.analyze_query_json(ds, "{ span:status = ok }"));
  assert.equal(first.ok, true);
  assert.equal(second.ok, true);
  assert.equal(second.cache_hit, true);
  assert.equal(second.parse_ms, 0);
  const wf = JSON.parse(eng.trace_waterfall_json(ds, "tr-checkout-502", '["db-01"]'));
  assert.equal(wf.ok, true);
  assert.equal(wf.waterfall.trace_id, "tr-checkout-502");
});

// 11. Each call chooses its ID policy, even when switching stores without inspecting first.
check("waterfall and diff do not inherit strict IDs from an earlier call", () => {
  assert.equal(JSON.parse(eng.inspect_store_with_mode_json(strictJson, true)).ok, true);
  const wf = JSON.parse(eng.trace_waterfall_json(ds, "tr-checkout-502", '["db-01"]'));
  assert.equal(wf.ok, true, wf.error);
  assert.equal(wf.waterfall.trace_id, "tr-checkout-502");

  assert.equal(JSON.parse(eng.inspect_store_with_mode_json(strictJson, true)).ok, true);
  const diff = JSON.parse(eng.diff_traces_json(ds, "tr-agent-fast", "tr-agent-n-plus-one"));
  assert.equal(diff.ok, true, diff.error);
  assert.equal(diff.diff.delta_duration_ns, 1660000000);
});

// 12. A cached lenient store must never bypass strict validation, or vice versa.
check("explicit ID validation applies to both diagnostics and reuses the matching store", () => {
  const id = "4bf92f3577b34da6a3ce929d0e0e4736";
  assert.equal(JSON.parse(eng.inspect_store_json(ds)).ok, true);
  for (const result of [
    eng.trace_waterfall_with_mode_json(ds, "tr-checkout-502", "[]", true),
    eng.diff_traces_with_mode_json(ds, "tr-agent-fast", "tr-agent-n-plus-one", true),
  ]) {
    const rejected = JSON.parse(result);
    assert.equal(rejected.ok, false);
    assert.match(rejected.error, /strict OTLP requires/);
  }
  assert.equal(JSON.parse(eng.inspect_store_json(ds)).cache_hit, true);

  const wf = JSON.parse(eng.trace_waterfall_with_mode_json(strictJson, id, "[]", true));
  assert.equal(wf.waterfall.trace_id, id);
  assert.equal(JSON.parse(eng.inspect_store_with_mode_json(strictJson, true)).cache_hit, true);
  const diff = JSON.parse(eng.diff_traces_with_mode_json(strictJson, id, id, true));
  assert.equal(diff.diff.delta_duration_ns, 0);
  assert.equal(JSON.parse(eng.inspect_store_with_mode_json(strictJson, true)).cache_hit, true);
});

// 13. Wide 4,096-leaf star-tree structural join linear time check
check("4,096-leaf star-tree {name='leaf'} >> {name='leaf'} completes in linear time", () => {
  const spans = [{ traceId: "star", spanId: "r", name: "root", startTimeUnixNano: 0, endTimeUnixNano: 1000000 }];
  for (let i = 0; i < 4096; i += 1) {
    spans.push({
      traceId: "star",
      spanId: `l${i}`,
      parentSpanId: "r",
      name: "leaf",
      startTimeUnixNano: i,
      endTimeUnixNano: i + 1,
    });
  }
  const starJson = JSON.stringify({ spans });
  // Prime store cache
  eng.inspect_store_json(starJson);
  const times = [];
  for (let run = 0; run < 5; run += 1) {
    const out = JSON.parse(eng.analyze_query_json(starJson, '{ name = "leaf" } >> { name = "leaf" }'));
    assert.equal(out.ok, true);
    assert.equal(out.result.matched_count, 0);
    times.push(out.eval_ms);
  }
  times.sort((a, b) => a - b);
  const median = times[Math.floor(times.length / 2)];
  assert.ok(median < 30, `Expected linear wide join < 30ms, got median ${median}ms`);
  console.log(`STAR_4096_MEDIAN_EVAL_MS=${median}`);
});

// 14. Time-bucketed range metrics (Auto vs Null vs Zero empty-bucket policies)
check("time-bucketed range metrics enforce step, empty-bucket policies, and multi-quantile", () => {
  const autoRes = JSON.parse(
    eng.analyze_range_query_json(ds, "{} | count_over_time() by (span:status)", "2s", "auto", false),
  );
  assert.equal(autoRes.ok, true);
  assert.equal(autoRes.result.mode, "range");
  assert.equal(autoRes.result.bucket_count, 7);
  assert.ok(autoRes.result.series.length >= 2);
  // Bucket 3 (+6s..+8s) has 0 spans: auto count_over_time emits 0
  for (const s of autoRes.result.series) {
    assert.equal(s.points[3].value, 0);
  }

  const nullRes = JSON.parse(
    eng.analyze_range_query_json(ds, "{} | count_over_time()", "2s", "null", false),
  );
  assert.equal(nullRes.ok, true);
  assert.equal(nullRes.result.series[0].points[3].value, null);
  assert.equal(nullRes.result.series[0].points[3].formatted_value, "null");

  const avgAuto = JSON.parse(
    eng.analyze_range_query_json(ds, "{} | avg_over_time(span:duration)", "2s", "auto", false),
  );
  assert.equal(avgAuto.ok, true);
  assert.equal(avgAuto.result.series[0].points[3].value, null);

  const avgZero = JSON.parse(
    eng.analyze_range_query_json(ds, "{} | avg_over_time(span:duration)", "2s", "zero", false),
  );
  assert.equal(avgZero.ok, true);
  assert.equal(avgZero.result.series[0].points[3].value, 0);

  const badNonMetric = JSON.parse(
    eng.analyze_range_query_json(ds, "{ span:status = error }", "2s", "auto", false),
  );
  assert.equal(badNonMetric.ok, false);
});

// 15. Lexicographical string ordering (not shortlex)
check("string comparison uses lexicographical order rather than shortlex", () => {
  const payload = JSON.stringify({
    spans: [
      { traceId: "tlex", spanId: "s1", name: "alpha", startTimeUnixNano: 0, endTimeUnixNano: 10 },
      { traceId: "tlex", spanId: "s2", name: "beta", startTimeUnixNano: 0, endTimeUnixNano: 10 },
    ],
  });
  const r = JSON.parse(eng.analyze_query_json(payload, '{ name < "beta" }'));
  assert.equal(r.ok, true);
  assert.deepEqual(r.result.traces[0].matched_span_ids, ["s1"]);
});

// 16. Tempo v2.9.5 spanset && / || / by / coalesce, arrayValue matching, topk/bottomk, compare, and with(...) hints
check("Tempo v2.9.5 spanset &&, arrayValue, nestedSetParent, topk/bottomk, compare, and with hints", () => {
  // Unified spanset model: ({a} && {b}) || {c} | count() = 3
  const unified = JSON.parse(
    eng.analyze_query_json(
      ds,
      '({ span:id = "gw-01" } && { span:id = "pay-01" }) || { span:id = "db-01" } | count() = 3',
    ),
  );
  assert.equal(unified.ok, true);
  assert.equal(unified.result.matched_count, 1);
  assert.deepEqual(unified.result.traces[0].matched_span_ids, ["gw-01", "pay-01", "db-01"]);

  // Root spans via nestedSetParent < 0 and descending sort via with (most_recent = true)
  const roots = JSON.parse(
    eng.analyze_query_json(ds, "{ nestedSetParent < 0 } with (most_recent = true)"),
  );
  assert.equal(roots.ok, true);
  assert.equal(roots.result.matched_count, 5);

  // OTLP arrayValue element matching (forward & symmetric) on strict Collector fixture
  const arrFwd = JSON.parse(
    eng.analyze_query_with_mode_json(strictJson, '{ resource.cloud.regions = "cn-shenzhen" }', true),
  );
  assert.equal(arrFwd.ok, true);
  assert.equal(arrFwd.result.matched_count, 1);

  const arrSym = JSON.parse(
    eng.analyze_query_with_mode_json(strictJson, '{ "ap-.*" =~ resource.cloud.regions }', true),
  );
  assert.equal(arrSym.ok, true);
  assert.equal(arrSym.result.matched_count, 1);

  // Metrics topk(2) with exemplars hint
  const top2 = JSON.parse(
    eng.analyze_query_json(
      ds,
      "{} | count_over_time() by (resource.service.name) | topk(2) with (exemplars = true)",
    ),
  );
  assert.equal(top2.ok, true);
  assert.equal(top2.result.series.length, 2);
  assert.ok(top2.result.series[0].exemplars.length >= 1);

  // Metrics compare({ status = error }, 3)
  const cmp = JSON.parse(eng.analyze_query_json(ds, "{} | compare({ status = error }, 3)"));
  assert.equal(cmp.ok, true);
  assert.equal(cmp.result.metric_name, "compare");
  assert.ok(cmp.result.series.length > 0);

  // Missing attribute `!=` must return false (0 matches on db.system != "postgresql")
  const neqMissing = JSON.parse(
    eng.analyze_query_json(ds, '{ span.db.system != "postgresql" }'),
  );
  assert.equal(neqMissing.ok, true);
  assert.equal(neqMissing.result.matched_count, 0);

  // `&&` and `||` have equal precedence and left-associativity
  const precFlat = JSON.parse(eng.analyze_query_json(ds, "{ true || false && false }"));
  assert.equal(precFlat.ok, true);
  assert.equal(precFlat.result.matched_count, 0);
  const precGrouped = JSON.parse(eng.analyze_query_json(ds, "{ true || (false && false) }"));
  assert.equal(precGrouped.ok, true);
  assert.equal(precGrouped.result.matched_count, 5);

  // `nil` grammar rejects `= nil`, trailing-dot floats (`1.`) and `{ .a + .b }` are accepted
  const badNilEq = JSON.parse(eng.analyze_query_json(ds, "{ .foo = nil }"));
  assert.equal(badNilEq.ok, false);
  const badParentNil = JSON.parse(eng.analyze_query_json(ds, "{ parent = nil }"));
  assert.equal(badParentNil.ok, false);
  const trailingFloat = JSON.parse(eng.analyze_query_json(ds, "{ 1. = 1.0 }"));
  assert.equal(trailingFloat.ok, true);
  assert.equal(trailingFloat.result.matched_count, 5);
  const untypedArith = JSON.parse(eng.analyze_query_json(ds, "{ .a + .b }"));
  assert.equal(untypedArith.ok, true);
});

// 17. Float formatting invariance, dynamic type mismatches, strict booleans, leading-dot floats, and search sample hint
check("float format preservation, runtime type safety, strict bools, leading-dot floats, and search sample hint", () => {
  const countSpans = (r) => r.result.traces.reduce((a, tr) => a + tr.matched_span_ids.length, 0);
  for (const [q, expected] of [
    ["{ span.http.status_code / 100. > 5 }", 1],
    ["{ span.http.status_code / 100.0 > 5 }", 1],
    ["{ 1. / 2 = 0.5 }", 21],
    ["{ 1.0 / 2 = 0.5 }", 21],
  ]) {
    const fmt = JSON.parse(eng.format_query_json(q));
    assert.equal(fmt.ok, true);
    const before = JSON.parse(eng.analyze_query_json(ds, q));
    const after = JSON.parse(eng.analyze_query_json(ds, fmt.formatted));
    assert.equal(before.ok, true);
    assert.equal(after.ok, true);
    assert.equal(countSpans(before), expected);
    assert.equal(countSpans(after), expected);
  }

  for (const q of [
    '{ span.http.status_code != "200" }',
    "{ resource.service.name != 1 }",
    '{ span.http.status_code !~ "foo" }',
    "{ name =~ span.retries }",
    "{ span.db.system }",
    "{ span.http.status_code }",
  ]) {
    const res = JSON.parse(eng.analyze_query_json(ds, q));
    assert.equal(res.ok, true, `Expected ok:true for ${q}, got ${res.error}`);
    assert.equal(res.result.matched_count, 0, `Expected 0 matches for ${q}`);
  }

  const leadFloat = JSON.parse(eng.analyze_query_json(ds, "{ .5 = 0.5 }"));
  assert.equal(leadFloat.ok, true);
  assert.equal(countSpans(leadFloat), 21);
  const leadQuant = JSON.parse(eng.analyze_query_json(ds, "{} | quantile_over_time(duration, .95)"));
  assert.equal(leadQuant.ok, true);
  assert.equal(leadQuant.result.series.length, 1);

  const searchSample = JSON.parse(eng.analyze_query_json(ds, "{} with (sample = 0.3)"));
  assert.equal(searchSample.ok, true);
  assert.equal(countSpans(searchSample), 21);
});

// 18. Jaeger JSON importer, exact int64 tags, and cross-trace FOLLOWS_FROM link resolution
check("Jaeger JSON importer decodes strict 32/16-hex traces, int64 tags, and cross-trace links", () => {
  const jaegerFile = fs.readFileSync("examples/jaeger_trace.json", "utf8");
  const stats = JSON.parse(eng.inspect_store_with_mode_json(jaegerFile, true));
  assert.equal(stats.ok, true, stats.error);
  assert.equal(stats.stats.trace_count, 2);
  assert.equal(stats.stats.span_count, 4);

  const qInt64 = JSON.parse(
    eng.analyze_query_with_mode_json(
      jaegerFile,
      "{ span.order.snowflake_id = 9007199254740995 } | select(span.order.snowflake_id)",
      true,
    ),
  );
  assert.equal(qInt64.ok, true, qInt64.error);
  assert.equal(qInt64.result.matched_count, 1);
  assert.equal(
    qInt64.result.traces[0].rows[0].fields["span.order.snowflake_id"],
    "9007199254740995",
  );

  const qLink = JSON.parse(
    eng.analyze_query_with_mode_json(
      jaegerFile,
      '{ link:traceID = "4bf92f3577b34da6a3ce929d0e0e4736" && link.jaeger.ref_type = "FOLLOWS_FROM" }',
      true,
    ),
  );
  assert.equal(qLink.ok, true, qLink.error);
  assert.equal(qLink.result.matched_count, 1);
  assert.equal(qLink.result.traces[0].trace_id, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d");

  const consLinks = JSON.parse(
    eng.trace_links_with_mode_json(jaegerFile, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d", true),
  );
  assert.equal(consLinks.ok, true, consLinks.error);
  assert.equal(consLinks.links.resolved_outgoing_count, 1);
  assert.equal(consLinks.links.unresolved_outgoing_count, 1);
  assert.equal(consLinks.links.outgoing[0].target_service_name, "kafka-producer");

  const prodLinks = JSON.parse(
    eng.trace_links_with_mode_json(jaegerFile, "4bf92f3577b34da6a3ce929d0e0e4736", true),
  );
  assert.equal(prodLinks.ok, true, prodLinks.error);
  assert.equal(prodLinks.links.incoming_count, 1);
  assert.equal(prodLinks.links.incoming[0].source_service_name, "fulfillment-worker");
});

// 19. Zipkin v2 span array importer (flat and nested /api/v2/traces)
check("Zipkin v2 importer maps endpoints, annotations, error tags, and nested trace arrays", () => {
  const zipkinFile = fs.readFileSync("examples/zipkin_v2_spans.json", "utf8");
  const stats = JSON.parse(eng.inspect_store_with_mode_json(zipkinFile, true));
  assert.equal(stats.ok, true, stats.error);
  assert.equal(stats.stats.trace_count, 2);
  assert.equal(stats.stats.span_count, 4);

  const qZip = JSON.parse(
    eng.analyze_query_with_mode_json(
      zipkinFile,
      '{ resource.service.name = "edge-proxy" } > { span.peer.service = "redis-cache" && event:name = "cache.miss" && span:status = error }',
      true,
    ),
  );
  assert.equal(qZip.ok, true, qZip.error);
  assert.equal(qZip.result.matched_count, 1);
  assert.equal(qZip.result.traces[0].trace_id, "102030405060708090a0b0c0d0e0f001");

  const nestedZipkin = JSON.stringify([
    [{ traceId: "102030405060708090a0b0c0d0e0f001", id: "aa00000000000001", name: "a", timestamp: 1000, duration: 50, localEndpoint: { serviceName: "svc-a" } }],
    [{ traceId: "203040506070808090a0b0c0d0e0f002", id: "bb00000000000001", name: "b", timestamp: 2000, duration: 60, localEndpoint: { serviceName: "svc-b" } }],
  ]);
  const nestedStats = JSON.parse(eng.inspect_store_with_mode_json(nestedZipkin, true));
  assert.equal(nestedStats.ok, true, nestedStats.error);
  assert.equal(nestedStats.stats.trace_count, 2);
});

// 20. trace_links_json / trace_links_with_mode_json strict-mode isolation
check("trace_links_json respects explicit strict/lenient mode isolation", () => {
  const jaegerSample = eng.sample_jaeger_dataset();
  assert.equal(JSON.parse(eng.inspect_store_with_mode_json(jaegerSample, true)).ok, true);

  const lenient = JSON.parse(eng.trace_links_json(ds, "tr-agent-guardrail"));
  assert.equal(lenient.ok, true, lenient.error);
  assert.equal(lenient.links.resolved_outgoing_count, 1);
  assert.equal(lenient.links.outgoing[0].target_trace_id, "tr-agent-fast");

  const strictReject = JSON.parse(eng.trace_links_with_mode_json(ds, "tr-agent-guardrail", true));
  assert.equal(strictReject.ok, false);
  assert.match(strictReject.error, /strict OTLP requires/);
});

// 21. Full Grafana Tempo v2.9.5 parity: unquoted k8s slash keys, -2^2, nil!= chaining, (?s) regex, Log2 metrics in seconds, and strict_tempo E007
check("Tempo v2.9.5 full parity: k8s slash keys, -2^2, (?s) regex, Log2 seconds metrics, and strict_tempo mode", () => {
  const k8sPayload = JSON.stringify({
    spans: [
      {
        traceId: "tk8s",
        spanId: "s1",
        name: "req",
        startTimeUnixNano: 1000000000,
        endTimeUnixNano: 1060000000,
        status: { code: "STATUS_CODE_OK", message: "line1\nline2" },
        resourceAttributes: { "service.name": "gw", "app.kubernetes.io/name": "edge-gw" },
        attributes: { "a+1": 99, "1abc": 7, "a": 10 },
      },
      {
        traceId: "tk8s",
        spanId: "s2",
        parentSpanId: "missing-parent",
        name: "orphan",
        startTimeUnixNano: 1000000000,
        endTimeUnixNano: 1340000000,
        status: "ok",
        resourceAttributes: { "service.name": "gw" },
      },
    ],
  });
  for (const [q, expected] of [
    ['{ resource.app.kubernetes.io/name = "edge-gw" }', ["s1"]],
    ["{ .a+1 = 99 && span.1abc = 7 }", ["s1"]],
    ["{ -2 ^ 2 = -4 && (-2) ^ 2 = 4 && 2 ^ -1 = 0.5 }", ["s1", "s2"]],
    ["{ nil != .a = true }", ["s1"]],
    ['{ statusMessage =~ "line1.*line2" }', ["s1"]],
    ['{ statusMessage =~ "(?-s)line1.*line2" }', []],
    ['{ statusMessage = "" && instrumentation:name = "" }', ["s2"]],
    ["{ nestedSetLeft = 0 && nestedSetParent = 0 }", ["s2"]],
    ["{} >> { nestedSetLeft = 0 }", []],
  ]) {
    const res = JSON.parse(eng.analyze_query_options_json(k8sPayload, q, false, true));
    assert.equal(res.ok, true, `Expected ok for ${q}: ${res.error}`);
    assert.equal(res.has_lint_errors, false, `Expected 0 lint errors in strict_tempo for ${q}`);
    const ids = res.result.traces.flatMap((tr) => tr.matched_span_ids).sort();
    assert.deepEqual(ids, expected, `Mismatch for ${q}`);
  }

  // Metrics duration reported in seconds and Log2 histogram buckets
  const avg = JSON.parse(eng.analyze_query_options_json(k8sPayload, "{} | avg_over_time(duration)", false, true));
  assert.equal(avg.ok, true);
  assert.ok(Math.abs(avg.result.series[0].value - 0.2) < 1e-9);
  const hist = JSON.parse(eng.analyze_query_options_json(k8sPayload, "{} | histogram_over_time(duration)", false, true));
  assert.equal(hist.ok, true);
  assert.equal(hist.result.series[0].buckets.length, 2);
  assert.equal(hist.result.series[0].buckets[0].le, "0.067108864");
  assert.equal(hist.result.series[0].buckets[1].le, "0.536870912");

  // Strict Tempo v2.9.5 mode rejects MoonTraceQL extensions with E007
  const extBlocked = JSON.parse(eng.analyze_query_options_json(ds, "{ childCount > 0 }", false, true));
  assert.equal(extBlocked.ok, true);
  assert.equal(extBlocked.has_lint_errors, true);
  assert.ok(extBlocked.diagnostics.some((d) => d.code === "E007"));
});

console.log(`CONFORMANCE_ESM_PASS (${passed}/${passed} checks)`);
