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
/// Type of a scalar expression between pipeline stages.
fn scalar_expr_type(expr : @ast.ScalarExpr) -> @semantics.StaticType {
  match expr {
    ScalarLiteral(v) => @semantics.type_of_value(v)
    AggregateExpr(Count, _) | ScalarPipeline(_, Count, _, _) => TInt
    AggregateExpr(_, Some(fe)) | ScalarPipeline(_, _, Some(fe), _) =>
      @semantics.type_of_expr(fe)
    AggregateExpr(_, None) | ScalarPipeline(_, _, None, _) => TFloat
    ScalarBinary(_, lhs, rhs) =>
      match scalar_expr_type(lhs) {
        Dynamic => scalar_expr_type(rhs)
        t => t
      }
  }
}

///|
fn push_error(
  diags : Array[Diagnostic],
  code : String,
  span : @lexer.SourceSpan,
  message : String,
  suggestion? : String,
) -> Unit {
  diags.push({ severity: Error, code, message, span, suggestion, })
}

///|
/// Whether an attribute form is only evaluated by the extended dialect.
fn needs_extended(attr : @ast.AttributeRef) -> Bool {
  match attr {
    IntrinsicRef(Parent | ChildCount)
    | ParentIntrinsic(_, _)
    | ParentScopedAttr(_, _)
    | ParentAttr(_) => true
    IntrinsicRef(_) | ScopedAttr(_, _) => false
  }
}

///|
/// Warns about a measured or grouping attribute that Tempo accepts here, though
/// not in a filter, but does not read as written.
fn lint_metric_attr(
  attr : @ast.AttributeRef,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  if dialect == Extended || !needs_extended(attr) {
    lint_attr(attr, span, dialect, diags)
    return
  }
  let effect = match attr {
    ParentAttr(key) =>
      "reads `\{@ast.format_attr_ref(ScopedAttr(Unscoped, key))}` of the span itself"
    _ => "finds no value"
  }
  diags.push({
    severity: Warning,
    code: "W012",
    message: "`\{@ast.format_attr_ref(attr)}` \{effect} in the metrics functions of Tempo v2.9.5",
    span,
    suggestion: Some("Run with the `extended` dialect to use it"),
  })
}

///|
/// Reports attribute forms that only the extended dialect evaluates.
fn check_dialect_attr(
  attr : @ast.AttributeRef,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  if dialect == Tempo295 && needs_extended(attr) {
    push_error(
      diags,
      "E007",
      span,
      "`\{@ast.format_attr_ref(attr)}` is not supported by Tempo v2.9.5",
      suggestion="Run with the `extended` dialect to use it",
    )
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
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  check_dialect_attr(attr, span, dialect, diags)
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
    ParentScopedAttr(Unscoped, key) | ParentAttr(key) => {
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
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  match expr {
    Empty | Literal(_) => ()
    Attr(a) => lint_attr(a, span, dialect, diags)
    Unary(op, inner) => {
      lint_field_expr(inner, span, dialect, diags)
      let t = @semantics.type_of_expr(inner)
      let accepted = match op {
        Not => t.is_boolean()
        Neg => t.is_numeric()
      }
      if !accepted {
        let expected = match op {
          Not => "Logical negation `!` requires a boolean operand"
          Neg => "Unary `-` requires a numeric or duration operand"
        }
        push_error(
          diags,
          "E003",
          span,
          "\{expected}, got `\{@ast.format_field_expr(inner)}`",
        )
      }
    }
    Binary(op, lhs, rhs) => {
      lint_field_expr(lhs, span, dialect, diags)
      lint_field_expr(rhs, span, dialect, diags)
      lint_self_comparison(op, lhs, rhs, span, diags)
      match op {
        RegexEq | NotRegexEq => lint_regex_operands(lhs, rhs, span, diags)
        _ => {
          let lt = @semantics.type_of_expr(lhs)
          let rt = @semantics.type_of_expr(rhs)
          if !@semantics.operator_accepts(op, lt, rt) {
            push_error(
              diags,
              "E003",
              span,
              "Incompatible types in expression `\{@ast.format_field_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_field_expr(rhs)}`",
            )
          }
        }
      }
    }
  }
}

///|
fn lint_self_comparison(
  op : @ast.BinaryOp,
  lhs : @ast.FieldExpr,
  rhs : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  match (op, lhs, rhs) {
    (Eq | NotEq | Lt | LtEq | Gt | GtEq, Attr(a), Attr(b)) if a == b =>
      diags.push({
        severity: Hint,
        code: "H001",
        message: "Comparing `\{@ast.format_attr_ref(a)}` to itself is always constant",
        span,
        suggestion: None,
      })
    _ => ()
  }
}

///|
fn lint_regex_operands(
  lhs : @ast.FieldExpr,
  rhs : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  let lt = @semantics.type_of_expr(lhs)
  let rt = @semantics.type_of_expr(rhs)
  if !(lt is (TString | Dynamic)) {
    push_error(
      diags,
      "E003",
      span,
      "Left-hand side of regex operator must be a string expression, got `\{@ast.format_field_expr(lhs)}`",
    )
  }
  if !(rt is (TString | Dynamic)) {
    push_error(
      diags, "E002", span, "Right-hand side of regex operator must be a string",
    )
  }
  let pattern = match rhs {
    Literal(Str(p)) => p
    _ => return
  }
  if pattern == ".*" {
    diags.push({
      severity: Warning,
      code: "W004",
      message: "Regex `\"\{pattern}\"` matches every non-nil single-line string",
      span,
      suggestion: Some("Use `!= nil` to check attribute existence"),
    })
    return
  }
  let compiled = @regex.Regex::compile(pattern) catch {
    err => {
      push_error(
        diags,
        "E001",
        span,
        "Invalid regular expression `\"\{pattern}\"`: \{err}",
      )
      return
    }
  }
  if !compiled.has_metacharacters() {
    diags.push({
      severity: Hint,
      code: "W003",
      message: "Regex `\"\{pattern}\"` has no metacharacters; under full-string TraceQL regex semantics it is equivalent to exact match `=`",
      span,
      suggestion: Some(
        "Use `= \"\{pattern}\"` for exact match, or `.*\{pattern}.*` for substring matching",
      ),
    })
  }
}

///|
/// Reports constant subexpressions that cannot be evaluated, such as `1 / 0`.
fn check_constants(
  expr : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  ignore(@semantics.fold_constants(expr, dialect, @semantics.RegexCache::new())) catch {
    DivisionByZero =>
      push_error(
        diags,
        "E008",
        span,
        "Integer division by zero in constant expression `\{@ast.format_field_expr(expr)}`",
      )
    // Type and pattern problems already have their own diagnostics
    _ => ()
  }
}

///|
fn lint_spanset_filter_root(
  field_expr : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
  warn_empty : Bool,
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
      lint_field_expr(field_expr, span, dialect, diags)
      check_constants(field_expr, span, dialect, diags)
      if dialect == Tempo295 {
        lint_conditions(field_expr, false, span, diags)
        lint_integer_power(field_expr, span, diags)
      }
      if !@semantics.type_of_expr(field_expr).is_boolean() {
        push_error(
          diags,
          "E003",
          span,
          "Span filter expression must resolve to a boolean, got `\{@ast.format_field_expr(field_expr)}`",
        )
      }
    }
  }
}

///|
fn lint_aggregate_arg(
  expr_opt : @ast.FieldExpr?,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  let expr = match expr_opt {
    Some(e) => e
    None => return
  }
  lint_field_expr(expr, span, dialect, diags)
  check_constants(expr, span, dialect, diags)
  if !@semantics.type_of_expr(expr).is_numeric() {
    push_error(
      diags,
      "E006",
      span,
      "Numeric aggregate applied to non-numeric expression `\{@ast.format_field_expr(expr)}`",
    )
  }
  if !@semantics.references_span(expr) {
    push_error(
      diags,
      "E006",
      span,
      "Aggregate expression `\{@ast.format_field_expr(expr)}` must reference at least one span attribute or intrinsic",
    )
  }
}

///|
fn lint_scalar_expr(
  expr : @ast.ScalarExpr,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  match expr {
    ScalarLiteral(_) => ()
    AggregateExpr(_, expr_opt) =>
      lint_aggregate_arg(expr_opt, span, dialect, diags)
    ScalarPipeline(stages, _, expr_opt, sp) => {
      lint_pipeline_stages(stages, dialect, diags, allow_metrics=false)
      lint_aggregate_arg(expr_opt, sp, dialect, diags)
    }
    ScalarBinary(op, lhs, rhs) => {
      lint_scalar_expr(lhs, span, dialect, diags)
      lint_scalar_expr(rhs, span, dialect, diags)
      let lt = scalar_expr_type(lhs)
      let rt = scalar_expr_type(rhs)
      if !@semantics.operator_accepts(op, lt, rt) {
        push_error(
          diags,
          "E003",
          span,
          "Incompatible types in scalar expression `\{@ast.format_scalar_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_scalar_expr(rhs)}`",
        )
      }
    }
  }
}

///|
fn lint_scalar_filter(
  op : @ast.BinaryOp,
  lhs : @ast.ScalarExpr,
  rhs : @ast.ScalarExpr,
  span : @lexer.SourceSpan,
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  lint_scalar_expr(lhs, span, dialect, diags)
  lint_scalar_expr(rhs, span, dialect, diags)
  let lt = scalar_expr_type(lhs)
  let rt = scalar_expr_type(rhs)
  if !@semantics.operator_accepts(op, lt, rt) {
    push_error(
      diags,
      "E003",
      span,
      "Incompatible types in scalar filter `\{@ast.format_scalar_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_scalar_expr(rhs)}`",
    )
  }
  if dialect == Tempo295 {
    if !(lhs is AggregateExpr(_, _)) {
      push_error(
        diags,
        "E007",
        span,
        "Tempo v2.9.5 requires a single aggregate on the left of a scalar filter, got `\{@ast.format_scalar_expr(lhs)}`",
        suggestion="Run with the `extended` dialect to use scalar arithmetic",
      )
    }
    if !(rhs is ScalarLiteral(_)) {
      push_error(
        diags,
        "E007",
        span,
        "Tempo v2.9.5 requires a literal on the right of a scalar filter, got `\{@ast.format_scalar_expr(rhs)}`",
        suggestion="Run with the `extended` dialect to use scalar arithmetic",
      )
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
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
) -> Unit {
  match expr {
    Selector(field_expr, span) =>
      lint_spanset_filter_root(field_expr, span, dialect, diags, true)
    PipelineExpr(stages, _) =>
      lint_pipeline_stages(stages, dialect, diags, allow_metrics=false)
    BinarySpanset(_, lhs, rhs, _) => {
      lint_spanset(lhs, dialect, diags)
      lint_spanset(rhs, dialect, diags)
    }
  }
}

///|
fn lint_pipeline_stages(
  stages : Array[@ast.PipelineStage],
  dialect : @semantics.Dialect,
  diags : Array[Diagnostic],
  allow_metrics~ : Bool,
) -> Unit {
  let mut saw_metrics = false
  let mut saw_compare = false
  let mut saw_second_stage = false
  let mut grouped = false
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
          SpansetStage(expr, span) => {
            lint_spanset(expr, dialect, diags)
            if grouped && dialect == Tempo295 {
              lint_grouped_join(expr, span, diags)
            }
          }
          Select(attrs, span) => {
            let seen : Map[String, Bool] = Map([])
            for j = 0; j < attrs.length(); j = j + 1 {
              lint_attr(attrs[j], span, dialect, diags)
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
          Coalesce(_) => grouped = false
          By(expr, span) => {
            grouped = true
            lint_field_expr(expr, span, dialect, diags)
            check_constants(expr, span, dialect, diags)
            if !@semantics.references_span(expr) {
              diags.push({
                severity: Error,
                code: "E006",
                message: "Grouping expression `by(\{@ast.format_field_expr(expr)})` must reference at least one span attribute or intrinsic",
                span,
                suggestion: None,
              })
            }
          }
          ScalarFilter(op, lhs, rhs, span) =>
            lint_scalar_filter(op, lhs, rhs, span, dialect, diags)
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
                  filter_expr, span, dialect, diags, false,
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
                lint_metric_attr(attr, span, dialect, diags)
                if !@semantics.type_of_attr(attr).is_numeric() {
                  diags.push({
                    severity: Warning,
                    code: "W007",
                    message: "`\{@ast.format_attr_ref(attr)}` is never numeric, so this metric has no samples",
                    span,
                    suggestion: None,
                  })
                }
              }
              None => ()
            }
            for j = 0; j < group_by.length(); j = j + 1 {
              lint_metric_attr(group_by[j], span, dialect, diags)
            }
            let max_labels = match mfunc {
              HistogramOverTime | QuantileOverTime(_) => 4
              _ => 5
            }
            if group_by.length() > max_labels {
              push_error(
                diags,
                "E009",
                span,
                "Metrics can group by at most \{max_labels} attributes here, got \{group_by.length()}",
              )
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
/// Under `Tempo295` the Error diagnostics match Tempo v2.9.5's own rejections.
pub fn lint(
  query : @ast.Query,
  dialect~ : @semantics.Dialect = Tempo295,
) -> Array[Diagnostic] {
  let diags : Array[Diagnostic] = []
  if !query.has_implicit_root {
    lint_spanset(query.spanset, dialect, diags)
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
  lint_pipeline_stages(query.pipeline, dialect, diags, allow_metrics=true)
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
