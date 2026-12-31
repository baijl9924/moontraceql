# Compatibility with Tempo v2.9.5

The goal is the whole TraceQL language of Grafana Tempo v2.9.5. Whatever that release
accepts is accepted here, whatever it rejects is rejected, and the answers are equal:
the same traces, spans, groups and group attributes for a search, and the same series,
labels, timestamps and values for a metrics query over time.

There are no known differences.

## Clause by clause

The points where an implementation easily goes its own way, with one query each. All of
them are among the [fixed queries](./conformance/queries) that CI asks both Tempo and
MoonTraceQL on every push.

| Subject | Example | Answer of both |
| :--- | :--- | :--- |
| Spanset `&&` | `{ .n >= 2 } && { .db = "redis" }` | The spans of both sides, for traces where both sides match |
| Structural operators | `{ … } &>> { … }` | All 15 agree for every pair of selections in three trees, including the spans that Tempo leaves out of `&>>` and `&<<` |
| Orphans | `{ name = "relay.orphan" } > { name = "relay.orphan.child" }` | Nothing: spans that do not hang from a root have no place in the tree |
| Minus and power | `{ -2 ^ 2 = -4 }` | True: the power binds tighter |
| Characters in names | `{ .a+1 = 7 }` | Compares the attribute `a+1`; `.a + 1` is a sum |
| Slashes in names | `{ resource.app.kubernetes.io/name = "edge-app" }` | Works without quotes |
| Chained comparison | `{ nil != .n = false }` | Evaluated from left to right |
| Scalar filter on text | `{} \| max(name) = "foo"` | Syntax error |
| Line breaks | `{ span.sql =~ "INSERT.*ledger" }` | `.` also matches a line break |
| Empty status message | `{ statusMessage = "" }` | Spans without a message |
| Several events | `{ event:name != "retry" }` | One other event is enough; so is having none |
| Missing attributes | `{ .nosuch \|\| true }` | Nothing |
| Fetching | `{ !(status = ok) }` | Nothing: the spans with `status = ok` are loaded first and then dropped |
| `select()` first | `{} \| select(name) \| max(.n) > 0` | Nothing, because `.n` was not loaded before `select()`. `count() > 0` works |
| Arrays | `{} \| max(.nums) != 5` | An array as a whole differs from every number |
| Histograms, quantiles | `{} \| quantile_over_time(duration, .5)` | Estimated from powers of two, in seconds |
| Integer powers | `{ 2 ^ 3 = 9 }` | True: the operands are swapped. `2.0 ^ 3` is 8 |
| Average of negative integers | `{ .n < 0 } \| avg(.n) < 0` | Nothing: the average comes out near 1.8 × 10¹⁹ |
| Division by zero | `{ .n = 1 / 0 }` | Rejected. Where the divisor is an attribute, Tempo crashes and MoonTraceQL reports an error |
| Unsupported fields | `{ parent.name = "edge" }`, `{} \| count() + count() = 2` | Rejected; the extended dialect evaluates them |
| The same in metrics | `{} \| rate() by (childCount)` | Accepted, without a value |

Some of these answers are defects in Tempo. We reproduce them because the point of the
default dialect is to tell what Tempo will say, and `lint` warns about them. The
[extended dialect](./README.md#extended-dialect) has the literal answers: 8 for `2 ^ 3`,
and all spans whose status is not `ok`.

## How it is checked

CI downloads the official release binary, checks its SHA-256, and compares

- over 1,600 fixed queries, which cover the language and grow with every new finding;
- 43,245 structural joins: all 15 operators between all pairs of non-empty selections in
  three trees of five spans;
- 3,000 generated queries on the same 13 traces;
- the fixed queries and 1,500 generated ones on random traces.

One difference fails the build. Anyone can repeat this with other seeds, both for the
queries and for the traces:

```bash
moon build --target js --release --strip web
node conformance/check.mjs --random 20000 --seed 7 --traces 7
```

[conformance/README.md](./conformance/README.md) says what counts as the same answer,
which few queries Tempo itself answers differently each time, and what is not compared.

## Not part of the language

Tempo's HTTP API, storage, ingestion and sampling of traces are outside the project.
MoonTraceQL evaluates a query over the traces that it was given, each taken as complete.
Very large queries are refused, see [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md).
