///|
/// Returns a realistic multi-trace OpenTelemetry OTLP/JSON dataset combining:
/// 1. `tr-checkout-502`: E-commerce checkout trace with Stripe payment timeout & Postgres lock wait
/// 2. `tr-checkout-200`: Healthy fast checkout trace
/// 3. `tr-agent-guardrail`: AI Agent (OpenTelemetry GenAI semantic conventions) multi-tool trace
///    where an LLM calls an MCP SQL tool that fails, retries, and succeeds.
pub fn sample_otlp_dataset() -> String {
  let json =
    #|{
    #|  "resourceSpans": [
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "api-gateway" } },
    #|          { "key": "deployment.environment", "value": { "stringValue": "prod" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.http.server", "version": "1.24.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-checkout-502",
    #|              "spanId": "gw-01",
    #|              "name": "POST /api/v2/checkout",
    #|              "kind": 2,
    #|              "startTimeUnixNano": "1735200000000000000",
    #|              "endTimeUnixNano":   "1735200000620000000",
    #|              "attributes": [
    #|                { "key": "http.method", "value": { "stringValue": "POST" } },
    #|                { "key": "http.status_code", "value": { "intValue": "502" } },
    #|                { "key": "tenant.tier", "value": { "stringValue": "enterprise" } }
    #|              ],
    #|              "status": { "code": 2, "message": "upstream payment timeout" }
    #|            },
    #|            {
    #|              "traceId": "tr-checkout-200",
    #|              "spanId": "gw-02",
    #|              "name": "POST /api/v2/checkout",
    #|              "kind": 2,
    #|              "startTimeUnixNano": "1735200002000000000",
    #|              "endTimeUnixNano":   "1735200002110000000",
    #|              "attributes": [
    #|                { "key": "http.method", "value": { "stringValue": "POST" } },
    #|                { "key": "http.status_code", "value": { "intValue": "200" } },
    #|                { "key": "tenant.tier", "value": { "stringValue": "pro" } }
    #|              ],
    #|              "status": { "code": 1 }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "auth-svc" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.grpc", "version": "1.24.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-checkout-502",
    #|              "spanId": "auth-01",
    #|              "parentSpanId": "gw-01",
    #|              "name": "jwt.verify",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200000010000000",
    #|              "endTimeUnixNano":   "1735200000055000000",
    #|              "status": { "code": 1 }
    #|            },
    #|            {
    #|              "traceId": "tr-checkout-200",
    #|              "spanId": "auth-02",
    #|              "parentSpanId": "gw-02",
    #|              "name": "jwt.verify",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200002008000000",
    #|              "endTimeUnixNano":   "1735200002030000000",
    #|              "status": { "code": 1 }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "payment-svc" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.payment", "version": "2.1.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-checkout-502",
    #|              "spanId": "pay-01",
    #|              "parentSpanId": "gw-01",
    #|              "name": "payment.charge",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200000065000000",
    #|              "endTimeUnixNano":   "1735200000590000000",
    #|              "attributes": [
    #|                { "key": "payment.provider", "value": { "stringValue": "stripe" } },
    #|                { "key": "retries", "value": { "intValue": "3" } }
    #|              ],
    #|              "status": { "code": 2, "message": "deadline exceeded" },
    #|              "events": [
    #|                {
    #|                  "name": "exception",
    #|                  "timeUnixNano": "1735200000585000000",
    #|                  "attributes": [
    #|                    { "key": "exception.type", "value": { "stringValue": "DeadlineExceeded" } }
    #|                  ]
    #|                }
    #|              ]
    #|            },
    #|            {
    #|              "traceId": "tr-checkout-200",
    #|              "spanId": "pay-02",
    #|              "parentSpanId": "gw-02",
    #|              "name": "payment.charge",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200002035000000",
    #|              "endTimeUnixNano":   "1735200002095000000",
    #|              "attributes": [
    #|                { "key": "payment.provider", "value": { "stringValue": "stripe" } },
    #|                { "key": "retries", "value": { "intValue": "0" } }
    #|              ],
    #|              "status": { "code": 1 }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "postgres-ledger" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.pg", "version": "1.9.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-checkout-502",
    #|              "spanId": "db-01",
    #|              "parentSpanId": "pay-01",
    #|              "name": "SELECT ledger FOR UPDATE",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200000100000000",
    #|              "endTimeUnixNano":   "1735200000540000000",
    #|              "attributes": [
    #|                { "key": "db.system", "value": { "stringValue": "postgresql" } },
    #|                { "key": "db.operation", "value": { "stringValue": "SELECT" } }
    #|              ],
    #|              "status": { "code": 2, "message": "lock_timeout exceeded" }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "agent-orchestrator" } },
    #|          { "key": "deployment.environment", "value": { "stringValue": "prod" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.genai.agent", "version": "0.9.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-agent-guardrail",
    #|              "spanId": "ag-root",
    #|              "name": "agent.plan_and_execute",
    #|              "kind": 2,
    #|              "startTimeUnixNano": "1735200005000000000",
    #|              "endTimeUnixNano":   "1735200006450000000",
    #|              "attributes": [
    #|                { "key": "gen_ai.system", "value": { "stringValue": "gemini" } },
    #|                { "key": "gen_ai.request.model", "value": { "stringValue": "gemini-2.5-pro" } },
    #|                { "key": "gen_ai.usage.input_tokens", "value": { "intValue": "2400" } },
    #|                { "key": "gen_ai.usage.output_tokens", "value": { "intValue": "1150" } }
    #|              ],
    #|              "status": { "code": 1 }
    #|            },
    #|            {
    #|              "traceId": "tr-agent-guardrail",
    #|              "spanId": "ag-llm-1",
    #|              "parentSpanId": "ag-root",
    #|              "name": "gen_ai.chat",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200005020000000",
    #|              "endTimeUnixNano":   "1735200005580000000",
    #|              "attributes": [
    #|                { "key": "gen_ai.request.model", "value": { "stringValue": "gemini-2.5-pro" } },
    #|                { "key": "gen_ai.usage.output_tokens", "value": { "intValue": "620" } }
    #|              ],
    #|              "status": { "code": 1 }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "resource": {
    #|        "attributes": [
    #|          { "key": "service.name", "value": { "stringValue": "mcp-sql-server" } }
    #|        ]
    #|      },
    #|      "scopeSpans": [
    #|        {
    #|          "scope": { "name": "otel.mcp", "version": "0.5.0" },
    #|          "spans": [
    #|            {
    #|              "traceId": "tr-agent-guardrail",
    #|              "spanId": "ag-tool-1",
    #|              "parentSpanId": "ag-root",
    #|              "name": "mcp.tool.call",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200005600000000",
    #|              "endTimeUnixNano":   "1735200005920000000",
    #|              "attributes": [
    #|                { "key": "gen_ai.tool.name", "value": { "stringValue": "sql_readonly_query" } },
    #|                { "key": "db.rows_returned", "value": { "intValue": "0" } }
    #|              ],
    #|              "status": { "code": 2, "message": "permission denied on table payroll" }
    #|            },
    #|            {
    #|              "traceId": "tr-agent-guardrail",
    #|              "spanId": "ag-tool-2",
    #|              "parentSpanId": "ag-root",
    #|              "name": "mcp.tool.call",
    #|              "kind": 3,
    #|              "startTimeUnixNano": "1735200005960000000",
    #|              "endTimeUnixNano":   "1735200006380000000",
    #|              "attributes": [
    #|                { "key": "gen_ai.tool.name", "value": { "stringValue": "sql_analytics_view" } },
    #|                { "key": "db.rows_returned", "value": { "intValue": "42" } }
    #|              ],
    #|              "status": { "code": 1 }
    #|            }
    #|          ]
    #|        }
    #|      ]
    #|    }
    #|  ]
    #|}
  json
}

///|
/// Returns a 5-trace OTLP NDJSON dataset (OpenTelemetry Collector file exporter format)
/// pairing healthy baselines against regressed traces for interactive diffing and metrics:
/// 1. `tr-checkout-200` (110ms healthy checkout) vs `tr-checkout-502` (620ms Postgres lock wait)
/// 2. `tr-agent-fast` (680ms clean GenAI agent) vs `tr-agent-n-plus-one` (2.34s N+1 MCP tool loop)
/// 3. `tr-agent-guardrail` (1.45s GenAI agent hitting SQL permission guardrail + recovery)
pub fn extended_otlp_ndjson_dataset() -> String {
  let line1 =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"api-gateway"}},{"key":"deployment.environment","value":{"stringValue":"prod"}}]},"scopeSpans":[{"scope":{"name":"otel.http.server","version":"1.24.0"},"spans":[{"traceId":"tr-checkout-502","spanId":"gw-01","name":"POST /api/v2/checkout","kind":2,"startTimeUnixNano":"1735200000000000000","endTimeUnixNano":"1735200000620000000","attributes":[{"key":"http.method","value":{"stringValue":"POST"}},{"key":"http.status_code","value":{"intValue":"502"}},{"key":"tenant.tier","value":{"stringValue":"enterprise"}}],"status":{"code":2,"message":"upstream payment timeout"}},{"traceId":"tr-checkout-200","spanId":"gw-02","name":"POST /api/v2/checkout","kind":2,"startTimeUnixNano":"1735200002000000000","endTimeUnixNano":"1735200002110000000","attributes":[{"key":"http.method","value":{"stringValue":"POST"}},{"key":"http.status_code","value":{"intValue":"200"}},{"key":"tenant.tier","value":{"stringValue":"pro"}}],"status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"auth-svc"}}]},"scopeSpans":[{"scope":{"name":"otel.grpc","version":"1.24.0"},"spans":[{"traceId":"tr-checkout-502","spanId":"auth-01","parentSpanId":"gw-01","name":"jwt.verify","kind":3,"startTimeUnixNano":"1735200000010000000","endTimeUnixNano":"1735200000055000000","status":{"code":1}},{"traceId":"tr-checkout-200","spanId":"auth-02","parentSpanId":"gw-02","name":"jwt.verify","kind":3,"startTimeUnixNano":"1735200002008000000","endTimeUnixNano":"1735200002030000000","status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"payment-svc"}}]},"scopeSpans":[{"scope":{"name":"otel.payment","version":"2.1.0"},"spans":[{"traceId":"tr-checkout-502","spanId":"pay-01","parentSpanId":"gw-01","name":"payment.charge","kind":3,"startTimeUnixNano":"1735200000065000000","endTimeUnixNano":"1735200000590000000","attributes":[{"key":"payment.provider","value":{"stringValue":"stripe"}},{"key":"retries","value":{"intValue":"3"}}],"status":{"code":2,"message":"deadline exceeded"},"events":[{"name":"exception","timeUnixNano":"1735200000585000000","attributes":[{"key":"exception.type","value":{"stringValue":"DeadlineExceeded"}}]}]},{"traceId":"tr-checkout-200","spanId":"pay-02","parentSpanId":"gw-02","name":"payment.charge","kind":3,"startTimeUnixNano":"1735200002035000000","endTimeUnixNano":"1735200002095000000","attributes":[{"key":"payment.provider","value":{"stringValue":"stripe"}},{"key":"retries","value":{"intValue":"0"}}],"status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"postgres-ledger"}}]},"scopeSpans":[{"scope":{"name":"otel.pg","version":"1.9.0"},"spans":[{"traceId":"tr-checkout-502","spanId":"db-01","parentSpanId":"pay-01","name":"SELECT ledger FOR UPDATE","kind":3,"startTimeUnixNano":"1735200000100000000","endTimeUnixNano":"1735200000540000000","attributes":[{"key":"db.system","value":{"stringValue":"postgresql"}},{"key":"db.operation","value":{"stringValue":"SELECT"}}],"status":{"code":2,"message":"lock_timeout exceeded"}}]}]}]}
  let line2 =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"agent-orchestrator"}},{"key":"deployment.environment","value":{"stringValue":"prod"}}]},"scopeSpans":[{"scope":{"name":"otel.genai.agent","version":"0.9.0"},"spans":[{"traceId":"tr-agent-guardrail","spanId":"ag-root","name":"agent.plan_and_execute","kind":2,"startTimeUnixNano":"1735200005000000000","endTimeUnixNano":"1735200006450000000","attributes":[{"key":"gen_ai.system","value":{"stringValue":"gemini"}},{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-pro"}},{"key":"gen_ai.usage.input_tokens","value":{"intValue":"2400"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"1150"}}],"status":{"code":1}},{"traceId":"tr-agent-guardrail","spanId":"ag-llm-1","parentSpanId":"ag-root","name":"gen_ai.chat","kind":3,"startTimeUnixNano":"1735200005020000000","endTimeUnixNano":"1735200005580000000","attributes":[{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-pro"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"620"}}],"status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"mcp-sql-server"}}]},"scopeSpans":[{"scope":{"name":"otel.mcp","version":"0.5.0"},"spans":[{"traceId":"tr-agent-guardrail","spanId":"ag-tool-1","parentSpanId":"ag-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200005600000000","endTimeUnixNano":"1735200005920000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"sql_readonly_query"}},{"key":"db.rows_returned","value":{"intValue":"0"}}],"status":{"code":2,"message":"permission denied on table payroll"}},{"traceId":"tr-agent-guardrail","spanId":"ag-tool-2","parentSpanId":"ag-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200005960000000","endTimeUnixNano":"1735200006380000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"sql_analytics_view"}},{"key":"db.rows_returned","value":{"intValue":"42"}}],"status":{"code":1}}]}]}]}
  let line3 =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"agent-orchestrator"}},{"key":"deployment.environment","value":{"stringValue":"prod"}}]},"scopeSpans":[{"scope":{"name":"otel.genai.agent","version":"0.9.0"},"spans":[{"traceId":"tr-agent-fast","spanId":"af-root","name":"agent.plan_and_execute","kind":2,"startTimeUnixNano":"1735200008000000000","endTimeUnixNano":"1735200008680000000","attributes":[{"key":"gen_ai.system","value":{"stringValue":"gemini"}},{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-flash"}},{"key":"gen_ai.usage.input_tokens","value":{"intValue":"980"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"340"}}],"status":{"code":1}},{"traceId":"tr-agent-fast","spanId":"af-llm","parentSpanId":"af-root","name":"gen_ai.chat","kind":3,"startTimeUnixNano":"1735200008020000000","endTimeUnixNano":"1735200008410000000","attributes":[{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-flash"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"340"}}],"status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"mcp-search-server"}}]},"scopeSpans":[{"scope":{"name":"otel.mcp","version":"0.5.0"},"spans":[{"traceId":"tr-agent-fast","spanId":"af-tool-1","parentSpanId":"af-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200008430000000","endTimeUnixNano":"1735200008630000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"vector_batch_search"}},{"key":"search.hits","value":{"intValue":"12"}}],"status":{"code":1}}]}]}]}
  let line4 =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"agent-orchestrator"}},{"key":"deployment.environment","value":{"stringValue":"canary"}}]},"scopeSpans":[{"scope":{"name":"otel.genai.agent","version":"0.10.0-rc1"},"spans":[{"traceId":"tr-agent-n-plus-one","spanId":"an-root","name":"agent.plan_and_execute","kind":2,"startTimeUnixNano":"1735200010000000000","endTimeUnixNano":"1735200012340000000","attributes":[{"key":"gen_ai.system","value":{"stringValue":"gemini"}},{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-pro"}},{"key":"gen_ai.usage.input_tokens","value":{"intValue":"6400"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"1920"}}],"status":{"code":1}},{"traceId":"tr-agent-n-plus-one","spanId":"an-llm-1","parentSpanId":"an-root","name":"gen_ai.chat","kind":3,"startTimeUnixNano":"1735200010030000000","endTimeUnixNano":"1735200010590000000","attributes":[{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-pro"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"710"}}],"status":{"code":1}},{"traceId":"tr-agent-n-plus-one","spanId":"an-llm-2","parentSpanId":"an-root","name":"gen_ai.chat","kind":3,"startTimeUnixNano":"1735200011860000000","endTimeUnixNano":"1735200012310000000","attributes":[{"key":"gen_ai.request.model","value":{"stringValue":"gemini-2.5-pro"}},{"key":"gen_ai.usage.output_tokens","value":{"intValue":"1210"}}],"status":{"code":1}}]}]},{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"mcp-search-server"}}]},"scopeSpans":[{"scope":{"name":"otel.mcp","version":"0.5.0"},"spans":[{"traceId":"tr-agent-n-plus-one","spanId":"an-tool-1","parentSpanId":"an-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200010610000000","endTimeUnixNano":"1735200010920000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"vector_single_lookup"}},{"key":"search.hits","value":{"intValue":"3"}}],"status":{"code":1}},{"traceId":"tr-agent-n-plus-one","spanId":"an-tool-2","parentSpanId":"an-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200010940000000","endTimeUnixNano":"1735200011250000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"vector_single_lookup"}},{"key":"search.hits","value":{"intValue":"3"}}],"status":{"code":1}},{"traceId":"tr-agent-n-plus-one","spanId":"an-tool-3","parentSpanId":"an-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200011270000000","endTimeUnixNano":"1735200011560000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"vector_single_lookup"}},{"key":"search.hits","value":{"intValue":"0"}}],"status":{"code":2,"message":"rate limit 429"}},{"traceId":"tr-agent-n-plus-one","spanId":"an-tool-4","parentSpanId":"an-root","name":"mcp.tool.call","kind":3,"startTimeUnixNano":"1735200011580000000","endTimeUnixNano":"1735200011840000000","attributes":[{"key":"gen_ai.tool.name","value":{"stringValue":"vector_single_lookup"}},{"key":"search.hits","value":{"intValue":"2"}}],"status":{"code":1}}]}]}]}
  "\{line1}\n\{line2}\n\{line3}\n\{line4}"
}
