// Asks MoonTraceQL's JavaScript build the same questions as Tempo.
import path from "node:path";
import { pathToFileURL } from "node:url";
import { RANGE_MS } from "./dataset.mjs";
import { normalizeMoonRange, normalizeMoonSearch } from "./compare.mjs";

export const DEFAULT_ENGINE = "_build/js/release/build/web/web.js";

export async function loadMoon(file, tempo) {
  const engine = await import(pathToFileURL(path.resolve(file)).href);
  return (query, mode, step = "10s") => {
    const options =
      mode === "search"
        ? {}
        : { step, start_ns: String(tempo.base), end_ns: String(tempo.base + BigInt(RANGE_MS) * 1_000_000n) };
    const answer = JSON.parse(engine.analyze_with_options_json(tempo.dataset, query, JSON.stringify(options)));
    if (!answer.ok) return { error: `${answer.stage}: ${answer.error}` };
    if (answer.has_lint_errors) {
      const errors = answer.diagnostics.filter((d) => d.severity === "error");
      return { error: errors.map((d) => `${d.code} ${d.message}`).join("; ") };
    }
    switch (answer.result.kind) {
      case "traces":
        return normalizeMoonSearch(answer.result);
      case "range_metrics":
        return normalizeMoonRange(answer.result);
      default:
        return { kind: answer.result.kind };
    }
  };
}
