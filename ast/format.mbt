///|
pub fn format_intrinsic(intr : Intrinsic) -> String {
  match intr {
    Duration => "duration"
    Name => "name"
    Status => "status"
    StatusMessage => "statusMessage"
    Kind => "kind"
    SpanId => "span:id"
    ParentId => "span:parentID"
    TraceId => "trace:id"
    RootName => "rootName"
    RootServiceName => "rootServiceName"
    TraceDuration => "traceDuration"
    NestedSetLeft => "nestedSetLeft"
    NestedSetRight => "nestedSetRight"
    NestedSetParent => "nestedSetParent"
    ChildCount => "childCount"
    Parent => "parent"
    EventName => "event:name"
    EventTimeSinceStart => "event:timeSinceStart"
    LinkTraceId => "link:traceID"
    LinkSpanId => "link:spanID"
    InstrumentationName => "instrumentation:name"
    InstrumentationVersion => "instrumentation:version"
  }
}

///|
/// Prefix of an attribute in this scope: `span.`, `resource.` or a bare dot.
pub fn format_scope_prefix(scope : AttrScope) -> String {
  match scope {
    Unscoped => "."
    Span => "span."
    Resource => "resource."
    Event => "event."
    Link => "link."
    Instrumentation => "instrumentation."
  }
}

///|
/// True when `key` reads back unchanged without quotes after `<scope>.`.
fn is_bare_attr_key(key : String, scope : AttrScope) -> Bool {
  let chars = key.to_array()
  if chars.length() == 0 {
    return false
  }
  // `.5xx` would lex as a number, `parent..x` as a nested scope
  if scope == Unscoped && (chars[0] is ('0'..<='9') || chars[0] == '.') {
    return false
  }
  for i = 0; i < chars.length(); i = i + 1 {
    if @lexer.is_attr_terminator(chars[i]) || chars[i] is ('"' | '\\') {
      return false
    }
  }
  true
}

///|
/// Attribute keys quote only `"` and `\`; every other character is literal.
fn format_attr_key(key : String, scope : AttrScope) -> String {
  if is_bare_attr_key(key, scope) {
    return key
  }
  let buf = StringBuilder()
  buf.write_char('"')
  for c in key {
    if c is ('"' | '\\') {
      buf.write_char('\\')
    }
    buf.write_char(c)
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Whether `parent.` before this unquoted key would name an intrinsic or a scope.
fn means_something_after_parent(key : String) -> Bool {
  let head = key.split(".").head().unwrap_or("").to_owned()
  match head {
    "span"
    | "resource"
    | "event"
    | "link"
    | "instrumentation"
    | "duration"
    | "name"
    | "status"
    | "statusMessage"
    | "kind"
    | "rootName"
    | "rootServiceName"
    | "traceDuration"
    | "nestedSetLeft"
    | "nestedSetRight"
    | "nestedSetParent"
    | "childCount"
    | "parent" => true
    _ => head.contains(":") && !key.contains("\"") && !key.contains("\\")
  }
}

///|
/// Formats an `AttributeRef` back to canonical TraceQL syntax.
pub fn format_attr_ref(attr : AttributeRef) -> String {
  match attr {
    IntrinsicRef(i) => format_intrinsic(i)
    ScopedAttr(scope, key) =>
      "\{format_scope_prefix(scope)}\{format_attr_key(key, scope)}"
    ParentIntrinsic(_, name) => "parent.\{name}"
    ParentScopedAttr(scope, key) =>
      match scope {
        Unscoped => "parent..\{format_attr_key(key, scope)}"
        _ =>
          "parent.\{format_scope_prefix(scope)}\{format_attr_key(key, scope)}"
      }
    ParentAttr(key) =>
      if means_something_after_parent(key) {
        "parent.\"\{key}\""
      } else {
        "parent.\{format_attr_key(key, Unscoped)}"
      }
  }
}

///|
pub fn format_binary_op(op : BinaryOp) -> String {
  match op {
    And => "&&"
    Or => "||"
    Eq => "="
    NotEq => "!="
    RegexEq => "=~"
    NotRegexEq => "!~"
    Lt => "<"
    LtEq => "<="
    Gt => ">"
    GtEq => ">="
    Add => "+"
    Sub => "-"
    Mul => "*"
    Div => "/"
    Mod => "%"
    Pow => "^"
  }
}

///|
pub fn format_structural_op(op : StructuralOp) -> String {
  match op {
    Descendant => ">>"
    Child => ">"
    Ancestor => "<<"
    Parent => "<"
    Sibling => "~"
    NotDescendant => "!>>"
    NotChild => "!>"
    NotAncestor => "!<<"
    NotParent => "!<"
    NotSibling => "!~"
    UnionDescendant => "&>>"
    UnionChild => "&>"
    UnionAncestor => "&<<"
    UnionParent => "&<"
    UnionSibling => "&~"
    Union => "&&"
    Or => "||"
  }
}

///|
fn escape_string_lit(s : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  let chars = s.to_array()
  for i = 0; i < chars.length(); i = i + 1 {
    match chars[i] {
      '"' => buf.write_string("\\\"")
      '\\' => buf.write_string("\\\\")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      c => buf.write_char(c)
    }
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Formats a duration in nanoseconds losslessly as an exact TraceQL duration literal.
pub fn format_duration_exact(ns : Int64) -> String {
  if ns == 0L {
    "0s"
  } else if ns % 3_600_000_000_000L == 0L {
    "\{ns / 3_600_000_000_000L}h"
  } else if ns % 60_000_000_000L == 0L {
    "\{ns / 60_000_000_000L}m"
  } else if ns % 1_000_000_000L == 0L {
    "\{ns / 1_000_000_000L}s"
  } else if ns % 1_000_000L == 0L {
    "\{ns / 1_000_000L}ms"
  } else if ns % 1_000L == 0L {
    "\{ns / 1_000L}us"
  } else {
    "\{ns}ns"
  }
}

///|
fn format_float_literal(f : Double) -> String {
  let s = f.to_string()
  if s.contains(".") || s.contains("e") || s.contains("E") {
    s
  } else {
    "\{s}.0"
  }
}

///|
/// Formats an `AttrValue` as a TraceQL literal while preserving float literal type.
pub fn format_literal(val : @model.AttrValue) -> String {
  match val {
    Str(s) => escape_string_lit(s)
    Int(i) => i.to_string()
    Float(f) => format_float_literal(f)
    Bool(b) => if b { "true" } else { "false" }
    Duration(ns) => format_duration_exact(ns)
    Status(st) => st.to_string()
    Kind(k) => k.to_string()
    Array(_) | KvList(_) | Bytes(_) =>
      escape_string_lit(val.to_display_string())
    Nil => "nil"
  }
}

///|
fn field_op_prec(op : BinaryOp) -> Int32 {
  match op {
    And | Or => 1
    Eq | NotEq | RegexEq | NotRegexEq | Lt | LtEq | Gt | GtEq => 2
    Add | Sub => 3
    Mul | Div | Mod => 5
    Pow => 6
  }
}

///|
fn format_field_prec(expr : FieldExpr, parent_prec : Int32) -> String {
  match expr {
    Empty => ""
    Literal(v) => format_literal(v)
    Attr(a) => format_attr_ref(a)
    Unary(op, inner) => {
      let sign = match op {
        Not => "!"
        Neg => "-"
      }
      // Binds tighter than `+` and looser than `*`
      let body = "\{sign}\{format_field_prec(inner, 5)}"
      if parent_prec > 4 {
        "(\{body})"
      } else {
        body
      }
    }
    Binary(op, lhs, rhs) => {
      let prec = field_op_prec(op)
      let left_prec = match op {
        Pow => prec + 1
        _ => prec
      }
      let right_prec = match op {
        Pow => prec
        _ => prec + 1
      }
      let left_s = format_field_prec(lhs, left_prec)
      let right_s = format_field_prec(rhs, right_prec)
      let combined = "\{left_s} \{format_binary_op(op)} \{right_s}"
      if prec < parent_prec {
        "(\{combined})"
      } else {
        combined
      }
    }
  }
}

///|
/// Pretty-prints a field expression inside `{ ... }`.
pub fn format_field_expr(expr : FieldExpr) -> String {
  format_field_prec(expr, 0)
}

///|
fn format_aggregate_call(func : AggregateFunc, expr_opt : FieldExpr?) -> String {
  let fname = match func {
    Count => "count"
    Avg => "avg"
    Min => "min"
    Max => "max"
    Sum => "sum"
  }
  match expr_opt {
    Some(e) => "\{fname}(\{format_field_expr(e)})"
    None => "\{fname}()"
  }
}

///|
fn format_pipeline_stages(stages : Array[PipelineStage]) -> String {
  let buf = StringBuilder()
  for i = 0; i < stages.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(" | ")
    }
    buf.write_string(format_stage(stages[i]))
  }
  buf.to_string()
}

///|
fn format_scalar_prec(expr : ScalarExpr, parent_prec : Int32) -> String {
  match expr {
    ScalarLiteral(v) => format_literal(v)
    AggregateExpr(func, expr_opt) => format_aggregate_call(func, expr_opt)
    ScalarPipeline(stages, func, expr_opt, _) => {
      let prefix = format_pipeline_stages(stages)
      let agg = format_aggregate_call(func, expr_opt)
      if prefix.is_empty() {
        "(\{agg})"
      } else {
        "(\{prefix} | \{agg})"
      }
    }
    ScalarBinary(op, lhs, rhs) => {
      let prec = field_op_prec(op)
      let left_prec = match op {
        Pow => prec + 1
        _ => prec
      }
      let right_prec = match op {
        Pow => prec
        _ => prec + 1
      }
      let left_s = format_scalar_prec(lhs, left_prec)
      let right_s = format_scalar_prec(rhs, right_prec)
      let combined = "\{left_s} \{format_binary_op(op)} \{right_s}"
      if prec < parent_prec {
        "(\{combined})"
      } else {
        combined
      }
    }
  }
}

///|
/// Pretty-prints a scalar expression.
pub fn format_scalar_expr(expr : ScalarExpr) -> String {
  format_scalar_prec(expr, 0)
}

///|
fn spanset_op_prec(op : StructuralOp) -> Int32 {
  match op {
    Or | Union => 1
    _ => 2
  }
}

///|
fn format_spanset_prec(expr : SpansetExpr, parent_prec : Int32) -> String {
  match expr {
    Selector(Empty, _) => "{}"
    Selector(inner, _) => "{ \{format_field_expr(inner)} }"
    PipelineExpr(stages, _) => "(\{format_pipeline_stages(stages)})"
    BinarySpanset(op, lhs, rhs, _) => {
      let prec = spanset_op_prec(op)
      let left_s = format_spanset_prec(lhs, prec)
      let right_s = format_spanset_prec(rhs, prec + 1)
      let combined = "\{left_s} \{format_structural_op(op)} \{right_s}"
      if prec < parent_prec {
        "(\{combined})"
      } else {
        combined
      }
    }
  }
}

///|
/// Pretty-prints a spanset expression.
pub fn format_spanset(expr : SpansetExpr) -> String {
  format_spanset_prec(expr, 0)
}

///|
fn format_attr_list(attrs : Array[AttributeRef]) -> String {
  let buf = StringBuilder()
  for i = 0; i < attrs.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string(format_attr_ref(attrs[i]))
  }
  buf.to_string()
}

///|
/// Pretty-prints a single pipeline stage.
pub fn format_stage(stage : PipelineStage) -> String {
  match stage {
    SpansetStage(expr, _) => format_spanset(expr)
    Select(attrs, _) => "select(\{format_attr_list(attrs)})"
    Coalesce(_) => "coalesce()"
    By(expr, _) => "by(\{format_field_expr(expr)})"
    ScalarFilter(op, lhs, rhs, _) =>
      "\{format_scalar_expr(lhs)} \{format_binary_op(op)} \{format_scalar_expr(rhs)}"
    MetricsOp(func, attr, group_by, _) => {
      let call = match func {
        Rate => "rate()"
        CountOverTime => "count_over_time()"
        AvgOverTime => "avg_over_time(\{format_attr_ref(attr.unwrap())})"
        MinOverTime => "min_over_time(\{format_attr_ref(attr.unwrap())})"
        MaxOverTime => "max_over_time(\{format_attr_ref(attr.unwrap())})"
        SumOverTime => "sum_over_time(\{format_attr_ref(attr.unwrap())})"
        QuantileOverTime(qs) => {
          let qbuf = StringBuilder()
          for i = 0; i < qs.length(); i = i + 1 {
            if i > 0 {
              qbuf.write_string(", ")
            }
            qbuf.write_string(qs[i].to_string())
          }
          "quantile_over_time(\{format_attr_ref(attr.unwrap())}, \{qbuf.to_string()})"
        }
        HistogramOverTime =>
          "histogram_over_time(\{format_attr_ref(attr.unwrap())})"
        Compare(filter_expr, top_n, start_ns, end_ns) => {
          let sel = match filter_expr {
            Empty => "{}"
            _ => "{ \{format_field_expr(filter_expr)} }"
          }
          if start_ns != 0L || end_ns != 0L {
            "compare(\{sel}, \{top_n}, \{start_ns}, \{end_ns})"
          } else if top_n != 10 {
            "compare(\{sel}, \{top_n})"
          } else {
            "compare(\{sel})"
          }
        }
      }
      if group_by.length() > 0 {
        "\{call} by (\{format_attr_list(group_by)})"
      } else {
        call
      }
    }
    MetricsSecondStage(op, limit, _) =>
      match op {
        TopK => "topk(\{limit})"
        BottomK => "bottomk(\{limit})"
      }
  }
}

///|
fn format_hints(hints : Array[QueryHint]) -> String {
  if hints.length() == 0 {
    return ""
  }
  let buf = StringBuilder()
  buf.write_string(" with (")
  for i = 0; i < hints.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string("\{hints[i].name} = \{format_literal(hints[i].value)}")
  }
  buf.write_char(')')
  buf.to_string()
}

///|
/// Pretty-prints a complete TraceQL query in canonical formatting.
pub fn format_query(query : Query) -> String {
  let buf = StringBuilder()
  if query.has_implicit_root {
    buf.write_string(format_pipeline_stages(query.pipeline))
  } else {
    buf.write_string(format_spanset(query.spanset))
    for i = 0; i < query.pipeline.length(); i = i + 1 {
      buf.write_string(" | ")
      buf.write_string(format_stage(query.pipeline[i]))
    }
  }
  buf.write_string(format_hints(query.hints))
  buf.to_string()
}
