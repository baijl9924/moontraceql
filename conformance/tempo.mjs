// Runs the official Grafana Tempo v2.9.5 release binary and asks it queries over HTTP.
// The binary is a separate program: none of its code is part of this repository.
import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { buildDataset, FIXED_TRACES, RANGE_MS, spansWithin, traceOfSpan } from "./dataset.mjs";
import { normalizeTempoRange, normalizeTempoSearch } from "./compare.mjs";

const VERSION = "2.9.5";
const ARCHIVE = `tempo_${VERSION}_linux_amd64.tar.gz`;
const SHA256 = "c7a4f56f77586699ae3923c114b4a082f452edff550cc66912e3eefc1f88262f";
const URL_BASE = `https://github.com/grafana/tempo/releases/download/v${VERSION}`;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Ports that nothing listens on, so that several runs can share a machine. */
async function freePorts(count) {
  const servers = Array.from({ length: count }, () => net.createServer().listen(0, "127.0.0.1"));
  await Promise.all(servers.map((server) => new Promise((resolve) => server.once("listening", resolve))));
  const ports = servers.map((server) => server.address().port);
  await Promise.all(servers.map((server) => new Promise((resolve) => server.close(resolve))));
  return ports;
}

/** Completes blocks within seconds and never drops them. */
const config = (data, [http, otlp, grpc, gossip]) => `
server:
  http_listen_address: 127.0.0.1
  http_listen_port: ${http}
  grpc_listen_address: 127.0.0.1
  grpc_listen_port: ${grpc}
  log_level: warn
distributor:
  receivers:
    otlp:
      protocols:
        http:
          endpoint: 127.0.0.1:${otlp}
ingester:
  trace_idle_period: 1s
  max_block_duration: 5s
  complete_block_timeout: 24h
  lifecycler:
    address: 127.0.0.1
    ring:
      kvstore: {store: inmemory}
      replication_factor: 1
metrics_generator:
  ring: {kvstore: {store: inmemory}}
  metrics_ingestion_time_range_slack: 8760h
  processor:
    local_blocks:
      flush_to_storage: false
      filter_server_spans: false
      flush_check_period: 1s
      trace_idle_period: 1s
      max_block_duration: 5s
      complete_block_timeout: 24h
  storage: {path: ${data}/generator/wal}
  traces_storage: {path: ${data}/generator/traces, ingestion_time_range_slack: 24h}
query_frontend:
  search: {duration_slo: 5s, query_ingesters_until: 8760h, max_duration: 0}
  metrics: {max_duration: 0, query_backend_after: 8760h}
overrides:
  defaults:
    metrics_generator:
      processors: [local-blocks]
storage:
  trace:
    backend: local
    wal: {path: ${data}/wal, ingestion_time_range_slack: 24h}
    local: {path: ${data}/blocks}
usage_report: {reporting_enabled: false}
memberlist: {bind_addr: [127.0.0.1], bind_port: ${gossip}}
`;

/** Downloads the release once and checks it against the pinned digest. */
async function binary() {
  if (process.env.TEMPO_BINARY) return process.env.TEMPO_BINARY;
  const dir = path.join(process.env.TEMPO_CACHE || path.join(os.tmpdir(), "moontraceql-tempo"), VERSION);
  const archive = path.join(dir, ARCHIVE);
  fs.mkdirSync(dir, { recursive: true });
  if (!fs.existsSync(archive)) {
    const response = await fetch(`${URL_BASE}/${ARCHIVE}`);
    if (!response.ok) throw new Error(`Downloading ${ARCHIVE} failed with HTTP ${response.status}`);
    fs.writeFileSync(archive, Buffer.from(await response.arrayBuffer()));
  }
  const digest = createHash("sha256").update(fs.readFileSync(archive)).digest("hex");
  if (digest !== SHA256) throw new Error(`${archive} has SHA-256 ${digest}, expected ${SHA256}`);
  const unpacked = spawnSync("tar", ["-xzf", archive, "-C", dir, "tempo"]);
  if (unpacked.status !== 0) throw new Error(`Unpacking ${archive} failed: ${unpacked.stderr}`);
  return path.join(dir, "tempo");
}

class Crash extends Error {}

export class Tempo {
  /** Starts a fresh server on free local ports and loads the traces. */
  static async start(traces = FIXED_TRACES) {
    const tempo = new Tempo();
    tempo.traces = traces;
    // Whole minutes keep every step of a range query aligned
    tempo.base = ((BigInt(Date.now()) - 120_000n) / 60_000n) * 60_000n * 1_000_000n;
    tempo.dataset = JSON.stringify(buildDataset(tempo.base, traces));
    tempo.recovery = Promise.resolve();
    await tempo.launch();
    return tempo;
  }

  async launch(attempt = 1) {
    const program = await binary();
    this.home = fs.mkdtempSync(path.join(os.tmpdir(), "tempo-run-"));
    const ports = await freePorts(4);
    this.http = `http://127.0.0.1:${ports[0]}`;
    this.otlp = `http://127.0.0.1:${ports[1]}/v1/traces`;
    fs.writeFileSync(path.join(this.home, "tempo.yaml"), config(path.join(this.home, "data"), ports));
    const log = fs.openSync(path.join(this.home, "tempo.log"), "w");
    const process = spawn(program, [`-config.file=${path.join(this.home, "tempo.yaml")}`], {
      stdio: ["ignore", log, log],
    });
    fs.closeSync(log);
    this.process = process;
    this.exited = undefined;
    process.on("exit", (code) => {
      if (this.process === process) this.exited = code ?? "signal";
    });
    try {
      await this.until("the server is ready", async () => (await fetch(`${this.http}/ready`)).ok);
      await this.load();
    } catch (error) {
      this.kill();
      // Another program can take a port between our choosing and using it
      if (attempt < 5 && /address already in use/.test(this.lastWords())) return this.launch(attempt + 1);
      throw error;
    }
  }

  async until(what, ready) {
    for (let i = 0; i < 120; i++) {
      if (this.exited !== undefined) throw new Error(`Tempo exited (${this.exited}); see ${this.home}/tempo.log`);
      try {
        if (await ready()) return;
      } catch {
        // Not listening yet
      }
      await sleep(1000);
    }
    throw new Error(`Timed out waiting until ${what}; see ${this.home}/tempo.log`);
  }

  async load() {
    const response = await fetch(this.otlp, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: this.dataset,
    });
    if (!response.ok) throw new Error(`Loading the data set failed: ${await response.text()}`);
    await this.until("all spans are queryable", async () => {
      const found = await this.once("{}", "search");
      const counted = await this.once("{} | count_over_time()", "metrics");
      const spans = Object.values(found.traces || {}).flatMap((sets) => sets.flatMap((s) => s.spans)).length;
      const total = (counted.series?.[0]?.points || []).reduce((sum, p) => sum + p[1], 0);
      // Tempo reads its write-ahead log a little differently from the finished
      // blocks that it queries from then on, so wait for those
      if (!this.hasFinishedBlock("blocks") || !this.hasFinishedBlock("generator/traces/single-tenant/blocks")) {
        return false;
      }
      return spans === spansWithin(this.traces, Infinity) && total === spansWithin(this.traces, RANGE_MS);
    });
  }

  hasFinishedBlock(dir) {
    const files = fs.readdirSync(path.join(this.home, "data", dir), { recursive: true });
    return files.some((file) => path.basename(file) === "meta.json");
  }

  async once(query, mode, step = "10s") {
    const second = Number(this.base / 1_000_000_000n);
    const url = new URL(this.http + (mode === "search" ? "/api/search" : "/api/metrics/query_range"));
    const params =
      mode === "search"
        ? { q: query, limit: 1000, spss: 100, start: second - 60, end: second + 180 }
        : { q: query, step, start: second, end: second + RANGE_MS / 1000 };
    for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
    const response = await fetch(url);
    const text = await response.text();
    if (response.status !== 200) return { error: text.trim() };
    const body = JSON.parse(text);
    return mode === "search" ? normalizeTempoSearch(body, traceOfSpan) : normalizeTempoRange(body);
  }

  /** `mode` is "search" or "metrics". Retries dropped connections. */
  async attempt(query, mode, step) {
    for (let attempt = 0; ; attempt++) {
      if (this.exited !== undefined) throw new Crash(this.lastWords());
      try {
        return await this.once(query, mode, step);
      } catch (error) {
        if (attempt === 4) throw new Error(`Tempo did not answer: ${query}`, { cause: error });
        await sleep(400 * (attempt + 1));
      }
    }
  }

  /** Like `attempt`, but answers `{ crash }` for a query that brings Tempo down. */
  async ask(query, mode, step) {
    await this.recovery;
    try {
      return await this.attempt(query, mode, step);
    } catch (error) {
      if (!(error instanceof Crash)) throw error;
    }
    // Any query that was under way may be the cause: ask them again one by one
    const answer = this.recovery.then(async () => {
      if (this.exited !== undefined) {
        this.stop();
        await this.launch();
      }
      try {
        return await this.attempt(query, mode, step);
      } catch (error) {
        if (error instanceof Crash) return { crash: error.message };
        throw error;
      }
    });
    this.recovery = answer.catch(() => {});
    return answer;
  }

  /** What Tempo logged when it crashed. */
  lastWords() {
    const log = fs.readFileSync(path.join(this.home, "tempo.log"), "utf8");
    const panic = log.search(/^(panic|fatal error):/m);
    return panic < 0 ? log.slice(-500) : log.slice(panic, log.indexOf("\n", panic));
  }

  kill() {
    if (this.exited === undefined) this.process.kill("SIGKILL");
  }

  stop() {
    this.kill();
    fs.rmSync(this.home, { recursive: true, force: true });
  }
}
