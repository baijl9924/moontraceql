# MoonTraceQL

[English](./README.md) · [在线体验](https://baijl9924.github.io/moontraceql/) · [mooncakes.io](https://mooncakes.io/docs/baijl9924/moontraceql)

MoonTraceQL 用 MoonBit 实现了 TraceQL：不启动 Tempo 服务，直接在链路文件上执行查询，结果与 Grafana
Tempo v2.9.5 相同。除标准库外没有依赖，可编译到 Wasm GC、Wasm、JavaScript 和 native。

适合这些场景：

- **CI 断言**：集成测试导出链路后，检查该有的 Span 是否都在；
- **排查空面板**：Grafana 里的 TraceQL 查不到数据时，说明是哪一段条件把结果丢掉了；
- **离线分析**：在本机或浏览器里分析 OTLP、Jaeger、Zipkin 导出文件，数据不出本机；
- **嵌入程序**：在 MoonBit 程序中直接查询链路。

## 示例

结账失败了，是网关下游哪次数据库调用出的问题？

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | select(name, span:duration)'
```

加上 `--expect 1`，命中的链路不是恰好一条时命令以 1 退出，可以直接用在 CI 里；也可以写 `--expect none` 或 `--expect some`。

下面这条查询看起来没错，文件里也确实有状态码 502 的失败请求，但 Tempo 什么都查不到。MoonTraceQL 会给出同样的空结果，并说明原因：

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  '{ !(span:status = ok) && 400 <= span.http.status_code }'
```

```text
Matched 0 trace(s):

Read literally, this query matches 1 span(s); Tempo v2.9.5 returns 0:
  [warning W009] … Tempo v2.9.5 looks up only spans where `status = ok` holds, and the negation then drops them (suggestion: Write `status != ok`)
  [warning W008] … Tempo v2.9.5 looks up spans for `400 <= span.http.status_code` as `span.http.status_code <= 400`, so most matches are lost (suggestion: Write `span.http.status_code >= 400`)
```

## 与 Tempo v2.9.5 的一致性

兼容范围是该版本的整个 TraceQL 语言：Tempo 接受的查询都接受，拒绝的都拒绝，结果相同。Tempo 先按查询中的条件取数，再对取到的数据求值，
许多文档没有写明的行为由此产生；MoonTraceQL 对这两步都做了实现。

验证方式是与官方发布的二进制逐条比较：

- [CI](.github/workflows/ci.yml) 下载 Tempo v2.9.5，写入专门构造的和随机生成的链路，比较 1,600 多条固定查询、43,245 条结构连接和 4,500 条生成的查询，有一条不同就失败；
- `moon test` 在四个目标上回放记录下来的 Tempo 答案，不需要服务；
- 想换多少新查询、新链路都可以：`node conformance/check.mjs --random 20000 --seed 7 --traces 7`。

[CONFORMANCE.md](./CONFORMANCE.md) 逐条列出容易不一致的地方和两边相同的结果。比较的方法、判定标准，以及少数连 Tempo
自己每次结果都不同的查询，见 [conformance/README.md](./conformance/README.md)。

不在项目范围内的是 Tempo 的 HTTP API、存储和数据接入。查询在已加载的全部链路上执行，每条链路都视为完整。查询、正则和结果的大小都有上限，见
[RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md)。

`--dialect extended` 按字面对每个 Span 求值，不带 Tempo 取数的影响，并增加 `parent.*`、`childCount` 和聚合之间的算术。

命令行、库用法、诊断代码表与代码结构见[英文 README](./README.md)。

## 许可证

Apache-2.0。本项目依据公开文档和发布版二进制的可观察行为独立实现，不含 Tempo（AGPL-3.0-only）的源码或测试，与 Grafana Labs 无关。

历史说明：提交 `db9ab32` 和 `941f6c3` 曾包含一个从 Tempo v2.9.5 移植的测试文件，已在 `7133233` 删除，不在当前代码和任何已发布的包中；它在那两个历史提交里仍适用
AGPL-3.0-only。
