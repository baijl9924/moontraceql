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
  TUnknown
}

///|
fn intrinsic_type(intr : @ast.Intrinsic) -> StaticType {
  match intr {
    Duration | TraceDuration | EventTimeSinceStart => TDuration
    Name
    | StatusMessage
    | SpanId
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
    NestedSetLeft | NestedSetRight | ChildCount => TInt
    Parent => TUnknown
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
        (TDuration, _) | (_, TDuration) => TDuration
        (TInt, TInt) => TInt
        _ => TNumber
      }
    }
  }
}

///|
fn types_compatible_for_cmp(a : StaticType, b : StaticType) -> Bool {
  match (a, b) {
    (TUnknown, _) | (_, TUnknown) | (TNil, _) | (_, TNil) => true
    (TInt, TNumber) | (TNumber, TInt) => true
    (TDuration, TDuration)
    | (TString, TString)
    | (TStatus, TStatus)
    | (TKind, TKind)
    | (TInt, TInt)
    | (TNumber, TNumber)
    | (TBool, TBool) => true
    _ => false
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
fn is_numeric_type(t : StaticType) -> Bool {
  match t {
    TDuration | TInt | TNumber | TUnknown => true
    _ => false
  }
}

///|
fn lint_attr(
  attr : @ast.AttributeRef,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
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
) -> Unit {
  match expr {
    Empty => ()
    Literal(_) => ()
    Attr(a) => lint_attr(a, span, diags)
    Unary(_, inner) => lint_field_expr(inner, span, diags)
    Binary(op, lhs, rhs) => {
      lint_field_expr(lhs, span, diags)
      lint_field_expr(rhs, span, diags)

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
        RegexEq | NotRegexEq =>
          match rhs {
            Literal(Str(pat)) =>
              if pat == ".*" {
                diags.push({
                  severity: Warning,
                  code: "W004",
                  message: "Regex `\"\{pat}\"` matches every non-nil single-line string",
                  span,
                  suggestion: Some("Use `!= nil` to check attribute existence"),
                })
              } else {
                let compiled = Ok(@regex.Regex::compile(pat)) catch {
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
            _ =>
              diags.push({
                severity: Error,
                code: "E002",
                message: "Right-hand side of regex operator must be a string literal",
                span,
                suggestion: None,
              })
          }
        Eq | NotEq | Lt | LtEq | Gt | GtEq => {
          let lt = expr_type(lhs)
          let rt = expr_type(rhs)
          if !types_compatible_for_cmp(lt, rt) {
            diags.push({
              severity: Error,
              code: "E003",
              message: "Incompatible types in comparison `\{@ast.format_field_expr(lhs)} \{@ast.format_binary_op(op)} \{@ast.format_field_expr(rhs)}`",
              span,
              suggestion: None,
            })
          }
        }
        _ => ()
      }
    }
  }
}

///|
fn count_descendant_depth(expr : @ast.SpansetExpr) -> Int32 {
  match expr {
    Selector(_, _) => 0
    BinarySpanset(Descendant | UnionDescendant, l, r, _) =>
      1 + count_descendant_depth(l) + count_descendant_depth(r)
    BinarySpanset(_, l, r, _) =>
      count_descendant_depth(l) + count_descendant_depth(r)
  }
}

///|
fn lint_spanset(expr : @ast.SpansetExpr, diags : Array[Diagnostic]) -> Unit {
  match expr {
    Selector(Empty, span) =>
      diags.push({
        severity: Warning,
        code: "W001",
        message: "Empty selector `{}` matches every span in every trace",
        span,
        suggestion: Some(
          "Filter by `resource.service.name` or `status` to narrow the search",
        ),
      })
    Selector(field_expr, span) => lint_field_expr(field_expr, span, diags)
    BinarySpanset(_, lhs, rhs, _) => {
      lint_spanset(lhs, diags)
      lint_spanset(rhs, diags)
    }
  }
}

///|
/// Runs static semantic checks and performance lints on a parsed TraceQL query.
pub fn lint(query : @ast.Query) -> Array[Diagnostic] {
  let diags : Array[Diagnostic] = []
  lint_spanset(query.spanset, diags)

  if count_descendant_depth(query.spanset) >= 2 {
    let sp = match query.spanset {
      Selector(_, s) | BinarySpanset(_, _, _, s) => s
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

  let mut saw_metrics = false
  for i = 0; i < query.pipeline.length(); i = i + 1 {
    let stage = query.pipeline[i]
    let stage_span = match stage {
      Select(_, s)
      | Coalesce(s)
      | By(_, s)
      | AggregateFilter(_, _, _, _, s)
      | MetricsOp(_, _, _, s) => s
    }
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
      Select(attrs, span) => {
        let seen : Map[String, Bool] = Map([])
        for j = 0; j < attrs.length(); j = j + 1 {
          lint_attr(attrs[j], span, diags)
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
      By(attr, span) => lint_attr(attr, span, diags)
      AggregateFilter(func, attr_opt, _, rhs_val, span) =>
        match attr_opt {
          Some(attr) => {
            lint_attr(attr, span, diags)
            let t = attr_type(attr)
            if !is_numeric_type(t) {
              diags.push({
                severity: Error,
                code: "E006",
                message: "Numeric aggregate applied to non-numeric attribute `\{@ast.format_attr_ref(attr)}`",
                span,
                suggestion: None,
              })
            }
            let rt = literal_type(rhs_val)
            if !types_compatible_for_cmp(t, rt) {
              diags.push({
                severity: Error,
                code: "E003",
                message: "Aggregate threshold type does not match `\{@ast.format_attr_ref(attr)}`",
                span,
                suggestion: None,
              })
            }
          }
          None =>
            match func {
              Count =>
                if !is_numeric_type(literal_type(rhs_val)) {
                  diags.push({
                    severity: Error,
                    code: "E003",
                    message: "`count()` must be compared against a numeric literal",
                    span,
                    suggestion: None,
                  })
                }
              _ => ()
            }
        }
      MetricsOp(mfunc, attr_opt, group_by, span) => {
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
                    suggestion: Some("Use a value such as 0.5, 0.95, or 0.99"),
                  })
                }
              }
            }
          _ => ()
        }
        match attr_opt {
          Some(attr) => {
            lint_attr(attr, span, diags)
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
          lint_attr(group_by[j], span, diags)
        }
      }
    }
  }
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
