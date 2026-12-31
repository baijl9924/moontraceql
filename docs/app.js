import * as engine from "./moontraceql_engine.js";

const I18N = {
  en: {
    subtitle: "Pure-MoonBit OpenTelemetry TraceQL Engine (Client-Side JS Build)",
    engineReady: "MoonBit JS Engine Ready",
    heroTitle: "Interactive TraceQL Playground",
    heroDesc:
      "Run TraceQL on your own traces and get the answer Grafana Tempo v2.9.5 would give, with warnings about queries that Tempo reads differently than they look. Waterfall, critical path and trace diff included. Everything runs in this page; no trace leaves your browser.",
    kpiTraces: "Traces",
    kpiSpans: "Spans",
    kpiServices: "Services",
    kpiErrors: "Error Spans",
    kpiLatency: "Eval / Total",
    queryHeading: "TraceQL Query & Presets",
    staleBadge: "Edited · press Run",
    btnShare: "Share URL",
    copied: "Copied",
    copyFailed: "Copy failed",
    btnFormat: "Format",
    btnRun: "Run Query",
    btnOpenWaterfall: "Open Waterfall",
    queryLabel: "TraceQL Expression",
    queryHint:
      "Press Ctrl/Cmd + Enter to run. The Tempo dialect accepts, rejects and answers queries as Tempo v2.9.5 does. The extended dialect evaluates every span literally and adds parent.*, childCount and arithmetic between aggregates.",
    dialectLabel: "Dialect",
    literalNote: (tempo, literal) =>
      `Read literally, this query matches ${literal} span(s); Tempo v2.9.5 returns ${tempo}. The warnings below say why.`,
    tabResults: "Results & Linter",
    tabWaterfall: "Waterfall & Critical Path",
    tabDiff: "Trace Latency Diff",
    tabData: "Trace Data & NFA Lab",
    lintHeading: "Static Linter Diagnostics",
    outputHeading: "Query Output",
    selectTrace: "Inspect Trace",
    legendCrit: "Critical path",
    legendMatch: "Query matched",
    legendErr: "Error span",
    cpHeading: "Critical-Path Bottleneck Breakdown",
    crossLinksHeading: "Cross-Trace Span Links",
    linkOutgoing: "Outgoing",
    linkIncoming: "Incoming",
    linkExternal: "External (not loaded)",
    linkJumpPrefix: "Jump -> ",
    timelineHeading: "Interactive Span Timeline",
    timelineHint:
      "Select any span row to inspect its OpenTelemetry attributes, events, links, and Euler-tour coordinates.",
    inspectorHeading: "Span Inspector",
    diffBase: "Baseline Trace",
    diffCand: "Candidate Trace",
    diffPresetCheckout: "Checkout 200 vs 502",
    diffPresetAgent: "Agent Fast vs High-Fanout",
    btnCompare: "Compare",
    dataHeading: "Custom OTLP / Jaeger / Zipkin Trace Data",
    btnUpload: "Upload File",
    btnSampleOtlp: "OTLP NDJSON",
    btnSampleJaeger: "Jaeger JSON",
    btnSampleZipkin: "Zipkin v2",
    otlpHint:
      "Auto-detects OpenTelemetry OTLP/JSON (resourceSpans, flat spans, batch arrays, Collector NDJSON), Jaeger JSON (data[]), and Zipkin v2 JSON span arrays. Everything stays local in your browser.",
    strictIds: "Strict 32/16-hex IDs",
    btnApplyData: "Parse & Re-Index Store",
    redosHeading: "Thompson NFA Regex Scaling Lab",
    redosBadge: "Bounded NFA",
    redosDesc:
      "Classic Cox pathological regex (a?){n}a{n} matched against a^n and rejected on a^(n-1)b. Backtracking engines slow exponentially near n=25; MoonTraceQL executes without exponential backtracking inside a bounded Thompson NFA VM.",
    redosParam: "Repetition size n",
    btnRunOnce: "Run n",
    btnRunSweep: "Sweep n=10..35",
    footerNote:
      "MoonTraceQL (Apache-2.0) compiles pure MoonBit source directly to browser ESM via moon build --target js --release --strip web.",
    langSwitch: "中文",
    notExecuted: "Not executed",
    lintNotRun: "Static lint was not executed because query parsing failed.",
    outputNotRun: "Execution did not run due to the error above.",
    emptyQueryErr: "Query expression cannot be empty.",
    lintPassed: "Static check passed: 0 errors, 0 warnings.",
    lintBlockedBadge: "Blocked by lint errors",
    lintBlockedBody:
      "Execution halted due to static linter errors above. Fix the expression and re-run.",
    noMatches: "No traces matched this query.",
    diagUnit: (n) => `${n} diagnostic${n === 1 ? "" : "s"}`,
    matchedMeta: (count, evalMs, totalMs) =>
      `${count} trace(s) matched · eval ${evalMs.toFixed(2)} ms / total ${totalMs.toFixed(2)} ms`,
    metricsMeta: (name, count, evalMs, totalMs) =>
      `snapshot · ${name} · ${count} series · eval ${evalMs.toFixed(2)} ms / total ${totalMs.toFixed(2)} ms`,
    rangeMeta: (name, seriesCount, buckets, step, evalMs, totalMs) =>
      `range (${step}) · ${name} · ${seriesCount} series x ${buckets} buckets · eval ${evalMs.toFixed(2)} ms / total ${totalMs.toFixed(2)} ms`,
    findingRange: (name, seriesCount, buckets, step) =>
      `Range metric ${name} produced ${seriesCount} series across ${buckets} time buckets (step ${step}).`,
    suggestionPrefix: "Suggestion: ",
    noNumericSamples: "No numeric samples",
    unattributedNote: (dur) => `Unattributed outside selected root: ${dur}`,
    findingErrorTrace: (traceId, spanName, dur, msg) =>
      `Matched 1 trace (${traceId}): ${spanName} failed (${dur})${msg ? `: ${msg}` : ""}`,
    findingMultiTraces: (traceCount, spanCount) =>
      `Matched ${traceCount} trace(s) and ${spanCount} span(s).`,
    findingMetrics: (name, seriesCount) =>
      `Snapshot metric ${name} produced ${seriesCount} series.`,
  },
  zh: {
    subtitle: "纯 MoonBit OpenTelemetry TraceQL 引擎（浏览器端编译实跑）",
    engineReady: "MoonBit JS 引擎已就绪",
    heroTitle: "MoonTraceQL 交互式在线演练场",
    heroDesc:
      "在自己的链路数据上运行 TraceQL，得到与 Grafana Tempo v2.9.5 相同的结果；遇到 Tempo 的实际行为与字面含义不一致的写法会给出警告。附带瀑布图、关键路径与双链路对比。全部在本页面内计算，数据不会离开浏览器。",
    kpiTraces: "链路数",
    kpiSpans: "Span 数",
    kpiServices: "服务数",
    kpiErrors: "报错 Span",
    kpiLatency: "求值 / 总耗时",
    queryHeading: "TraceQL 查询与预设场景",
    staleBadge: "已修改 · 点击运行",
    btnShare: "分享链接",
    copied: "已复制",
    copyFailed: "复制失败",
    btnFormat: "规范格式化",
    btnRun: "运行查询",
    btnOpenWaterfall: "定位到瀑布图",
    queryLabel: "TraceQL 查询表达式",
    queryHint:
      "按 Ctrl/Cmd + Enter 执行。Tempo 方言在接受、拒绝与求值上都与 Tempo v2.9.5 一致；扩展方言按字面对每个 Span 求值，并增加 parent.*、childCount 与聚合之间的算术。",
    dialectLabel: "方言",
    literalNote: (tempo, literal) =>
      `按字面理解，这条查询命中 ${literal} 个 Span；Tempo v2.9.5 返回 ${tempo} 个。原因见下方警告。`,
    tabResults: "查询结果与静态检查",
    tabWaterfall: "瀑布图与关键路径",
    tabDiff: "双链路延迟 Diff",
    tabData: "链路数据与 NFA 实验",
    lintHeading: "静态语义与性能 Linter 诊断",
    outputHeading: "查询执行输出",
    selectTrace: "选择要诊断的链路",
    legendCrit: "关键路径",
    legendMatch: "查询命中",
    legendErr: "异常 Span",
    cpHeading: "关键路径服务瓶颈占比（基于父子区间推断）",
    crossLinksHeading: "跨链路 Span Links 跳转",
    linkOutgoing: "出向链接",
    linkIncoming: "入向链接",
    linkExternal: "外部未加载",
    linkJumpPrefix: "跳转 -> ",
    timelineHeading: "交互式 Span 瀑布时间轴",
    timelineHint: "点击任意 Span 行查看完整 OpenTelemetry 属性、事件、链接与欧拉序树坐标。",
    inspectorHeading: "Span 属性检视器",
    diffBase: "基准链路 (Baseline)",
    diffCand: "对比链路 (Candidate)",
    diffPresetCheckout: "结账 200 vs 502",
    diffPresetAgent: "Agent 正常 vs 高频调用",
    btnCompare: "执行 Diff 对比",
    dataHeading: "自定义 OTLP / Jaeger / Zipkin 链路数据",
    btnUpload: "上传本地文件",
    btnSampleOtlp: "OTLP NDJSON",
    btnSampleJaeger: "Jaeger JSON",
    btnSampleZipkin: "Zipkin v2",
    otlpHint:
      "自动识别 OpenTelemetry OTLP JSON/NDJSON、Jaeger Query JSON (data[]) 与 Zipkin v2 Span 数组，100% 在本地浏览器内解析建索引。",
    strictIds: "严格 32/16 位十六进制 ID 校验",
    btnApplyData: "重新解析并建索引",
    redosHeading: "Thompson NFA 正则线性扩展实测",
    redosBadge: "有界 NFA",
    redosDesc:
      "用经典回溯陷阱正则 (a?){n}a{n} 对抗 a^n 与 a^(n-1)b。回溯引擎在 n=25 附近呈指数级变慢，MoonTraceQL 的有界 NFA 虚拟机无指数回溯并保持毫秒级完成。",
    redosParam: "重复规模 n",
    btnRunOnce: "测试当前 n",
    btnRunSweep: "扫描 n=10..35",
    footerNote:
      "MoonTraceQL (Apache-2.0) 由纯 MoonBit 源码经 moon build --target js --release --strip web 编译驱动。",
    langSwitch: "EN",
    notExecuted: "未执行",
    lintNotRun: "查询语法解析失败，未执行静态检查。",
    outputNotRun: "由于上方错误，本次查询未执行。",
    emptyQueryErr: "查询表达式不能为空。",
    lintPassed: "静态检查通过：0 错误、0 警告。",
    lintBlockedBadge: "因静态错误中止执行",
    lintBlockedBody: "存在静态错误，请修复后重新运行。",
    noMatches: "没有匹配到符合条件的链路。",
    diagUnit: (n) => `${n} 条诊断`,
    matchedMeta: (count, evalMs, totalMs) =>
      `命中 ${count} 条链路 · 求值 ${evalMs.toFixed(2)} ms / 总计 ${totalMs.toFixed(2)} ms`,
    metricsMeta: (name, count, evalMs, totalMs) =>
      `快照指标 · ${name} · ${count} 条序列 · 求值 ${evalMs.toFixed(2)} ms / 总计 ${totalMs.toFixed(2)} ms`,
    rangeMeta: (name, seriesCount, buckets, step, evalMs, totalMs) =>
      `区间指标 (${step}) · ${name} · ${seriesCount} 条序列 x ${buckets} 桶 · 求值 ${evalMs.toFixed(2)} ms / 总计 ${totalMs.toFixed(2)} ms`,
    findingRange: (name, seriesCount, buckets, step) =>
      `区间指标 ${name} 按 ${step} 步长生成 ${seriesCount} 条时间序列、共 ${buckets} 个时间桶。`,
    suggestionPrefix: "建议：",
    noNumericSamples: "无有效数值样本",
    unattributedNote: (dur) => `未归因时长（所选根节点之外）：${dur}`,
    findingErrorTrace: (traceId, spanName, dur, msg) =>
      `命中 1 条链路（${traceId}）：${spanName} 失败（耗时 ${dur}）${msg ? `，原因：${msg}` : ""}`,
    findingMultiTraces: (traceCount, spanCount) =>
      `命中 ${traceCount} 条链路、共 ${spanCount} 个 Span。`,
    findingMetrics: (name, seriesCount) =>
      `快照指标 ${name} 返回 ${seriesCount} 条序列。`,
  },
};

const PRESETS = [
  {
    id: "agent-guardrail",
    labelEn: "AI Agent Failing SQL Tool",
    labelZh: "AI Agent 失败 SQL 工具",
    query:
      '{ resource.service.name = "agent-orchestrator" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ "sql_.*" && span:status = error } | select(resource.service.name, span.gen_ai.tool.name, statusMessage)',
  },
  {
    id: "checkout-err",
    labelEn: "Gateway >> Postgres Error",
    labelZh: "网关 >> 数据库报错",
    query:
      '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1 | select(resource.service.name, name, span:duration, span:status)',
  },
  {
    id: "bilateral-union",
    labelEn: "Bilateral Context (&>>)",
    labelZh: "双侧结构上下文 (&>>)",
    query:
      '{ resource.service.name = "api-gateway" } &>> { span.db.system = "postgresql" && span:status = error } | select(resource.service.name, name, span:duration)',
  },
  {
    id: "agent-fanout",
    labelEn: "High MCP Call Count",
    labelZh: "高频 MCP 调用筛选",
    query:
      '{ resource.service.name = "mcp-search-server" } | count() >= 3 | select(span.gen_ai.tool.name, span:duration, span:status)',
  },
  {
    id: "healthy-check",
    labelEn: "Healthy Gateways (!<<)",
    labelZh: "无报错下游网关 (!<<)",
    query:
      '{ span:status = error } !<< { resource.service.name = "api-gateway" } | select(resource.service.name, span.http.status_code, span:duration)',
  },
  {
    id: "tempo-trap",
    labelEn: "Why does Tempo find nothing?",
    labelZh: "为什么 Tempo 查不到？",
    query: "{ !(span:status = ok) && 400 <= span.http.status_code } | select(name, span.http.status_code)",
  },
  {
    id: "event-parent",
    labelEn: "Event + Parent Scope (extended)",
    labelZh: "事件 + 父作用域（扩展方言）",
    dialect: "extended",
    query:
      '{ event:name = "exception" && parent.resource.service.name = "api-gateway" } | select(resource.service.name, event.exception.type, span.retries)',
  },
  {
    id: "metrics-p95",
    labelEn: "Snapshot P50/P95 by Service",
    labelZh: "快照指标: 分服务 P50/P95",
    query: "{} | quantile_over_time(span:duration, 0.5, 0.95) by (resource.service.name)",
  },
  {
    id: "range-count",
    labelEn: "Range Trend (2s step)",
    labelZh: "时间分桶趋势 (2s 步长)",
    query: "{} | count_over_time() by (span:status)",
    defaultStep: "2s",
  },
  {
    id: "linter-demo",
    labelEn: "Linter Anti-Patterns",
    labelZh: "Linter 静态查错演示",
    query: '{ .service.name =~ ".*" } >> {} >> { duration > "slow" } | select(name, name)',
  },
];

const SERIES_COLORS = [
  "#0969da",
  "#cf222e",
  "#1a7f37",
  "#8250df",
  "#bf8700",
  "#0d9488",
];

const STATUS_COLORS = { error: "#cf222e", ok: "#1a7f37", unset: "#6e7781" };

const seriesColor = (series, index) =>
  STATUS_COLORS[series.labels.find((l) => l.key === "status")?.value] ?? SERIES_COLORS[index % SERIES_COLORS.length];

const state = {
  lang: "en",
  theme: "auto",
  otlpText: "",
  datasetKind: "otlp",
  strictOtlp: false,
  dialect: "tempo-2.9.5",
  metricStep: "",
  emptyPolicy: "auto",
  activePreset: "agent-guardrail",
  activeTab: "tab-results",
  matchedIdsByTrace: {},
  waterfallCache: {},
  activeTraceLinks: null,
  selectedTraceId: "tr-agent-guardrail",
  selectedSpanId: null,
  redosRows: [],
  lastExecutedQuery: "",
  lastAnalysis: null,
};

const copyTimers = new WeakMap();
let lastCopyAnnouncement = "";

function t(key) {
  return I18N[state.lang][key];
}

function el(tag, attrs = {}, children = []) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === null) continue;
    if (k === "className") {
      node.className = v;
    } else if (k === "textContent") {
      node.textContent = String(v);
    } else {
      node.setAttribute(k, String(v));
    }
  }
  for (const child of children) {
    if (child === null || child === undefined) continue;
    if (typeof child === "string") {
      node.appendChild(document.createTextNode(child));
    } else {
      node.appendChild(child);
    }
  }
  return node;
}

function clearNode(node) {
  while (node.firstChild) {
    node.removeChild(node.firstChild);
  }
}

function announce(msg) {
  const region = document.getElementById("status-announcer");
  region.textContent = "";
  requestAnimationFrame(() => {
    region.textContent = msg;
  });
}

function setStale(isStale) {
  document.getElementById("stale-badge").hidden = !isStale;
}

function applyLanguage() {
  const dict = I18N[state.lang];
  document.documentElement.lang = state.lang === "zh" ? "zh-CN" : "en";
  for (const node of document.querySelectorAll("[data-i18n]")) {
    const key = node.getAttribute("data-i18n");
    if (typeof dict[key] === "string") {
      node.textContent = dict[key];
    }
  }
  const pill = document.getElementById("engine-status-pill");
  pill.textContent = dict.engineReady;
  pill.classList.add("ready");
  document.getElementById("lang-toggle").textContent = dict.langSwitch;
  renderPresets();
}

function applyTheme(mode) {
  state.theme = mode;
  document.documentElement.setAttribute("data-theme", mode);
  const label = mode === "auto" ? "Theme: Auto" : mode === "dark" ? "Theme: Dark" : "Theme: Light";
  document.getElementById("theme-toggle").textContent = label;
}

function updatePresetPressedState() {
  const buttons = document.querySelectorAll("#preset-bar .preset-chip");
  for (const btn of buttons) {
    btn.setAttribute(
      "aria-pressed",
      btn.getAttribute("data-preset-id") === state.activePreset ? "true" : "false",
    );
  }
}

function renderPresets() {
  const bar = document.getElementById("preset-bar");
  const existing = bar.querySelectorAll(".preset-chip");
  if (existing.length === PRESETS.length) {
    for (let i = 0; i < PRESETS.length; i += 1) {
      const preset = PRESETS[i];
      const btn = existing[i];
      btn.textContent = state.lang === "zh" ? preset.labelZh : preset.labelEn;
      btn.setAttribute("aria-pressed", state.activePreset === preset.id ? "true" : "false");
    }
    return;
  }
  clearNode(bar);
  for (const preset of PRESETS) {
    const btn = el("button", {
      type: "button",
      className: "preset-chip",
      "data-preset-id": preset.id,
      "aria-pressed": state.activePreset === preset.id ? "true" : "false",
      textContent: state.lang === "zh" ? preset.labelZh : preset.labelEn,
    });
    btn.addEventListener("click", () => {
      state.activePreset = preset.id;
      document.getElementById("query-input").value = preset.query;
      state.metricStep = preset.defaultStep || "";
      setDialect(preset.dialect);
      syncRangeControlsUI();
      updatePresetPressedState();
      runCurrentQuery();
    });
    bar.appendChild(btn);
  }
}

function updateStoreKPIs(stats, evalMs, totalMs) {
  if (stats) {
    document.getElementById("kpi-traces").textContent = String(stats.trace_count);
    document.getElementById("kpi-spans").textContent = String(stats.span_count);
    document.getElementById("kpi-services").textContent = String(stats.service_count);
    document.getElementById("kpi-errors").textContent = String(stats.error_span_count);
  }
  if (typeof evalMs === "number" && typeof totalMs === "number") {
    document.getElementById("kpi-latency").textContent = `${evalMs.toFixed(2)} / ${totalMs.toFixed(2)} ms`;
  } else if (typeof evalMs === "number") {
    document.getElementById("kpi-latency").textContent = `${evalMs.toFixed(2)} ms`;
  } else {
    document.getElementById("kpi-latency").textContent = "-";
  }
}

function populateTraceSelectors(traces) {
  const ids = traces.map((tItem) => tItem.trace_id);
  const wfSelect = document.getElementById("waterfall-trace-select");
  const baseSelect = document.getElementById("diff-base-select");
  const candSelect = document.getElementById("diff-cand-select");

  const prevWf = wfSelect.value || state.selectedTraceId;
  const prevBase = baseSelect.value;
  const prevCand = candSelect.value;

  for (const sel of [wfSelect, baseSelect, candSelect]) {
    clearNode(sel);
    for (const tr of traces) {
      sel.appendChild(
        el("option", {
          value: tr.trace_id,
          textContent: `${tr.trace_id} (${tr.duration_formatted}, ${tr.span_count} spans)`,
        }),
      );
    }
  }

  if (ids.includes(prevWf)) {
    wfSelect.value = prevWf;
  } else if (ids.length > 0) {
    wfSelect.value = ids[0];
  }
  state.selectedTraceId = wfSelect.value;

  if (ids.includes(prevBase) && ids.includes(prevCand)) {
    baseSelect.value = prevBase;
    candSelect.value = prevCand;
  } else if (ids.includes("tr-agent-fast") && ids.includes("tr-agent-n-plus-one")) {
    baseSelect.value = "tr-agent-fast";
    candSelect.value = "tr-agent-n-plus-one";
  } else if (ids.length >= 2) {
    baseSelect.value = ids[0];
    candSelect.value = ids[1];
  } else if (ids.length === 1) {
    baseSelect.value = ids[0];
    candSelect.value = ids[0];
  }

  const checkoutBtn = document.getElementById("btn-diff-checkout");
  const agentBtn = document.getElementById("btn-diff-agent");
  checkoutBtn.disabled = !(ids.includes("tr-checkout-200") && ids.includes("tr-checkout-502"));
  agentBtn.disabled = !(ids.includes("tr-agent-fast") && ids.includes("tr-agent-n-plus-one"));
}

function setDialect(dialect) {
  state.dialect = dialect === "extended" ? "extended" : "tempo-2.9.5";
  document.getElementById("dialect-select").value = state.dialect;
}

/** Root span of a trace. Tempo shows the same text while the root is missing. */
function rootLabel(tr) {
  const service = tr.root_service_name || "<root span not yet received>";
  return tr.root_name ? `${service}:${tr.root_name}` : service;
}

/** Labels are ordered `{ key, value }` pairs, as in Tempo's responses. */
function labelsText(labels, quote = "") {
  return labels
    .map(({ key, value }) =>
      key === "__bucket" ? `≤ ${value}` : `${key}=${typeof value === "string" ? quote + value + quote : value}`,
    )
    .join(", ");
}

function syncRangeControlsUI() {
  const stepSel = document.getElementById("metric-step-select");
  const emptySel = document.getElementById("metric-empty-select");
  if (stepSel) stepSel.value = state.metricStep;
  if (emptySel) {
    emptySel.value = state.emptyPolicy;
    emptySel.disabled = !state.metricStep;
  }
}

function queryLooksLikeMetrics(q) {
  return /\|\s*(rate|count_over_time|avg_over_time|min_over_time|max_over_time|sum_over_time|quantile_over_time|histogram_over_time|compare)\s*\(/.test(
    q,
  );
}

function clearExecutionOutputsOnError(stage, diags) {
  document.getElementById("finding-banner").hidden = true;
  document.getElementById("literal-note").hidden = true;
  document.getElementById("range-controls").hidden = true;
  document.getElementById("kpi-latency").textContent = "-";
  state.matchedIdsByTrace = {};
  state.waterfallCache = {};
  state.lastAnalysis = null;

  const diagBox = document.getElementById("diagnostics-container");
  const lintBadge = document.getElementById("lint-count-badge");
  clearNode(diagBox);
  if (diags && diags.length > 0) {
    renderDiagnostics(diags);
  } else {
    lintBadge.textContent = t("notExecuted");
    lintBadge.className = "badge badge-neutral";
    diagBox.appendChild(
      el("div", {
        className: "empty-state",
        textContent: stage === "syntax" ? t("lintNotRun") : t("outputNotRun"),
      }),
    );
  }

  const resBox = document.getElementById("results-container");
  const metaBadge = document.getElementById("result-meta-badge");
  clearNode(resBox);
  metaBadge.textContent = t("notExecuted");
  metaBadge.className = "badge badge-err";
  resBox.appendChild(
    el("div", {
      className: "empty-state",
      textContent: t("outputNotRun"),
    }),
  );

  // Refresh waterfall without stale matched-span highlights
  if (state.selectedTraceId) {
    renderWaterfallForTrace(state.selectedTraceId);
  }
}

function renderDiagnostics(diags) {
  const container = document.getElementById("diagnostics-container");
  const badge = document.getElementById("lint-count-badge");
  clearNode(container);

  badge.textContent = t("diagUnit")(diags.length);
  badge.className = "badge";
  const hasErr = diags.some((d) => d.severity === "error");
  const hasWarn = diags.some((d) => d.severity === "warning");
  badge.classList.add(hasErr ? "badge-err" : hasWarn ? "badge-warn" : "badge-ok");

  if (diags.length === 0) {
    container.appendChild(
      el("div", {
        className: "empty-state",
        textContent: t("lintPassed"),
      }),
    );
    return;
  }

  for (const d of diags) {
    const sevClass =
      d.severity === "error"
        ? "badge-err"
        : d.severity === "warning"
          ? "badge-warn"
          : "badge-neutral";
    const row = el("div", { className: "diag-item" }, [
      el("span", { className: `badge ${sevClass}`, textContent: `${d.severity.toUpperCase()} ${d.code}` }),
      el("span", { className: "mono", textContent: `L${d.line}:C${d.col}` }),
      el("span", { textContent: d.message }),
      d.suggestion
        ? el("span", { className: "diag-suggestion", textContent: `${t("suggestionPrefix")}${d.suggestion}` })
        : null,
    ]);
    container.appendChild(row);
  }
}

function renderFindingBanner(analysis) {
  const banner = document.getElementById("finding-banner");
  const textEl = document.getElementById("finding-text");
  const jumpBtn = document.getElementById("btn-finding-waterfall");

  if (!analysis || !analysis.ok || analysis.has_lint_errors || !analysis.result) {
    banner.hidden = true;
    return;
  }

  const res = analysis.result;
  if (res.kind === "traces" && res.traces.length > 0) {
    const firstTrace = res.traces[0];
    const totalSpans = res.traces.reduce((acc, tr) => acc + tr.matched_span_ids.length, 0);
    if (res.traces.length === 1 && firstTrace.rows.length > 0) {
      const errRow = firstTrace.rows.find((r) => r.status === "error") || firstTrace.rows[0];
      const msgField = errRow.fields && errRow.fields.statusMessage ? String(errRow.fields.statusMessage) : "";
      if (errRow.status === "error") {
        textEl.textContent = t("findingErrorTrace")(
          firstTrace.trace_id,
          `${errRow.service_name}:${errRow.span_name}`,
          errRow.duration_formatted,
          msgField,
        );
      } else {
        textEl.textContent = t("findingMultiTraces")(1, totalSpans);
      }
    } else {
      textEl.textContent = t("findingMultiTraces")(res.traces.length, totalSpans);
    }
    jumpBtn.hidden = false;
    jumpBtn.onclick = () => {
      state.selectedTraceId = firstTrace.trace_id;
      document.getElementById("waterfall-trace-select").value = firstTrace.trace_id;
      renderWaterfallForTrace(firstTrace.trace_id);
      activateTab("tab-waterfall");
    };
    banner.hidden = false;
  } else if (res.kind === "metrics") {
    textEl.textContent = t("findingMetrics")(res.metric_name, res.series.length);
    jumpBtn.hidden = true;
    banner.hidden = false;
  } else if (res.kind === "range_metrics") {
    textEl.textContent = t("findingRange")(
      res.metric_name,
      res.series.length,
      res.bucket_count,
      res.step_formatted,
    );
    jumpBtn.hidden = true;
    banner.hidden = false;
  } else {
    banner.hidden = true;
  }
}

function makeResponsiveTable(captionId, captionText, headers, rowsData) {
  const table = el("table", { className: "data-table" }, [
    el("caption", { id: captionId, textContent: captionText }),
    el("thead", {}, [
      el(
        "tr",
        {},
        headers.map((h) => el("th", { scope: "col", textContent: h })),
      ),
    ]),
    el(
      "tbody",
      {},
      rowsData.map((cells) =>
        el(
          "tr",
          {},
          cells.map((cell, idx) => {
            const td = el("td", { "data-label": headers[idx] });
            if (cell instanceof Node) {
              td.appendChild(cell);
            } else {
              td.textContent = String(cell);
            }
            return td;
          }),
        ),
      ),
    ),
  ]);
  return el(
    "div",
    {
      className: "table-wrapper",
      tabindex: "0",
      role: "region",
      "aria-labelledby": captionId,
    },
    [table],
  );
}

function renderQueryOutput(analysis) {
  const container = document.getElementById("results-container");
  const metaBadge = document.getElementById("result-meta-badge");
  clearNode(container);

  if (analysis.has_lint_errors || !analysis.result) {
    metaBadge.textContent = t("lintBlockedBadge");
    metaBadge.className = "badge badge-err";
    container.appendChild(
      el("div", {
        className: "empty-state",
        textContent: t("lintBlockedBody"),
      }),
    );
    return;
  }

  const result = analysis.result;
  const evalMs = typeof analysis.eval_ms === "number" ? analysis.eval_ms : 0;
  const totalMs = typeof analysis.total_ms === "number" ? analysis.total_ms : evalMs;

  if (result.kind === "traces") {
    metaBadge.textContent = t("matchedMeta")(result.matched_count, evalMs, totalMs);
    metaBadge.className = "badge badge-ok";

    if (result.traces.length === 0) {
      container.appendChild(
        el("div", {
          className: "empty-state",
          textContent: t("noMatches"),
        }),
      );
      return;
    }

    for (let trIdx = 0; trIdx < result.traces.length; trIdx += 1) {
      const tr = result.traces[trIdx];
      const card = el("div", { className: "trace-card" });
      const inspectBtn = el("button", {
        type: "button",
        className: "btn btn-secondary",
        textContent: t("btnOpenWaterfall"),
      });
      inspectBtn.addEventListener("click", () => {
        state.selectedTraceId = tr.trace_id;
        document.getElementById("waterfall-trace-select").value = tr.trace_id;
        renderWaterfallForTrace(tr.trace_id);
        activateTab("tab-waterfall");
      });

      card.appendChild(
        el("div", { className: "trace-card-head" }, [
          el("div", {}, [
            el("strong", { className: "mono", textContent: tr.trace_id }),
            el("span", {
              textContent: `  ${rootLabel(tr)}  (${tr.trace_duration_formatted})`,
            }),
          ]),
          el("div", { className: "toolbar-actions" }, [
            el("span", {
              className: "badge badge-neutral",
              textContent: `${tr.matched_span_ids.length} span(s)`,
            }),
            inspectBtn,
          ]),
        ]),
      );

      const extraKeys = [];
      if (tr.rows.length > 0 && tr.rows[0].fields) {
        for (const k of Object.keys(tr.rows[0].fields)) {
          extraKeys.push(k);
        }
      }
      const headers = ["Span ID", "Service", "Operation", "Duration", "Status", ...extraKeys];
      const rowsData = tr.rows.map((r) => [
        el("span", { className: "mono", textContent: r.span_id }),
        r.service_name,
        r.span_name,
        el("span", { className: "mono", textContent: r.duration_formatted }),
        el("span", {
          className: `badge ${r.status === "error" ? "badge-err" : "badge-ok"}`,
          textContent: r.status,
        }),
        ...extraKeys.map((k) => {
          const val = r.fields ? r.fields[k] : null;
          return val === null || val === undefined ? "nil" : String(val);
        }),
      ]);
      card.appendChild(
        makeResponsiveTable(
          `caption-trace-${trIdx}`,
          `Matched spans in ${tr.trace_id}`,
          headers,
          rowsData,
        ),
      );
      container.appendChild(card);
    }
  } else if (result.kind === "metrics") {
    metaBadge.textContent = t("metricsMeta")(result.metric_name, result.series.length, evalMs, totalMs);
    metaBadge.className = "badge badge-ok";

    const numericVals = result.series
      .map((s) => s.value)
      .filter((v) => typeof v === "number" && Number.isFinite(v));
    const maxVal = numericVals.length > 0 ? Math.max(...numericVals, 1) : 1;

    const barBox = el("div", { className: "cp-bars" });
    for (const s of result.series) {
      const labelText = labelsText(s.labels) || "all spans";
      const hasVal = typeof s.value === "number" && Number.isFinite(s.value);
      const pct = hasVal ? Math.max(4, Math.min(100, (s.value / maxVal) * 100)) : 0;
      const fill = el("div", { className: "bar-fill bar-fill-accent" });
      fill.style.width = `${pct}%`;
      const sampleText =
        typeof s.matched_span_count === "number" && s.matched_span_count !== s.sample_count
          ? `n=${s.sample_count}/${s.matched_span_count}`
          : `n=${s.sample_count}`;
      barBox.appendChild(
        el("div", { className: "cp-row" }, [
          el("span", { className: "mono", textContent: labelText }),
          el("div", { className: "bar-track" }, [fill]),
          el("span", {
            className: "mono",
            textContent: `${hasVal ? s.formatted_value : t("noNumericSamples")} (${sampleText})`,
          }),
        ]),
      );
    }
    container.appendChild(barBox);

    const headers = ["Series Labels", "Value", "Numeric Samples", "Matched Spans"];
    const rowsData = result.series.map((s) => {
      const lbls = labelsText(s.labels, '"');
      return [
        el("span", { className: "mono", textContent: lbls || "{}" }),
        el("span", {
          className: "mono",
          textContent: s.value === null ? t("noNumericSamples") : s.formatted_value,
        }),
        String(s.sample_count),
        String(typeof s.matched_span_count === "number" ? s.matched_span_count : s.sample_count),
      ];
    });
    container.appendChild(
      makeResponsiveTable(
        "caption-metrics-series",
        `Snapshot TraceQL Metrics: ${result.metric_name}`,
        headers,
        rowsData,
      ),
    );
  } else if (result.kind === "range_metrics") {
    metaBadge.textContent = t("rangeMeta")(
      result.metric_name,
      result.series.length,
      result.bucket_count,
      result.step_formatted,
      evalMs,
      totalMs,
    );
    metaBadge.className = "badge badge-ok";

    if (result.series.length === 0) {
      container.appendChild(el("div", { className: "empty-state", textContent: t("noMatches") }));
      return;
    }

    const chartWrap = el("div", { className: "range-chart-wrap" });
    const legend = el("div", { className: "series-legend" });
    const allVals = [];
    for (const s of result.series) {
      for (const pt of s.points) {
        if (typeof pt.value === "number" && Number.isFinite(pt.value)) {
          allVals.push(pt.value);
        }
      }
    }
    const maxVal = allVals.length > 0 ? Math.max(...allVals, 1) : 1;

    const svgNS = "http://www.w3.org/2000/svg";
    const w = 680;
    const h = 210;
    const padL = 56;
    const padR = 20;
    const padT = 18;
    const padB = 34;
    const plotW = w - padL - padR;
    const plotH = h - padT - padB;

    const svg = document.createElementNS(svgNS, "svg");
    svg.setAttribute("viewBox", `0 0 ${w} ${h}`);
    svg.setAttribute("role", "img");
    svg.setAttribute("class", "range-svg");
    const titleEl = document.createElementNS(svgNS, "title");
    titleEl.textContent = `Time-bucketed ${result.metric_name} (${result.step_formatted} step, empty=${result.empty_policy})`;
    svg.appendChild(titleEl);

    const axis = document.createElementNS(svgNS, "path");
    axis.setAttribute("d", `M ${padL} ${padT} V ${h - padB} H ${w - padR}`);
    axis.setAttribute("stroke", "currentColor");
    axis.setAttribute("stroke-opacity", "0.35");
    axis.setAttribute("fill", "none");
    svg.appendChild(axis);

    const midY = padT + plotH / 2;
    const grid = document.createElementNS(svgNS, "line");
    grid.setAttribute("x1", String(padL));
    grid.setAttribute("x2", String(w - padR));
    grid.setAttribute("y1", String(midY));
    grid.setAttribute("y2", String(midY));
    grid.setAttribute("stroke", "currentColor");
    grid.setAttribute("stroke-opacity", "0.14");
    grid.setAttribute("stroke-dasharray", "4 4");
    svg.appendChild(grid);

    const bucketCount = Math.max(1, result.bucket_count);
    const xFor = (idx) =>
      bucketCount === 1 ? padL + plotW / 2 : padL + (idx / (bucketCount - 1)) * plotW;
    const yFor = (val) => h - padB - Math.max(0, Math.min(1, val / maxVal)) * plotH;

    const firstPts = result.series[0].points || [];
    const tickStride = Math.max(1, Math.ceil(firstPts.length / 8));
    for (let b = 0; b < firstPts.length; b += tickStride) {
      const lbl = document.createElementNS(svgNS, "text");
      lbl.setAttribute("x", xFor(b).toFixed(1));
      lbl.setAttribute("y", String(h - 10));
      lbl.setAttribute("text-anchor", "middle");
      lbl.setAttribute("font-size", "11");
      lbl.setAttribute("fill", "currentColor");
      lbl.textContent = `+${firstPts[b].offset_formatted}`;
      svg.appendChild(lbl);
    }

    const maxTickText = result.is_duration ? `${(maxVal * 1e3).toFixed(0)}ms` : maxVal.toFixed(1);
    const yTopLbl = document.createElementNS(svgNS, "text");
    yTopLbl.setAttribute("x", String(padL - 8));
    yTopLbl.setAttribute("y", String(padT + 6));
    yTopLbl.setAttribute("text-anchor", "end");
    yTopLbl.setAttribute("font-size", "10");
    yTopLbl.setAttribute("fill", "currentColor");
    yTopLbl.textContent = maxTickText;
    svg.appendChild(yTopLbl);

    const yZeroLbl = document.createElementNS(svgNS, "text");
    yZeroLbl.setAttribute("x", String(padL - 8));
    yZeroLbl.setAttribute("y", String(h - padB + 4));
    yZeroLbl.setAttribute("text-anchor", "end");
    yZeroLbl.setAttribute("font-size", "10");
    yZeroLbl.setAttribute("fill", "currentColor");
    yZeroLbl.textContent = "0";
    svg.appendChild(yZeroLbl);

    for (let sIdx = 0; sIdx < result.series.length; sIdx += 1) {
      const s = result.series[sIdx];
      const color = seriesColor(s, sIdx);
      const lblText = labelsText(s.labels) || "all spans";
      const dot = el("span", { className: "series-dot" });
      dot.style.backgroundColor = color;
      legend.appendChild(
        el("span", { className: "series-legend-item" }, [dot, el("span", { textContent: lblText })]),
      );

      // Break polylines cleanly across null-gap buckets
      let segment = [];
      const flushSegment = () => {
        if (segment.length >= 2) {
          const poly = document.createElementNS(svgNS, "polyline");
          poly.setAttribute("points", segment.map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(" "));
          poly.setAttribute("fill", "none");
          poly.setAttribute("stroke", color);
          poly.setAttribute("stroke-width", "2.2");
          svg.appendChild(poly);
        }
        segment = [];
      };
      for (let b = 0; b < s.points.length; b += 1) {
        const pt = s.points[b];
        if (typeof pt.value === "number" && Number.isFinite(pt.value)) {
          const cx = xFor(b);
          const cy = yFor(pt.value);
          segment.push({ x: cx, y: cy });
          const circle = document.createElementNS(svgNS, "circle");
          circle.setAttribute("cx", cx.toFixed(1));
          circle.setAttribute("cy", cy.toFixed(1));
          circle.setAttribute("r", "3.6");
          circle.setAttribute("fill", color);
          const ptTitle = document.createElementNS(svgNS, "title");
          ptTitle.textContent = `${lblText} @ +${pt.offset_formatted}: ${pt.formatted_value} (n=${pt.sample_count}/${pt.matched_span_count})`;
          circle.appendChild(ptTitle);
          svg.appendChild(circle);
        } else {
          flushSegment();
        }
      }
      flushSegment();
    }

    chartWrap.appendChild(legend);
    chartWrap.appendChild(svg);
    container.appendChild(chartWrap);

    const headers = ["Series", "Bucket Offset", "Value", "Samples", "Matched Spans"];
    const rowsData = [];
    for (const s of result.series) {
      const lblText = labelsText(s.labels, '"') || "{}";
      for (const pt of s.points) {
        rowsData.push([
          el("span", { className: "mono", textContent: lblText }),
          el("span", { className: "mono", textContent: `+${pt.offset_formatted}` }),
          el("span", { className: "mono", textContent: pt.formatted_value }),
          String(pt.sample_count),
          String(pt.matched_span_count),
        ]);
      }
    }
    container.appendChild(
      makeResponsiveTable(
        "caption-range-buckets",
        `Range TraceQL Metrics: ${result.metric_name} (step=${result.step_formatted}, empty=${result.empty_policy})`,
        headers,
        rowsData,
      ),
    );
  }
}

function renderSpanInspector(span) {
  const body = document.getElementById("span-detail-body");
  clearNode(body);
  if (!span) {
    body.appendChild(el("p", { className: "field-hint", textContent: "No span selected." }));
    return;
  }

  const badgeRow = el("div", { className: "toolbar-actions" }, [
    el("span", {
      className: `badge ${span.status === "error" ? "badge-err" : "badge-ok"}`,
      textContent: `status=${span.status}`,
    }),
    span.is_critical ? el("span", { className: "badge badge-crit", textContent: "critical path" }) : null,
    span.is_matched ? el("span", { className: "badge badge-ok", textContent: "matched" }) : null,
  ]);
  body.appendChild(badgeRow);

  const metaDl = el("dl", { className: "kv-list" });
  const pairs = [
    ["spanId", span.span_id],
    ["parentSpanId", span.parent_span_id || "(root)"],
    ["service", span.service_name],
    ["name", span.name],
    ["kind", span.kind],
    ["offset", span.offset_formatted],
    ["duration", span.duration_formatted],
    ["euler [L, R]", `[${span.nested_set_left}, ${span.nested_set_right}] (depth=${span.depth})`],
    [
      "instrumentation",
      span.instrumentation_name
        ? `${span.instrumentation_name}${span.instrumentation_version ? `@${span.instrumentation_version}` : ""}`
        : "(none)",
    ],
    ["statusMessage", span.status_message || "(none)"],
  ];
  for (const [k, v] of pairs) {
    metaDl.appendChild(el("dt", { textContent: k }));
    metaDl.appendChild(el("dd", { textContent: v }));
  }
  body.appendChild(metaDl);

  const formatAttr = (v) => {
    if (v === null || v === undefined) return "nil";
    if (typeof v === "object") return JSON.stringify(v);
    return String(v);
  };

  const renderAttrSection = (title, obj) => {
    const entries = Object.entries(obj || {});
    if (entries.length === 0) return;
    body.appendChild(el("strong", { textContent: title }));
    const dl = el("dl", { className: "kv-list" });
    for (const [k, v] of entries) {
      dl.appendChild(el("dt", { textContent: k }));
      dl.appendChild(el("dd", { textContent: formatAttr(v) }));
    }
    body.appendChild(dl);
  };

  renderAttrSection("Resource Attributes", span.resource_attrs);
  renderAttrSection("Span Attributes", span.span_attrs);

  if (span.events && span.events.length > 0) {
    body.appendChild(el("strong", { textContent: `Events (${span.events.length})` }));
    for (const ev of span.events) {
      const attrs = Object.entries(ev.attributes || {})
        .map(([k, v]) => `${k}=${formatAttr(v)}`)
        .join(", ");
      body.appendChild(
        el("p", {
          className: "field-hint mono",
          textContent: `+${ev.time_since_start_formatted} ${ev.name}${attrs ? ` (${attrs})` : ""}`,
        }),
      );
    }
  }

  if (span.links && span.links.length > 0) {
    body.appendChild(el("strong", { textContent: `Links (${span.links.length})` }));
    const linkBox = el("div", { className: "inspector-link-list" });
    const outgoing = (state.activeTraceLinks && state.activeTraceLinks.outgoing) || [];
    for (const lk of span.links) {
      const attrs = Object.entries(lk.attributes || {})
        .map(([k, v]) => `${k}=${formatAttr(v)}`)
        .join(", ");
      const resolvedItem = outgoing.find(
        (item) =>
          item.source_span_id === span.span_id &&
          item.target_trace_id === lk.trace_id &&
          item.target_span_id === lk.span_id,
      );
      if (resolvedItem && resolvedItem.resolved) {
        const jumpBtn = el("button", {
          type: "button",
          className: "link-jump-btn",
        }, [
          el("span", {
            className: "mono",
            textContent: `${t("linkJumpPrefix")}${resolvedItem.target_trace_id}:${resolvedItem.target_span_id}`,
          }),
          el("span", {
            className: `badge ${resolvedItem.target_status === "error" ? "badge-err" : "badge-ok"}`,
            textContent: `${resolvedItem.target_service_name || "unknown"}:${resolvedItem.target_span_name || ""} (${resolvedItem.target_duration_formatted || "0s"})`,
          }),
        ]);
        jumpBtn.addEventListener("click", () => {
          jumpToLinkedSpan(resolvedItem.target_trace_id, resolvedItem.target_span_id);
        });
        linkBox.appendChild(jumpBtn);
      } else {
        linkBox.appendChild(
          el("div", { className: "link-external-row" }, [
            el("span", {
              className: "mono",
              textContent: `${lk.trace_id}:${lk.span_id}${attrs ? ` (${attrs})` : ""}`,
            }),
            el("span", { className: "badge badge-neutral", textContent: t("linkExternal") }),
          ]),
        );
      }
    }
    body.appendChild(linkBox);
  }
}

function jumpToLinkedSpan(traceId, spanId) {
  if (!traceId) return;
  state.selectedTraceId = traceId;
  state.selectedSpanId = spanId || null;
  const wfSel = document.getElementById("waterfall-trace-select");
  if ([...wfSel.options].some((o) => o.value === traceId)) {
    wfSel.value = traceId;
  }
  activateTab("tab-waterfall");
  announce(`Jumped to linked trace ${traceId}${spanId ? ` span ${spanId}` : ""}.`);
}

function renderCrossTraceLinks(traceId) {
  const section = document.getElementById("cross-links-section");
  const list = document.getElementById("cross-links-list");
  clearNode(list);
  state.activeTraceLinks = null;
  if (!traceId) {
    section.hidden = true;
    return;
  }
  const resp = JSON.parse(
    engine.trace_links_with_mode_json(state.otlpText, traceId, state.strictOtlp),
  );
  if (!resp.ok || !resp.links) {
    section.hidden = true;
    return;
  }
  const report = resp.links;
  state.activeTraceLinks = report;
  const total = (report.outgoing || []).length + (report.incoming || []).length;
  if (total === 0) {
    section.hidden = true;
    return;
  }
  section.hidden = false;

  const formatAttrs = (attrs) =>
    Object.entries(attrs || {})
      .map(([k, v]) => `${k}=${typeof v === "object" && v !== null ? JSON.stringify(v) : String(v)}`)
      .join(", ");

  for (const item of report.outgoing || []) {
    const attrs = formatAttrs(item.attributes);
    if (item.resolved) {
      const btn = el("button", { type: "button", className: "link-jump-btn", "data-link-target-trace": item.target_trace_id, "data-link-target-span": item.target_span_id }, [
        el("span", {}, [
          el("span", { className: "badge badge-neutral", textContent: t("linkOutgoing") }),
          el("span", {
            className: "mono",
            textContent: ` ${item.source_span_id} -> ${item.target_trace_id}:${item.target_span_id}${attrs ? ` (${attrs})` : ""}`,
          }),
        ]),
        el("span", {
          className: `badge ${item.target_status === "error" ? "badge-err" : "badge-ok"}`,
          textContent: `${item.target_service_name || "unknown"}:${item.target_span_name || ""} (${item.target_duration_formatted || "0s"})`,
        }),
      ]);
      btn.addEventListener("click", () => {
        jumpToLinkedSpan(item.target_trace_id, item.target_span_id);
      });
      list.appendChild(btn);
    } else {
      list.appendChild(
        el("div", { className: "link-external-row" }, [
          el("span", {}, [
            el("span", { className: "badge badge-neutral", textContent: t("linkOutgoing") }),
            el("span", {
              className: "mono",
              textContent: ` ${item.source_span_id} -> ${item.target_trace_id}:${item.target_span_id}${attrs ? ` (${attrs})` : ""}`,
            }),
          ]),
          el("span", { className: "badge badge-warn", textContent: t("linkExternal") }),
        ]),
      );
    }
  }

  for (const item of report.incoming || []) {
    const attrs = formatAttrs(item.attributes);
    const btn = el("button", { type: "button", className: "link-jump-btn", "data-link-target-trace": item.source_trace_id, "data-link-target-span": item.source_span_id }, [
      el("span", {}, [
        el("span", { className: "badge badge-crit", textContent: t("linkIncoming") }),
        el("span", {
          className: "mono",
          textContent: ` ${item.source_trace_id}:${item.source_span_id} -> ${item.target_span_id || traceId}${attrs ? ` (${attrs})` : ""}`,
        }),
      ]),
      el("span", {
        className: "badge badge-neutral",
        textContent: `${item.source_service_name}:${item.source_span_name}`,
      }),
    ]);
    btn.addEventListener("click", () => {
      jumpToLinkedSpan(item.source_trace_id, item.source_span_id);
    });
    list.appendChild(btn);
  }
}

function getWaterfallOnDemand(traceId) {
  if (!traceId) return null;
  const matchedIds = state.matchedIdsByTrace[traceId] || [];
  const cacheKey = `${traceId}|${matchedIds.join(",")}`;
  if (state.waterfallCache[cacheKey]) {
    return state.waterfallCache[cacheKey];
  }
  const resp = JSON.parse(
    engine.trace_waterfall_with_mode_json(
      state.otlpText, traceId, JSON.stringify(matchedIds), state.strictOtlp,
    ),
  );
  if (!resp.ok || !resp.waterfall) return null;
  state.waterfallCache[cacheKey] = resp.waterfall;
  return resp.waterfall;
}

function renderWaterfallForTrace(traceId) {
  const wf = getWaterfallOnDemand(traceId);
  const cpBox = document.getElementById("cp-breakdown");
  const qualityBox = document.getElementById("cp-quality-notes");
  const timeline = document.getElementById("waterfall-timeline");
  clearNode(cpBox);
  clearNode(qualityBox);
  clearNode(timeline);

  if (!wf) {
    qualityBox.hidden = true;
    document.getElementById("cross-links-section").hidden = true;
    state.activeTraceLinks = null;
    cpBox.appendChild(el("div", { className: "empty-state", textContent: "Trace not found." }));
    renderSpanInspector(null);
    return;
  }

  renderCrossTraceLinks(traceId);

  const notes = [...(wf.critical_path.data_quality_notes || [])];
  if (wf.critical_path.unattributed_duration_ns > 0) {
    notes.push(t("unattributedNote")(wf.critical_path.unattributed_duration_formatted));
  }
  if (notes.length > 0) {
    for (const note of notes) {
      qualityBox.appendChild(el("div", { textContent: note }));
    }
    qualityBox.hidden = false;
  } else {
    qualityBox.hidden = true;
  }

  for (const svc of wf.critical_path.service_breakdown) {
    const fill = el("div", { className: "bar-fill" });
    fill.style.width = `${Math.max(2, Math.min(100, svc.pct_of_trace))}%`;
    cpBox.appendChild(
      el("div", { className: "cp-row" }, [
        el("span", { className: "mono", textContent: svc.service_name }),
        el("div", { className: "bar-track" }, [fill]),
        el("span", {
          className: "mono",
          textContent: `${svc.self_time_formatted} (${svc.pct_of_trace}%)`,
        }),
      ]),
    );
  }

  if (!state.selectedSpanId || !wf.spans.some((s) => s.span_id === state.selectedSpanId)) {
    const firstInteresting = wf.spans.find((s) => s.is_matched || s.status === "error") || wf.spans[0];
    state.selectedSpanId = firstInteresting ? firstInteresting.span_id : null;
  }

  for (const sp of wf.spans) {
    const indent = sp.depth > 0 ? `${"  ".repeat(sp.depth - 1)}|- ` : "";
    const prefix = `${sp.is_matched ? "*" : ""}${sp.status === "error" ? "!" : ""}`;
    const barClass =
      sp.status === "error"
        ? "span-bar is-error"
        : sp.is_matched
          ? "span-bar is-matched"
          : sp.is_critical
            ? "span-bar is-critical"
            : "span-bar";
    const bar = el("div", { className: barClass });
    bar.style.left = `${Math.max(0, Math.min(98, sp.start_pct))}%`;
    bar.style.width = `${Math.max(1.5, Math.min(100 - sp.start_pct, sp.width_pct))}%`;

    const rowBtn = el(
      "button",
      {
        type: "button",
        className: "span-row-btn",
        "data-span-id": sp.span_id,
        "aria-pressed": state.selectedSpanId === sp.span_id ? "true" : "false",
      },
      [
        el("span", {
          className: "span-label-cell",
          textContent: `${prefix}${indent}${sp.service_name}:${sp.name}`,
        }),
        el("div", { className: "span-track" }, [bar]),
        el("span", { className: "span-dur-cell", textContent: sp.duration_formatted }),
      ],
    );
    rowBtn.addEventListener("click", () => {
      state.selectedSpanId = sp.span_id;
      for (const btn of timeline.querySelectorAll(".span-row-btn")) {
        btn.setAttribute(
          "aria-pressed",
          btn.getAttribute("data-span-id") === sp.span_id ? "true" : "false",
        );
      }
      renderSpanInspector(sp);
    });
    timeline.appendChild(rowBtn);
  }

  const chosen = wf.spans.find((s) => s.span_id === state.selectedSpanId) || wf.spans[0];
  renderSpanInspector(chosen);
}

function runDiff() {
  const baseId = document.getElementById("diff-base-select").value;
  const candId = document.getElementById("diff-cand-select").value;
  const kpiBox = document.getElementById("diff-summary-kpis");
  const container = document.getElementById("diff-results-container");
  clearNode(kpiBox);
  clearNode(container);

  const res = JSON.parse(
    engine.diff_traces_with_mode_json(state.otlpText, baseId, candId, state.strictOtlp),
  );
  if (!res.ok) {
    container.appendChild(el("div", { className: "alert-banner", role: "alert", textContent: res.error }));
    return;
  }

  const d = res.diff;
  const cards = [
    ["Baseline -> Candidate", `${d.baseline_duration_formatted} -> ${d.candidate_duration_formatted}`],
    ["Delta", d.delta_duration_formatted],
    ["Slowdown Ratio", `${d.duration_ratio}x`],
    ["Spans", `${d.baseline_span_count} -> ${d.candidate_span_count}`],
    ["Errors", `${d.baseline_error_count} -> ${d.candidate_error_count}`],
  ];
  for (const [lbl, val] of cards) {
    kpiBox.appendChild(
      el("div", { className: "kpi-card" }, [
        el("span", { className: "kpi-label", textContent: lbl }),
        el("strong", { className: "kpi-value", textContent: val }),
      ]),
    );
  }

  const svcRows = d.service_deltas.map((s) => [
    el("span", { className: "mono", textContent: s.service_name }),
    el("span", { className: "mono", textContent: `${s.baseline_self_formatted} (${s.baseline_pct}%)` }),
    el("span", { className: "mono", textContent: `${s.candidate_self_formatted} (${s.candidate_pct}%)` }),
    el("span", {
      className: `badge ${s.delta_ns > 0 ? "badge-err" : s.delta_ns < 0 ? "badge-ok" : "badge-neutral"}`,
      textContent: s.delta_formatted,
    }),
  ]);
  container.appendChild(
    el("div", { className: "subpanel" }, [
      makeResponsiveTable(
        "caption-diff-services",
        "Critical-Path Service Shifts",
        ["Service", "Baseline Self Time", "Candidate Self Time", "Delta"],
        svcRows,
      ),
    ]),
  );

  const opRows = d.operation_deltas.map((op) => [
    el("span", {
      className: `badge ${
        op.status_tag === "regressed" || op.status_tag === "added"
          ? "badge-err"
          : op.status_tag === "improved"
            ? "badge-ok"
            : "badge-neutral"
      }`,
      textContent: op.status_tag,
    }),
    el("span", { className: "mono", textContent: `${op.service_name}:${op.span_name}` }),
    el("span", { className: "mono", textContent: `${op.baseline_count} -> ${op.candidate_count}` }),
    el("span", { className: "mono", textContent: `${op.baseline_total_formatted} -> ${op.candidate_total_formatted}` }),
    el("span", { className: "mono", textContent: op.delta_total_formatted }),
    el("span", { className: "mono", textContent: `${op.baseline_errors} -> ${op.candidate_errors}` }),
  ]);
  container.appendChild(
    el("div", { className: "subpanel" }, [
      makeResponsiveTable(
        "caption-diff-ops",
        "Per-Operation Latency & Call-Count Breakdown",
        ["Status", "Operation", "Calls", "Total Duration", "Delta", "Errors"],
        opRows,
      ),
    ]),
  );
}

function renderRedosResults(rows) {
  const chartWrap = document.getElementById("redos-chart-wrap");
  const tableWrap = document.getElementById("redos-table-wrap");
  clearNode(chartWrap);
  clearNode(tableWrap);

  const svgNS = "http://www.w3.org/2000/svg";
  const w = 520;
  const h = 165;
  const padL = 44;
  const padR = 16;
  const padT = 16;
  const padB = 28;
  const maxMs = Math.max(...rows.map((r) => Math.max(r.match_ms, r.reject_ms, 0.5)), 1);

  const svg = document.createElementNS(svgNS, "svg");
  svg.setAttribute("viewBox", `0 0 ${w} ${h}`);
  svg.setAttribute("role", "img");
  svg.setAttribute("class", "redos-svg");
  const titleEl = document.createElementNS(svgNS, "title");
  titleEl.textContent = "Bounded Thompson NFA execution time across Cox regex sizes";
  svg.appendChild(titleEl);

  const axis = document.createElementNS(svgNS, "path");
  axis.setAttribute("d", `M ${padL} ${padT} V ${h - padB} H ${w - padR}`);
  axis.setAttribute("stroke", "currentColor");
  axis.setAttribute("stroke-opacity", "0.35");
  axis.setAttribute("fill", "none");
  svg.appendChild(axis);

  const points = rows.map((r, i) => {
    const x =
      rows.length === 1
        ? (padL + w - padR) / 2
        : padL + (i / (rows.length - 1)) * (w - padL - padR);
    const y = h - padB - (r.match_ms / maxMs) * (h - padT - padB);
    return { x, y, r };
  });

  if (points.length >= 2) {
    const poly = document.createElementNS(svgNS, "polyline");
    poly.setAttribute("points", points.map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(" "));
    poly.setAttribute("fill", "none");
    poly.setAttribute("stroke", "var(--accent)");
    poly.setAttribute("stroke-width", "2.5");
    svg.appendChild(poly);
  }

  for (const p of points) {
    const c = document.createElementNS(svgNS, "circle");
    c.setAttribute("cx", p.x.toFixed(1));
    c.setAttribute("cy", p.y.toFixed(1));
    c.setAttribute("r", "4");
    c.setAttribute("fill", "var(--accent)");
    svg.appendChild(c);

    const lbl = document.createElementNS(svgNS, "text");
    lbl.setAttribute("x", p.x.toFixed(1));
    lbl.setAttribute("y", String(h - 8));
    lbl.setAttribute("text-anchor", "middle");
    lbl.setAttribute("font-size", "11");
    lbl.setAttribute("fill", "currentColor");
    lbl.textContent = `n=${p.r.n}`;
    svg.appendChild(lbl);
  }

  const maxLbl = document.createElementNS(svgNS, "text");
  maxLbl.setAttribute("x", String(padL - 6));
  maxLbl.setAttribute("y", String(padT + 8));
  maxLbl.setAttribute("text-anchor", "end");
  maxLbl.setAttribute("font-size", "10");
  maxLbl.setAttribute("fill", "currentColor");
  maxLbl.textContent = `${maxMs.toFixed(1)}ms`;
  svg.appendChild(maxLbl);

  chartWrap.appendChild(svg);

  const tableRows = rows.map((r) => [
    el("span", { className: "mono", textContent: r.pattern_summary }),
    String(r.instruction_count),
    `${r.compile_ms.toFixed(2)} ms`,
    `${r.match_ms.toFixed(2)} ms (${r.matched_positive ? "match" : "no"})`,
    `${r.reject_ms.toFixed(2)} ms (${r.matched_negative ? "match" : "rejected"})`,
  ]);
  tableWrap.appendChild(
    makeResponsiveTable(
      "caption-redos-table",
      "Thompson NFA Linear Scaling Results",
      ["Pattern", "NFA Insts", "Compile", "Match a^n", "Reject a^(n-1)b"],
      tableRows,
    ),
  );
}

function runRedosSingle(n) {
  const res = JSON.parse(engine.run_redos_probe_json(n));
  if (res.ok) {
    state.redosRows = [res];
    renderRedosResults(state.redosRows);
  }
}

function runRedosSweep() {
  const sizes = [10, 15, 20, 25, 30, 35];
  const rows = [];
  for (const n of sizes) {
    const res = JSON.parse(engine.run_redos_probe_json(n));
    if (res.ok) rows.push(res);
  }
  state.redosRows = rows;
  renderRedosResults(rows);
}

function loadStoreFromText(text, strict = state.strictOtlp) {
  const errBanner = document.getElementById("error-banner");
  const inspected = JSON.parse(engine.inspect_store_with_mode_json(text, strict));
  if (!inspected.ok) {
    errBanner.textContent = inspected.error;
    errBanner.hidden = false;
    return false;
  }
  errBanner.hidden = true;
  state.otlpText = text;
  state.strictOtlp = strict;
  state.waterfallCache = {};
  state.matchedIdsByTrace = {};
  updateStoreKPIs(inspected.stats, inspected.parse_ms, inspected.parse_ms);
  populateTraceSelectors(inspected.stats.traces);
  return true;
}

/** Tells when Tempo's answer differs from what the query literally asks for. */
function renderExplanation(explanation) {
  const note = document.getElementById("literal-note");
  note.hidden = !explanation;
  if (explanation) {
    note.textContent = t("literalNote")(explanation.tempo_spans, explanation.literal_spans);
  }
}

function runCurrentQuery() {
  const query = document.getElementById("query-input").value.trim();
  const errBanner = document.getElementById("error-banner");
  setStale(false);
  if (!query) {
    errBanner.textContent = t("emptyQueryErr");
    errBanner.hidden = false;
    clearExecutionOutputsOnError("syntax", []);
    return;
  }
  const isMetrics = queryLooksLikeMetrics(query);
  const useRange = isMetrics && Boolean(state.metricStep);
  const options = { dialect: state.dialect, strict: state.strictOtlp };
  if (useRange) Object.assign(options, { step: state.metricStep, empty: state.emptyPolicy });
  const analysis = JSON.parse(
    engine.analyze_with_options_json(state.otlpText, query, JSON.stringify(options)),
  );
  if (!analysis.ok) {
    errBanner.textContent = analysis.error;
    errBanner.hidden = false;
    clearExecutionOutputsOnError(analysis.stage || "syntax", analysis.diagnostics || []);
    announce(t("outputNotRun"));
    return;
  }
  errBanner.hidden = true;
  state.lastExecutedQuery = query;
  state.lastAnalysis = analysis;
  const showRangeControls =
    analysis.result &&
    (analysis.result.kind === "metrics" || analysis.result.kind === "range_metrics");
  document.getElementById("range-controls").hidden = !showRangeControls;
  syncRangeControlsUI();
  updateStoreKPIs(analysis.store_stats, analysis.eval_ms, analysis.total_ms);
  renderDiagnostics(analysis.diagnostics || []);
  renderFindingBanner(analysis);
  renderQueryOutput(analysis);
  renderExplanation(analysis.explanation);

  state.matchedIdsByTrace = {};
  state.waterfallCache = {};
  if (analysis.result && analysis.result.kind === "traces") {
    for (const tr of analysis.result.traces) {
      state.matchedIdsByTrace[tr.trace_id] = tr.matched_span_ids || [];
    }
  }
  for (const wf of analysis.waterfalls || []) {
    const ids = state.matchedIdsByTrace[wf.trace_id] || [];
    state.waterfallCache[`${wf.trace_id}|${ids.join(",")}`] = wf;
  }
  if (analysis.result && analysis.result.kind === "traces" && analysis.result.traces.length > 0) {
    state.selectedTraceId = analysis.result.traces[0].trace_id;
    const wfSel = document.getElementById("waterfall-trace-select");
    if ([...wfSel.options].some((o) => o.value === state.selectedTraceId)) {
      wfSel.value = state.selectedTraceId;
    }
  }
  renderWaterfallForTrace(state.selectedTraceId);
  announce(`Query completed in ${analysis.eval_ms.toFixed(2)} ms.`);
}

function activateTab(tabId) {
  state.activeTab = tabId;
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  for (const tab of tabs) {
    const selected = tab.id === tabId;
    tab.setAttribute("aria-selected", selected ? "true" : "false");
    tab.setAttribute("tabindex", selected ? "0" : "-1");
    const panel = document.getElementById(tab.getAttribute("data-panel"));
    if (panel) {
      panel.hidden = !selected;
    }
  }
  if (tabId === "tab-waterfall") {
    renderWaterfallForTrace(state.selectedTraceId);
  } else if (tabId === "tab-diff") {
    runDiff();
  } else if (tabId === "tab-data" && state.redosRows.length === 0) {
    runRedosSweep();
  }
}

function buildShareUrl() {
  const params = new URLSearchParams();
  const q = document.getElementById("query-input").value.trim();
  if (q) params.set("q", q);
  if (state.datasetKind && state.datasetKind !== "otlp" && state.datasetKind !== "custom") {
    params.set("ds", state.datasetKind);
  }
  if (state.dialect === "extended") params.set("dialect", state.dialect);
  if (state.metricStep) params.set("step", state.metricStep);
  if (state.metricStep && state.emptyPolicy && state.emptyPolicy !== "auto") {
    params.set("empty", state.emptyPolicy);
  }
  if (state.selectedTraceId) params.set("trace", state.selectedTraceId);
  if (state.activeTab && state.activeTab !== "tab-results") {
    params.set("tab", state.activeTab.replace(/^tab-/, ""));
  }
  const url = new URL(window.location.href);
  url.hash = params.toString();
  return url.toString();
}

function legacyCopyText(text) {
  const previousFocus = document.activeElement;
  const field = Object.assign(document.createElement("textarea"), { value: text });
  field.setAttribute("readonly", "");
  field.style.cssText = "position:fixed;inset-block-start:0;opacity:0";
  document.body.append(field);
  field.select();
  try {
    return document.execCommand("copy");
  } finally {
    field.remove();
    if (previousFocus && typeof previousFocus.focus === "function") {
      previousFocus.focus({ preventScroll: true });
    }
  }
}

function reportCopyFeedback(button, ok) {
  const tip = button.nextElementSibling;
  clearTimeout(copyTimers.get(button));
  button.removeAttribute("data-copied");
  button.removeAttribute("data-failed");
  let message = ok ? t("copied") : t("copyFailed");
  if (message === lastCopyAnnouncement) {
    message += "\u00A0";
  }
  lastCopyAnnouncement = message;
  tip.textContent = "";
  void button.offsetWidth;
  button.setAttribute(ok ? "data-copied" : "data-failed", "");
  requestAnimationFrame(() => {
    tip.textContent = message;
  });
  copyTimers.set(
    button,
    setTimeout(() => {
      button.removeAttribute("data-copied");
      button.removeAttribute("data-failed");
      tip.textContent = "";
    }, 2000),
  );
}

async function shareCurrentState(button) {
  const shareUrl = buildShareUrl();
  try {
    history.replaceState(null, "", shareUrl);
  } catch {
    window.location.hash = new URL(shareUrl).hash;
  }
  try {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      await navigator.clipboard.writeText(shareUrl);
    } else if (!legacyCopyText(shareUrl)) {
      throw new Error("Copy failed");
    }
    reportCopyFeedback(button, true);
  } catch {
    if (legacyCopyText(shareUrl)) {
      reportCopyFeedback(button, true);
    } else {
      reportCopyFeedback(button, false);
    }
  }
}

function loadSampleByKind(kind, customQuery = null, strict = false) {
  let payload = engine.sample_dataset();
  let defaultQuery = (PRESETS.find((p) => p.id === "agent-guardrail") || PRESETS[0]).query;
  if (kind === "jaeger") {
    payload = engine.sample_jaeger_dataset();
    defaultQuery = "{ span:status = error } | select(resource.service.name, name, span:duration, statusMessage)";
  } else if (kind === "zipkin") {
    payload = engine.sample_zipkin_dataset();
    defaultQuery = "{ span:status = error } | select(resource.service.name, name, span.peer.service, span:duration, statusMessage)";
  }
  state.datasetKind = kind;
  document.getElementById("otlp-textarea").value = payload;
  document.getElementById("strict-otlp-toggle").checked = strict;
  loadStoreFromText(payload, strict);
  const nextQuery = customQuery !== null ? customQuery : defaultQuery;
  document.getElementById("query-input").value = nextQuery;
  const matchedPreset = PRESETS.find((p) => p.query === nextQuery);
  state.activePreset = matchedPreset ? matchedPreset.id : "";
  updatePresetPressedState();
}

function hydrateFromHash() {
  const rawHash = window.location.hash ? window.location.hash.replace(/^#/, "") : "";
  if (!rawHash) return false;
  const params = new URLSearchParams(rawHash);
  const ds = params.get("ds");
  const q = params.get("q");
  const step = params.get("step");
  const empty = params.get("empty");
  const trace = params.get("trace");
  const tab = params.get("tab");

  if (!ds && !q && !step && !empty && !trace && !tab) return false;
  setDialect(params.get("dialect"));

  if (ds === "jaeger" || ds === "zipkin" || ds === "otlp") {
    loadSampleByKind(ds, q, ds === "jaeger" || ds === "zipkin");
  } else if (q) {
    document.getElementById("query-input").value = q;
    const matchedPreset = PRESETS.find((p) => p.query === q);
    state.activePreset = matchedPreset ? matchedPreset.id : "";
    updatePresetPressedState();
  }

  if (step !== null) {
    const allowedSteps = ["", "1s", "2s", "5s"];
    state.metricStep = allowedSteps.includes(step) ? step : "";
  }
  if (empty !== null) {
    const allowedEmpty = ["auto", "null", "zero"];
    state.emptyPolicy = allowedEmpty.includes(empty) ? empty : "auto";
  }
  syncRangeControlsUI();
  runCurrentQuery();

  if (trace) {
    const wfSel = document.getElementById("waterfall-trace-select");
    if ([...wfSel.options].some((o) => o.value === trace)) {
      state.selectedTraceId = trace;
      wfSel.value = trace;
      renderWaterfallForTrace(trace);
    }
  }

  const tabMap = {
    results: "tab-results",
    waterfall: "tab-waterfall",
    diff: "tab-diff",
    data: "tab-data",
  };
  if (tab && tabMap[tab]) {
    activateTab(tabMap[tab]);
  }
  return true;
}

function wireTabs() {
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  for (let i = 0; i < tabs.length; i += 1) {
    const tab = tabs[i];
    tab.addEventListener("click", () => activateTab(tab.id));
    tab.addEventListener("keydown", (ev) => {
      let nextIdx = null;
      if (ev.key === "ArrowRight") nextIdx = (i + 1) % tabs.length;
      else if (ev.key === "ArrowLeft") nextIdx = (i - 1 + tabs.length) % tabs.length;
      else if (ev.key === "Home") nextIdx = 0;
      else if (ev.key === "End") nextIdx = tabs.length - 1;
      if (nextIdx !== null) {
        ev.preventDefault();
        tabs[nextIdx].focus();
        activateTab(tabs[nextIdx].id);
      }
    });
  }
}

function init() {
  wireTabs();

  const sample = engine.sample_dataset();
  document.getElementById("otlp-textarea").value = sample;
  loadStoreFromText(sample, false);

  const initialPreset = PRESETS.find((p) => p.id === state.activePreset) || PRESETS[0];
  document.getElementById("query-input").value = initialPreset.query;

  applyLanguage();
  applyTheme("auto");
  if (!hydrateFromHash()) {
    runCurrentQuery();
  }

  window.addEventListener("hashchange", () => {
    hydrateFromHash();
  });

  document.getElementById("btn-share").addEventListener("click", (ev) => {
    shareCurrentState(ev.currentTarget);
  });

  document.getElementById("btn-run").addEventListener("click", runCurrentQuery);
  document.getElementById("dialect-select").addEventListener("change", (ev) => {
    setDialect(ev.target.value);
    runCurrentQuery();
  });
  document.getElementById("metric-step-select").addEventListener("change", (ev) => {
    state.metricStep = ev.target.value;
    syncRangeControlsUI();
    runCurrentQuery();
  });
  document.getElementById("metric-empty-select").addEventListener("change", (ev) => {
    state.emptyPolicy = ev.target.value;
    syncRangeControlsUI();
    if (state.metricStep) runCurrentQuery();
  });
  document.getElementById("btn-format").addEventListener("click", () => {
    const input = document.getElementById("query-input");
    const res = JSON.parse(engine.format_query_json(input.value));
    const errBanner = document.getElementById("error-banner");
    if (!res.ok) {
      errBanner.textContent = res.error;
      errBanner.hidden = false;
      clearExecutionOutputsOnError("syntax", []);
      return;
    }
    errBanner.hidden = true;
    input.value = res.formatted;
    setStale(input.value.trim() !== state.lastExecutedQuery);
    announce("Formatted TraceQL query.");
  });

  const queryInput = document.getElementById("query-input");
  queryInput.addEventListener("input", () => {
    setStale(queryInput.value.trim() !== state.lastExecutedQuery);
  });
  queryInput.addEventListener("keydown", (ev) => {
    if ((ev.ctrlKey || ev.metaKey) && ev.key === "Enter") {
      ev.preventDefault();
      runCurrentQuery();
    }
  });

  document.getElementById("waterfall-trace-select").addEventListener("change", (ev) => {
    state.selectedTraceId = ev.target.value;
    state.selectedSpanId = null;
    renderWaterfallForTrace(state.selectedTraceId);
  });

  document.getElementById("btn-run-diff").addEventListener("click", runDiff);
  document.getElementById("btn-diff-checkout").addEventListener("click", () => {
    const baseSel = document.getElementById("diff-base-select");
    const candSel = document.getElementById("diff-cand-select");
    if (
      [...baseSel.options].some((o) => o.value === "tr-checkout-200") &&
      [...candSel.options].some((o) => o.value === "tr-checkout-502")
    ) {
      baseSel.value = "tr-checkout-200";
      candSel.value = "tr-checkout-502";
      runDiff();
    }
  });
  document.getElementById("btn-diff-agent").addEventListener("click", () => {
    const baseSel = document.getElementById("diff-base-select");
    const candSel = document.getElementById("diff-cand-select");
    if (
      [...baseSel.options].some((o) => o.value === "tr-agent-fast") &&
      [...candSel.options].some((o) => o.value === "tr-agent-n-plus-one")
    ) {
      baseSel.value = "tr-agent-fast";
      candSel.value = "tr-agent-n-plus-one";
      runDiff();
    }
  });

  document.getElementById("btn-apply-data").addEventListener("click", () => {
    const raw = document.getElementById("otlp-textarea").value;
    const strict = document.getElementById("strict-otlp-toggle").checked;
    if (loadStoreFromText(raw, strict)) {
      state.datasetKind = "custom";
      runCurrentQuery();
      runDiff();
      announce("Custom trace store indexed.");
    }
  });

  document.getElementById("btn-reset-data").addEventListener("click", () => {
    loadSampleByKind("otlp", null, false);
    runCurrentQuery();
    runDiff();
    announce("Loaded default OTLP NDJSON sample.");
  });

  document.getElementById("btn-sample-jaeger").addEventListener("click", () => {
    loadSampleByKind("jaeger", null, true);
    runCurrentQuery();
    runDiff();
    announce("Loaded Jaeger JSON sample with cross-trace FOLLOWS_FROM link.");
  });

  document.getElementById("btn-sample-zipkin").addEventListener("click", () => {
    loadSampleByKind("zipkin", null, true);
    runCurrentQuery();
    runDiff();
    announce("Loaded Zipkin v2 JSON span array sample.");
  });

  document.getElementById("otlp-file-input").addEventListener("change", async (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    const text = await file.text();
    document.getElementById("otlp-textarea").value = text;
    const strict = document.getElementById("strict-otlp-toggle").checked;
    if (loadStoreFromText(text, strict)) {
      state.datasetKind = "custom";
      runCurrentQuery();
      runDiff();
      announce(`Loaded ${file.name}.`);
    }
  });

  const range = document.getElementById("redos-n-range");
  range.addEventListener("input", () => {
    document.getElementById("redos-n-val").textContent = range.value;
  });
  document.getElementById("btn-redos-single").addEventListener("click", () => {
    runRedosSingle(Number(range.value));
  });
  document.getElementById("btn-redos-sweep").addEventListener("click", runRedosSweep);

  document.getElementById("lang-toggle").addEventListener("click", () => {
    state.lang = state.lang === "en" ? "zh" : "en";
    applyLanguage();
    if (state.lastAnalysis) {
      renderDiagnostics(state.lastAnalysis.diagnostics || []);
      renderFindingBanner(state.lastAnalysis);
      renderQueryOutput(state.lastAnalysis);
    } else if (!document.getElementById("error-banner").hidden) {
      clearExecutionOutputsOnError("syntax", []);
    }
    if (state.selectedTraceId) {
      renderWaterfallForTrace(state.selectedTraceId);
    }
  });

  document.getElementById("theme-toggle").addEventListener("click", () => {
    const next = state.theme === "auto" ? "dark" : state.theme === "dark" ? "light" : "auto";
    applyTheme(next);
  });
}

init();
