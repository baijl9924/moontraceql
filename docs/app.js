import * as engine from "./moontraceql_engine.js";

const I18N = {
  en: {
    subtitle: "Pure-MoonBit OpenTelemetry TraceQL v2 Engine (Client-Side JS Build)",
    engineReady: "MoonBit JS Engine Ready",
    heroTitle: "Interactive TraceQL v2 Playground",
    heroDesc:
      "Run OpenTelemetry TraceQL v2 queries, static performance linting, critical-path waterfall analysis, latency diffing, and Thompson NFA ReDoS verification directly in your browser. Zero backend, zero external dependencies.",
    kpiTraces: "Traces",
    kpiSpans: "Spans",
    kpiServices: "Services",
    kpiErrors: "Error Spans",
    kpiLatency: "Engine Time",
    queryHeading: "TraceQL v2 Query & Presets",
    btnFormat: "Format",
    btnRun: "Run Query",
    queryLabel: "TraceQL Expression",
    queryHint:
      "Press Ctrl/Cmd + Enter to execute. Supports 18 intrinsics, 6 attribute scopes, parent.*, 12 structural operators, aggregates, and 8 TraceQL Metrics functions.",
    tabResults: "Results & Linter",
    tabWaterfall: "Waterfall & Critical Path",
    tabDiff: "Trace Latency Diff",
    tabData: "OTLP Data & ReDoS Lab",
    lintHeading: "Static Linter Diagnostics",
    outputHeading: "Query Output",
    selectTrace: "Inspect Trace",
    legendCrit: "Critical path",
    legendMatch: "Query matched",
    legendErr: "Error span",
    cpHeading: "Critical-Path Bottleneck Breakdown",
    timelineHeading: "Interactive Span Timeline",
    timelineHint:
      "Select any span row to inspect its OpenTelemetry attributes, events, links, and Euler-tour coordinates.",
    inspectorHeading: "Span Inspector",
    diffBase: "Baseline Trace",
    diffCand: "Candidate Trace",
    diffPresetCheckout: "Checkout 200 vs 502",
    diffPresetAgent: "Agent Fast vs N+1",
    btnCompare: "Compare",
    dataHeading: "Custom OTLP JSON / Collector NDJSON",
    btnUpload: "Upload File",
    btnReset: "Reset Sample",
    otlpHint:
      "Paste any OpenTelemetry OTLP/JSON (resourceSpans), simplified spans JSON, batch array, or multi-line Collector NDJSON. Everything stays local in your browser.",
    btnApplyData: "Parse & Re-Index Store",
    redosHeading: "Thompson NFA ReDoS Immunity Lab",
    redosBadge: "Guaranteed O(n*m)",
    redosDesc:
      "Classic Cox pathological regex (a?){n}a{n} matched against a^n and rejected on a^(n-1)b. Backtracking engines hang exponentially near n=25; MoonTraceQL executes linearly inside MoonBit's NFA VM.",
    redosParam: "Repetition size n",
    btnRunOnce: "Run n",
    btnRunSweep: "Sweep n=10..35",
    footerNote:
      "MoonTraceQL (Apache-2.0) compiles pure MoonBit source directly to browser ESM via moon build --target js --release --strip web.",
    langSwitch: "中文",
  },
  zh: {
    subtitle: "纯 MoonBit OpenTelemetry TraceQL v2 引擎（浏览器端编译实跑）",
    engineReady: "MoonBit JS 引擎已就绪",
    heroTitle: "MoonTraceQL 交互式在线演练场",
    heroDesc:
      "直接在浏览器中运行 MoonBit 编译生成的 TraceQL v2 查询引擎、静态性能 Linter、关键路径瀑布图、双链路延迟 Diff 与 Thompson NFA 防 ReDoS 实测。零后端、零外部依赖。",
    kpiTraces: "链路数",
    kpiSpans: "Span 数",
    kpiServices: "服务数",
    kpiErrors: "报错 Span",
    kpiLatency: "引擎耗时",
    queryHeading: "TraceQL v2 查询与预设场景",
    btnFormat: "规范格式化",
    btnRun: "运行查询",
    queryLabel: "TraceQL 查询表达式",
    queryHint:
      "按 Ctrl/Cmd + Enter 执行。支持 18 个内置字段、6 种属性作用域、parent.*、12 种结构算子、聚合管道与 8 种 TraceQL Metrics 算子。",
    tabResults: "查询结果与静态检查",
    tabWaterfall: "瀑布图与关键路径",
    tabDiff: "双链路延迟 Diff",
    tabData: "OTLP 数据与 ReDoS 实验",
    lintHeading: "静态语义与性能 Linter 诊断",
    outputHeading: "查询执行输出",
    selectTrace: "选择要诊断的链路",
    legendCrit: "关键路径",
    legendMatch: "查询命中",
    legendErr: "异常 Span",
    cpHeading: "关键路径服务瓶颈占比",
    timelineHeading: "交互式 Span 瀑布时间轴",
    timelineHint: "点击任意 Span 行查看完整 OpenTelemetry 属性、事件、链接与欧拉序树坐标。",
    inspectorHeading: "Span 属性检视器",
    diffBase: "基准链路 (Baseline)",
    diffCand: "对比链路 (Candidate)",
    diffPresetCheckout: "结账 200 vs 502",
    diffPresetAgent: "Agent 正常 vs N+1",
    btnCompare: "执行 Diff 对比",
    dataHeading: "自定义 OTLP JSON / Collector NDJSON",
    btnUpload: "上传本地文件",
    btnReset: "恢复默认样例",
    otlpHint:
      "粘贴或上传标准 OTLP/JSON、多行 Collector NDJSON 或简化 spans JSON，100% 在本地浏览器内解析建索引。",
    btnApplyData: "重新解析并建索引",
    redosHeading: "Thompson NFA 防 ReDoS 线性实测",
    redosBadge: "保证 O(n*m)",
    redosDesc:
      "用经典灾难回溯正则 (a?){n}a{n} 对抗 a^n 与 a^(n-1)b。传统回溯正则在 n=25 附近即指数级卡死，MoonTraceQL 的 NFA 虚拟机保持线性毫秒级完成。",
    redosParam: "重复规模 n",
    btnRunOnce: "测试当前 n",
    btnRunSweep: "扫描 n=10..35",
    footerNote:
      "MoonTraceQL (Apache-2.0) 由纯 MoonBit 源码经 moon build --target js --release --strip web 编译驱动。",
    langSwitch: "EN",
  },
};

const PRESETS = [
  {
    id: "checkout-err",
    labelEn: "Gateway -> Postgres Error",
    labelZh: "网关 -> 数据库报错",
    query:
      '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && status = error } | select(resource.service.name, name, duration, status)',
  },
  {
    id: "agent-guardrail",
    labelEn: "AI Agent MCP Guardrail",
    labelZh: "AI Agent MCP 越权拦截",
    query:
      '{ resource.service.name = "agent-orchestrator" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ "^sql_.*" && status = error } | select(resource.service.name, span.gen_ai.tool.name, statusMessage)',
  },
  {
    id: "agent-nplus1",
    labelEn: "AI Agent N+1 Tool Loop",
    labelZh: "AI Agent N+1 工具循环",
    query:
      '{ resource.service.name = "mcp-search-server" } | count() >= 3 | select(span.gen_ai.tool.name, duration, status)',
  },
  {
    id: "healthy-check",
    labelEn: "Healthy (!>> error)",
    labelZh: "健康链路 (!>> error)",
    query:
      '{ resource.service.name = "api-gateway" } !>> { status = error } | select(resource.service.name, span.http.status_code, duration)',
  },
  {
    id: "event-parent",
    labelEn: "Event + Parent Scope",
    labelZh: "事件 + 父作用域联动",
    query:
      '{ event:name = "exception" && parent.resource.service.name = "api-gateway" } | select(resource.service.name, event.exception.type, span.retries)',
  },
  {
    id: "metrics-p95",
    labelEn: "Metrics: P95 by Service",
    labelZh: "指标: 分服务 P95 延迟",
    query: "{} | quantile_over_time(duration, 0.95) by (resource.service.name)",
  },
  {
    id: "metrics-hist",
    labelEn: "Metrics: Latency Histogram",
    labelZh: "指标: 支付延迟直方图",
    query: '{ resource.service.name = "payment-svc" } | histogram_over_time(duration)',
  },
  {
    id: "linter-demo",
    labelEn: "Linter Anti-Patterns",
    labelZh: "Linter 静态查错演示",
    query: '{ .service.name =~ ".*" } >> {} >> { duration > "slow" } | select(name, name)',
  },
];

const state = {
  lang: "en",
  theme: "auto",
  otlpText: "",
  activePreset: "agent-guardrail",
  storeWaterfalls: {},
  lastMatchedWaterfalls: {},
  selectedTraceId: "tr-agent-guardrail",
  selectedSpanId: null,
  redosRows: [],
};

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

function applyLanguage() {
  const dict = I18N[state.lang];
  document.documentElement.lang = state.lang === "zh" ? "zh-CN" : "en";
  for (const node of document.querySelectorAll("[data-i18n]")) {
    const key = node.getAttribute("data-i18n");
    if (dict[key]) {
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
      updatePresetPressedState();
      runCurrentQuery();
    });
    bar.appendChild(btn);
  }
}

function updateStoreKPIs(stats, elapsedMs) {
  document.getElementById("kpi-traces").textContent = String(stats.trace_count);
  document.getElementById("kpi-spans").textContent = String(stats.span_count);
  document.getElementById("kpi-services").textContent = String(stats.service_count);
  document.getElementById("kpi-errors").textContent = String(stats.error_span_count);
  if (typeof elapsedMs === "number") {
    document.getElementById("kpi-latency").textContent = `${elapsedMs.toFixed(2)} ms`;
  }
}

function populateTraceSelectors(traces) {
  const ids = traces.map((t) => t.trace_id);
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

function renderDiagnostics(diags) {
  const container = document.getElementById("diagnostics-container");
  const badge = document.getElementById("lint-count-badge");
  clearNode(container);

  badge.textContent = `${diags.length} diagnostic${diags.length === 1 ? "" : "s"}`;
  badge.className = "badge";
  const hasErr = diags.some((d) => d.severity === "error");
  const hasWarn = diags.some((d) => d.severity === "warning");
  badge.classList.add(hasErr ? "badge-err" : hasWarn ? "badge-warn" : "badge-ok");

  if (diags.length === 0) {
    container.appendChild(
      el("div", {
        className: "empty-state",
        textContent:
          state.lang === "zh"
            ? "静态检查通过：0 错误、0 警告。"
            : "Static check passed: 0 errors, 0 warnings.",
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
        ? el("span", { className: "diag-suggestion", textContent: `Suggestion: ${d.suggestion}` })
        : null,
    ]);
    container.appendChild(row);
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
    metaBadge.textContent = "Execution blocked by lint errors";
    metaBadge.className = "badge badge-err";
    container.appendChild(
      el("div", {
        className: "empty-state",
        textContent:
          state.lang === "zh"
            ? "存在静态错误（E001–E006），请修复后重试。"
            : "Execution halted due to static linter errors above. Fix the expression and re-run.",
      }),
    );
    return;
  }

  const result = analysis.result;
  if (result.kind === "traces") {
    metaBadge.textContent = `${result.matched_count} trace(s) matched in ${analysis.eval_ms.toFixed(2)} ms`;
    metaBadge.className = "badge badge-ok";

    if (result.traces.length === 0) {
      container.appendChild(
        el("div", {
          className: "empty-state",
          textContent:
            state.lang === "zh"
              ? "没有匹配到符合条件的链路。"
              : "No traces matched this query.",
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
        textContent: state.lang === "zh" ? "查看瀑布图" : "Open Waterfall",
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
              textContent: `  ${tr.root_service_name}:${tr.root_name}  (${tr.trace_duration_formatted})`,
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
    metaBadge.textContent = `${result.metric_name} · ${result.series.length} series (${analysis.eval_ms.toFixed(2)} ms)`;
    metaBadge.className = "badge badge-ok";

    const maxVal = Math.max(...result.series.map((s) => s.value), 1);
    const barBox = el("div", { className: "cp-bars" });
    for (const s of result.series) {
      const labelEntries = Object.entries(s.labels || {});
      const labelText =
        labelEntries.length === 0
          ? "all spans"
          : labelEntries.map(([k, v]) => `${k}=${v}`).join(", ");
      const pct = Math.max(4, Math.min(100, (s.value / maxVal) * 100));
      const fill = el("div", { className: "bar-fill bar-fill-accent" });
      fill.style.width = `${pct}%`;
      barBox.appendChild(
        el("div", { className: "cp-row" }, [
          el("span", { className: "mono", textContent: labelText }),
          el("div", { className: "bar-track" }, [fill]),
          el("span", { className: "mono", textContent: `${s.formatted_value} (n=${s.sample_count})` }),
        ]),
      );
    }
    container.appendChild(barBox);

    const headers = ["Series Labels", "Value", "Samples"];
    const rowsData = result.series.map((s) => {
      const lbls = Object.entries(s.labels || {})
        .map(([k, v]) => `${k}="${v}"`)
        .join(", ");
      return [
        el("span", { className: "mono", textContent: lbls || "{}" }),
        el("span", { className: "mono", textContent: s.formatted_value }),
        String(s.sample_count),
      ];
    });
    container.appendChild(
      makeResponsiveTable(
        "caption-metrics-series",
        `TraceQL Metrics: ${result.metric_name}`,
        headers,
        rowsData,
      ),
    );

    const histSeries = result.series.filter((s) => s.buckets && s.buckets.length > 0);
    for (let i = 0; i < histSeries.length; i += 1) {
      const s = histSeries[i];
      const bRows = s.buckets.map((b) => [b.le, String(b.count)]);
      container.appendChild(el("div", { className: "subpanel" }, [
        makeResponsiveTable(
          `caption-hist-${i}`,
          `Cumulative Histogram Buckets (${s.formatted_value})`,
          ["Upper Bound (le)", "Cumulative Count"],
          bRows,
        ),
      ]));
    }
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

  const renderAttrSection = (title, obj) => {
    const entries = Object.entries(obj || {});
    if (entries.length === 0) return;
    body.appendChild(el("strong", { textContent: title }));
    const dl = el("dl", { className: "kv-list" });
    for (const [k, v] of entries) {
      dl.appendChild(el("dt", { textContent: k }));
      dl.appendChild(el("dd", { textContent: v === null ? "nil" : String(v) }));
    }
    body.appendChild(dl);
  };

  renderAttrSection("Resource Attributes", span.resource_attrs);
  renderAttrSection("Span Attributes", span.span_attrs);

  if (span.events && span.events.length > 0) {
    body.appendChild(el("strong", { textContent: `Events (${span.events.length})` }));
    for (const ev of span.events) {
      const attrs = Object.entries(ev.attributes || {})
        .map(([k, v]) => `${k}=${v}`)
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
    for (const lk of span.links) {
      const attrs = Object.entries(lk.attributes || {})
        .map(([k, v]) => `${k}=${v}`)
        .join(", ");
      body.appendChild(
        el("p", {
          className: "field-hint mono",
          textContent: `${lk.trace_id}:${lk.span_id}${attrs ? ` (${attrs})` : ""}`,
        }),
      );
    }
  }
}

function renderWaterfallForTrace(traceId) {
  const wf = state.lastMatchedWaterfalls[traceId] || state.storeWaterfalls[traceId];
  const cpBox = document.getElementById("cp-breakdown");
  const timeline = document.getElementById("waterfall-timeline");
  clearNode(cpBox);
  clearNode(timeline);

  if (!wf) {
    cpBox.appendChild(el("div", { className: "empty-state", textContent: "Trace not found." }));
    renderSpanInspector(null);
    return;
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

  const res = JSON.parse(engine.diff_traces_json(state.otlpText, baseId, candId));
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
  titleEl.textContent = "Linear execution time of MoonTraceQL Thompson NFA across pathological regex sizes";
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

function loadStoreFromText(text) {
  const errBanner = document.getElementById("error-banner");
  const inspected = JSON.parse(engine.inspect_store_json(text));
  if (!inspected.ok) {
    errBanner.textContent = inspected.error;
    errBanner.hidden = false;
    return false;
  }
  errBanner.hidden = true;
  state.otlpText = text;
  state.storeWaterfalls = inspected.waterfalls || {};
  updateStoreKPIs(inspected.stats, inspected.parse_ms);
  populateTraceSelectors(inspected.stats.traces);
  return true;
}

function runCurrentQuery() {
  const query = document.getElementById("query-input").value.trim();
  const errBanner = document.getElementById("error-banner");
  if (!query) {
    errBanner.textContent = "Query expression cannot be empty.";
    errBanner.hidden = false;
    return;
  }
  const analysis = JSON.parse(engine.analyze_query_json(state.otlpText, query));
  if (!analysis.ok) {
    errBanner.textContent = analysis.error;
    errBanner.hidden = false;
    renderDiagnostics(analysis.diagnostics || []);
    announce("Query parse or evaluation error.");
    return;
  }
  errBanner.hidden = true;
  updateStoreKPIs(analysis.store_stats, analysis.eval_ms);
  renderDiagnostics(analysis.diagnostics || []);
  renderQueryOutput(analysis);

  state.lastMatchedWaterfalls = {};
  for (const wf of analysis.waterfalls || []) {
    state.lastMatchedWaterfalls[wf.trace_id] = wf;
  }
  if (analysis.waterfalls && analysis.waterfalls.length > 0) {
    state.selectedTraceId = analysis.waterfalls[0].trace_id;
    const wfSel = document.getElementById("waterfall-trace-select");
    if ([...wfSel.options].some((o) => o.value === state.selectedTraceId)) {
      wfSel.value = state.selectedTraceId;
    }
  }
  renderWaterfallForTrace(state.selectedTraceId);
  announce(`Query completed in ${analysis.eval_ms.toFixed(2)} ms.`);
}

function activateTab(tabId) {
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
  if (tabId === "tab-diff") {
    runDiff();
  } else if (tabId === "tab-data" && state.redosRows.length === 0) {
    runRedosSweep();
  }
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
  loadStoreFromText(sample);

  const initialPreset = PRESETS.find((p) => p.id === state.activePreset) || PRESETS[0];
  document.getElementById("query-input").value = initialPreset.query;

  applyLanguage();
  applyTheme("auto");
  runCurrentQuery();
  runDiff();

  document.getElementById("btn-run").addEventListener("click", runCurrentQuery);
  document.getElementById("btn-format").addEventListener("click", () => {
    const input = document.getElementById("query-input");
    const res = JSON.parse(engine.format_query_json(input.value));
    const errBanner = document.getElementById("error-banner");
    if (!res.ok) {
      errBanner.textContent = res.error;
      errBanner.hidden = false;
      return;
    }
    errBanner.hidden = true;
    input.value = res.formatted;
    announce("Formatted TraceQL query.");
  });

  document.getElementById("query-input").addEventListener("keydown", (ev) => {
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
    if (loadStoreFromText(raw)) {
      runCurrentQuery();
      runDiff();
      announce("Custom OTLP store indexed.");
    }
  });

  document.getElementById("btn-reset-data").addEventListener("click", () => {
    const fresh = engine.sample_dataset();
    document.getElementById("otlp-textarea").value = fresh;
    loadStoreFromText(fresh);
    runCurrentQuery();
    runDiff();
  });

  document.getElementById("otlp-file-input").addEventListener("change", async (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    const text = await file.text();
    document.getElementById("otlp-textarea").value = text;
    if (loadStoreFromText(text)) {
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
    runCurrentQuery();
  });

  document.getElementById("theme-toggle").addEventListener("click", () => {
    const next = state.theme === "auto" ? "dark" : state.theme === "dark" ? "light" : "auto";
    applyTheme(next);
  });
}

init();
