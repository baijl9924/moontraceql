///|
/// A span link enriched with target resolution metadata from a `TraceStore`.
#derive(Eq, Debug)
pub(all) struct ResolvedSpanLink {
  source_trace_id : String
  source_span_id : String
  source_service_name : String
  source_span_name : String
  target_trace_id : String
  target_span_id : String
  resolved : Bool
  target_service_name : String?
  target_span_name : String?
  target_status : @model.SpanStatus?
  target_duration_ns : Int64?
  attributes : Map[String, @model.AttrValue]
}

///|
/// Cross-trace link inventory for a single trace: outgoing `span.links` emitted by
/// spans in `trace_id`, and incoming links from other traces pointing to `trace_id`.
#derive(Eq, Debug)
pub(all) struct TraceLinksReport {
  trace_id : String
  outgoing : Array[ResolvedSpanLink]
  incoming : Array[ResolvedSpanLink]
  resolved_outgoing_count : Int32
  unresolved_outgoing_count : Int32
  incoming_count : Int32
}

///|
fn clone_link_attrs(
  src : Map[String, @model.AttrValue],
) -> Map[String, @model.AttrValue] {
  let out : Map[String, @model.AttrValue] = Map([])
  src.each(fn(k, v) { out[k] = v })
  out
}

///|
/// Resolves a single `SpanLink` from `source_span` against `store`.
pub fn resolve_span_link(
  store : @model.TraceStore,
  source_span : @model.Span,
  link : @model.SpanLink,
) -> ResolvedSpanLink {
  let target_tid = @model.normalize_id(link.trace_id)
  let target_sid = @model.normalize_id(link.span_id)
  let attrs = clone_link_attrs(link.attributes)
  match store.get_trace(target_tid) {
    None =>
      {
        source_trace_id: source_span.trace_id,
        source_span_id: source_span.span_id,
        source_service_name: source_span.service_name(),
        source_span_name: source_span.name,
        target_trace_id: target_tid,
        target_span_id: target_sid,
        resolved: false,
        target_service_name: None,
        target_span_name: None,
        target_status: None,
        target_duration_ns: None,
        attributes: attrs,
      }
    Some(target_trace) =>
      if target_sid == "" {
        if target_trace.root_index >= 0 {
          let root = target_trace.spans[target_trace.root_index]
          {
            source_trace_id: source_span.trace_id,
            source_span_id: source_span.span_id,
            source_service_name: source_span.service_name(),
            source_span_name: source_span.name,
            target_trace_id: target_trace.trace_id,
            target_span_id: root.span_id,
            resolved: true,
            target_service_name: Some(root.service_name()),
            target_span_name: Some(root.name),
            target_status: Some(root.status),
            target_duration_ns: Some(root.duration_ns()),
            attributes: attrs,
          }
        } else {
          {
            source_trace_id: source_span.trace_id,
            source_span_id: source_span.span_id,
            source_service_name: source_span.service_name(),
            source_span_name: source_span.name,
            target_trace_id: target_trace.trace_id,
            target_span_id: "",
            resolved: true,
            target_service_name: Some(target_trace.root_service_name),
            target_span_name: Some(target_trace.root_name),
            target_status: None,
            target_duration_ns: Some(target_trace.trace_duration_ns),
            attributes: attrs,
          }
        }
      } else {
        match target_trace.span_id_to_index.get(target_sid) {
          Some(sidx) => {
            let target_sp = target_trace.spans[sidx]
            {
              source_trace_id: source_span.trace_id,
              source_span_id: source_span.span_id,
              source_service_name: source_span.service_name(),
              source_span_name: source_span.name,
              target_trace_id: target_trace.trace_id,
              target_span_id: target_sp.span_id,
              resolved: true,
              target_service_name: Some(target_sp.service_name()),
              target_span_name: Some(target_sp.name),
              target_status: Some(target_sp.status),
              target_duration_ns: Some(target_sp.duration_ns()),
              attributes: attrs,
            }
          }
          None =>
            {
              source_trace_id: source_span.trace_id,
              source_span_id: source_span.span_id,
              source_service_name: source_span.service_name(),
              source_span_name: source_span.name,
              target_trace_id: target_trace.trace_id,
              target_span_id: target_sid,
              resolved: false,
              target_service_name: None,
              target_span_name: None,
              target_status: None,
              target_duration_ns: None,
              attributes: attrs,
            }
        }
      }
  }
}

///|
/// Looks up and resolves all outgoing and cross-trace incoming `span.links`
/// associated with `trace_id` inside `store`. Returns `None` if `trace_id` is absent.
pub fn resolve_trace_links(
  store : @model.TraceStore,
  trace_id : String,
) -> TraceLinksReport? {
  let trace = match store.get_trace(trace_id) {
    Some(tr) => tr
    None => return None
  }
  let outgoing : Array[ResolvedSpanLink] = []
  let mut resolved_out = 0
  let mut unresolved_out = 0
  for i = 0; i < trace.dfs_order.length(); i = i + 1 {
    let sp = trace.spans[trace.dfs_order[i]]
    for l = 0; l < sp.links.length(); l = l + 1 {
      let item = resolve_span_link(store, sp, sp.links[l])
      if item.resolved {
        resolved_out = resolved_out + 1
      } else {
        unresolved_out = unresolved_out + 1
      }
      outgoing.push(item)
    }
  }

  let incoming : Array[ResolvedSpanLink] = []
  for t = 0; t < store.traces.length(); t = t + 1 {
    let other = store.traces[t]
    if other.trace_id == trace.trace_id {
      continue
    }
    for i = 0; i < other.dfs_order.length(); i = i + 1 {
      let sp = other.spans[other.dfs_order[i]]
      for l = 0; l < sp.links.length(); l = l + 1 {
        let lk = sp.links[l]
        if @model.normalize_id(lk.trace_id) == trace.trace_id {
          incoming.push(resolve_span_link(store, sp, lk))
        }
      }
    }
  }

  Some({
    trace_id: trace.trace_id,
    outgoing,
    incoming,
    resolved_outgoing_count: resolved_out,
    unresolved_outgoing_count: unresolved_out,
    incoming_count: incoming.length(),
  })
}

///|
/// Resolves every `span.link` across all traces in `store` in deterministic DFS order.
pub fn resolve_all_links(store : @model.TraceStore) -> Array[ResolvedSpanLink] {
  let out : Array[ResolvedSpanLink] = []
  for t = 0; t < store.traces.length(); t = t + 1 {
    let tr = store.traces[t]
    for i = 0; i < tr.dfs_order.length(); i = i + 1 {
      let sp = tr.spans[tr.dfs_order[i]]
      for l = 0; l < sp.links.length(); l = l + 1 {
        out.push(resolve_span_link(store, sp, sp.links[l]))
      }
    }
  }
  out
}

///|
/// Returns the deduplicated IDs of other traces in `store` connected to `trace_id`
/// via resolved outgoing or incoming `span.links`.
pub fn lookup_linked_traces(
  store : @model.TraceStore,
  trace_id : String,
) -> Array[String] {
  let report = match resolve_trace_links(store, trace_id) {
    Some(r) => r
    None => return []
  }
  let seen : Map[String, Bool] = Map([])
  let linked : Array[String] = []
  for i = 0; i < report.outgoing.length(); i = i + 1 {
    let item = report.outgoing[i]
    if item.resolved &&
      item.target_trace_id != report.trace_id &&
      !seen.contains(item.target_trace_id) {
      seen[item.target_trace_id] = true
      linked.push(item.target_trace_id)
    }
  }
  for i = 0; i < report.incoming.length(); i = i + 1 {
    let item = report.incoming[i]
    if item.source_trace_id != report.trace_id &&
      !seen.contains(item.source_trace_id) {
      seen[item.source_trace_id] = true
      linked.push(item.source_trace_id)
    }
  }
  linked
}

///|
fn format_link_attrs(attrs : Map[String, @model.AttrValue]) -> String {
  if attrs.length() == 0 {
    return ""
  }
  let keys : Array[String] = []
  attrs.each(fn(k, _) { keys.push(k) })
  keys.sort()
  let buf = StringBuilder()
  buf.write_string(" [")
  for i = 0; i < keys.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(", ")
    }
    let k = keys[i]
    match attrs.get(k) {
      Some(v) => buf.write_string("\{k}=\{v.to_display_string()}")
      None => ()
    }
  }
  buf.write_char(']')
  buf.to_string()
}

///|
fn format_resolved_link_line(item : ResolvedSpanLink) -> String {
  let target_desc = if item.resolved {
    let svc = item.target_service_name.unwrap_or("unknown")
    let op = item.target_span_name.unwrap_or("")
    let dur = match item.target_duration_ns {
      Some(ns) => @model.format_duration_ns(ns)
      None => "0s"
    }
    let st = match item.target_status {
      Some(s) => ", status=\{s.to_string()}"
      None => ""
    }
    "resolved (\{svc}:\{op}, \{dur}\{st})"
  } else {
    "unresolved (external)"
  }
  let target_ref = if item.target_span_id == "" {
    item.target_trace_id
  } else {
    "\{item.target_trace_id}:\{item.target_span_id}"
  }
  let attrs = format_link_attrs(item.attributes)
  "  - \{item.source_trace_id}:\{item.source_span_id} (\{item.source_service_name}:\{item.source_span_name}) -> \{target_ref} | \{target_desc}\{attrs}"
}

///|
/// Formats a single-trace cross-trace links report into readable terminal output.
pub fn render_trace_links(report : TraceLinksReport) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "Cross-Trace Links for \{report.trace_id} (outgoing=\{report.outgoing.length()} [resolved=\{report.resolved_outgoing_count}, unresolved=\{report.unresolved_outgoing_count}], incoming=\{report.incoming_count}):\n",
  )
  if report.outgoing.length() > 0 {
    buf.write_string("Outgoing links:\n")
    for i = 0; i < report.outgoing.length(); i = i + 1 {
      buf.write_string(format_resolved_link_line(report.outgoing[i]))
      buf.write_char('\n')
    }
  }
  if report.incoming.length() > 0 {
    buf.write_string("Incoming links:\n")
    for i = 0; i < report.incoming.length(); i = i + 1 {
      buf.write_string(format_resolved_link_line(report.incoming[i]))
      buf.write_char('\n')
    }
  }
  if report.outgoing.length() == 0 && report.incoming.length() == 0 {
    buf.write_string("  (no outgoing or incoming span links)\n")
  }
  buf.to_string()
}

///|
/// Formats a store-wide list of resolved span links into readable terminal output.
pub fn render_all_links(links : Array[ResolvedSpanLink]) -> String {
  let buf = StringBuilder()
  let mut resolved = 0
  for i = 0; i < links.length(); i = i + 1 {
    if links[i].resolved {
      resolved = resolved + 1
    }
  }
  buf.write_string(
    "Store Span Links: \{links.length()} total (resolved=\{resolved}, unresolved=\{links.length() - resolved})\n",
  )
  if links.length() == 0 {
    buf.write_string("  (no span links found in loaded store)\n")
  } else {
    for i = 0; i < links.length(); i = i + 1 {
      buf.write_string(format_resolved_link_line(links[i]))
      buf.write_char('\n')
    }
  }
  buf.to_string()
}
