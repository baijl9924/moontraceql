// Deterministic OTLP/JSON dataset for black-box differential testing against Grafana Tempo.
// Every trace, attribute and value here was written for MoonTraceQL; nothing is derived from
// Tempo's own fixtures. `buildDataset(baseNs)` shifts all timestamps so that Tempo treats the
// spans as recent.

const MS = 1_000_000n;

const str = (v) => ({ stringValue: v });
const int = (v) => ({ intValue: String(v) });
const dbl = (v) => ({ doubleValue: v });
const bool = (v) => ({ boolValue: v });
const arr = (...v) => ({ arrayValue: { values: v } });

function attrs(obj) {
  return Object.entries(obj || {}).map(([key, value]) => ({ key, value }));
}

const STATUS = { unset: 0, ok: 1, error: 2 };
const KIND = { unspecified: 0, internal: 1, server: 2, client: 3, producer: 4, consumer: 5 };

const hex = (n, width) => n.toString(16).padStart(width, "0");
export const traceId = (n) => "a1" + hex(n, 30);
export const spanId = (t, n) => "b2" + hex(t, 6) + hex(n, 8);

// Span tuple: [n, parent, name, startMs, durNs, {opts}]
const TRACES = [
  {
    id: 1,
    services: {
      edge: { "service.name": str("edge"), region: str("eu"), replicas: int(3), "app.kubernetes.io/name": str("edge-app") },
      cart: { "service.name": str("cart"), region: str("eu"), canary: bool(true) },
      ledger: { "service.name": str("ledger"), region: str("us"), weight: dbl(2.5) },
    },
    spans: [
      [1, 0, "POST /checkout", 0, 900n * MS, { svc: "edge", kind: "server", status: "error", msg: "ledger unavailable", a: { code: int(502), n: int(4), f: dbl(1.5), ok: bool(false), route: str("/checkout"), "a+1": int(7), "x-tag": str("dash") } }],
      [2, 1, "cart.load", 20, 120n * MS, { svc: "cart", kind: "client", status: "ok", a: { code: int(200), n: int(2), f: dbl(0.25), ok: bool(true), tags: arr(str("hot"), str("cache")) } }],
      [3, 2, "redis GET", 40, 30n * MS, { svc: "cart", kind: "client", a: { n: int(-3), db: str("redis"), nums: arr(int(1), int(5)), ok: bool(true) } }],
      [4, 1, "ledger.write", 200, 600n * MS, { svc: "ledger", kind: "server", status: "error", msg: "timeout", a: { code: int(504), n: int(0), f: dbl(-2), db: str("postgres"), ok: bool(false) }, ev: [["retry", 50, { attempt: int(1), why: str("timeout") }], ["retry", 150, { attempt: int(2), why: str("reset") }], ["giveup", 500, { final: bool(true) }]] }],
      [5, 4, "INSERT ledger", 220, 550n * MS, { svc: "ledger", kind: "client", status: "error", a: { db: str("postgres"), n: int(9), f: dbl(3.75), sql: str("INSERT\nINTO ledger") }, ev: [["lock wait", 10, { attempt: int(3) }]], ln: [[7, 1, { reason: str("replay") }]] }],
    ],
  },
  {
    id: 2,
    services: {
      edge: { "service.name": str("edge"), region: str("us"), replicas: int(5) },
      cart: { "service.name": str("cart"), region: str("us"), canary: bool(false) },
    },
    spans: [
      [1, 0, "GET /cart", 0, 80n * MS, { svc: "edge", kind: "server", status: "ok", a: { code: int(200), n: int(1), f: dbl(2), ok: bool(true), route: str("/cart") } }],
      [2, 1, "cart.load", 5, 60n * MS, { svc: "cart", kind: "internal", status: "ok", a: { code: int(200), n: int(2), ok: bool(true), db: str("redis") } }],
      [3, 1, "cart.price", 66, 9n * MS, { svc: "cart", kind: "internal", a: { n: int(2), f: dbl(2), mixed: str("10") } }],
      [4, 1, "cart.audit", 70, 4n * MS + 500_000n, { svc: "cart", kind: "producer", a: { mixed: int(10), queue: str("audit") }, ln: [[1, 1, { reason: str("caused") }], [6, 1, {}]] }],
    ],
  },
  {
    id: 3,
    services: { batch: { "service.name": str("batch"), region: str("ap"), replicas: int(1), weight: dbl(0.5) } },
    scope: { name: "io.batch", version: "2.1.0", attrs: { "scope.kind": str("nightly"), n: int(77) } },
    spans: [
      [1, 0, "nightly", 0, 5_000n * MS, { svc: "batch", kind: "internal", a: { n: int(100), big: int("9007199254740993") } }],
      [2, 1, "chunk", 100, 1_000n * MS, { svc: "batch", kind: "internal", a: { n: int(10), idx: int(0), f: dbl(10) } }],
      [3, 1, "chunk", 1_100, 1_500n * MS, { svc: "batch", kind: "internal", a: { n: int(20), idx: int(1), f: dbl(20.5) } }],
      [4, 1, "chunk", 2_600, 2_000n * MS, { svc: "batch", kind: "internal", status: "error", msg: "", a: { n: int(30), idx: int(2) } }],
      [5, 4, "chunk.retry", 2_700, 1_700n * MS, { svc: "batch", kind: "internal", a: { n: int(30), idx: int(2), ok: bool(true) } }],
      [6, 5, "s3.put", 2_800, 1_024n, { svc: "batch", kind: "client", a: { bytes: int(1048576) } }],
      [7, 5, "s3.put", 2_900, 1_025n, { svc: "batch", kind: "client", a: { bytes: int(1048577) } }],
    ],
  },
  {
    // Orphan span: its parent was never exported.
    id: 4,
    services: { relay: { "service.name": str("relay") } },
    spans: [
      [1, 0, "relay.root", 0, 50n * MS, { svc: "relay", kind: "consumer", a: { n: int(6) } }],
      [2, 1, "relay.fwd", 5, 20n * MS, { svc: "relay", kind: "producer", a: { n: int(7), region: str("span-region") } }],
      [3, 99, "relay.orphan", 10, 10n * MS, { svc: "relay", kind: "client", a: { n: int(8) } }],
      [4, 3, "relay.orphan.child", 12, 5n * MS, { svc: "relay", kind: "internal", a: { n: int(9) } }],
    ],
  },
  {
    // No resource attributes besides the name, no span attributes at all.
    id: 5,
    services: { bare: { "service.name": str("bare") } },
    spans: [
      [1, 0, "ping", 0, 1n * MS, { svc: "bare" }],
      [2, 1, "pong", 0, 0n, { svc: "bare" }],
    ],
  },
  {
    id: 6,
    services: { agent: { "service.name": str("agent"), region: str("eu") }, tool: { "service.name": str("tool"), region: str("eu"), replicas: int(-1) } },
    spans: [
      [1, 0, "agent.run", 0, 3_000n * MS, { svc: "agent", kind: "server", status: "ok", a: { tokens: int(1200), cost: dbl(0.125), model: str("m-1") } }],
      [2, 1, "llm.call", 10, 1_200n * MS, { svc: "agent", kind: "client", status: "ok", a: { tokens: int(800), cost: dbl(0.0625), model: str("m-1"), tags: arr(str("llm")) } }],
      [3, 1, "tool.call", 1_300, 400n * MS, { svc: "tool", kind: "client", status: "error", msg: "rate limited", a: { code: int(429), tokens: int(0), tags: arr(str("tool"), str("retry")), flags: arr(bool(true), bool(false)) }, ev: [["retry", 100, { attempt: int(1) }]] }],
      [4, 1, "tool.call", 1_750, 380n * MS, { svc: "tool", kind: "client", status: "ok", a: { code: int(200), tokens: int(0), tags: arr(str("tool")), weights: arr(dbl(0.5), dbl(2.5)) } }],
      [5, 1, "llm.call", 2_200, 700n * MS, { svc: "agent", kind: "client", status: "ok", a: { tokens: int(400), cost: dbl(0.03125), model: str("m-2") } }],
      [6, 3, "http", 1_320, 350n * MS, { svc: "tool", kind: "client", status: "error", a: { code: int(429), code2: dbl(429) } }],
    ],
  },
  {
    // Deep chain with repeated siblings at every level.
    id: 7,
    services: { deep: { "service.name": str("deep"), region: str("eu") } },
    spans: [
      [1, 0, "L0", 0, 640n * MS, { svc: "deep", kind: "server", a: { lvl: int(0), n: int(2), mix: dbl(-1.5), neg: dbl(-1) } }],
      [2, 1, "L1", 10, 320n * MS, { svc: "deep", kind: "client", a: { lvl: int(1), n: int(2), mix: int(-3), neg: dbl(-3) } }],
      [3, 1, "L1", 340, 200n * MS, { svc: "deep", kind: "client", status: "error", a: { lvl: int(1), n: int(3), mix: dbl(-2.5), neg: dbl(-0.5) } }],
      [4, 2, "L2", 20, 160n * MS, { svc: "deep", kind: "internal", a: { lvl: int(2), n: int(2), mix: int(2), neg: dbl(-2) } }],
      [5, 2, "L2", 190, 100n * MS, { svc: "deep", kind: "internal", a: { lvl: int(2), n: int(3), mix: dbl(2), neg: dbl(-7.25) } }],
      [6, 4, "L3", 30, 80n * MS, { svc: "deep", kind: "internal", status: "error", a: { lvl: int(3), n: int(2), mix: dbl(0.5) } }],
      [7, 6, "L4", 40, 40n * MS, { svc: "deep", kind: "internal", a: { lvl: int(4), n: int(5), mix: int(-4) } }],
      [8, 6, "L4", 85, 20n * MS, { svc: "deep", kind: "internal", a: { lvl: int(4), n: int(5), mix: dbl(-0.25) } }],
    ],
  },
  {
    // Attributes that Tempo keeps in columns of their own, two root spans, and
    // the same names in unexpected scopes and with unexpected types.
    id: 8,
    services: {
      web: { "service.name": str("web"), cluster: str("c1"), namespace: str("shop"), pod: str("web-0"), container: str("app"), "k8s.cluster.name": str("c1"), "k8s.namespace.name": str("shop"), "k8s.pod.name": str("web-0"), "k8s.container.name": str("app") },
      api: { "service.name": str("api"), cluster: int(2), "k8s.namespace.name": str("prod"), "http.method": str("resource-method"), region: str("eu") },
    },
    spans: [
      [1, 0, "GET /", 0, 210n * MS, { svc: "web", kind: "server", status: "ok", a: { "http.method": str("GET"), "http.url": str("https://shop.test/"), "http.status_code": int(200), "a b": str("spaced") } }],
      [2, 1, "GET /items", 10, 90n * MS, { svc: "api", kind: "client", status: "ok", a: { "http.method": str("GET"), "http.url": str(""), "http.status_code": int(404), "service.name": str("shadow"), n: int(1) } }],
      [3, 1, "POST /items", 110, 80n * MS, { svc: "api", kind: "client", status: "error", msg: "teapot", a: { "http.method": int(7), "http.status_code": str("418"), pod: str("span-pod"), n: int(2) } }],
      [4, 0, "POST /beacon", 150, 30n * MS, { svc: "web", kind: "server", a: { "http.method": str("POST"), "http.status_code": int(502), "k8s.pod.name": str("span-pod") } }],
      [5, 4, "flush", 155, 20n * MS, { svc: "web", kind: "internal", a: { "http.status_code": dbl(502), "a b": int(4) } }],
    ],
  },
  {
    // The root span was never exported, and no two spans agree on a parent.
    id: 9,
    services: { lost: { "service.name": str("lost"), region: str("us"), canary: bool(true) } },
    spans: [
      [1, 90, "lost.a", 0, 15n * MS, { svc: "lost", kind: "server", status: "error", a: { n: int(5), ok: bool(false) } }],
      [2, 1, "lost.b", 1, 10n * MS, { svc: "lost", kind: "internal", a: { n: int(5), f: dbl(-0) } }],
      [3, 91, "lost.c", 2, 0n, { svc: "lost", kind: "client", a: { n: int(-1), db: str("") } }],
    ],
  },
  {
    // Children are exported before their parents, siblings start together, and
    // events arrive out of order. The service name appears twice.
    id: 10,
    services: {
      late: { "service.name": str("late"), region: str("ap"), weight: dbl(2.5) },
      later: { "service.name": str("late"), region: str("ap"), replicas: int(3) },
    },
    scope: { name: "io.late", version: "", attrs: { n: str("not-a-number"), stable: bool(true) } },
    spans: [
      [3, 2, "late.leaf", 40, 5n * MS, { svc: "late", kind: "client", status: "ok", a: { n: int(3), f: dbl(3), tags: arr() }, ev: [["second", 4, { attempt: int(2) }], ["first", 1, { attempt: int(1), why: str("reset") }]] }],
      [2, 1, "late.mid", 20, 60n * MS, { svc: "late", kind: "internal", a: { n: int(2), f: dbl(2), nums: arr(int(5)) }, ln: [[9, 1, { reason: str("replay"), weight: dbl(1) }], [9, 2, { reason: str("caused") }]] }],
      [5, 1, "late.same", 20, 60n * MS, { svc: "late", kind: "internal", a: { n: int(2), f: dbl(2), nums: arr(int(5), int(9)) } }],
      [4, 1, "late.early", 5, 1n * MS, { svc: "later", kind: "producer", a: { n: int(0), tags: arr(str("")) } }],
      [1, 0, "late.root", 0, 100n * MS, { svc: "later", kind: "server", status: "ok", a: { n: int(1), f: dbl(1), route: str("/late") }, ev: [["done", 100, { final: bool(true) }]] }],
    ],
  },
  {
    // Two roots, exported in the opposite order of their start times.
    id: 11,
    services: { twin: { "service.name": str("twin"), "k8s.pod.name": bool(true), namespace: dbl(1.5) }, solo: { "service.name": int(5), region: str("us") } },
    spans: [
      [1, 0, "twin.second", 40, 20n * MS, { svc: "twin", kind: "server", a: { n: int(3) } }],
      [2, 0, "twin.first", 0, 30n * MS, { svc: "twin", kind: "server", status: "ok", a: { n: int(4) } }],
      [3, 2, "twin.child", 5, 10n * MS, { svc: "solo", kind: "client", a: { n: int(5), "http.url": arr(str("https://a.test/"), str("https://b.test/")) } }],
    ],
  },
  {
    // No service name anywhere, a span that is its own parent, and a value that
    // JSON numbers cannot hold exactly.
    id: 12,
    services: { anon: { region: str("eu"), cluster: str("") } },
    spans: [
      [1, 0, "anon.root", 0, 8n * MS, { svc: "anon", a: { n: int(12), big: int("-9223372036854775808") } }],
      [2, 2, "anon.self", 1, 2n * MS, { svc: "anon", kind: "internal", a: { n: int(13), f: dbl(1e300) } }],
      [3, 2, "", 2, 1n * MS, { svc: "anon", kind: "internal", a: { n: int(14), "": str("empty key") } }],
    ],
  },
  {
    // Smallest trace ID, exported last.
    id: 0,
    services: { zero: { "service.name": str("zero"), region: str("us") } },
    spans: [
      [1, 0, "zero.root", 0, 6n * MS, { svc: "zero", kind: "server", a: { n: int(8), f: dbl(4) } }],
      [2, 1, "zero.child", 1, 3n * MS, { svc: "zero", kind: "internal", status: "ok", a: { n: int(9), f: dbl(0.5) } }],
    ],
  },
];

/** Spread traces over time so that range queries see several non-empty steps. */
const TRACE_OFFSET_MS = { 1: 0, 2: 4_000, 3: 8_000, 4: 15_000, 5: 21_000, 6: 26_000, 7: 33_000, 8: 36_000, 9: 17_000, 10: 12_500, 11: 38_500, 12: 30_250, 0: 13_250 };
for (const t of TRACES) t.offsetMs = TRACE_OFFSET_MS[t.id];

/** The traces that the fixed queries were written for. */
export const FIXED_TRACES = TRACES;

const oneOf = (random, items) => items[Math.floor(random() * items.length)];

// Values that an attribute may take. The first list is the usual type, the second
// one holds surprises. The names are those that `generate.mjs` asks about.
const INTS = [-3, -1, 0, 1, 2, 3, 4, 5, 9, 10, 30, 200, 404, 502].map(int);
const FLOATS = [-2.5, -2, -0.5, 0, 0.5, 1.5, 2, 2.5, 3.75, 10].map(dbl);
const BOOLS = [bool(true), bool(false)];
const strings = (...v) => v.map(str);
// Tempo reads only arrays of plain values of one type
const UNREADABLE = [arr(), arr(int(1), str("x")), arr(arr(int(1))), { kvlistValue: { values: [{ key: "a", value: int(1) }] } }, { bytesValue: "AAEC" }];
const ARRAYS = [...UNREADABLE, arr(int(5)), arr(int(1), int(5)), arr(str("hot")), arr(str("hot"), str("cache")), arr(bool(true)), arr(dbl(0.5), dbl(2.5))];
const VALUES = {
  span: {
    n: [INTS, [str("1"), dbl(2), ...ARRAYS]],
    code: [INTS, FLOATS],
    lvl: [INTS, FLOATS],
    idx: [INTS, INTS],
    f: [FLOATS, INTS],
    mix: [FLOATS, INTS],
    neg: [FLOATS, FLOATS],
    cost: [FLOATS, FLOATS],
    db: [strings("redis", "postgres", ""), [int(1)]],
    region: [strings("eu", "us"), [int(5)]],
    route: [strings("/cart", "/checkout"), ARRAYS],
    model: [strings("m-1", "m-2"), [bool(true)]],
    ok: [BOOLS, [str("true"), int(1)]],
    canary: [BOOLS, INTS],
    tags: [ARRAYS, strings("hot")],
    nums: [ARRAYS, INTS],
    flags: [[arr(bool(true)), arr(bool(true), bool(false))], BOOLS],
    weights: [[arr(dbl(0.5)), arr(dbl(0.5), dbl(2.5))], FLOATS],
    mixed: [[...INTS, ...FLOATS, ...BOOLS, ...strings("10", "")], ARRAYS],
    "a b": [strings("spaced"), INTS],
    "x-tag": [strings("dash"), INTS],
    "http.method": [strings("GET", "POST"), [int(7), arr(str("GET"))]],
    "http.url": [strings("https://shop.test/", ""), [int(7), arr(str("a"), str("b"))]],
    "http.status_code": [INTS, [dbl(502), str("418"), arr(int(200)), arr(int(200), int(404))]],
    "service.name": [strings("shadow", "edge"), [int(5)]],
    pod: [strings("span-pod"), INTS],
    "k8s.pod.name": [strings("span-pod", "web-0"), INTS],
  },
  resource: {
    region: [strings("eu", "us", "ap"), INTS],
    replicas: [INTS, FLOATS],
    weight: [FLOATS, INTS],
    canary: [BOOLS, strings("true")],
    n: [INTS, FLOATS],
    cluster: [strings("c1", ""), [int(2), bool(true), arr(str("c1"))]],
    namespace: [strings("shop"), [dbl(1.5)]],
    pod: [strings("web-0"), [int(1), ...ARRAYS]],
    "k8s.namespace.name": [strings("shop", "prod"), [int(1)]],
    "k8s.pod.name": [strings("web-0"), [bool(true)]],
    "http.method": [strings("GET"), [int(7)]],
  },
  scope: {
    n: [INTS, strings("not-a-number")],
    stable: [BOOLS, [int(1)]],
    "scope.kind": [strings("nightly"), [int(1)]],
  },
  event: {
    attempt: [INTS, FLOATS],
    why: [strings("timeout", "reset"), [int(1)]],
    final: [BOOLS, INTS],
    n: [INTS, FLOATS],
  },
  link: {
    reason: [strings("replay", "caused"), [int(1)]],
    weight: [FLOATS, INTS],
  },
};

/** Random traces with the vocabulary of the query generator. Same seed, same traces. */
export function randomTraces(random) {
  const attributes = (scope, density) =>
    Object.fromEntries(
      Object.entries(VALUES[scope])
        .filter(() => random() < density)
        .map(([name, [usual, odd]]) => [name, oneOf(random, random() < 0.85 ? usual : odd)]),
    );
  const names = ["GET /cart", "cart.load", "L1", "L2", "chunk", "ping", "pong", "", "edge", "retry"];
  const upTo = (n) => Math.floor(random() * (n + 1));
  const count = 12 + upTo(8);
  const traces = [];
  for (let id = 0; id < count; id++) {
    const services = {};
    for (let i = 0; i <= upTo(2); i++) {
      const name = random() < 0.8 ? { "service.name": str(oneOf(random, ["edge", "cart", "ledger", "web", "late"])) } : random() < 0.5 ? {} : { "service.name": oneOf(random, [int(5), str(""), arr(str("edge")), arr(str("edge"), str("cart")), arr()]) };
      services[`s${i}`] = { ...name, ...attributes("resource", 0.25) };
    }
    const density = random() * 0.35;
    const spans = [];
    const size = 1 + upTo(7);
    for (let n = 1; n <= size; n++) {
      // Mostly a tree. Now and then a second root, an orphan, or its own parent.
      const roll = random();
      const parent = n === 1 ? (roll < 0.85 ? 0 : 90) : roll < 0.85 ? 1 + upTo(n - 2) : roll < 0.92 ? 0 : roll < 0.98 ? 90 + upTo(1) : n;
      const o = {
        svc: oneOf(random, Object.keys(services)),
        kind: oneOf(random, Object.keys(KIND)),
        status: oneOf(random, Object.keys(STATUS)),
        a: attributes("span", density),
      };
      if (o.status === "error" && random() < 0.7) o.msg = oneOf(random, ["timeout", "reset", ""]);
      if (random() < 0.25) {
        o.ev = Array.from({ length: 1 + upTo(2) }, () => [oneOf(random, ["retry", "giveup", "", "lock wait"]), oneOf(random, [0, 1, 30, 50, 500]), attributes("event", 0.5)]);
      }
      if (random() < 0.2) {
        o.ln = Array.from({ length: 1 + upTo(1) }, () => [upTo(count), 1 + upTo(2), attributes("link", 0.5)]);
      }
      const durNs = oneOf(random, [0n, 1n, 1_024n, 1_025n, 5n * MS, 30n * MS, 80n * MS, 120n * MS, 1_000n * MS, 1_500n * MS]);
      spans.push([n, parent, oneOf(random, names), upTo(200), durNs, o]);
    }
    if (random() < 0.3) spans.sort(() => random() - 0.5);
    const trace = { id, services, spans, offsetMs: upTo(38_000) };
    if (random() < 0.3) {
      trace.scope = { name: oneOf(random, ["io.batch", "io.late", ""]), version: oneOf(random, ["", "2.1.0"]), attrs: attributes("scope", 0.6) };
    }
    traces.push(trace);
  }
  return traces;
}

export function buildDataset(baseNs, traces = FIXED_TRACES) {
  const resourceSpans = [];
  for (const t of traces) {
    const bySvc = new Map();
    for (const [n, parent, name, startMs, durNs, o] of t.spans) {
      const start = baseNs + BigInt(t.offsetMs + startMs) * MS;
      const span = {
        traceId: traceId(t.id),
        spanId: spanId(t.id, n),
        name,
        kind: KIND[o.kind || "unspecified"],
        startTimeUnixNano: String(start),
        endTimeUnixNano: String(start + durNs),
        attributes: attrs(o.a),
        status: { code: STATUS[o.status || "unset"], ...(o.msg ? { message: o.msg } : {}) },
      };
      if (parent) span.parentSpanId = spanId(t.id, parent);
      if (o.ev) {
        span.events = o.ev.map(([ename, atMs, ea]) => ({
          name: ename,
          timeUnixNano: String(start + BigInt(atMs) * MS),
          attributes: attrs(ea),
        }));
      }
      if (o.ln) {
        span.links = o.ln.map(([lt, ls, la]) => ({ traceId: traceId(lt), spanId: spanId(lt, ls), attributes: attrs(la) }));
      }
      if (!bySvc.has(o.svc)) bySvc.set(o.svc, []);
      bySvc.get(o.svc).push(span);
    }
    for (const [svc, spans] of bySvc) {
      const scope = t.scope
        ? { name: t.scope.name, version: t.scope.version, attributes: attrs(t.scope.attrs) }
        : {};
      resourceSpans.push({ resource: { attributes: attrs(t.services[svc]) }, scopeSpans: [{ scope, spans }] });
    }
  }
  return { resourceSpans };
}

/** Trace that owns a span ID produced by `spanId`. */
export const traceOfSpan = (id) => traceId(parseInt(id.slice(2, 8), 16));

/** Range queries cover this much time from the start of the data set. */
export const RANGE_MS = 40_000;

/** How many spans start in the first `limitMs` milliseconds. */
export const spansWithin = (traces, limitMs) =>
  traces.flatMap((t) => t.spans.map((span) => t.offsetMs + span[3])).filter((at) => at <= limitMs).length;
