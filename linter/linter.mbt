///|
/// Severity level for static TraceQL linter diagnostics.
#derive(Eq, Debug)
pub(all) enum Severity {
  Error
  Warning
  Hint
}

///|
pub fn Severity::to_string(self : Severity) -> String {
  match self {
    Error => "error"
    Warning => "warning"
    Hint => "hint"
  }
}

///|
pub impl Show for Severity with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
/// A single static validation or query performance diagnostic.
#derive(Eq, Debug)
pub(all) struct Diagnostic {
  severity : Severity
  code : String
  message : String
  span : @lexer.SourceSpan
  suggestion : String?
}

///|
pub impl Show for Diagnostic with fn output(self, logger) {
  logger.write_string(
    "[\{self.severity.to_string()} \{self.code}] line \{self.span.line}, col \{self.span.col}: \{self.message}",
  )
  match self.suggestion {
    Some(s) => logger.write_string(" (suggestion: \{s})")
    None => ()
  }
}

///|
priv enum StaticType {
  TDuration
  TString
  TStatus
  TKind
  TInt
  TNumber
  TBool
  TNil
  TParent
  TUnknown
}

///|
fn intrinsic_type(intr : @ast.Intrinsic) -> StaticType {
  match intr {
    Duration | TraceDuration | EventTimeSinceStart => TDuration
    Name
    | StatusMessage
    | SpanId
    | ParentId
    | TraceId
    | RootName
    | RootServiceName
    | EventName
    | LinkTraceId
    | LinkSpanId
    | InstrumentationName
    | InstrumentationVersion => TString
    Status => TStatus
    Kind => TKind
    NestedSetLeft | NestedSetRight | NestedSetParent | ChildCount => TInt
    Parent => TParent
  }
}

///|
fn literal_type(val : @model.AttrValue) -> StaticType {
  match val {
    Str(_) => TString
    Int(_) => TInt
    Float(_) => TNumber
    Bool(_) => TBool
    Duration(_) => TDuration
    Status(_) => TStatus
    Kind(_) => TKind
    Array(_) | KvList(_) | Bytes(_) => TUnknown
    Nil => TNil
  }
}

///|
fn attr_type(attr : @ast.AttributeRef) -> StaticType {
  match attr {
    IntrinsicRef(i) | ParentIntrinsic(i) => intrinsic_type(i)
    ScopedAttr(_, _) | ParentScopedAttr(_, _) => TUnknown
  }
}

///|
fn is_numeric_strict(t : StaticType) -> Bool {
  match t {
    TDuration | TInt | TNumber => true
    _ => false
  }
}

///|
fn is_numeric_type(t : StaticType) -> Bool {
  match t {
    TDuration | TInt | TNumber | TUnknown => true
    _ => false
  }
}

///|
fn is_bool_type(t : StaticType) -> Bool {
  match t {
    TBool | TUnknown => true
    _ => false
  }
}

///|
fn field_references_span(expr : @ast.FieldExpr) -> Bool {
  match expr {
    Empty | Literal(_) => false
    Attr(_) => true
    Unary(_, inner) => field_references_span(inner)
    Binary(_, lhs, rhs) =>
      field_references_span(lhs) || field_references_span(rhs)
  }
}

///|
fn expr_type(expr : @ast.FieldExpr) -> StaticType {
  match expr {
    Empty => TBool
    Literal(v) => literal_type(v)
    Attr(a) => attr_type(a)
    Unary(Not, _) => TBool
    Unary(Neg, inner) => expr_type(inner)
    Binary(
      And
      | Or
      | Eq
      | NotEq
      | RegexEq
      | NotRegexEq
      | Lt
      | LtEq
      | Gt
      | GtEq,
      _,
      _,
    ) => TBool
    Binary(Add | Sub | Mul | Div | Mod | Pow, lhs, rhs) => {
      let lt = expr_type(lhs)
      let rt = expr_type(rhs)
      match (lt, rt) {
        (TUnknown, r) => r
        (l, TUnknown) => l
        (TDuration, _) | (_, TDuration) => TDuration
        (TInt, TInt) => TInt
        _ => TNumber
      }
    }
  }
}

///|
fn scalar_expr_type(expr : @ast.ScalarExpr) -> StaticType {
  match expr {
    ScalarLiteral(v) => literal_type(v)
    AggregateExpr(Count, _) => TInt
    AggregateExpr(_, Some(fe)) => expr_type(fe)
    AggregateExpr(_, None) => TNumber
    ScalarPipeline(_, Count, _, _) => TInt
    ScalarPipeline(_, _, Some(fe), _) => expr_type(fe)
    ScalarPipeline(_, _, None, _) => TNumber
    ScalarBinary(_, lhs, rhs) => {
      let lt = scalar_expr_type(lhs)
      let rt = scalar_expr_type(rhs)
      match (lt, rt) {
        (TUnknown, r) => r
        (l, TUnknown) => l
        (TDuration, _) | (_, TDuration) => TDuration
        (TInt, TInt) => TInt
        _ => TNumber
      }
    }
  }
}

///|
fn types_compatible_for_op(
  op : @ast.BinaryOp,
  a : StaticType,
  b : StaticType,
) -> Bool {
  match op {
    And | Or => is_bool_type(a) && is_bool_type(b)
    Add | Sub | Mul | Div | Mod | Pow =>
      is_numeric_type(a) && is_numeric_type(b)
    Eq | NotEq =>
      match (a, b) {
        (TUnknown, _) | (_, TUnknown) | (TNil, _) | (_, TNil) => true
        (TParent, TString) | (TString, TParent) | (TParent, TParent) => true
        (TDuration, TDuration)
        | (TString, TString)
        | (TStatus, TStatus)
        | (TKind, TKind)
        | (TInt, TInt)
        | (TNumber, TNumber)
        | (TBool, TBool) => true
        _ => is_numeric_strict(a) && is_numeric_strict(b)
      }
    Lt | LtEq | Gt | GtEq =>
      match (a, b) {
        (TUnknown, TString) | (TString, TUnknown) | (TString, TString) => true
        (TUnknown, TUnknown) => true
        (TUnknown, x) | (x, TUnknown) => is_numeric_strict(x)
        _ => is_numeric_strict(a) && is_numeric_strict(b)
      }
    RegexEq | NotRegexEq =>
      match (a, b) {
        (TString | TUnknown, TString | TUnknown) => true
        _ => false
      }
  }
}

///|
fn suggest_scope_for_unscoped(key : String) -> String {
  if key.has_prefix("service.") ||
    key.has_prefix("host.") ||
    key.has_prefix("k8s.") ||
    key.has_prefix("cloud.") ||
    key.has_prefix("deployment.") ||
    key.has_prefix("container.") ||
    key.has_prefix("telemetry.") {
    "resource.\{key}"
  } else {
    "span.\{key}"
  }
}

///|
fn lint_attr(
  attr : @ast.AttributeRef,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
  strict_tempo : Bool,
) -> Unit {
  if strict_tempo {
    match attr {
      IntrinsicRef(Parent) =>
        diags.push({
          severity: Error,
          code: "E007",
          message: "Intrinsic `parent` is a MoonTraceQL extension not enabled in Grafana Tempo v2.9.5 strict mode",
          span,
          suggestion: Some(
            "Use `span:parentID` or `nestedSetParent` for Tempo v2.9.5 compatibility",
          ),
        })
      IntrinsicRef(ChildCount) =>
        diags.push({
          severity: Error,
          code: "E007",
          message: "Intrinsic `childCount` is a MoonTraceQL extension not enabled in Grafana Tempo v2.9.5 strict mode",
          span,
          suggestion: Some(
            "Use structural operators with `| count()` for Tempo v2.9.5 compatibility",
          ),
        })
      ParentIntrinsic(_) | ParentScopedAttr(_, _) =>
        diags.push({
          severity: Error,
          code: "E007",
          message: "Parent attribute reference `\{@ast.format_attr_ref(attr)}` is a MoonTraceQL extension not enabled in Grafana Tempo v2.9.5 strict mode",
          span,
          suggestion: Some(
            "Use direct child operator `{ ... } > { ... }` for Tempo v2.9.5 compatibility",
          ),
        })
      _ => ()
    }
  }
  match attr {
    ScopedAttr(Unscoped, key) => {
      let suggested = suggest_scope_for_unscoped(key)
      diags.push({
        severity: Warning,
        code: "W002",
        message: "Unscoped attribute `.\{key}` scans both span and resource scopes",
        span,
        suggestion: Some("Use explicit scope `\{suggested}` for faster lookups"),
      })
    }
    ParentScopedAttr(Unscoped, key) => {
      let suggested = suggest_scope_for_unscoped(key)
      diags.push({
        severity: Warning,
        code: "W002",
        message: "Unscoped parent attribute `parent.\{key}` scans both span and resource scopes",
        span,
        suggestion: Some(
          "Use explicit scope `parent.\{suggested}` for faster lookups",
        ),
      })
    }
    _ => ()
  }
}

///|
fn lint_field_expr(
  expr : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
  strict_tempo : Bool,
) -> Unit {
  match expr {
    Empty => ()
    Literal(_) => ()
    Attr(a) => lint_attr(a, span, diags, strict_tempo)
    Unary(Not, inner) => {
      lint_field_expr(inner, span, diags, strict_tempo)
      let it = expr_type(inner)
      if !is_bool_type(it) {
        diags.push({
          severity: Error,
          code: "E003",
          message: "Logical negation `!` requires a boolean operand, got `\{@ast.format_field_expr(inner)}`",
          span,
          suggestion: None,
        })
      }
    }
    Unary(Neg, inner) => {
      lint_field_expr(inner, span, diags, strict_tempo)
      let it = expr_type(inner)
      if !is_numeric_type(it) {
        diags.push({
          severity: Error,
          code: "E003",
          message: "Unary `-` requires a numeric or duration operand, got `\{@ast.format_field_expr(inner)}`",
          span,
          suggestion: None,
        })
      }
    }
    Binary(op, lhs, rhs) => {
      lint_field_expr(lhs, span, diags, strict_tempo)
      lint_field_expr(rhs, span, diags, strict_tempo)

      // Self-comparison check
      match (lhs, rhs) {
        (Attr(a), Attr(b)) if a == b =>
          match op {
            Eq | NotEq | Lt | LtEq | Gt | GtEq =>
              diags.push({
                severity: Hint,
                code: "H001",
                message: "Comparing `\{@ast.format_attr_ref(a)}` to itself is always constant",
                span,
                suggestion: None,
              })
            _ => ()
          }
        _ => ()
      }

      // Regex validation & simplification
      match op {
        RegexEq | NotRegexEq => {
          let lt = expr_type(lhs)
          if !(lt is (TString | TUnknown)) {
            diags.push({
              severity: Error,
              code: "E003",
              message: "Left-hand side of regex operator must be a string expression, got `\{@ast.format_field_expr(lhs)}`",
              span,
              suggestion: None,
            })
          }
          match rhs {
            Literal(Str(pat)) =>
              if pat == ".*" {
                diags.push({
                  severity: Warning,
                  code: "W004",
                  message: "Regex `\"\{pat}\"` matches every non-nil string",
                  span,
                  suggestion: Some("Use `!= nil` to check attribute existence"),
                })
              } else {
                let compiled = Ok(
                  @regex.Regex::compile(pat, dot_matches_nl=true),
                ) catch {
                  err => Err(Show::to_string(err))
                }
                match compiled {
                  Err(msg) =>
                    diags.push({
                      severity: Error,
                      code: "E001",
                      message: "Invalid regular expression `\"\{pat}\"`: \{msg}",
                      span,
                      suggestion: None,
                    })
                  Ok(re) =>
                    if !re.has_metacharacters() {
                      diags.push({
                        severity: Hint,
                        code: "W003",
                        message: "Regex `\"\{pat}\"` has no metacharacters; under full-string TraceQL regex semantics it is equivalent to exact match `=`",
                        span,
                        suggestion: Some(
                          "Use `= \"\{pat}\"` for exact match, or `.*\{pat}.*` for substring matching",
                        ),
                      })
                    }
                }
              }
            Attr(a) if attr_type(a) is (TString | TUnknown) => ()
            _ =>
              diags.push({
                severity: Error,
                code: "E002",
                message: "Right-hand side of regex operator must be a string literal",
                span,
                suggestion: None,
              })
          }
        }
        _ => {
          let lt = expr_type(lhs)
          let rt = expr_type(rhs)
          if !types_compatible_for_op(op, lt, rt) {
            diags.push({
              severity: Error,
              code: "E003",
              message: "Incompatible types in expression `\{@ast.format_field_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_field_expr(rhs)}`",
              span,
              suggestion: None,
            })
          }
        }
      }
    }
  }
}

///|
fn lint_spanset_filter_root(
  field_expr : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
  warn_empty : Bool,
  strict_tempo : Bool,
) -> Unit {
  match field_expr {
    Empty =>
      if warn_empty {
        diags.push({
          severity: Warning,
          code: "W001",
          message: "Empty selector `{}` matches every span in every trace",
          span,
          suggestion: Some(
            "Filter by `resource.service.name` or `status` to narrow the search",
          ),
        })
      }
    _ => {
      lint_field_expr(field_expr, span, diags, strict_tempo)
      let t = expr_type(field_expr)
      if !is_bool_type(t) {
        diags.push({
          severity: Error,
          code: "E003",
          message: "Span filter expression must resolve to a boolean, got `\{@ast.format_field_expr(field_expr)}`",
          span,
          suggestion: None,
        })
      }
    }
  }
}

///|
fn lint_aggregate_arg(
  func : @ast.AggregateFunc,
  expr_opt : @ast.FieldExpr?,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
  strict_tempo : Bool,
) -> Unit {
  match (func, expr_opt) {
    (Count, _) => ()
    (_, Some(fe)) => {
      lint_field_expr(fe, span, diags, strict_tempo)
      let t = expr_type(fe)
      if !is_numeric_type(t) {
        diags.push({
          severity: Error,
          code: "E006",
          message: "Numeric aggregate applied to non-numeric expression `\{@ast.format_field_expr(fe)}`",
          span,
          suggestion: None,
        })
      }
      if !field_references_span(fe) {
        diags.push({
          severity: Error,
          code: "E006",
          message: "Aggregate expression `\{@ast.format_field_expr(fe)}` must reference at least one span attribute or intrinsic",
          span,
          suggestion: None,
        })
      }
    }
    (_, None) => ()
  }
}

///|
fn lint_scalar_expr(
  expr : @ast.ScalarExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
  strict_tempo : Bool,
) -> Unit {
  match expr {
    ScalarLiteral(_) => ()
    AggregateExpr(func, expr_opt) =>
      lint_aggregate_arg(func, expr_opt, span, diags, strict_tempo)
    ScalarPipeline(stages, func, expr_opt, sp) => {
      lint_pipeline_stages(stages, diags, allow_metrics=false, strict_tempo~)
      lint_aggregate_arg(func, expr_opt, sp, diags, strict_tempo)
    }
    ScalarBinary(op, lhs, rhs) => {
      lint_scalar_expr(lhs, span, diags, strict_tempo)
      lint_scalar_expr(rhs, span, diags, strict_tempo)
      let lt = scalar_expr_type(lhs)
      let rt = scalar_expr_type(rhs)
      if !types_compatible_for_op(op, lt, rt) {
        diags.push({
          severity: Error,
          code: "E003",
          message: "Incompatible types in scalar expression `\{@ast.format_scalar_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_scalar_expr(rhs)}`",
          span,
          suggestion: None,
        })
      }
    }
  }
}

///|
fn count_descendant_depth(expr : @ast.SpansetExpr) -> Int32 {
  match expr {
    Selector(_, _) => 0
    PipelineExpr(_, _) => 0
    BinarySpanset(Descendant | UnionDescendant, l, r, _) =>
      1 + count_descendant_depth(l) + count_descendant_depth(r)
    BinarySpanset(_, l, r, _) =>
      count_descendant_depth(l) + count_descendant_depth(r)
  }
}

///|
fn lint_spanset(
  expr : @ast.SpansetExpr,
  diags : Array[Diagnostic],
  strict_tempo : Bool,
) -> Unit {
  match expr {
    Selector(field_expr, span) =>
      lint_spanset_filter_root(field_expr, span, diags, true, strict_tempo)
    PipelineExpr(stages, _) =>
      lint_pipeline_stages(stages, diags, allow_metrics=false, strict_tempo~)
    BinarySpanset(_, lhs, rhs, _) => {
      lint_spanset(lhs, diags, strict_tempo)
      lint_spanset(rhs, diags, strict_tempo)
    }
  }
}

///|
fn is_tempo_strict_scalar_filter(
  lhs : @ast.ScalarExpr,
  rhs : @ast.ScalarExpr,
) -> Bool {
  match (lhs, rhs) {
    (AggregateExpr(_, _), ScalarLiteral(_))
    | (ScalarLiteral(_), AggregateExpr(_, _)) => true
    _ => false
  }
}

///|
fn lint_pipeline_stages(
  stages : Array[@ast.PipelineStage],
  diags : Array[Diagnostic],
  allow_metrics~ : Bool,
  strict_tempo~ : Bool,
) -> Unit {
  let mut saw_metrics = false
  let mut saw_compare = false
  let mut saw_second_stage = false
  for i = 0; i < stages.length(); i = i + 1 {
    let stage = stages[i]
    let stage_span = match stage {
      SpansetStage(_, s)
      | Select(_, s)
      | Coalesce(s)
      | By(_, s)
      | ScalarFilter(_, _, _, s)
      | MetricsOp(_, _, _, s)
      | MetricsSecondStage(_, _, s) => s
    }
    match stage {
      MetricsSecondStage(op, limit, span) => {
        if !allow_metrics || !saw_metrics || saw_second_stage {
          diags.push({
            severity: Error,
            code: "E005",
            message: "Second-stage metrics function must immediately follow a first-stage metrics function",
            span,
            suggestion: None,
          })
        } else if saw_compare {
          diags.push({
            severity: Error,
            code: "E005",
            message: "A compare() result cannot be ranked; remove topk() or bottomk()",
            span,
            suggestion: None,
          })
        }
        if limit <= 0 {
          let fname = match op {
            TopK => "topk"
            BottomK => "bottomk"
          }
          diags.push({
            severity: Error,
            code: "E004",
            message: "`\{fname}` limit must be greater than 0, got \{limit}",
            span,
            suggestion: Some("Pass a positive integer limit such as 5 or 10"),
          })
        }
        saw_second_stage = true
      }
      _ => {
        if saw_metrics {
          diags.push({
            severity: Error,
            code: "E005",
            message: "Pipeline stage cannot follow a terminal TraceQL metrics stage",
            span: stage_span,
            suggestion: None,
          })
        }
        match stage {
          SpansetStage(expr, _) => lint_spanset(expr, diags, strict_tempo)
          Select(attrs, span) => {
            let seen : Map[String, Bool] = Map([])
            for j = 0; j < attrs.length(); j = j + 1 {
              lint_attr(attrs[j], span, diags, strict_tempo)
              let key = @ast.format_attr_ref(attrs[j])
              if seen.contains(key) {
                diags.push({
                  severity: Warning,
                  code: "W005",
                  message: "Duplicate attribute `\{key}` in `select(...)`",
                  span,
                  suggestion: Some("Remove the duplicate entry"),
                })
              } else {
                seen[key] = true
              }
            }
          }
          Coalesce(_) => ()
          By(expr, span) => {
            lint_field_expr(expr, span, diags, strict_tempo)
            if !field_references_span(expr) {
              diags.push({
                severity: Error,
                code: "E006",
                message: "Grouping expression `by(\{@ast.format_field_expr(expr)})` must reference at least one span attribute or intrinsic",
                span,
                suggestion: None,
              })
            }
          }
          ScalarFilter(op, lhs, rhs, span) => {
            lint_scalar_expr(lhs, span, diags, strict_tempo)
            lint_scalar_expr(rhs, span, diags, strict_tempo)
            if strict_tempo && !is_tempo_strict_scalar_filter(lhs, rhs) {
              diags.push({
                severity: Error,
                code: "E007",
                message: "Scalar filter `\{@ast.format_scalar_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_scalar_expr(rhs)}` uses scalar-to-scalar arithmetic/pipelines not enabled in Grafana Tempo v2.9.5 strict mode",
                span,
                suggestion: Some(
                  "Compare a single aggregate against a numeric/duration literal",
                ),
              })
            }
            let lt = scalar_expr_type(lhs)
            let rt = scalar_expr_type(rhs)
            if !types_compatible_for_op(op, lt, rt) {
              diags.push({
                severity: Error,
                code: "E003",
                message: "Incompatible types in scalar filter `\{@ast.format_scalar_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_scalar_expr(rhs)}`",
                span,
                suggestion: None,
              })
            }
          }
          MetricsOp(mfunc, attr_opt, group_by, span) => {
            if !allow_metrics {
              diags.push({
                severity: Error,
                code: "E005",
                message: "Metrics stages are not allowed inside nested spanset pipelines",
                span,
                suggestion: None,
              })
            }
            if strict_tempo && group_by.length() > 7 {
              diags.push({
                severity: Error,
                code: "E007",
                message: "Metrics `by(...)` with \{group_by.length()} attributes exceeds Grafana Tempo v2.9.5 limit of 7",
                span,
                suggestion: Some("Group by at most 7 attributes"),
              })
            }
            saw_metrics = true
            match mfunc {
              QuantileOverTime(qs) =>
                if qs.length() == 0 {
                  diags.push({
                    severity: Error,
                    code: "E004",
                    message: "`quantile_over_time` requires at least one quantile parameter in [0.0, 1.0]",
                    span,
                    suggestion: Some("Use a value such as 0.5, 0.95, or 0.99"),
                  })
                } else {
                  for k = 0; k < qs.length(); k = k + 1 {
                    let p = qs[k]
                    if !(p >= 0.0 && p <= 1.0) {
                      diags.push({
                        severity: Error,
                        code: "E004",
                        message: "Quantile parameter `\{p}` must be in range [0.0, 1.0]",
                        span,
                        suggestion: Some(
                          "Use a value such as 0.5, 0.95, or 0.99",
                        ),
                      })
                    }
                  }
                }
              Compare(filter_expr, top_n, start_ns, end_ns) => {
                saw_compare = true
                lint_spanset_filter_root(
                  filter_expr, span, diags, false, strict_tempo,
                )
                if top_n <= 0 {
                  diags.push({
                    severity: Error,
                    code: "E004",
                    message: "`compare()` topN must be greater than 0, got \{top_n}",
                    span,
                    suggestion: None,
                  })
                }
                if start_ns != 0L || end_ns != 0L {
                  if start_ns <= 0L || end_ns <= 0L || end_ns <= start_ns {
                    diags.push({
                      severity: Error,
                      code: "E004",
                      message: "`compare()` timestamps must be positive with end > start",
                      span,
                      suggestion: None,
                    })
                  }
                }
              }
              _ => ()
            }
            match attr_opt {
              Some(attr) => {
                lint_attr(attr, span, diags, strict_tempo)
                if !is_numeric_type(attr_type(attr)) {
                  diags.push({
                    severity: Error,
                    code: "E006",
                    message: "Metric aggregation requires a numeric or duration attribute, got `\{@ast.format_attr_ref(attr)}`",
                    span,
                    suggestion: None,
                  })
                }
              }
              None => ()
            }
            for j = 0; j < group_by.length(); j = j + 1 {
              lint_attr(group_by[j], span, diags, strict_tempo)
            }
          }
          MetricsSecondStage(_, _, _) => ()
        }
      }
    }
  }
}

///|
/// Runs static semantic checks and performance lints on a parsed TraceQL query.
/// Pass `strict_tempo=true` to also reject MoonTraceQL extensions (`parent`, `parent.*`,
/// `childCount`, scalar-to-scalar arithmetic/pipelines, and `by(...)` > 7 attributes)
/// for strict Grafana Tempo v2.9.5 validation parity.
pub fn lint(
  query : @ast.Query,
  strict_tempo~ : Bool = false,
) -> Array[Diagnostic] {
  let diags : Array[Diagnostic] = []
  if !query.has_implicit_root {
    lint_spanset(query.spanset, diags, strict_tempo)
    if count_descendant_depth(query.spanset) >= 2 {
      let sp = match query.spanset {
        Selector(_, s) | BinarySpanset(_, _, _, s) | PipelineExpr(_, s) => s
      }
      diags.push({
        severity: Warning,
        code: "W006",
        message: "Chaining multiple `>>` descendant operators can be expensive on deep traces",
        span: sp,
        suggestion: Some(
          "Use direct child `>` when exact parent-child depth is known",
        ),
      })
    }
  }
  lint_pipeline_stages(query.pipeline, diags, allow_metrics=true, strict_tempo~)
  diags
}

///|
/// Returns true if any diagnostic has `Error` severity.
pub fn has_errors(diags : Array[Diagnostic]) -> Bool {
  for i = 0; i < diags.length(); i = i + 1 {
    if diags[i].severity == Error {
      return true
    }
  }
  false
}
