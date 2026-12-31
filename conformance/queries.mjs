import fs from "node:fs";

/** One query per line. `␤` and `␉` stand for a newline and a tab. */
export function fixedQueries(mode) {
  return fs
    .readFileSync(new URL(`queries/${mode}.txt`, import.meta.url), "utf8")
    .split("\n")
    .filter((line) => line.trim() && !line.startsWith("#"))
    .map((line) => line.replaceAll("␤", "\n").replaceAll("␉", "\t"));
}
