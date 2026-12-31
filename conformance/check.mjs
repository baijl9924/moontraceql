#!/usr/bin/env node
// Asks Tempo v2.9.5 and MoonTraceQL the same queries and fails on any difference.
//
//   node conformance/check.mjs [--joins] [--random N] [--seed S] [--traces T] [--engine FILE]
//
// Without options it runs the fixed queries in `queries/`. `--random N` adds N
// generated searches and N/2 generated metrics queries for that seed. `--joins`
// adds every structural operator between all pairs of span subsets of three traces.
//
// `--traces T` replaces the fixed traces by random ones from seed T. The joins then
// do not apply.
import { parseArgs } from "node:util";
import { optionsFor, sameAnswer, sameVaryingTraces } from "./compare.mjs";
import { randomTraces, spanId } from "./dataset.mjs";
import { Generator, rng } from "./generate.mjs";
import { DEFAULT_ENGINE, loadMoon } from "./moon.mjs";
import { fixedQueries } from "./queries.mjs";
import { Tempo } from "./tempo.mjs";

const { values: args } = parseArgs({
  options: {
    joins: { type: "boolean", default: false },
    random: { type: "string", default: "0" },
    seed: { type: "string", default: "1" },
    traces: { type: "string" },
    engine: { type: "string", default: DEFAULT_ENGINE },
  },
});

/**
 * Whether Tempo may crash on a query: `avg_over_time` cannot be grouped by an
 * attribute that holds an array. The generator avoids this for the fixed traces.
 */
function mayCrash(query, traces) {
  const grouped = query.match(/avg_over_time\(.*?\)\s*by\s*\((.*?)\)/)?.[1];
  if (!grouped) return false;
  const holdsArray = (attributes, key) => attributes?.[key]?.arrayValue !== undefined;
  return grouped.split(",").some((name) => {
    const key = name.trim().replace(/^(span|resource|instrumentation|event|link)?\./, "");
    return traces.some(
      (t) =>
        holdsArray(t.scope?.attrs, key) ||
        Object.values(t.services).some((service) => holdsArray(service, key)) ||
        t.spans.some(({ 5: o }) => holdsArray(o.a, key) || [...(o.ev || []), ...(o.ln || [])].some((row) => holdsArray(row[2], key))),
    );
  });
}

const isEmpty = (answer) => Object.keys(answer.traces ?? answer.series ?? {}).length === 0;

/** The parts of `answer` that `other` lacks: whole traces or series. */
function onlyIn(answer, other) {
  const parts = (a) =>
    a.error
      ? [`error: ${a.error}`]
      : a.kind === "traces"
        ? Object.entries(a.traces).map(([id, sets]) => `${id.slice(-2)} ${JSON.stringify(sets)}`)
        : a.series.map((s) => `${JSON.stringify(s.labels)} ${s.points.map((p) => p[1]).join(" ")}`);
  const theirs = new Set(parts(other));
  const rest = parts(answer).filter((part) => !theirs.has(part));
  return rest.length === 0 ? "nothing" : rest.slice(0, 6).join("\n           ");
}

async function run(name, mode, queries, tempo, moon) {
  const tally = { same: 0, rejected: 0, nonempty: 0, varying: [], crashing: [], different: [] };
  if (args.traces !== undefined) queries = queries.filter((query) => !mayCrash(query, tempo.traces));
  const pending = [...queries];
  const worker = async () => {
    while (pending.length > 0) {
      const query = pending.shift();
      const expected = await tempo.ask(query, mode);
      if (expected.crash) {
        tally.crashing.push({ query, reason: expected.crash });
        continue;
      }
      if (expected.error) tally.rejected++;
      else if (!isEmpty(expected)) tally.nonempty++;
      const options = optionsFor(query, moon);
      const actual = moon(query, mode);
      if (sameAnswer(expected, actual, options)) {
        tally.same++;
        continue;
      }
      // Some of Tempo's answers change from run to run, independently per trace
      // (such as `by()` group order before `coalesce() | sum()` on mixed types).
      // Ours has to match Tempo's observed answers (whole-response or per-trace).
      const samples = [expected];
      let matched = false;
      for (let i = 0; i < 80; i++) {
        samples.push(await tempo.ask(query, mode));
        const varies = samples.some((a) => !sameAnswer(expected, a, options));
        if (
          varies &&
          (samples.some((a) => sameAnswer(a, actual, options)) ||
            sameVaryingTraces(samples, actual, options))
        ) {
          matched = true;
          break;
        }
      }
      if (matched) tally.varying.push(query);
      else tally.different.push({ query, expected, actual });
    }
  };
  await Promise.all(Array.from({ length: 4 }, worker));
  if (tally.different.length > 0) {
    // Ask once more when Tempo is idle
    await new Promise((resolve) => setTimeout(resolve, 5000));
    for (const difference of tally.different.splice(0)) {
      const { query, actual } = difference;
      const again = await tempo.ask(query, mode);
      if (sameAnswer(again, actual, optionsFor(query, moon))) tally.varying.push(query);
      else tally.different.push(difference);
    }
  }
  console.log(
    `${name}: ${queries.length} queries, ${tally.same} identical ` +
      `(${tally.nonempty} with results, ${tally.rejected} rejected by both), ` +
      `${tally.varying.length} where Tempo varies, ` +
      (tally.crashing.length > 0 ? `${tally.crashing.length} that crash Tempo, ` : "") +
      `${tally.different.length} different`,
  );
  for (const { query, reason } of tally.crashing.slice(0, 20)) console.log(`\n  ${query}\n    ${reason}`);
  for (const { query, expected, actual } of tally.different.slice(0, 20)) {
    console.log(`\n  ${query}`);
    console.log(`    only Tempo: ${onlyIn(expected, actual)}`);
    console.log(`    only Moon:  ${onlyIn(actual, expected)}`);
  }
  return tally.different.length;
}

const OPERATORS = [">>", ">", "<<", "<", "~"].flatMap((op) => [op, `!${op}`, `&${op}`]);

function* joinQueries(trace, spans) {
  const selectors = [];
  for (let subset = 1; subset < 1 << spans; subset++) {
    const members = Array.from({ length: spans }, (_, i) => i + 1).filter((n) => subset & (1 << (n - 1)));
    selectors.push(`{ ${members.map((n) => `span:id = "${spanId(trace, n)}"`).join(" || ")} }`);
  }
  for (const op of OPERATORS) for (const a of selectors) for (const b of selectors) yield `${a} ${op} ${b}`;
}

const tempo = await Tempo.start(args.traces === undefined ? undefined : randomTraces(rng(Number(args.traces))));
let differences = 0;
try {
  const moon = await loadMoon(args.engine, tempo);
  differences += await run("search, fixed", "search", fixedQueries("search"), tempo, moon);
  differences += await run("metrics, fixed", "metrics", fixedQueries("metrics"), tempo, moon);
  if (args.joins && args.traces === undefined) {
    for (const [trace, spans] of [[1, 5], [8, 5], [10, 5]]) {
      differences += await run(`joins, trace ${trace}`, "search", [...joinQueries(trace, spans)], tempo, moon);
    }
  }
  const count = Number(args.random);
  if (count > 0) {
    const generator = new Generator(Number(args.seed));
    const searches = Array.from({ length: count }, () => generator.search());
    const metrics = Array.from({ length: Math.ceil(count / 2) }, () => generator.metrics());
    differences += await run(`search, random (seed ${args.seed})`, "search", searches, tempo, moon);
    differences += await run(`metrics, random (seed ${args.seed})`, "metrics", metrics, tempo, moon);
  }
} finally {
  tempo.stop();
}
process.exit(differences === 0 ? 0 : 1);
