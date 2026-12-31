///|
fn json_obj(entries : Array[(String, Json)]) -> Json {
  let m : Map[String, Json] = Map([])
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    m[k] = v
  }
  Json::object(m)
}

///|
/// Serializes `Int64` losslessly for JSON/JavaScript consumers: values within
/// IEEE-754 safe integer bounds (`[-2^53+1, 2^53-1]`) serialize as JSON numbers;
/// values outside safe range serialize as exact decimal strings.
fn int64_to_json(i : Int64) -> Json {
  if i >= -9007199254740991L && i <= 9007199254740991L {
    Json::number(i.to_double())
  } else {
    Json::string(i.to_string())
  }
}

///|
fn attr_value_to_json(v : @model.AttrValue) -> Json {
  match v {
    Str(s) => Json::string(s)
    Int(i) => int64_to_json(i)
    Float(f) => double_to_json(f)
    Bool(b) => Json::boolean(b)
    Duration(ns) => Json::string(@model.format_duration_ns(ns))
    Status(st) => Json::string(st.to_string())
    Kind(k) => Json::string(k.to_string())
    Array(items) => {
      let arr : Array[Json] = []
      for i = 0; i < items.length(); i = i + 1 {
        arr.push(attr_value_to_json(items[i]))
      }
      Json::array(arr)
    }
    KvList(entries) => {
      let obj : Map[String, Json] = Map([])
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, ev) = entries[i]
        obj[k] = attr_value_to_json(ev)
      }
      Json::object(obj)
    }
    Bytes(b64) => Json::string(b64)
    Nil => Json::null()
  }
}

///|
fn attr_map_to_json(attrs : Map[String, @model.AttrValue]) -> Json {
  let keys : Array[String] = []
  attrs.each(fn(k, _) { keys.push(k) })
  keys.sort()
  let out : Map[String, Json] = Map([])
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    match attrs.get(k) {
      Some(v) => out[k] = attr_value_to_json(v)
      None => ()
    }
  }
  Json::object(out)
}

///|
/// Serializes static linter diagnostics to a JSON array.
pub fn diagnostics_to_json(diags : Array[@linter.Diagnostic]) -> Json {
  let items : Array[Json] = []
  for i = 0; i < diags.length(); i = i + 1 {
    let d = diags[i]
    items.push(
      json_obj([
        ("severity", Json::string(d.severity.to_string())),
        ("code", Json::string(d.code)),
        ("message", Json::string(d.message)),
        ("line", Json::number(d.span.line.to_double())),
        ("col", Json::number(d.span.col.to_double())),
        ("start", Json::number(d.span.start.to_double())),
        ("end", Json::number(d.span.end.to_double())),
        (
          "suggestion",
          match d.suggestion {
            Some(s) => Json::string(s)
            None => Json::null()
          },
        ),
      ]),
    )
  }
  Json::array(items)
}

///|
/// Serializes a `CriticalPathReport` to structured JSON.
pub fn critical_path_to_json(report : @engine.CriticalPathReport) -> Json {
  let segments : Array[Json] = []
  for i = 0; i < report.segments.length(); i = i + 1 {
    let seg = report.segments[i]
    segments.push(
      json_obj([
        ("span_id", Json::string(seg.span_id)),
        ("service_name", Json::string(seg.service_name)),
        ("span_name", Json::string(seg.span_name)),
        ("self_time_ns", Json::number(seg.self_time_ns.to_double())),
        (
          "self_time_formatted",
          Json::string(@model.format_duration_ns(seg.self_time_ns)),
        ),
        ("total_time_ns", Json::number(seg.total_time_ns.to_double())),
        (
          "total_time_formatted",
          Json::string(@model.format_duration_ns(seg.total_time_ns)),
        ),
        ("pct_of_trace", Json::number(seg.pct_of_trace)),
      ]),
    )
  }
  let breakdown : Array[Json] = []
  for i = 0; i < report.service_breakdown.length(); i = i + 1 {
    let svc = report.service_breakdown[i]
    breakdown.push(
      json_obj([
        ("service_name", Json::string(svc.service_name)),
        ("self_time_ns", Json::number(svc.self_time_ns.to_double())),
        (
          "self_time_formatted",
          Json::string(@model.format_duration_ns(svc.self_time_ns)),
        ),
        ("pct_of_trace", Json::number(svc.pct_of_trace)),
      ]),
    )
  }
  let crit_ids : Array[Json] = []
  for i = 0; i < report.critical_span_ids.length(); i = i + 1 {
    crit_ids.push(Json::string(report.critical_span_ids[i]))
  }
  let notes_json : Array[Json] = []
  for i = 0; i < report.data_quality_notes.length(); i = i + 1 {
    notes_json.push(Json::string(report.data_quality_notes[i]))
  }
  json_obj([
    ("trace_id", Json::string(report.trace_id)),
    ("total_duration_ns", int64_to_json(report.total_duration_ns)),
    (
      "total_duration_formatted",
      Json::string(@model.format_duration_ns(report.total_duration_ns)),
    ),
    (
      "selected_root_duration_ns",
      int64_to_json(report.selected_root_duration_ns),
    ),
    ("attributed_duration_ns", int64_to_json(report.attributed_duration_ns)),
    ("unattributed_duration_ns", int64_to_json(report.unattributed_duration_ns)),
    (
      "unattributed_duration_formatted",
      Json::string(@model.format_duration_ns(report.unattributed_duration_ns)),
    ),
    ("root_count", Json::number(report.root_count.to_double())),
    ("orphan_count", Json::number(report.orphan_count.to_double())),
    ("clock_skew_count", Json::number(report.clock_skew_count.to_double())),
    ("data_quality_notes", Json::array(notes_json)),
    ("critical_span_ids", Json::array(crit_ids)),
    ("segments", Json::array(segments)),
    ("service_breakdown", Json::array(breakdown)),
  ])
}

///|
/// Serializes a trace into structured waterfall timeline data (including DFS order,
/// relative timing percentages, critical-path markers, and span attributes/events/links).
pub fn trace_waterfall_to_json(
  trace : @model.Trace,
  matched_span_ids~ : Array[String] = [],
) -> Json {
  let matched_set : Map[String, Bool] = Map([])
  for i = 0; i < matched_span_ids.length(); i = i + 1 {
    matched_set[matched_span_ids[i]] = true
  }
  let cp = @engine.compute_critical_path(trace)
  let crit_set : Map[String, Bool] = Map([])
  for i = 0; i < cp.critical_span_ids.length(); i = i + 1 {
    crit_set[cp.critical_span_ids[i]] = true
  }

  let order : Array[Int32] = []
  for i = 0; i < trace.spans.length(); i = i + 1 {
    order.push(i)
  }
  order.sort_by(fn(a, b) {
    trace.spans[a].nested_set_left.compare(trace.spans[b].nested_set_left)
  })

  let trace_start = trace.start_time_unix_nano
  let trace_dur = if trace.trace_duration_ns > 0L {
    trace.trace_duration_ns.to_double()
  } else {
    1.0
  }

  let spans_json : Array[Json] = []
  for i = 0; i < order.length(); i = i + 1 {
    let sp = trace.spans[order[i]]
    let dur = sp.duration_ns()
    let offset_ns = sp.start_time_unix_nano - trace_start
    let start_pct = (offset_ns.to_double() / trace_dur * 10000.0).round() /
      100.0
    let width_pct = (dur.to_double() / trace_dur * 10000.0).round() / 100.0
    let events_json : Array[Json] = []
    for e = 0; e < sp.events.length(); e = e + 1 {
      let ev = sp.events[e]
      events_json.push(
        json_obj([
          ("name", Json::string(ev.name)),
          (
            "time_since_start_formatted",
            Json::string(
              @model.format_duration_ns(
                ev.time_unix_nano - sp.start_time_unix_nano,
              ),
            ),
          ),
          ("attributes", attr_map_to_json(ev.attributes)),
        ]),
      )
    }
    let links_json : Array[Json] = []
    for l = 0; l < sp.links.length(); l = l + 1 {
      let lk = sp.links[l]
      links_json.push(
        json_obj([
          ("trace_id", Json::string(lk.trace_id)),
          ("span_id", Json::string(lk.span_id)),
          ("attributes", attr_map_to_json(lk.attributes)),
        ]),
      )
    }
    spans_json.push(
      json_obj([
        ("span_id", Json::string(sp.span_id)),
        ("parent_span_id", Json::string(sp.parent_span_id)),
        ("service_name", Json::string(sp.service_name())),
        ("name", Json::string(sp.name)),
        ("kind", Json::string(sp.kind.to_string())),
        ("status", Json::string(sp.status.to_string())),
        ("status_message", Json::string(sp.status_message)),
        ("depth", Json::number(sp.depth.to_double())),
        ("child_count", Json::number(sp.children.length().to_double())),
        ("nested_set_left", Json::number(sp.nested_set_left.to_double())),
        ("nested_set_right", Json::number(sp.nested_set_right.to_double())),
        ("nested_set_parent", Json::number(sp.nested_set_parent.to_double())),
        ("offset_ns", Json::number(offset_ns.to_double())),
        ("offset_formatted", Json::string(@model.format_duration_ns(offset_ns))),
        ("duration_ns", Json::number(dur.to_double())),
        ("duration_formatted", Json::string(@model.format_duration_ns(dur))),
        ("start_pct", Json::number(start_pct)),
        ("width_pct", Json::number(width_pct)),
        ("is_critical", Json::boolean(crit_set.contains(sp.span_id))),
        ("is_matched", Json::boolean(matched_set.contains(sp.span_id))),
        ("instrumentation_name", Json::string(sp.instrumentation_name)),
        ("instrumentation_version", Json::string(sp.instrumentation_version)),
        ("resource_attrs", attr_map_to_json(sp.resource_attrs)),
        ("span_attrs", attr_map_to_json(sp.span_attrs)),
        ("events", Json::array(events_json)),
        ("links", Json::array(links_json)),
      ]),
    )
  }

  json_obj([
    ("trace_id", Json::string(trace.trace_id)),
    ("root_service_name", Json::string(trace.root_service_name)),
    ("root_name", Json::string(trace.root_name)),
    ("total_duration_ns", Json::number(trace.trace_duration_ns.to_double())),
    (
      "total_duration_formatted",
      Json::string(@model.format_duration_ns(trace.trace_duration_ns)),
    ),
    ("span_count", Json::number(trace.spans.length().to_double())),
    ("critical_path", critical_path_to_json(cp)),
    ("spans", Json::array(spans_json)),
  ])
}

///|
/// JSON has no infinities or NaN, so they are written as strings.
fn double_to_json(v : Double) -> Json {
  if v.is_nan() || v.is_inf() {
    Json::string(v.to_string())
  } else {
    Json::number(v)
  }
}

///|
/// Labels and group attributes as `{key, value}` pairs: order matters and a
/// name may repeat. Durations are written exactly (`1.600000292s`).
fn named_values_to_json(items : Array[(String, @model.AttrValue)]) -> Json {
  let out : Array[Json] = []
  for i = 0; i < items.length(); i = i + 1 {
    let (name, value) = items[i]
    let shown = match value {
      Duration(ns) => Json::string(@model.format_duration_clock(ns))
      // Tempo names a missing group key
      Nil => Json::string("nil")
      _ => attr_value_to_json(value)
    }
    out.push(Json::object(Map([("key", Json::string(name)), ("value", shown)])))
  }
  Json::array(out)
}

///|
/// Spansets of a matched trace with their group keys and aggregates.
fn spansets_to_json(t : @engine.MatchedTrace) -> Json {
  let position : Map[Int32, String] = Map([])
  for i = 0; i < t.matched_span_indices.length(); i = i + 1 {
    position[t.matched_span_indices[i]] = t.matched_span_ids[i]
  }
  let out : Array[Json] = []
  for i = 0; i < t.spansets.length(); i = i + 1 {
    let ids = t.spansets[i].map(fn(idx) {
      Json::string(position.get(idx).unwrap_or(""))
    })
    out.push(
      json_obj([
        ("span_ids", Json::array(ids)),
        ("attributes", named_values_to_json(t.spanset_attrs[i])),
      ]),
    )
  }
  Json::array(out)
}

///|
/// Serializes `EvalOutput` (matched traces or TraceQL metrics) to structured JSON.
pub fn eval_output_to_json(output : @engine.EvalOutput) -> Json {
  match output {
    TraceResults(traces) => {
      let items : Array[Json] = []
      for i = 0; i < traces.length(); i = i + 1 {
        let t = traces[i]
        let span_ids : Array[Json] = []
        for j = 0; j < t.matched_span_ids.length(); j = j + 1 {
          span_ids.push(Json::string(t.matched_span_ids[j]))
        }
        let rows : Array[Json] = []
        for j = 0; j < t.rows.length(); j = j + 1 {
          let r = t.rows[j]
          let fields : Map[String, Json] = Map([])
          for k = 0; k < r.fields.length(); k = k + 1 {
            let (fk, fv) = r.fields[k]
            fields[fk] = attr_value_to_json(fv)
          }
          rows.push(
            json_obj([
              ("trace_id", Json::string(r.trace_id)),
              ("span_id", Json::string(r.span_id)),
              ("service_name", Json::string(r.service_name)),
              ("span_name", Json::string(r.span_name)),
              ("duration_ns", Json::number(r.duration_ns.to_double())),
              (
                "duration_formatted",
                Json::string(@model.format_duration_ns(r.duration_ns)),
              ),
              ("status", Json::string(r.status.to_string())),
              ("fields", Json::object(fields)),
            ]),
          )
        }
        items.push(
          json_obj([
            ("trace_id", Json::string(t.trace_id)),
            ("root_service_name", Json::string(t.root_service_name)),
            ("root_name", Json::string(t.root_name)),
            ("trace_duration_ns", Json::number(t.trace_duration_ns.to_double())),
            (
              "trace_duration_formatted",
              Json::string(@model.format_duration_ns(t.trace_duration_ns)),
            ),
            ("matched_span_ids", Json::array(span_ids)),
            ("spansets", spansets_to_json(t)),
            ("rows", Json::array(rows)),
          ]),
        )
      }
      json_obj([
        ("kind", Json::string("traces")),
        ("matched_count", Json::number(traces.length().to_double())),
        ("traces", Json::array(items)),
      ])
    }
    MetricResults(m) => {
      let series_items : Array[Json] = []
      for i = 0; i < m.series.length(); i = i + 1 {
        let s = m.series[i]
        let ex_items : Array[Json] = []
        for e = 0; e < s.exemplars.length(); e = e + 1 {
          let ex = s.exemplars[e]
          ex_items.push(
            json_obj([
              ("trace_id", Json::string(ex.trace_id)),
              ("span_id", Json::string(ex.span_id)),
              ("timestamp_ns", int64_to_json(ex.timestamp_ns)),
              (
                "value",
                match ex.value {
                  Some(v) => Json::number(v)
                  None => Json::null()
                },
              ),
            ]),
          )
        }
        series_items.push(
          json_obj([
            ("labels", named_values_to_json(s.labels)),
            (
              "value",
              match s.value {
                Some(v) => double_to_json(v)
                None => Json::null()
              },
            ),
            ("formatted_value", Json::string(s.formatted_value)),
            ("sample_count", Json::number(s.sample_count.to_double())),
            (
              "matched_span_count",
              Json::number(s.matched_span_count.to_double()),
            ),
            ("exemplars", Json::array(ex_items)),
          ]),
        )
      }
      json_obj([
        ("kind", Json::string("metrics")),
        ("mode", Json::string("snapshot")),
        ("metric_name", Json::string(m.metric_name)),
        ("is_duration", Json::boolean(m.is_duration)),
        ("window_secs", Json::number(m.window_secs)),
        ("series", Json::array(series_items)),
      ])
    }
  }
}

///|
/// Serializes a time-bucketed `RangeMetricsResult` to structured JSON (`mode: "range"`).
pub fn range_metrics_to_json(m : @engine.RangeMetricsResult) -> Json {
  let series_items : Array[Json] = []
  for i = 0; i < m.series.length(); i = i + 1 {
    let s = m.series[i]
    let pts : Array[Json] = []
    for b = 0; b < s.points.length(); b = b + 1 {
      let pt = s.points[b]
      pts.push(
        json_obj([
          ("timestamp_ns", int64_to_json(pt.timestamp_ns)),
          ("start_ns", int64_to_json(pt.start_ns)),
          (
            "offset_formatted",
            Json::string(
              @model.format_duration_ns(pt.timestamp_ns - m.start_ns),
            ),
          ),
          (
            "value",
            match pt.value {
              Some(v) => double_to_json(v)
              None => Json::null()
            },
          ),
          ("formatted_value", Json::string(pt.formatted_value)),
          ("sample_count", Json::number(pt.sample_count.to_double())),
          (
            "matched_span_count",
            Json::number(pt.matched_span_count.to_double()),
          ),
        ]),
      )
    }
    series_items.push(
      json_obj([
        ("labels", named_values_to_json(s.labels)),
        ("points", Json::array(pts)),
      ]),
    )
  }
  json_obj([
    ("kind", Json::string("range_metrics")),
    ("mode", Json::string("range")),
    ("metric_name", Json::string(m.metric_name)),
    ("is_duration", Json::boolean(m.is_duration)),
    ("start_ns", int64_to_json(m.start_ns)),
    ("end_ns", int64_to_json(m.end_ns)),
    ("step_ns", int64_to_json(m.step_ns)),
    ("step_formatted", Json::string(@model.format_duration_ns(m.step_ns))),
    ("empty_policy", Json::string(m.empty_policy.to_string())),
    ("bucket_count", Json::number(m.bucket_count.to_double())),
    ("series", Json::array(series_items)),
  ])
}

///|
/// Serializes a `TraceDiffReport` to structured JSON.
pub fn trace_diff_to_json(report : @engine.TraceDiffReport) -> Json {
  let svc_items : Array[Json] = []
  for i = 0; i < report.service_deltas.length(); i = i + 1 {
    let s = report.service_deltas[i]
    svc_items.push(
      json_obj([
        ("service_name", Json::string(s.service_name)),
        ("baseline_self_ns", Json::number(s.baseline_self_ns.to_double())),
        (
          "baseline_self_formatted",
          Json::string(@model.format_duration_ns(s.baseline_self_ns)),
        ),
        ("candidate_self_ns", Json::number(s.candidate_self_ns.to_double())),
        (
          "candidate_self_formatted",
          Json::string(@model.format_duration_ns(s.candidate_self_ns)),
        ),
        ("delta_ns", Json::number(s.delta_ns.to_double())),
        (
          "delta_formatted",
          Json::string(
            if s.delta_ns > 0L {
              "+\{@model.format_duration_ns(s.delta_ns)}"
            } else {
              @model.format_duration_ns(s.delta_ns)
            },
          ),
        ),
        ("baseline_pct", Json::number(s.baseline_pct)),
        ("candidate_pct", Json::number(s.candidate_pct)),
      ]),
    )
  }
  let op_items : Array[Json] = []
  for i = 0; i < report.operation_deltas.length(); i = i + 1 {
    let op = report.operation_deltas[i]
    op_items.push(
      json_obj([
        ("service_name", Json::string(op.service_name)),
        ("span_name", Json::string(op.span_name)),
        ("status_tag", Json::string(op.status_tag)),
        ("baseline_count", Json::number(op.baseline_count.to_double())),
        ("candidate_count", Json::number(op.candidate_count.to_double())),
        ("baseline_total_ns", Json::number(op.baseline_total_ns.to_double())),
        (
          "baseline_total_formatted",
          Json::string(@model.format_duration_ns(op.baseline_total_ns)),
        ),
        ("candidate_total_ns", Json::number(op.candidate_total_ns.to_double())),
        (
          "candidate_total_formatted",
          Json::string(@model.format_duration_ns(op.candidate_total_ns)),
        ),
        ("baseline_avg_ns", Json::number(op.baseline_avg_ns.to_double())),
        (
          "baseline_avg_formatted",
          Json::string(@model.format_duration_ns(op.baseline_avg_ns)),
        ),
        ("candidate_avg_ns", Json::number(op.candidate_avg_ns.to_double())),
        (
          "candidate_avg_formatted",
          Json::string(@model.format_duration_ns(op.candidate_avg_ns)),
        ),
        ("delta_total_ns", Json::number(op.delta_total_ns.to_double())),
        (
          "delta_total_formatted",
          Json::string(
            if op.delta_total_ns > 0L {
              "+\{@model.format_duration_ns(op.delta_total_ns)}"
            } else {
              @model.format_duration_ns(op.delta_total_ns)
            },
          ),
        ),
        ("baseline_errors", Json::number(op.baseline_errors.to_double())),
        ("candidate_errors", Json::number(op.candidate_errors.to_double())),
      ]),
    )
  }
  json_obj([
    ("baseline_trace_id", Json::string(report.baseline_trace_id)),
    ("candidate_trace_id", Json::string(report.candidate_trace_id)),
    (
      "baseline_duration_ns",
      Json::number(report.baseline_duration_ns.to_double()),
    ),
    (
      "baseline_duration_formatted",
      Json::string(@model.format_duration_ns(report.baseline_duration_ns)),
    ),
    (
      "candidate_duration_ns",
      Json::number(report.candidate_duration_ns.to_double()),
    ),
    (
      "candidate_duration_formatted",
      Json::string(@model.format_duration_ns(report.candidate_duration_ns)),
    ),
    ("delta_duration_ns", Json::number(report.delta_duration_ns.to_double())),
    (
      "delta_duration_formatted",
      Json::string(
        if report.delta_duration_ns > 0L {
          "+\{@model.format_duration_ns(report.delta_duration_ns)}"
        } else {
          @model.format_duration_ns(report.delta_duration_ns)
        },
      ),
    ),
    ("duration_ratio", Json::number(report.duration_ratio)),
    (
      "baseline_span_count",
      Json::number(report.baseline_span_count.to_double()),
    ),
    (
      "candidate_span_count",
      Json::number(report.candidate_span_count.to_double()),
    ),
    (
      "baseline_error_count",
      Json::number(report.baseline_error_count.to_double()),
    ),
    (
      "candidate_error_count",
      Json::number(report.candidate_error_count.to_double()),
    ),
    ("service_deltas", Json::array(svc_items)),
    ("operation_deltas", Json::array(op_items)),
  ])
}

///|
/// Serializes a single resolved cross-trace `span.link` to JSON.
pub fn resolved_link_to_json(link : @engine.ResolvedSpanLink) -> Json {
  json_obj([
    ("source_trace_id", Json::string(link.source_trace_id)),
    ("source_span_id", Json::string(link.source_span_id)),
    ("source_service_name", Json::string(link.source_service_name)),
    ("source_span_name", Json::string(link.source_span_name)),
    ("target_trace_id", Json::string(link.target_trace_id)),
    ("target_span_id", Json::string(link.target_span_id)),
    ("resolved", Json::boolean(link.resolved)),
    (
      "target_service_name",
      match link.target_service_name {
        Some(s) => Json::string(s)
        None => Json::null()
      },
    ),
    (
      "target_span_name",
      match link.target_span_name {
        Some(s) => Json::string(s)
        None => Json::null()
      },
    ),
    (
      "target_status",
      match link.target_status {
        Some(st) => Json::string(st.to_string())
        None => Json::null()
      },
    ),
    (
      "target_duration_ns",
      match link.target_duration_ns {
        Some(ns) => int64_to_json(ns)
        None => Json::null()
      },
    ),
    (
      "target_duration_formatted",
      match link.target_duration_ns {
        Some(ns) => Json::string(@model.format_duration_ns(ns))
        None => Json::null()
      },
    ),
    ("attributes", attr_map_to_json(link.attributes)),
  ])
}

///|
/// Serializes a single-trace cross-trace links report to JSON.
pub fn trace_links_to_json(report : @engine.TraceLinksReport) -> Json {
  let outgoing : Array[Json] = []
  for i = 0; i < report.outgoing.length(); i = i + 1 {
    outgoing.push(resolved_link_to_json(report.outgoing[i]))
  }
  let incoming : Array[Json] = []
  for i = 0; i < report.incoming.length(); i = i + 1 {
    incoming.push(resolved_link_to_json(report.incoming[i]))
  }
  json_obj([
    ("trace_id", Json::string(report.trace_id)),
    (
      "resolved_outgoing_count",
      Json::number(report.resolved_outgoing_count.to_double()),
    ),
    (
      "unresolved_outgoing_count",
      Json::number(report.unresolved_outgoing_count.to_double()),
    ),
    ("incoming_count", Json::number(report.incoming_count.to_double())),
    ("outgoing", Json::array(outgoing)),
    ("incoming", Json::array(incoming)),
  ])
}

///|
/// Serializes a store-wide list of resolved span links to JSON.
pub fn all_links_to_json(links : Array[@engine.ResolvedSpanLink]) -> Json {
  let items : Array[Json] = []
  let mut resolved = 0
  for i = 0; i < links.length(); i = i + 1 {
    if links[i].resolved {
      resolved = resolved + 1
    }
    items.push(resolved_link_to_json(links[i]))
  }
  json_obj([
    ("total_count", Json::number(links.length().to_double())),
    ("resolved_count", Json::number(resolved.to_double())),
    ("unresolved_count", Json::number((links.length() - resolved).to_double())),
    ("links", Json::array(items)),
  ])
}

///|
/// Computes a structured summary of all traces, services, and error counts in a `TraceStore`.
pub fn store_stats_to_json(store : @model.TraceStore) -> Json {
  let svc_spans : Map[String, Int32] = Map([])
  let svc_errors : Map[String, Int32] = Map([])
  let svc_names : Array[String] = []
  let traces_json : Array[Json] = []
  let mut total_errors = 0

  for i = 0; i < store.traces.length(); i = i + 1 {
    let tr = store.traces[i]
    let mut tr_errors = 0
    for j = 0; j < tr.spans.length(); j = j + 1 {
      let sp = tr.spans[j]
      let svc = sp.service_name()
      if !svc_spans.contains(svc) {
        svc_names.push(svc)
        svc_spans[svc] = 0
        svc_errors[svc] = 0
      }
      svc_spans[svc] = svc_spans.get(svc).unwrap() + 1
      if sp.status == Error {
        tr_errors = tr_errors + 1
        total_errors = total_errors + 1
        svc_errors[svc] = svc_errors.get(svc).unwrap() + 1
      }
    }
    traces_json.push(
      json_obj([
        ("trace_id", Json::string(tr.trace_id)),
        ("root_service_name", Json::string(tr.root_service_name)),
        ("root_name", Json::string(tr.root_name)),
        ("duration_ns", Json::number(tr.trace_duration_ns.to_double())),
        (
          "duration_formatted",
          Json::string(@model.format_duration_ns(tr.trace_duration_ns)),
        ),
        ("span_count", Json::number(tr.spans.length().to_double())),
        ("error_count", Json::number(tr_errors.to_double())),
      ]),
    )
  }

  svc_names.sort()
  let services_json : Array[Json] = []
  for i = 0; i < svc_names.length(); i = i + 1 {
    let sname = svc_names[i]
    services_json.push(
      json_obj([
        ("service_name", Json::string(sname)),
        ("span_count", Json::number(svc_spans.get(sname).unwrap().to_double())),
        (
          "error_count",
          Json::number(svc_errors.get(sname).unwrap().to_double()),
        ),
      ]),
    )
  }

  json_obj([
    ("trace_count", Json::number(store.trace_count().to_double())),
    ("span_count", Json::number(store.span_count().to_double())),
    ("error_span_count", Json::number(total_errors.to_double())),
    ("service_count", Json::number(svc_names.length().to_double())),
    ("services", Json::array(services_json)),
    ("traces", Json::array(traces_json)),
  ])
}

///|
/// Formats a concise terminal inventory of all traces and services in a `TraceStore`.
pub fn render_store_stats(store : @model.TraceStore) -> String {
  let buf = StringBuilder()
  let mut total_errors = 0
  let svc_set : Map[String, Int32] = Map([])
  for i = 0; i < store.traces.length(); i = i + 1 {
    let tr = store.traces[i]
    for j = 0; j < tr.spans.length(); j = j + 1 {
      let sp = tr.spans[j]
      let sname = sp.service_name()
      svc_set[sname] = svc_set.get(sname).unwrap_or(0) + 1
      if sp.status == Error {
        total_errors = total_errors + 1
      }
    }
  }
  buf.write_string(
    "TraceStore Summary: \{store.trace_count()} traces, \{store.span_count()} spans, \{svc_set.length()} services, \{total_errors} error spans\n",
  )
  for i = 0; i < store.traces.length(); i = i + 1 {
    let tr = store.traces[i]
    let mut errs = 0
    for j = 0; j < tr.spans.length(); j = j + 1 {
      if tr.spans[j].status == Error {
        errs = errs + 1
      }
    }
    buf.write_string(
      "  - \{tr.trace_id} | \{@model.root_label(tr.root_service_name, tr.root_name)} | \{@model.format_duration_ns(tr.trace_duration_ns)} | \{tr.spans.length()} spans | \{errs} errors\n",
    )
  }
  buf.to_string()
}
