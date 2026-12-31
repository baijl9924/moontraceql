// Seeded random TraceQL generator. Same seed, same queries.
//
// Three inputs are never generated because they take the Tempo v2.9.5 process down
// instead of returning an answer: integer division or modulo by a span value that
// may be zero, integer powers with a huge left operand, and `avg_over_time` grouped
// by an attribute that holds arrays.

export function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const INT_ATTRS = [".n", "span.n", ".lvl", "span.code", ".code", "resource.replicas", ".replicas", "span.idx", "span.http.status_code", ".http.status_code", "instrumentation.n"];
const FLOAT_ATTRS = [".mix", "span.neg", ".f", "span.f", "resource.weight", ".weight", "span.cost"];
const STR_ATTRS = [".db", "span.db", ".region", "resource.region", "resource.service.name", ".service.name", "span.route", ".model", "span.model", "span.http.method", ".http.method", "resource.k8s.namespace.name", ".k8s.pod.name", "instrumentation.scope.kind", '."a b"', "span.x-tag", ".cluster", "resource.cluster", ".namespace", ".pod", "resource.k8s.pod.name", ".k8s.namespace.name", "span.http.url", "span.pod", "resource.http.method"];
const BOOL_ATTRS = [".ok", "span.ok", "instrumentation.stable", "resource.canary", ".canary"];
const ARRAY_ATTRS = [".tags", "span.nums", ".flags", "span.weights"];
const ODD_ATTRS = [".nosuch", "span.nosuch", ".mixed", "resource.nosuch", ".sql"];
// Only metrics functions accept these
const PARENT_ATTRS = ["childCount", "parent", "parent.n", "parent..n", "parent.name", "parent.span:status", "parent.span.n", "parent.service.name"];
const EVENT_ATTRS = ["event.attempt", "event.why", "event.final", "link.reason", "link.weight"];
const STR_INTRINSICS = ["name", "span:name", "statusMessage", "rootName", "trace:rootName", "rootServiceName", "instrumentation:name", "instrumentation:version"];
const NUM_INTRINSICS = ["duration", "span:duration", "traceDuration", "trace:duration", "nestedSetLeft", "nestedSetRight", "nestedSetParent"];
const ROW_INTRINSICS = ["event:name", "event:timeSinceStart"];
const ID_INTRINSICS = ["span:id", "span:parentID", "trace:id", "link:traceID", "link:spanID"];
const STRINGS = ["edge", "cart", "ledger", "eu", "us", "redis", "postgres", "GET /cart", "cart.load", "L1", "L2", "chunk", "", "timeout", "retry", "io.batch", "GET", "POST", "prod", "m-1", "hot", "shop", "c1", "web-0", "late", "lost"];
const PATTERNS = ["e.*", ".*", "", "L[0-2]", "cart|edge", "(?i)CART.*", "[a-z.]+", ".*e.*", "p[io]ng", "GET.*", "re.*", ".+"];

export class Generator {
  constructor(seed) {
    this.random = rng(seed);
  }

  pick(items) {
    return items[Math.floor(this.random() * items.length)];
  }

  chance(p) {
    return this.random() < p;
  }

  int() {
    return this.pick(["0", "1", "2", "3", "4", "5", "9", "10", "30", "200", "404", "502", "-1", "-3"]);
  }

  float() {
    return this.pick(["0.0", "0.5", "-2.5", "1.5", "2.0", "2.5", "3.75", "10.0", "-2.0", ".25"]);
  }

  duration() {
    return this.pick(["0s", "1ns", "5ms", "30ms", "80ms", "120ms", "1s", "1.5s", "2m", "1h30m", "1d"]);
  }

  string() {
    return JSON.stringify(this.pick(STRINGS));
  }

  literal(kind) {
    switch (kind) {
      case "int": return this.int();
      case "float": return this.float();
      case "duration": return this.duration();
      case "string": return this.string();
      case "bool": return this.pick(["true", "false"]);
      case "status": return this.pick(["ok", "error", "unset"]);
      case "kind": return this.pick(["server", "client", "internal", "producer", "consumer", "unspecified"]);
      default: throw new Error(kind);
    }
  }

  anyAttr() {
    return this.pick(this.pick([INT_ATTRS, INT_ATTRS, FLOAT_ATTRS, STR_ATTRS, BOOL_ATTRS, ARRAY_ATTRS, ODD_ATTRS, EVENT_ATTRS]));
  }

  field() {
    return this.chance(0.6) ? this.anyAttr() : this.pick([...STR_INTRINSICS, ...NUM_INTRINSICS, ...ROW_INTRINSICS, "status", "kind"]);
  }

  /** A numeric expression. Integer divisors are non-zero constants. */
  numeric(depth) {
    if (depth <= 0 || this.chance(0.4)) {
      return this.pick([
        () => this.pick(INT_ATTRS),
        () => this.pick(INT_ATTRS),
        () => this.pick(FLOAT_ATTRS),
        () => this.pick(NUM_INTRINSICS),
        () => this.int(),
        () => this.float(),
        () => this.duration(),
        () => this.pick(["event.attempt", "event:timeSinceStart", ".nosuch"]),
      ])();
    }
    const op = this.pick(["+", "-", "*", "/", "%", "^", "+", "*"]);
    if (op === "/" || op === "%") return `(${this.numeric(depth - 1)} ${op} ${this.pick(["2", "3", "7", "-2", "2.5", "0.0", "1.5"])})`;
    if (op === "^") return `(${this.pick([".n", "span.lvl", ".f", "2", "3", "1.5"])} ^ ${this.pick(["2", "3", "0", "1", ".lvl", "0.5", "2.0", "-1"])})`;
    return `(${this.numeric(depth - 1)} ${op} ${this.numeric(depth - 1)})`;
  }

  comparison(depth) {
    const cmp = () => this.pick(["=", "!=", "<", "<=", ">", ">="]);
    const eq = () => this.pick(["=", "!="]);
    return this.pick([
      () => `${this.pick(INT_ATTRS)} ${cmp()} ${this.int()}`,
      () => `${this.pick(INT_ATTRS)} ${cmp()} ${this.int()}`,
      () => `${this.pick(FLOAT_ATTRS)} ${cmp()} ${this.float()}`,
      () => `${this.pick(STR_ATTRS)} ${cmp()} ${this.string()}`,
      () => `${this.pick(STR_ATTRS)} ${eq()} ${this.string()}`,
      () => `${this.pick(BOOL_ATTRS)} ${eq()} ${this.literal("bool")}`,
      () => `${this.pick(STR_ATTRS)} ${this.pick(["=~", "!~"])} ${JSON.stringify(this.pick(PATTERNS))}`,
      () => `${this.pick(STR_INTRINSICS)} ${this.pick(["=~", "!~"])} ${JSON.stringify(this.pick(PATTERNS))}`,
      () => `${this.pick(STR_INTRINSICS)} ${cmp()} ${this.string()}`,
      () => `${this.pick(["duration", "span:duration", "traceDuration"])} ${cmp()} ${this.pick([this.duration(), this.int(), this.float()])}`,
      () => `${this.pick(["nestedSetLeft", "nestedSetRight", "nestedSetParent"])} ${cmp()} ${this.int()}`,
      () => `status ${eq()} ${this.literal("status")}`,
      () => `kind ${eq()} ${this.literal("kind")}`,
      () => `event:name ${this.pick(["=", "!=", "=~", "!~"])} ${this.string()}`,
      () => `event:timeSinceStart ${cmp()} ${this.duration()}`,
      () => `${this.pick(["event.attempt"])} ${cmp()} ${this.int()}`,
      () => `${this.pick(["event.why", "link.reason"])} ${eq()} ${this.pick(['"timeout"', '"replay"', '"reset"'])}`,
      () => `${this.field()} != nil`,
      () => `nil != ${this.anyAttr()}`,
      () => `${this.pick(ARRAY_ATTRS)} ${eq()} ${this.pick(['"hot"', '"tool"', "1", "5", "true", "2.5"])}`,
      () => `${this.anyAttr()} ${eq()} ${this.literal(this.pick(["int", "float", "string", "bool", "duration", "status"]))}`,
      () => `${this.anyAttr()} ${cmp()} ${this.literal(this.pick(["int", "float", "string", "duration"]))}`,
      () => `${this.literal(this.pick(["int", "string", "float"]))} ${cmp()} ${this.anyAttr()}`,
      () => `${this.pick(ID_INTRINSICS)} ${this.pick(["=", "!=", "=~"])} ${this.pick(['"b200000100000001"', '"a1000000000000000000000000000001"', '".*1"', '""', '"0000000000000000"'])}`,
      () => `${this.field()} ${cmp()} ${this.field()}`,
      () => `${this.numeric(depth)} ${cmp()} ${this.numeric(depth)}`,
      () => `${this.numeric(depth)} ${cmp()} ${this.pick([this.int(), this.float(), this.duration()])}`,
    ])();
  }

  boolean(depth) {
    if (depth <= 0) return this.comparison(1);
    return this.pick([
      () => this.comparison(1),
      () => this.comparison(1),
      () => this.comparison(2),
      () => `${this.boolean(depth - 1)} && ${this.boolean(depth - 1)}`,
      () => `${this.boolean(depth - 1)} || ${this.boolean(depth - 1)}`,
      () => this.repeated(),
      () => `(${this.boolean(depth - 1)})`,
      () => `!(${this.boolean(depth - 1)})`,
      () => this.pick(BOOL_ATTRS),
      () => `!${this.pick(BOOL_ATTRS)}`,
      () => this.literal("bool"),
      () => `(${this.boolean(depth - 1)}) ${this.pick(["=", "!="])} ${this.pick([this.literal("bool"), this.pick(BOOL_ATTRS)])}`,
    ])();
  }

  /** Two conditions on one field, such as a range. */
  repeated() {
    const [field, kind] = this.pick([
      [this.pick(INT_ATTRS), "int"],
      [this.pick(FLOAT_ATTRS), "float"],
      [this.pick(STR_ATTRS), "string"],
      [this.pick(STR_INTRINSICS), "string"],
      [this.pick(["duration", "traceDuration", "event:timeSinceStart"]), "duration"],
      [this.pick(["nestedSetLeft", "nestedSetRight", "nestedSetParent", "event.attempt"]), "int"],
      ["event:name", "string"],
      ["kind", "kind"],
      ["status", "status"],
    ]);
    const test = () => {
      const op = this.pick(kind === "kind" || kind === "status" ? ["=", "!="] : ["=", "!=", "<", "<=", ">", ">="]);
      const text = `${field} ${op} ${this.literal(kind)}`;
      return this.chance(0.4) ? `!(${text})` : text;
    };
    return `${test()} ${this.pick(["&&", "&&", "||"])} ${test()}`;
  }

  selector() {
    if (this.chance(0.12)) return "{}";
    return `{ ${this.boolean(this.pick([0, 0, 1, 1, 2]))} }`;
  }

  spansetOp() {
    return this.pick([">>", ">", "<<", "<", "~", "!>>", "!>", "!<<", "!<", "!~", "&>>", "&>", "&<<", "&<", "&~", "&&", "||", "&&", "||"]);
  }

  spanset(depth) {
    if (depth <= 0 || this.chance(0.45)) return this.selector();
    const body = `${this.spanset(depth - 1)} ${this.spansetOp()} ${this.spanset(depth - 1)}`;
    return this.chance(0.3) ? `(${body})` : body;
  }

  aggregate() {
    if (this.chance(0.3)) return "count()";
    const arg = this.pick([
      () => this.pick(["duration", ".n", ".f", "span.code", "nestedSetLeft", "traceDuration", "event.attempt"]),
      () => this.pick(["duration", ".n", ".f", ".mixed", "resource.weight", ...ARRAY_ATTRS]),
      () => this.numeric(1),
    ])();
    return `${this.pick(["min", "max", "sum", "avg"])}(${arg})`;
  }

  scalarFilter() {
    const cmp = this.pick(["=", "!=", "<", "<=", ">", ">="]);
    return `${this.aggregate()} ${cmp} ${this.pick([this.int(), this.int(), this.float(), this.duration()])}`;
  }

  stage() {
    return this.pick([
      () => this.scalarFilter(),
      () => this.scalarFilter(),
      () => this.spanset(1),
      () => `by(${this.pick([this.field(), this.numeric(1), this.comparison(1)])})`,
      () => `by(${this.field()})`,
      () => "coalesce()",
      () => `select(${this.field()}${this.chance(0.4) ? `, ${this.field()}` : ""})`,
    ])();
  }

  stages(max) {
    const out = [];
    while (out.length < max && this.chance(0.45)) out.push(this.stage());
    return out;
  }

  /** A search query. */
  search() {
    if (this.chance(0.08)) {
      const operand = () => `(${[this.spanset(1), ...this.stages(2)].join(" | ")})`;
      const first = `(${this.spanset(1)} | ${this.stage()})`;
      return `${first} ${this.spansetOp()} ${operand()}`;
    }
    const start = this.chance(0.08)
      ? this.pick([() => this.scalarFilter(), () => `by(${this.field()})`, () => `select(${this.field()})`])()
      : this.spanset(this.pick([0, 0, 1, 1, 2]));
    return [start, ...this.stages(3)].join(" | ");
  }

  metricsStage() {
    const value = () => this.pick(["duration", "duration", ".n", "span.n", ".f", "span.code", "traceDuration", "nestedSetLeft", "event:timeSinceStart", ".mixed", ".nosuch", "resource.weight", "name", ...(this.chance(0.1) ? PARENT_ATTRS : [])]);
    const groups = this.chance(0.55) ? Array.from({ length: this.pick([1, 1, 2, 3]) }, () => (this.chance(0.05) ? this.pick(PARENT_ATTRS) : this.field())) : [];
    const list = (fields) => (fields.length ? ` by (${fields.join(", ")})` : "");
    const by = list(groups);
    const scalarBy = list(groups.filter((f) => !ARRAY_ATTRS.includes(f) && !f.endsWith("http.url")));
    return this.pick([
      () => `avg_over_time(${value()})${scalarBy}`,
      () => `compare({ ${this.boolean(1)} }${this.pick(["", "", ", 1", ", 3"])})`,
      () => `rate()${by}`,
      () => `count_over_time()${by}`,
      () => `${this.pick(["min", "max", "sum"])}_over_time(${value()})${by}`,
      () => `histogram_over_time(${value()})${by}`,
      () => `quantile_over_time(${value()}, ${this.pick([".5", ".9", ".5, .9, .99", "0, 1", ".25"])})${by}`,
    ])();
  }

  /** A metrics query. `topk`/`bottomk` appear unless `ranked` is false. */
  metrics() {
    const start = this.spanset(this.pick([0, 0, 0, 1]));
    const parts = [start, ...this.stages(1), this.metricsStage()];
    if (this.chance(0.15)) parts.push(`${this.pick(["topk", "bottomk"])}(${this.pick(["1", "2", "5"])})`);
    return parts.join(" | ");
  }
}
