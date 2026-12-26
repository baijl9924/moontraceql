# MoonTraceQL (`baijl9924/moontraceql`)

**纯 MoonBit 实现的 OpenTelemetry TraceQL v2 分布式链路查询引擎、静态语义检查器、ReDoS-proof NFA 正则引擎、OTLP/JSON 解析器、关键路径分析与 CLI 工具。**

**Pure-MoonBit OpenTelemetry TraceQL v2 query engine, static linter, formatter, linear-time Thompson NFA regex engine, OTLP/JSON trace store, critical-path analyzer, and CLI — zero external dependencies, compiling cleanly to WasmGC, Wasm, JavaScript, and Native.**

---

## 为什么做 MoonTraceQL？ / Why MoonTraceQL?

在云原生可观测性三支柱（Metrics / Logs / Traces）以及 **AI Agent 可观测性（OpenTelemetry GenAI 语义规范）** 场景中，OpenTelemetry SDK 负责产出 OTLP 链路数据，而 **Grafana Tempo TraceQL** 是查询和分析分布式调用树与 Agent 工具调用链的事实标准语言。

MoonTraceQL 补齐了 MoonBit 可观测性生态中 **Traces（TraceQL）** 的关键拼图：

- **零外部依赖（Zero Dependencies）**：100% 纯 MoonBit 实现（仅依赖 `moonbitlang/core`），无任何 C FFI 或外部运行时依赖，一键编译至 **WasmGC / Wasm / JS / Native**。
- **完整 TraceQL v2 引擎**：支持 18 个内置 Intrinsic、6 种属性作用域（`.` / `span.` / `resource.` / `event.` / `link.` / `instrumentation.`）、`parent.*` 父节点属性、10 种结构化算子（`>>`、`>`、`<<`、`<`、`~` 及取反 `!>>`、`!>`、`!<<`、`!<`、`!~`）、聚合管道（`count`/`avg`/`min`/`max`/`sum`/`by`/`coalesce`/`select`）以及全部 8 个 TraceQL Metrics 算子（`rate`/`count_over_time`/`avg_over_time`/`min_over_time`/`max_over_time`/`sum_over_time`/`quantile_over_time`/`histogram_over_time`）。
- **O(1) 欧拉序树索引**：基于 DFS Euler Tour 预计算 `nestedSetLeft` / `nestedSetRight` 区间，祖先/后代结构连接无需反复遍历整棵树。
- **线性时间 Thompson NFA 正则引擎**：内置无回溯 `O(n·m)` 正则虚拟机，彻底杜绝 `=~` / `!~` 查询中的 ReDoS 攻击风险。
- **静态语义分析与性能 Linter**：在查询执行前捕获类型不匹配、非法正则、非法分位数（`E001–E006`），并给出 Grafana Tempo 风格的性能优化建议（如 `.service.name` 建议显式改为 `resource.service.name`、`W001–W006`、`H001`）。
- **关键路径分析 & 终端 ASCII 瀑布图**：内置分布式链路 Critical-Path 瓶颈分析与终端 Gantt Waterfall 渲染，一眼定位延迟根因。

---

## 架构概览 / Architecture

```mermaid
flowchart LR
  OTLP["OTLP/JSON Traces"] --> Model["model\nTraceStore + Euler-Tour Index"]
  Query["TraceQL v2 Query"] --> Lexer["lexer\nSource-Spanned Tokens"]
  Lexer --> Parser["parser\nPratt Parser + Caret Diagnostics"]
  Parser --> AST["ast\nAST + Canonical Formatter"]
  AST --> Linter["linter\nType Checker & Perf Lints"]
  AST --> Engine["engine\nSpanset Evaluator & Metrics"]
  Regex["regex\nLinear-Time Thompson NFA"] --> Engine
  Regex --> Linter
  Model --> Engine
  Engine --> Diag["diagnostics\nCritical Path & ASCII Waterfall"]
  Diag --> CLI["cmd/main\nInteractive CLI & Demo"]
```

| Package | Responsibility / 职责 |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` 数据模型、欧拉序树索引、标准 OTLP/JSON (`ExportTraceServiceRequest`) 解码器 |
| `regex` | 零依赖线性时间 Thompson NFA / PikeVM 正则引擎（防 ReDoS，支持字符类、量词、分组、`(?i)`、UTF-8） |
| `lexer` | TraceQL v2 词法分析器，带精确行列 `SourceSpan`、复合时长（`1m30s` / `250µs`）、注释与诊断格式化 |
| `ast` | 完整 TraceQL v2 抽象语法树与无损规范化格式化器 (`format_query`) |
| `parser` | 递归下降 + Pratt 优先级解析器，输出带 `^~~~` 下划线定位的语法错误诊断 |
| `linter` | 静态类型检查、正则预编译校验与 Tempo 风格查询性能 Linter (`E001–E006`, `W001–W006`, `H001`) |
| `engine` | Spanset 求值、结构化连接、Pipeline 聚合、TraceQL Metrics（含 P50/P95/P99 分位与直方图）、Critical-Path 与 ASCII 瀑布图 |
| `cmd/main` | 跨平台 CLI 工具（`demo` / `query` / `lint` / `fmt` / `waterfall`） |

---

## 快速开始 / Quick Start

### 1. 运行内置演示（微服务链路 + AI Agent MCP 工具调用链）

```bash
# 运行完整端到端演示（9 个场景：结构化查询、AI Agent 审计、Metrics、Linter、关键路径、瀑布图）
moon run cmd/main -- demo

# 执行任意 TraceQL 查询
moon run cmd/main -- query '{ resource.service.name = "agent-orchestrator" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ "^sql_.*" && status = error } | select(resource.service.name, span.gen_ai.tool.name, statusMessage)'

# 静态检查与性能优化建议
moon run cmd/main -- lint '{ .service.name =~ ".*" } >> {} >> { duration > "slow" }'

# 规范化格式化 TraceQL 查询
moon run cmd/main -- fmt '{resource.service.name="api"&&duration>100ms}>>{status=error}|count()>=1'

# 查看单条链路的关键路径瓶颈分析与 ASCII 瀑布图
moon run cmd/main -- waterfall tr-checkout-502
```

### 2. 运行全部多目标测试 / Run All Tests

```bash
moon check --deny-warn
moon test --target all
```

### 3. 在 MoonBit 项目中作为库使用 / Library Usage

> Executable doc-tests are also verified automatically via `moon test` in [README.mbt.md](./README.mbt.md).

```moonbit
test "query microservices and AI agent OTLP traces with TraceQL v2" {
  // 1. Parse an OpenTelemetry OTLP/JSON payload into an indexed TraceStore
  let store = @moontraceql.parse_otlp_json(@moontraceql.sample_otlp_dataset())
  assert_eq(store.trace_count(), 3)

  // 2. Run a structural descendant TraceQL query across API Gateway -> Postgres
  let res = @moontraceql.execute(
    store,
    "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && status = error } | select(resource.service.name, name, duration)",
  )
  match res {
    TraceResults(traces) => {
      assert_eq(traces.length(), 1)
      assert_eq(traces[0].trace_id, "tr-checkout-502")
    }
    _ => fail("expected trace results")
  }

  // 3. Run a TraceQL Metrics P95 latency query grouped by service
  let metrics = @moontraceql.execute(
    store,
    "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
  )
  match metrics {
    MetricResults(m) => assert_eq(m.series.length(), 6)
    _ => fail("expected metric results")
  }

  // 4. Static lint & canonical formatting
  let formatted = @moontraceql.format_query(
    "{resource.service.name=\"api\"}>>{status=error}|count()>=1",
  )
  assert_eq(
    formatted,
    "{ resource.service.name = \"api\" } >> { status = error } | count() >= 1",
  )
  let diags = @moontraceql.lint_query("{ .service.name =~ \".*\" }")
  assert_eq(diags.length(), 2)
}
```

---

## 示例输出 / Sample CLI Output

```text
--- 2. AI Agent GenAI Guardrail Query (High-token agent calling failing sql_* MCP tool) ---
Query: { resource.service.name = "agent-orchestrator" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ "^sql_.*" && status = error } | select(resource.service.name, span.gen_ai.tool.name, statusMessage)
Matched 1 trace(s):
  [1] trace=tr-agent-guardrail root=agent-orchestrator:agent.plan_and_execute total=1.45s matched_spans=2
      - span=ag-root (agent-orchestrator:agent.plan_and_execute) dur=1.45s status=ok | resource.service.name=agent-orchestrator, span.gen_ai.tool.name=nil, statusMessage=nil
      - span=ag-tool-1 (mcp-sql-server:mcp.tool.call) dur=320ms status=error | resource.service.name=mcp-sql-server, span.gen_ai.tool.name=sql_readonly_query, statusMessage=permission denied on table payroll

--- 9. Critical-Path Bottleneck Analysis & ASCII Waterfall ---
Critical Path for trace tr-checkout-502 (total 620ms):
  Service Bottleneck Breakdown:
    - postgres-ledger: 440ms (71%) [##################]
    - payment-svc: 85ms (13.7%) [###]
    - api-gateway: 50ms (8.1%) [##]
    - auth-svc: 45ms (7.3%) [##]

Trace tr-checkout-502 | Root: api-gateway:POST /api/v2/checkout | Total: 620ms | Spans: 4
Service / Span                     |  Duration | 0ms               310ms        620ms
--------------------------------------------------------------------------------------
 !api-gateway:POST /api/v2/chec... |     620ms | ====================================
  |- auth-svc:jwt.verify           |      45ms | ====................................
*!|- payment-svc:payment.charge    |     525ms | ...================================.
*!  |- postgres-ledger:SELECT l... |     440ms | .....===========================....
Legend: [*] matched  [!] error  [===] critical path  [---] non-critical
```

---

## TraceQL 特性支持矩阵 / Feature Matrix

| Category | Supported Features |
| :--- | :--- |
| **Intrinsics (18)** | `duration`, `name`, `status`, `statusMessage`, `kind`, `rootName`, `rootServiceName`, `traceDuration`, `nestedSetLeft`, `nestedSetRight`, `childCount`, `parent`, `event:name`, `event:timeSinceStart`, `link:traceID`, `link:spanID`, `instrumentation:name`, `instrumentation:version` |
| **Attribute Scopes (6 + Parent)** | `.unscoped`, `span.*`, `resource.*`, `event.*`, `link.*`, `instrumentation.*`, `parent.*` (incl. quoted keys like `span."custom-key"`) |
| **Structural Operators (12)** | `>>` (descendant), `>` (child), `<<` (ancestor), `<` (parent), `~` (sibling), `!>>`, `!>`, `!<<`, `!<`, `!~`, `&&` (union), `\|\|` (or) |
| **Field Operators** | `&&`, `\|\|`, `!`, `=`, `!=`, `=~`, `!~`, `<`, `<=`, `>`, `>=`, `+`, `-`, `*`, `/`, `%`, `^`, unary `-` |
| **Pipeline Stages** | `select(...)`, `by(...)`, `coalesce()`, `count()`, `avg(...)`, `min(...)`, `max(...)`, `sum(...)` |
| **TraceQL Metrics (8)** | `rate()`, `count_over_time()`, `avg_over_time()`, `min_over_time()`, `max_over_time()`, `sum_over_time()`, `quantile_over_time(attr, p)`, `histogram_over_time(attr)` with `by (...)` |
| **Static Linter Rules (13)** | `E001–E006` (invalid regex, type mismatch, quantile bounds, post-metrics stage, non-numeric aggregate), `W001–W006` (empty spanset, unscoped attribute with OTel scope suggestions, literal/wildcard regex, duplicate select, chained `>>`), `H001` |
| **Diagnostics & I/O** | OTLP/JSON (`ExportTraceServiceRequest` + legacy `instrumentationLibrarySpans` + flat JSON), Critical-Path Analyzer, ASCII Gantt Waterfall |

---

## 示例文件 / Examples

- [examples/microservices_and_agent_otlp.json](./examples/microservices_and_agent_otlp.json) — Sample OpenTelemetry OTLP/JSON trace payload
- [examples/queries.traceql](./examples/queries.traceql) — Curated TraceQL v2 query cookbook

---

## 开源协议与声明 / License

Licensed under the **Apache License 2.0** — see [LICENSE](./LICENSE). Clean-room original MoonBit implementation designed around the public [OpenTelemetry OTLP](https://opentelemetry.io/docs/specs/otlp/) and [Grafana Tempo TraceQL](https://grafana.com/docs/tempo/latest/traceql/) specifications.
