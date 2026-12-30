///|
test "parse_jaeger_json decodes data[], processes, CHILD_OF, FOLLOWS_FROM links, logs, and exact int64" {
  let jaeger =
    #|{
    #|  "data": [
    #|    {
    #|      "traceID": "4BF92F3577B34DA6A3CE929D0E0E4736",
    #|      "spans": [
    #|        {
    #|          "traceID": "4BF92F3577B34DA6A3CE929D0E0E4736",
    #|          "spanID": "A1B2C3D4E5F60001",
    #|          "operationName": "POST /orders",
    #|          "references": [],
    #|          "startTime": 1735201000000000,
    #|          "duration": 145000,
    #|          "tags": [
    #|            { "key": "span.kind", "type": "string", "value": "server" },
    #|            { "key": "http.status_code", "type": "int64", "value": 202 },
    #|            { "key": "order.snowflake_id", "type": "int64", "value": "9007199254740995" },
    #|            { "key": "sample.rate", "type": "float64", "value": 0.75 },
    #|            { "key": "raw.digest", "type": "binary", "value": "dHJhY2VxbA==" },
    #|            { "key": "otel.status_code", "type": "string", "value": "OK" },
    #|            { "key": "otel.scope.name", "type": "string", "value": "otel.http" },
    #|            { "key": "otel.scope.version", "type": "string", "value": "1.2.0" }
    #|          ],
    #|          "logs": [],
    #|          "processID": "p1"
    #|        },
    #|        {
    #|          "traceID": "4BF92F3577B34DA6A3CE929D0E0E4736",
    #|          "spanID": "A1B2C3D4E5F60002",
    #|          "operationName": "orders.publish",
    #|          "references": [
    #|            { "refType": "CHILD_OF", "traceID": "4bf92f3577b34da6a3ce929d0e0e4736", "spanID": "A1B2C3D4E5F60001" }
    #|          ],
    #|          "startTime": 1735201000035000,
    #|          "duration": 85000,
    #|          "tags": [
    #|            { "key": "span.kind", "type": "string", "value": "producer" }
    #|          ],
    #|          "processID": "p2"
    #|        }
    #|      ],
    #|      "processes": {
    #|        "p1": {
    #|          "serviceName": "order-api",
    #|          "tags": [{ "key": "deployment.environment", "type": "string", "value": "prod" }]
    #|        },
    #|        "p2": { "serviceName": "kafka-producer", "tags": [] }
    #|      }
    #|    },
    #|    {
    #|      "traceID": "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
    #|      "spans": [
    #|        {
    #|          "traceID": "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
    #|          "spanID": "b1c2d3e4f5a60001",
    #|          "operationName": "orders.consume",
    #|          "references": [
    #|            { "refType": "FOLLOWS_FROM", "traceID": "4BF92F3577B34DA6A3CE929D0E0E4736", "spanID": "A1B2C3D4E5F60002" }
    #|          ],
    #|          "startTime": 1735201000250000,
    #|          "duration": 390000,
    #|          "tags": [
    #|            { "key": "span.kind", "type": "string", "value": "consumer" },
    #|            { "key": "error", "type": "bool", "value": true }
    #|          ],
    #|          "logs": [
    #|            {
    #|              "timestamp": 1735201000590000,
    #|              "fields": [
    #|                { "key": "event", "type": "string", "value": "exception" },
    #|                { "key": "message", "type": "string", "value": "inventory lock timeout" }
    #|              ]
    #|            }
    #|          ],
    #|          "processID": "p1"
    #|        }
    #|      ],
    #|      "processes": {
    #|        "p1": { "serviceName": "fulfillment-worker", "tags": [] }
    #|      }
    #|    }
    #|  ]
    #|}
  let store = @model.parse_jaeger_json(jaeger, strict=true)
  assert_eq(store.trace_count(), 2)
  assert_eq(store.span_count(), 3)

  let t1 = store.get_trace("4bf92f3577b34da6a3ce929d0e0e4736").unwrap()
  assert_eq(t1.root_service_name, "order-api")
  assert_eq(t1.trace_duration_ns, 145_000_000L)
  let root = t1.spans[0]
  let child = t1.spans[1]
  assert_eq(root.kind, Server)
  assert_eq(root.status, Ok)
  assert_eq(root.instrumentation_name, "otel.http")
  assert_eq(root.instrumentation_version, "1.2.0")
  assert_eq(
    root.span_attrs.get("order.snowflake_id"),
    Some(Int(9007199254740995L)),
  )
  assert_eq(root.span_attrs.get("sample.rate"), Some(Float(0.75)))
  assert_eq(root.span_attrs.get("raw.digest"), Some(Bytes("dHJhY2VxbA==")))
  assert_eq(
    root.resource_attrs.get("deployment.environment"),
    Some(Str("prod")),
  )
  assert_true(root.is_parent_of(child))
  assert_eq(child.service_name(), "kafka-producer")
  assert_eq(child.kind, Producer)

  let t2 = store.get_trace("7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d").unwrap()
  let cons = t2.spans[0]
  assert_eq(cons.kind, Consumer)
  assert_eq(cons.status, Error)
  assert_eq(cons.status_message, "inventory lock timeout")
  assert_eq(cons.events.length(), 1)
  assert_eq(cons.events[0].name, "exception")
  assert_eq(cons.events[0].time_unix_nano, 1_735_201_000_590_000_000L)
  assert_eq(cons.links.length(), 1)
  assert_eq(cons.links[0].trace_id, "4bf92f3577b34da6a3ce929d0e0e4736")
  assert_eq(cons.links[0].span_id, "a1b2c3d4e5f60002")
  assert_eq(
    cons.links[0].attributes.get("jaeger.ref_type"),
    Some(Str("FOLLOWS_FROM")),
  )

  // Auto-detection must produce identical structure
  let auto_store = @model.parse_traces_auto(jaeger, strict=true)
  assert_eq(auto_store.trace_count(), 2)
  assert_eq(auto_store.span_count(), 3)
}

///|
test "parse_traces_auto decodes single Jaeger trace object and inline process" {
  let single =
    #|{
    #|  "traceID": "trace-j1",
    #|  "spans": [
    #|    {
    #|      "spanID": "sp-j1",
    #|      "operationName": "worker.run",
    #|      "startTime": 1000,
    #|      "duration": 250,
    #|      "process": { "serviceName": "inline-worker", "tags": [] }
    #|    }
    #|  ]
    #|}
  let store = @model.parse_traces_auto(single)
  assert_eq(store.trace_count(), 1)
  let tr = store.get_trace("trace-j1").unwrap()
  assert_eq(tr.root_service_name, "inline-worker")
  assert_eq(tr.trace_duration_ns, 250_000L)
}

///|
test "parse_zipkin_v2_json decodes flat span arrays and nested trace arrays" {
  let flat =
    #|[
    #|  {
    #|    "traceId": "102030405060708090A0B0C0D0E0F001",
    #|    "id": "AA00000000000001",
    #|    "name": "GET /catalog",
    #|    "kind": "SERVER",
    #|    "timestamp": 1735202000000000,
    #|    "duration": 265000,
    #|    "localEndpoint": { "serviceName": "edge-proxy", "ipv4": "10.0.1.12", "port": 443 },
    #|    "tags": { "http.method": "GET", "error": "upstream readonly" },
    #|    "debug": true
    #|  },
    #|  {
    #|    "traceId": "102030405060708090a0b0c0d0e0f001",
    #|    "id": "aa00000000000002",
    #|    "parentId": "AA00000000000001",
    #|    "name": "redis.get",
    #|    "kind": "CLIENT",
    #|    "timestamp": 1735202000015000,
    #|    "duration": 220000,
    #|    "localEndpoint": { "serviceName": "catalog-api", "ipv6": "::1", "port": 8080 },
    #|    "remoteEndpoint": { "serviceName": "redis-cache", "ipv4": "10.0.3.19", "port": 6379 },
    #|    "annotations": [{ "timestamp": 1735202000030000, "value": "cache.miss" }],
    #|    "tags": { "db.system": "redis", "error": "false", "otel.status_code": "OK" },
    #|    "shared": true
    #|  }
    #|]
  let store = @model.parse_zipkin_v2_json(flat, strict=true)
  assert_eq(store.trace_count(), 1)
  assert_eq(store.span_count(), 2)
  let tr = store.get_trace("102030405060708090a0b0c0d0e0f001").unwrap()
  let root = tr.spans[0]
  let child = tr.spans[1]
  assert_true(root.is_parent_of(child))
  assert_eq(root.service_name(), "edge-proxy")
  assert_eq(root.kind, Server)
  assert_eq(root.status, Error)
  assert_eq(root.status_message, "upstream readonly")
  assert_eq(root.resource_attrs.get("net.host.ip"), Some(Str("10.0.1.12")))
  assert_eq(root.resource_attrs.get("net.host.port"), Some(Int(443L)))
  assert_eq(root.span_attrs.get("zipkin.debug"), Some(Bool(true)))

  assert_eq(child.service_name(), "catalog-api")
  assert_eq(child.kind, Client)
  assert_eq(child.status, Ok)
  assert_eq(child.span_attrs.get("peer.service"), Some(Str("redis-cache")))
  assert_eq(child.span_attrs.get("net.peer.port"), Some(Int(6379L)))
  assert_eq(child.span_attrs.get("zipkin.shared"), Some(Bool(true)))
  assert_eq(child.events.length(), 1)
  assert_eq(child.events[0].name, "cache.miss")
  assert_eq(child.events[0].time_unix_nano, 1_735_202_000_030_000_000L)

  // Nested GET /api/v2/traces format `[[span, ...], [span, ...]]` via auto-detect
  let nested =
    #|[
    #|  [{ "traceId": "102030405060708090a0b0c0d0e0f001", "id": "aa00000000000001", "name": "a", "timestamp": 1000, "duration": 100, "localEndpoint": { "serviceName": "svc-a" } }],
    #|  [{ "traceId": "203040506070808090a0b0c0d0e0f002", "id": "bb00000000000001", "name": "b", "timestamp": 2000, "duration": 200, "localEndpoint": { "serviceName": "svc-b" } }]
    #|]
  let nested_store = @model.parse_otlp_auto(nested, strict=true)
  assert_eq(nested_store.trace_count(), 2)
  assert_eq(nested_store.span_count(), 2)
}

///|
test "Jaeger and Zipkin importers enforce schema validation, all-zero rejection, and strict hex IDs" {
  let bad_jaeger : Array[(String, String)] = [
    ("{\"data\": 123}", "data"),
    ("{\"data\": [123]}", "Jaeger trace entry"),
    ("{\"data\": [{\"traceID\": \"t1\", \"spans\": 42}]}", "spans"),
    (
      "{\"data\": [{\"traceID\": \"00000000000000000000000000000000\", \"spans\": [{\"spanID\": \"s1\", \"operationName\": \"op\"}]}]}",
      "all-zero",
    ),
    (
      "{\"data\": [{\"traceID\": \"t1\", \"spans\": [{\"spanID\": \"s1\", \"duration\": -5}]}]}",
      "negative",
    ),
    (
      "{\"data\": [{\"traceID\": \"t1\", \"spans\": [{\"spanID\": \"s1\", \"startTime\": 99999999999999999}]}]}",
      "overflows",
    ),
    (
      "{\"data\": [{\"traceID\": \"t1\", \"spans\": [{\"spanID\": \"s1\", \"tags\": [{\"key\": \"x\", \"type\": \"weird\", \"value\": 1}]}]}]}",
      "unknown Jaeger tag type",
    ),
    (
      "{\"data\": [{\"traceID\": \"t1\", \"spans\": [{\"spanID\": \"s1\", \"references\": 9}]}]}",
      "references",
    ),
    (
      "{\"data\": [{\"traceID\": \"t1\", \"spans\": [{\"spanID\": \"s1\", \"logs\": [123]}]}]}",
      "Jaeger log",
    ),
  ]
  for i = 0; i < bad_jaeger.length(); i = i + 1 {
    let (payload, expected) = bad_jaeger[i]
    let res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
      @model.parse_jaeger_json(payload),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(InvalidSchema(msg)) =>
        assert_true(msg.to_lower().contains(expected.to_lower()))
      _ =>
        fail(
          "Expected Jaeger InvalidSchema containing `\{expected}` for case #\{i}",
        )
    }
  }

  let bad_zipkin : Array[(String, String)] = [
    ("{}", "JSON array"),
    ("[{\"traceId\": \"\", \"id\": \"s1\"}]", "traceId"),
    ("[{\"traceId\": \"t1\", \"id\": \"0000000000000000\"}]", "all-zero"),
    ("[{\"traceId\": \"t1\", \"id\": \"s1\", \"kind\": \"BOGUS\"}]", "kind"),
    ("[{\"traceId\": \"t1\", \"id\": \"s1\", \"duration\": -1}]", "negative"),
    (
      "[{\"traceId\": \"t1\", \"id\": \"s1\", \"localEndpoint\": {\"port\": 70000}}]",
      "port",
    ),
    (
      "[{\"traceId\": \"t1\", \"id\": \"s1\", \"annotations\": 123}]", "annotations",
    ),
    ("[{\"traceId\": \"t1\", \"id\": \"s1\", \"tags\": []}]", "tags"),
    ("[{\"traceId\": \"t1\", \"id\": \"s1\", \"debug\": \"yes\"}]", "debug"),
  ]
  for i = 0; i < bad_zipkin.length(); i = i + 1 {
    let (payload, expected) = bad_zipkin[i]
    let res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
      @model.parse_zipkin_v2_json(payload),
    ) catch {
      e => Err(e)
    }
    match res {
      Err(InvalidSchema(msg)) =>
        assert_true(msg.to_lower().contains(expected.to_lower()))
      _ =>
        fail(
          "Expected Zipkin InvalidSchema containing `\{expected}` for case #\{i}",
        )
    }
  }

  // Strict 32/16-hex rejects short Jaeger/Zipkin IDs
  let short_zipkin = "[{\"traceId\": \"short\", \"id\": \"s1\", \"name\": \"x\"}]"
  let strict_res : Result[@model.TraceStore, @model.OtlpParseError] = Ok(
    @model.parse_traces_auto(short_zipkin, strict=true),
  ) catch {
    e => Err(e)
  }
  assert_true(strict_res is Err(InvalidSchema(_)))
}
