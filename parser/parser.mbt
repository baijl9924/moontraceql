///|
/// Errors raised during TraceQL lexing or parsing, with formatted source diagnostics.
#derive(Eq, Debug)
pub(all) suberror ParseError {
  LexFailure(@lexer.LexError, String)
  SyntaxError(String, @lexer.SourceSpan, String)
}

///|
pub impl Show for ParseError with fn output(self, logger) {
  match self {
    LexFailure(err, src) => {
      let span = match err {
        UnexpectedChar(_, sp)
        | UnterminatedString(sp)
        | UnterminatedComment(sp)
        | InvalidNumber(_, sp)
        | InvalidDuration(_, sp)
        | InvalidEscape(_, sp) => sp
      }
      logger.write_string(
        @lexer.format_diagnostic(src, span, Show::to_string(err)),
      )
    }
    SyntaxError(msg, span, src) =>
      logger.write_string(@lexer.format_diagnostic(src, span, msg))
  }
}

///|
const MAX_PARSE_DEPTH : Int32 = 128

///|
priv struct Parser {
  source : String
  source_chars : Array[Char]
  tokens : Array[@lexer.Token]
  mut pos : Int32
  mut depth : Int32
}

///|
fn Parser::new(source : String, tokens : Array[@lexer.Token]) -> Parser {
  { source, source_chars: source.to_array(), tokens, pos: 0, depth: 0, }
}

///|
fn Parser::slice_span(self : Parser, span : @lexer.SourceSpan) -> String {
  let buf = StringBuilder()
  let mut i = span.start
  while i < span.end && i < self.source_chars.length() {
    buf.write_char(self.source_chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn Parser::enter_depth(
  self : Parser,
  span : @lexer.SourceSpan,
) -> Unit raise ParseError {
  if self.depth >= MAX_PARSE_DEPTH {
    raise self.error_at(
      span,
      "Expression nesting exceeds maximum depth (\{MAX_PARSE_DEPTH})",
    )
  }
  self.depth = self.depth + 1
}

///|
fn Parser::leave_depth(self : Parser) -> Unit {
  if self.depth > 0 {
    self.depth = self.depth - 1
  }
}

///|
fn Parser::peek(self : Parser) -> @lexer.Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::peek_at(self : Parser, offset : Int32) -> @lexer.Token {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.tokens.length() {
    self.tokens[idx]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> @lexer.Token {
  let tok = self.peek()
  if self.pos < self.tokens.length() - 1 {
    self.pos = self.pos + 1
  }
  tok
}

///|
fn Parser::error_at(
  self : Parser,
  span : @lexer.SourceSpan,
  msg : String,
) -> ParseError {
  SyntaxError(msg, span, self.source)
}

///|
fn Parser::expect(
  self : Parser,
  expected : @lexer.TokenKind,
  label : String,
) -> @lexer.Token raise ParseError {
  let tok = self.peek()
  if tok.kind == expected {
    self.advance()
  } else {
    raise self.error_at(tok.span, "Expected \{label}")
  }
}

///|
fn resolve_intrinsic(name : String) -> @ast.Intrinsic? {
  match name {
    "duration" | "span:duration" => Some(Duration)
    "name" | "span:name" => Some(Name)
    "status" | "span:status" => Some(Status)
    "statusMessage" | "span:statusMessage" => Some(StatusMessage)
    "kind" | "span:kind" => Some(Kind)
    "span:id" | "spanID" => Some(SpanId)
    "span:parentID" => Some(ParentId)
    "trace:id" | "traceID" => Some(TraceId)
    "rootName" | "trace:rootName" => Some(RootName)
    "rootServiceName" | "trace:rootService" => Some(RootServiceName)
    "traceDuration" | "trace:duration" => Some(TraceDuration)
    "nestedSetLeft" | "span:nestedSetLeft" => Some(NestedSetLeft)
    "nestedSetRight" | "span:nestedSetRight" => Some(NestedSetRight)
    "nestedSetParent" => Some(NestedSetParent)
    "childCount" | "span:childCount" => Some(ChildCount)
    "parent" | "span:parent" => Some(Parent)
    "event:name" => Some(EventName)
    "event:timeSinceStart" => Some(EventTimeSinceStart)
    "link:traceID" | "link:traceId" => Some(LinkTraceId)
    "link:spanID" | "link:spanId" => Some(LinkSpanId)
    "instrumentation:name" => Some(InstrumentationName)
    "instrumentation:version" => Some(InstrumentationVersion)
    _ => None
  }
}

///|
fn resolve_scope(name : String) -> @ast.AttrScope? {
  match name {
    "span" => Some(Span)
    "resource" => Some(Resource)
    "event" => Some(Event)
    "link" => Some(Link)
    "instrumentation" => Some(Instrumentation)
    _ => None
  }
}

///|
fn is_attr_path_token(kind : @lexer.TokenKind) -> Bool {
  match kind {
    Ident(_)
    | IntLit(_)
    | FloatLit(_)
    | DurationLit(_)
    | BoolLit(_)
    | NilLit
    | Dot
    | Plus
    | Minus
    | Slash
    | Star
    | Percent => true
    _ => false
  }
}

///|
fn Parser::is_leading_dot_float(
  self : Parser,
  tok : @lexer.Token,
  prev_end : Int32,
) -> Bool {
  match tok.kind {
    FloatLit(_) =>
      tok.span.start == prev_end && self.slice_span(tok.span).has_prefix(".")
    _ => false
  }
}

///|
fn Parser::parse_attr_path_tail(
  self : Parser,
  buf : StringBuilder,
  init_end : Int32,
) -> String raise ParseError {
  let mut last_end = init_end
  while true {
    let cur = self.peek()
    if cur.kind == Dot {
      ignore(self.advance())
      let next = self.peek()
      match next.kind {
        StringLit(seg) => {
          ignore(self.advance())
          buf.write_char('.')
          buf.write_string(seg)
          last_end = next.span.end
        }
        _ if is_attr_path_token(next.kind) &&
          next.kind != Dot &&
          next.span.start == cur.span.end => {
          ignore(self.advance())
          buf.write_char('.')
          buf.write_string(self.slice_span(next.span))
          last_end = next.span.end
        }
        _ =>
          raise self.error_at(next.span, "Expected attribute segment after `.`")
      }
    } else if cur.span.start == last_end && is_attr_path_token(cur.kind) {
      ignore(self.advance())
      buf.write_string(self.slice_span(cur.span))
      last_end = cur.span.end
    } else {
      break
    }
  }
  buf.to_string()
}

///|
/// Parses an unquoted or quoted attribute path following `.`, `span.`, `resource.`,
/// `event.`, `link.`, `instrumentation.`, or `parent.`.
/// Matches Grafana Tempo v2.9.5 unquoted attribute identifier lexing: contiguous tokens
/// including `/`, `-`, `+`, `*`, `%`, `:`, `.`, `_`, letters, and digits (such as
/// `resource.app.kubernetes.io/name`, `.a+1`, `span.x-request-id`, `span.1abc`) are
/// joined into one attribute key, while whitespace separates arithmetic operators
/// (`.a + 1`). Quoted segments (`span."my key"`) are unescaped normally.
fn Parser::parse_attr_path_segments(
  self : Parser,
  dot_end : Int32,
  allow_leading_num : Bool,
) -> String raise ParseError {
  let buf = StringBuilder()
  let first = self.peek()
  let last_end = first.span.end
  match first.kind {
    StringLit(seg) => {
      ignore(self.advance())
      buf.write_string(seg)
    }
    Ident(seg) => {
      ignore(self.advance())
      buf.write_string(seg)
    }
    IntLit(_) | FloatLit(_) | DurationLit(_) if allow_leading_num &&
      first.span.start == dot_end => {
      ignore(self.advance())
      buf.write_string(self.slice_span(first.span))
    }
    BoolLit(_) | NilLit | Plus | Minus | Slash | Star | Percent if first.span.start ==
      dot_end => {
      ignore(self.advance())
      buf.write_string(self.slice_span(first.span))
    }
    _ =>
      raise self.error_at(first.span, "Expected attribute identifier after `.`")
  }
  self.parse_attr_path_tail(buf, last_end)
}

///|
fn Parser::parse_attr_path_from_dot_float(
  self : Parser,
) -> String raise ParseError {
  let tok = self.advance()
  let buf = StringBuilder()
  // Strip the leading `.` consumed by the lexer's leading-dot float literal (e.g. `.1` -> `1`)
  let stripped_span = @lexer.SourceSpan::new(
    tok.span.start + 1,
    tok.span.end,
    tok.span.line,
    tok.span.col + 1,
  )
  buf.write_string(self.slice_span(stripped_span))
  self.parse_attr_path_tail(buf, tok.span.end)
}

///|
/// Parses an attribute reference: `.attr`, `span.a.b`, `resource.app.kubernetes.io/name`,
/// `parent.duration`, `parent.resource.service.name`, or an intrinsic like `duration`.
fn Parser::parse_attr_ref(self : Parser) -> @ast.AttributeRef raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Dot => {
      let dot_tok = self.advance()
      let path = self.parse_attr_path_segments(dot_tok.span.end, false)
      ScopedAttr(Unscoped, path)
    }
    Ident(head) => {
      ignore(self.advance())
      if head == "parent" && self.peek().kind == Dot {
        let dot1 = self.advance()
        let sub = self.peek()
        match sub.kind {
          Dot => {
            let dot2 = self.advance()
            let path = self.parse_attr_path_segments(dot2.span.end, false)
            ParentScopedAttr(Unscoped, path)
          }
          Ident(next_head) =>
            match resolve_scope(next_head) {
              Some(scope) if self.peek_at(1).kind == Dot => {
                ignore(self.advance())
                let dot2 = self.advance()
                let path = self.parse_attr_path_segments(dot2.span.end, true)
                ParentScopedAttr(scope, path)
              }
              Some(scope) if self.is_leading_dot_float(
                  self.peek_at(1),
                  sub.span.end,
                ) => {
                ignore(self.advance())
                let path = self.parse_attr_path_from_dot_float()
                ParentScopedAttr(scope, path)
              }
              _ =>
                match resolve_intrinsic(next_head) {
                  Some(intr) if !(self.peek_at(1).kind == Dot ||
                    (
                      self.peek_at(1).span.start == sub.span.end &&
                      is_attr_path_token(self.peek_at(1).kind)
                    )) => {
                    ignore(self.advance())
                    ParentIntrinsic(intr)
                  }
                  _ => {
                    let path = self.parse_attr_path_segments(
                      dot1.span.end,
                      false,
                    )
                    ParentScopedAttr(Unscoped, path)
                  }
                }
            }
          StringLit(_) => {
            let path = self.parse_attr_path_segments(dot1.span.end, false)
            ParentScopedAttr(Unscoped, path)
          }
          _ =>
            raise self.error_at(
              sub.span,
              "Expected attribute or intrinsic after `parent.`",
            )
        }
      } else {
        match resolve_scope(head) {
          Some(scope) if self.peek().kind == Dot => {
            let dot_tok = self.advance()
            let path = self.parse_attr_path_segments(dot_tok.span.end, true)
            ScopedAttr(scope, path)
          }
          Some(scope) if self.is_leading_dot_float(self.peek(), tok.span.end) => {
            let path = self.parse_attr_path_from_dot_float()
            ScopedAttr(scope, path)
          }
          _ =>
            match resolve_intrinsic(head) {
              Some(intr) => IntrinsicRef(intr)
              None =>
                raise self.error_at(
                  tok.span,
                  "Unknown intrinsic or unscoped identifier `\{head}` (prefix custom attributes with `.`, `span.`, or `resource.`)",
                )
            }
        }
      }
    }
    _ => raise self.error_at(tok.span, "Expected attribute or intrinsic")
  }
}

///|
fn is_aggregate_keyword(word : String) -> Bool {
  word == "count" ||
  word == "avg" ||
  word == "min" ||
  word == "max" ||
  word == "sum"
}

///|
fn is_metrics_first_stage_keyword(word : String) -> Bool {
  word == "rate" ||
  word == "count_over_time" ||
  word == "avg_over_time" ||
  word == "min_over_time" ||
  word == "max_over_time" ||
  word == "sum_over_time" ||
  word == "quantile_over_time" ||
  word == "histogram_over_time" ||
  word == "compare"
}

///|
fn is_metrics_second_stage_keyword(word : String) -> Bool {
  word == "topk" || word == "bottomk"
}

///|
/// Parses a complete TraceQL v2 query string (Grafana Tempo 2.9.x grammar) into an AST.
pub fn parse(input : String) -> @ast.Query raise ParseError {
  let tokens = @lexer.tokenize(input) catch {
    err => raise LexFailure(err, input)
  }
  let p = Parser::new(input, tokens)
  let start_span = p.peek().span

  // Handle implicit-root pipelines starting with select(...), by(...), or a scalar filter
  let mut has_implicit_root = false
  let mut spanset : @ast.SpansetExpr = Selector(Empty, start_span)
  let pipeline : Array[@ast.PipelineStage] = []

  match p.peek().kind {
    Ident("coalesce") =>
      raise p.error_at(
        start_span, "Pipeline cannot start with `coalesce()`; provide a spanset selector first",
      )
    Ident("select") | Ident("by") => {
      has_implicit_root = true
      pipeline.push(p.parse_non_metrics_stage())
    }
    Ident(w) if is_aggregate_keyword(w) => {
      has_implicit_root = true
      pipeline.push(p.parse_scalar_filter_stage())
    }
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus => {
      has_implicit_root = true
      pipeline.push(p.parse_scalar_filter_stage())
    }
    LParen => {
      // Disambiguate parenthesized spanset / spansetPipelineExpression vs scalarPipelineExpressionFilter
      let saved = p.pos
      let as_spanset : Result[@ast.SpansetExpr, ParseError] = Ok(
        p.parse_spanset_logic(),
      ) catch {
        e => Err(e)
      }
      match as_spanset {
        Ok(sp_expr) if p.peek().kind == Eof ||
          p.peek().kind == Pipe ||
          p.peek().kind == Ident("with") => spanset = sp_expr
        _ => {
          p.pos = saved
          let sp_filter = p.parse_scalar_pipeline_filter_stage() catch {
            err =>
              match as_spanset {
                Err(sp_err) => raise sp_err
                Ok(_) => raise err
              }
          }
          has_implicit_root = true
          pipeline.push(sp_filter)
        }
      }
    }
    _ => spanset = p.parse_spanset_logic()
  }

  let mut saw_metrics_first = false
  let mut saw_metrics_second = false
  while p.peek().kind == Pipe {
    ignore(p.advance())
    let stage_tok = p.peek()
    match stage_tok.kind {
      Ident(w) if is_metrics_first_stage_keyword(w) =>
        if saw_metrics_first {
          // Allow parsing into pipeline so linter emits E005 consistently
          pipeline.push(p.parse_metrics_first_stage())
        } else {
          saw_metrics_first = true
          pipeline.push(p.parse_metrics_first_stage())
        }
      Ident(w) if is_metrics_second_stage_keyword(w) =>
        if !saw_metrics_first {
          raise p.error_at(
            stage_tok.span,
            "`\{w}()` requires a preceding TraceQL metrics stage (e.g. `rate()`, `avg_over_time()`)",
          )
        } else if saw_metrics_second {
          raise p.error_at(
            stage_tok.span,
            "Only one second-stage metrics function (`topk` / `bottomk`) is allowed",
          )
        } else {
          saw_metrics_second = true
          pipeline.push(p.parse_metrics_second_stage())
        }
      _ => pipeline.push(p.parse_non_metrics_stage())
    }
  }

  let hints : Array[@ast.QueryHint] = []
  while p.peek().kind == Ident("with") {
    p.parse_hints_into(hints)
  }

  let trailing = p.peek()
  if trailing.kind != Eof {
    raise p.error_at(
      trailing.span,
      "Unexpected trailing token in TraceQL query",
    )
  }
  { spanset, has_implicit_root, pipeline, hints, source: input, }
}

///|
fn Parser::parse_hints_into(
  self : Parser,
  out : Array[@ast.QueryHint],
) -> Unit raise ParseError {
  ignore(self.expect(Ident("with"), "`with`"))
  ignore(self.expect(LParen, "`(` after `with`"))
  while true {
    let name_tok = self.peek()
    let name = match name_tok.kind {
      Ident(s) => {
        ignore(self.advance())
        s
      }
      _ => raise self.error_at(name_tok.span, "Expected hint identifier")
    }
    ignore(self.expect(Eq, "`=` after hint name `\{name}`"))
    let val = self.parse_hint_static()
    out.push({ name, value: val, span: name_tok.span, })
    if self.peek().kind == Comma {
      ignore(self.advance())
    } else {
      break
    }
  }
  ignore(self.expect(RParen, "`)` after `with (...)` hints"))
}

///|
fn Parser::parse_hint_static(
  self : Parser,
) -> @model.AttrValue raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("ok") => {
      ignore(self.advance())
      Status(Ok)
    }
    Ident("error") => {
      ignore(self.advance())
      Status(Error)
    }
    Ident("unset") => {
      ignore(self.advance())
      Status(Unset)
    }
    Ident("server") => {
      ignore(self.advance())
      Kind(Server)
    }
    Ident("client") => {
      ignore(self.advance())
      Kind(Client)
    }
    Ident("internal") => {
      ignore(self.advance())
      Kind(Internal)
    }
    Ident("producer") => {
      ignore(self.advance())
      Kind(Producer)
    }
    Ident("consumer") => {
      ignore(self.advance())
      Kind(Consumer)
    }
    Ident("unspecified") => {
      ignore(self.advance())
      Kind(Unspecified)
    }
    _ => self.parse_literal_value()
  }
}

///|
/// Parses spanset logical `&&` and `||` at equal precedence, left-associatively
/// (matching the TraceQL v2 `%left AND OR` grammar).
fn Parser::parse_spanset_logic(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_spanset_structural()
  while true {
    match self.peek().kind {
      And => {
        let op_tok = self.advance()
        let right = self.parse_spanset_structural()
        left = BinarySpanset(Union, left, right, op_tok.span)
      }
      Or => {
        let op_tok = self.advance()
        let right = self.parse_spanset_structural()
        left = BinarySpanset(Or, left, right, op_tok.span)
      }
      _ => break
    }
  }
  left
}

///|
fn token_to_structural_op(kind : @lexer.TokenKind) -> @ast.StructuralOp? {
  match kind {
    ShiftRight => Some(Descendant)
    Gt => Some(Child)
    ShiftLeft => Some(Ancestor)
    Lt => Some(Parent)
    Tilde => Some(Sibling)
    BangShiftRight => Some(NotDescendant)
    BangGt => Some(NotChild)
    BangShiftLeft => Some(NotAncestor)
    BangLt => Some(NotParent)
    BangTilde => Some(NotSibling)
    AmpShiftRight => Some(UnionDescendant)
    AmpGt => Some(UnionChild)
    AmpShiftLeft => Some(UnionAncestor)
    AmpLt => Some(UnionParent)
    AmpTilde => Some(UnionSibling)
    _ => None
  }
}

///|
fn Parser::parse_spanset_structural(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_spanset_primary()
  while true {
    match token_to_structural_op(self.peek().kind) {
      Some(op) => {
        let op_tok = self.advance()
        let right = self.parse_spanset_primary()
        left = BinarySpanset(op, left, right, op_tok.span)
      }
      None => break
    }
  }
  left
}

///|
fn Parser::parse_spanset_filter(
  self : Parser,
) -> (@ast.FieldExpr, @lexer.SourceSpan) raise ParseError {
  let open = self.expect(LBrace, "`{` to open spanset selector")
  if self.peek().kind == RBrace {
    let close = self.advance()
    let span = @lexer.SourceSpan::new(
      open.span.start,
      close.span.end,
      open.span.line,
      open.span.col,
    )
    (Empty, span)
  } else {
    let expr = self.parse_field_logic()
    let close = self.expect(RBrace, "`}` to close spanset selector")
    let span = @lexer.SourceSpan::new(
      open.span.start,
      close.span.end,
      open.span.line,
      open.span.col,
    )
    (expr, span)
  }
}

///|
fn Parser::parse_spanset_primary(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LBrace => {
      let (expr, span) = self.parse_spanset_filter()
      Selector(expr, span)
    }
    LParen => {
      let open = self.advance()
      self.enter_depth(open.span)
      // Parentheses may wrap a spanset expression OR a full spansetPipeline (wrappedSpansetPipeline).
      let first_stages : Array[@ast.PipelineStage] = []
      let mut leading_spanset : @ast.SpansetExpr? = None
      match self.peek().kind {
        Ident("select") | Ident("by") =>
          first_stages.push(self.parse_non_metrics_stage())
        Ident(w) if is_aggregate_keyword(w) =>
          first_stages.push(self.parse_scalar_filter_stage())
        IntLit(_) | FloatLit(_) | DurationLit(_) | Minus =>
          first_stages.push(self.parse_scalar_filter_stage())
        _ => leading_spanset = Some(self.parse_spanset_logic())
      }
      let out : @ast.SpansetExpr = if self.peek().kind == Pipe {
        match leading_spanset {
          Some(sp) => first_stages.push(SpansetStage(sp, open.span))
          None => ()
        }
        while self.peek().kind == Pipe {
          ignore(self.advance())
          first_stages.push(self.parse_non_metrics_stage())
        }
        let close = self.expect(RParen, "`)` to close grouped spanset pipeline")
        let span = @lexer.SourceSpan::new(
          open.span.start,
          close.span.end,
          open.span.line,
          open.span.col,
        )
        PipelineExpr(first_stages, span)
      } else {
        let close = self.expect(
          RParen,
          "`)` to close grouped spanset expression",
        )
        match leading_spanset {
          Some(sp) => sp
          None => {
            let span = @lexer.SourceSpan::new(
              open.span.start,
              close.span.end,
              open.span.line,
              open.span.col,
            )
            PipelineExpr(first_stages, span)
          }
        }
      }
      self.leave_depth()
      out
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected `{ ... }` spanset selector or `(`",
      )
  }
}

///|
/// Parses field logical `&&` and `||` at equal precedence, left-associatively
/// (matching the TraceQL v2 `%left AND OR` grammar).
fn Parser::parse_field_logic(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_cmp()
  while true {
    match self.peek().kind {
      And => {
        ignore(self.advance())
        let right = self.parse_field_cmp()
        left = Binary(And, left, right)
      }
      Or => {
        ignore(self.advance())
        let right = self.parse_field_cmp()
        left = Binary(Or, left, right)
      }
      _ => break
    }
  }
  left
}

///|
fn token_to_cmp_op(kind : @lexer.TokenKind) -> @ast.BinaryOp? {
  match kind {
    Eq => Some(Eq)
    NotEq => Some(NotEq)
    RegexEq => Some(RegexEq)
    BangTilde => Some(NotRegexEq)
    Lt => Some(Lt)
    LtEq => Some(LtEq)
    Gt => Some(Gt)
    GtEq => Some(GtEq)
    _ => None
  }
}

///|
fn Parser::parse_field_cmp(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left : @ast.FieldExpr = if self.peek().kind == NilLit {
    let nil_tok = self.advance()
    match self.peek().kind {
      Eq => {
        ignore(self.advance())
        if self.peek().kind == NilLit {
          ignore(self.advance())
          Binary(Eq, Literal(Nil), Literal(Nil))
        } else {
          raise self.error_at(
            nil_tok.span,
            "`nil` cannot be compared with `=` (use `!= nil`, `nil = nil`, or `nil != nil`)",
          )
        }
      }
      NotEq => {
        ignore(self.advance())
        if self.peek().kind == NilLit {
          ignore(self.advance())
          Binary(NotEq, Literal(Nil), Literal(Nil))
        } else {
          let right = self.parse_field_add()
          Binary(NotEq, Literal(Nil), right)
        }
      }
      _ =>
        raise self.error_at(
          nil_tok.span,
          "Unexpected `nil` literal (use `!= nil` for existence checks)",
        )
    }
  } else {
    self.parse_field_add()
  }
  while true {
    match token_to_cmp_op(self.peek().kind) {
      Some(NotEq) => {
        ignore(self.advance())
        if self.peek().kind == NilLit {
          ignore(self.advance())
          left = Binary(NotEq, left, Literal(Nil))
        } else {
          let right = self.parse_field_add()
          left = Binary(NotEq, left, right)
        }
      }
      Some(op) => {
        ignore(self.advance())
        if self.peek().kind == NilLit {
          raise self.error_at(
            self.peek().span,
            "`nil` cannot be used with `\{@ast.format_binary_op(op)}` (use `!= nil` or `!(.attr != nil)`)",
          )
        }
        let right = self.parse_field_add()
        left = Binary(op, left, right)
      }
      None => break
    }
  }
  left
}

///|
fn Parser::parse_field_add(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_mul()
  while true {
    match self.peek().kind {
      Plus => {
        ignore(self.advance())
        left = Binary(Add, left, self.parse_field_mul())
      }
      Minus => {
        ignore(self.advance())
        left = Binary(Sub, left, self.parse_field_mul())
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_field_mul(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_unary()
  while true {
    match self.peek().kind {
      Star => {
        ignore(self.advance())
        left = Binary(Mul, left, self.parse_field_unary())
      }
      Slash => {
        ignore(self.advance())
        left = Binary(Div, left, self.parse_field_unary())
      }
      Percent => {
        ignore(self.advance())
        left = Binary(Mod, left, self.parse_field_unary())
      }
      _ => break
    }
  }
  left
}

///|
/// Exponentiation binds tighter than unary `-` (`-2 ^ 2` parses as `-(2 ^ 2) = -4`,
/// matching Grafana Tempo v2.9.5), while the exponent allows unary signs (`2 ^ -1 = 0.5`).
fn Parser::parse_field_unary(self : Parser) -> @ast.FieldExpr raise ParseError {
  match self.peek().kind {
    Bang => {
      let tok = self.advance()
      self.enter_depth(tok.span)
      let res : @ast.FieldExpr = Unary(Not, self.parse_field_unary())
      self.leave_depth()
      res
    }
    Minus => {
      let tok = self.advance()
      self.enter_depth(tok.span)
      let res : @ast.FieldExpr = Unary(Neg, self.parse_field_unary())
      self.leave_depth()
      res
    }
    _ => self.parse_field_pow()
  }
}

///|
fn Parser::parse_field_pow(self : Parser) -> @ast.FieldExpr raise ParseError {
  let base = self.parse_field_primary()
  if self.peek().kind == Caret {
    let tok = self.advance()
    self.enter_depth(tok.span)
    let exp = self.parse_field_unary()
    self.leave_depth()
    Binary(Pow, base, exp)
  } else {
    base
  }
}

///|
fn Parser::parse_field_primary(
  self : Parser,
) -> @ast.FieldExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    StringLit(s) => {
      ignore(self.advance())
      Literal(Str(s))
    }
    IntLit(i) => {
      ignore(self.advance())
      Literal(Int(i))
    }
    FloatLit(f) => {
      ignore(self.advance())
      Literal(Float(f))
    }
    DurationLit(ns) => {
      ignore(self.advance())
      Literal(Duration(ns))
    }
    BoolLit(b) => {
      ignore(self.advance())
      Literal(Bool(b))
    }
    LParen => {
      let open = self.advance()
      self.enter_depth(open.span)
      let inner = self.parse_field_logic()
      ignore(self.expect(RParen, "`)` to close parenthesized expression"))
      self.leave_depth()
      inner
    }
    Ident(word) =>
      match word {
        "ok" => {
          ignore(self.advance())
          Literal(Status(Ok))
        }
        "error" => {
          ignore(self.advance())
          Literal(Status(Error))
        }
        "unset" => {
          ignore(self.advance())
          Literal(Status(Unset))
        }
        "server" => {
          ignore(self.advance())
          Literal(Kind(Server))
        }
        "client" => {
          ignore(self.advance())
          Literal(Kind(Client))
        }
        "internal" => {
          ignore(self.advance())
          Literal(Kind(Internal))
        }
        "producer" => {
          ignore(self.advance())
          Literal(Kind(Producer))
        }
        "consumer" => {
          ignore(self.advance())
          Literal(Kind(Consumer))
        }
        "unspecified" => {
          ignore(self.advance())
          Literal(Kind(Unspecified))
        }
        _ => Attr(self.parse_attr_ref())
      }
    Dot => Attr(self.parse_attr_ref())
    _ =>
      raise self.error_at(tok.span, "Expected field expression inside `{...}`")
  }
}

///|
fn Parser::parse_literal_value(
  self : Parser,
) -> @model.AttrValue raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Minus => {
      ignore(self.advance())
      let next = self.peek()
      match next.kind {
        IntLit(i) => {
          ignore(self.advance())
          Int(-i)
        }
        FloatLit(f) => {
          ignore(self.advance())
          Float(-f)
        }
        DurationLit(ns) => {
          ignore(self.advance())
          Duration(-ns)
        }
        _ =>
          raise self.error_at(
            next.span,
            "Expected number or duration after `-`",
          )
      }
    }
    IntLit(i) => {
      ignore(self.advance())
      Int(i)
    }
    FloatLit(f) => {
      ignore(self.advance())
      Float(f)
    }
    DurationLit(ns) => {
      ignore(self.advance())
      Duration(ns)
    }
    StringLit(s) => {
      ignore(self.advance())
      Str(s)
    }
    BoolLit(b) => {
      ignore(self.advance())
      Bool(b)
    }
    _ => raise self.error_at(tok.span, "Expected literal value")
  }
}

///|
fn Parser::parse_numeric_scalar_literal(
  self : Parser,
) -> @model.AttrValue raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Minus => {
      ignore(self.advance())
      let next = self.peek()
      match next.kind {
        IntLit(i) => {
          ignore(self.advance())
          Int(-i)
        }
        FloatLit(f) => {
          ignore(self.advance())
          Float(-f)
        }
        DurationLit(ns) => {
          ignore(self.advance())
          Duration(-ns)
        }
        _ =>
          raise self.error_at(
            next.span,
            "Expected number or duration after `-`",
          )
      }
    }
    IntLit(i) => {
      ignore(self.advance())
      Int(i)
    }
    FloatLit(f) => {
      ignore(self.advance())
      Float(f)
    }
    DurationLit(ns) => {
      ignore(self.advance())
      Duration(ns)
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected numeric or duration literal in scalar filter",
      )
  }
}

///|
fn Parser::parse_aggregate_call(
  self : Parser,
) -> (@ast.AggregateFunc, @ast.FieldExpr?) raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("count") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `count`"))
      ignore(self.expect(RParen, "`)` after `count(`"))
      (Count, None)
    }
    Ident("avg") | Ident("min") | Ident("max") | Ident("sum") => {
      let fn_name = match tok.kind {
        Ident(s) => s
        _ => ""
      }
      ignore(self.advance())
      let func : @ast.AggregateFunc = match fn_name {
        "avg" => Avg
        "min" => Min
        "max" => Max
        _ => Sum
      }
      ignore(self.expect(LParen, "`(` after `\{fn_name}`"))
      let expr = self.parse_field_logic()
      ignore(self.expect(RParen, "`)` after `\{fn_name}(...)`"))
      (func, Some(expr))
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected aggregate function (`count`, `avg`, `min`, `max`, `sum`)",
      )
  }
}

///|
fn Parser::parse_scalar_add(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let mut left = self.parse_scalar_mul(allow_pipeline)
  while true {
    match self.peek().kind {
      Plus => {
        ignore(self.advance())
        left = ScalarBinary(Add, left, self.parse_scalar_mul(allow_pipeline))
      }
      Minus => {
        ignore(self.advance())
        left = ScalarBinary(Sub, left, self.parse_scalar_mul(allow_pipeline))
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_scalar_mul(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let mut left = self.parse_scalar_pow(allow_pipeline)
  while true {
    match self.peek().kind {
      Star => {
        ignore(self.advance())
        left = ScalarBinary(Mul, left, self.parse_scalar_pow(allow_pipeline))
      }
      Slash => {
        ignore(self.advance())
        left = ScalarBinary(Div, left, self.parse_scalar_pow(allow_pipeline))
      }
      Percent => {
        ignore(self.advance())
        left = ScalarBinary(Mod, left, self.parse_scalar_pow(allow_pipeline))
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_scalar_pow(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let base = self.parse_scalar_primary(allow_pipeline)
  if self.peek().kind == Caret {
    ignore(self.advance())
    let exp = self.parse_scalar_pow(allow_pipeline)
    ScalarBinary(Pow, base, exp)
  } else {
    base
  }
}

///|
/// Parses a parenthesized scalar pipeline `(<spansetPipeline> | <aggregate>)`.
fn Parser::parse_wrapped_scalar_pipeline(
  self : Parser,
) -> @ast.ScalarExpr raise ParseError {
  let open = self.expect(LParen, "`(` to open scalar pipeline")
  let stages : Array[@ast.PipelineStage] = []
  match self.peek().kind {
    Ident("select") | Ident("by") => stages.push(self.parse_non_metrics_stage())
    Ident(w) if is_aggregate_keyword(w) =>
      stages.push(self.parse_scalar_filter_stage())
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus =>
      stages.push(self.parse_scalar_filter_stage())
    _ => {
      let sp = self.parse_spanset_logic()
      stages.push(SpansetStage(sp, open.span))
    }
  }
  let mut final_agg : (@ast.AggregateFunc, @ast.FieldExpr?)? = None
  while self.peek().kind == Pipe {
    ignore(self.advance())
    // Check whether this stage is the terminal bare aggregate before `)`
    let saved = self.pos
    let is_bare_agg = match self.peek().kind {
      Ident(w) if is_aggregate_keyword(w) => {
        let agg_res : Result[(@ast.AggregateFunc, @ast.FieldExpr?), ParseError] = Ok(
          self.parse_aggregate_call(),
        ) catch {
          e => Err(e)
        }
        match agg_res {
          Ok(agg) if self.peek().kind == RParen => {
            final_agg = Some(agg)
            true
          }
          _ => {
            self.pos = saved
            false
          }
        }
      }
      _ => false
    }
    if is_bare_agg {
      break
    } else {
      stages.push(self.parse_non_metrics_stage())
    }
  }
  let close = self.expect(RParen, "`)` to close scalar pipeline")
  match final_agg {
    Some((func, expr_opt)) => {
      let span = @lexer.SourceSpan::new(
        open.span.start,
        close.span.end,
        open.span.line,
        open.span.col,
      )
      ScalarPipeline(stages, func, expr_opt, span)
    }
    None =>
      raise self.error_at(
        open.span,
        "Scalar pipeline must terminate with an aggregate (e.g. `({ ... } | count())`)",
      )
  }
}

///|
fn Parser::parse_scalar_primary(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LParen =>
      if allow_pipeline {
        let saved = self.pos
        let as_pipe : Result[@ast.ScalarExpr, ParseError] = Ok(
          self.parse_wrapped_scalar_pipeline(),
        ) catch {
          e => Err(e)
        }
        match as_pipe {
          Ok(v) => v
          Err(_) => {
            self.pos = saved
            ignore(self.advance())
            let inner = self.parse_scalar_add(true)
            ignore(
              self.expect(
                RParen,
                "`)` to close parenthesized scalar expression",
              ),
            )
            inner
          }
        }
      } else {
        ignore(self.advance())
        let inner = self.parse_scalar_add(false)
        ignore(
          self.expect(RParen, "`)` to close parenthesized scalar expression"),
        )
        inner
      }
    Ident(w) if !allow_pipeline && is_aggregate_keyword(w) => {
      let (func, expr_opt) = self.parse_aggregate_call()
      AggregateExpr(func, expr_opt)
    }
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus if !allow_pipeline =>
      ScalarLiteral(self.parse_numeric_scalar_literal())
    _ =>
      if allow_pipeline {
        raise self.error_at(
          tok.span,
          "Expected parenthesized scalar pipeline expression",
        )
      } else {
        raise self.error_at(
          tok.span,
          "Expected aggregate or numeric/duration scalar",
        )
      }
  }
}

///|
fn Parser::parse_scalar_filter_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let start_span = self.peek().span
  let lhs = self.parse_scalar_add(false)
  let cmp = self.parse_agg_cmp_op()
  let rhs = self.parse_scalar_add(false)
  ScalarFilter(cmp, lhs, rhs, start_span)
}

///|
fn Parser::parse_scalar_pipeline_filter_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let start_span = self.peek().span
  let lhs = self.parse_scalar_add(true)
  let cmp = self.parse_agg_cmp_op()
  let rhs = match self.peek().kind {
    LParen => self.parse_scalar_add(true)
    _ => ScalarLiteral(self.parse_numeric_scalar_literal())
  }
  ScalarFilter(cmp, lhs, rhs, start_span)
}

///|
fn Parser::parse_optional_by_clause(
  self : Parser,
) -> Array[@ast.AttributeRef] raise ParseError {
  let attrs : Array[@ast.AttributeRef] = []
  match self.peek().kind {
    Ident("by") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `by`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`by(...)` requires at least one attribute",
        )
      }
      attrs.push(self.parse_attr_ref())
      while self.peek().kind == Comma {
        ignore(self.advance())
        attrs.push(self.parse_attr_ref())
      }
      ignore(self.expect(RParen, "`)` after `by(...)` attribute list"))
    }
    _ => ()
  }
  attrs
}

///|
fn Parser::parse_non_metrics_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LBrace | LParen => {
      let expr = self.parse_spanset_logic()
      SpansetStage(expr, tok.span)
    }
    Ident("select") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `select`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`select(...)` requires at least one attribute",
        )
      }
      let attrs : Array[@ast.AttributeRef] = []
      attrs.push(self.parse_attr_ref())
      while self.peek().kind == Comma {
        ignore(self.advance())
        attrs.push(self.parse_attr_ref())
      }
      let close = self.expect(RParen, "`)` after `select(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      Select(attrs, span)
    }
    Ident("coalesce") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `coalesce`"))
      let close = self.expect(RParen, "`)` after `coalesce(`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      Coalesce(span)
    }
    Ident("by") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `by`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`by(...)` requires a field expression",
        )
      }
      let expr = self.parse_field_logic()
      let close = self.expect(RParen, "`)` after `by(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      By(expr, span)
    }
    Ident(w) if is_aggregate_keyword(w) => self.parse_scalar_filter_stage()
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus =>
      self.parse_scalar_filter_stage()
    _ =>
      raise self.error_at(
        tok.span,
        "Unknown pipeline stage (expected spanset selector, `select`, `coalesce`, `by`, scalar filter, or metrics function)",
      )
  }
}

///|
fn Parser::parse_metrics_first_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("rate") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `rate`"))
      ignore(self.expect(RParen, "`)` after `rate(`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(Rate, None, group_by, tok.span)
    }
    Ident("count_over_time") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `count_over_time`"))
      ignore(self.expect(RParen, "`)` after `count_over_time(`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(CountOverTime, None, group_by, tok.span)
    }
    Ident("avg_over_time")
    | Ident("min_over_time")
    | Ident("max_over_time")
    | Ident("sum_over_time")
    | Ident("histogram_over_time") => {
      let fn_name = match tok.kind {
        Ident(s) => s
        _ => ""
      }
      ignore(self.advance())
      let mfunc : @ast.MetricFunc = match fn_name {
        "avg_over_time" => AvgOverTime
        "min_over_time" => MinOverTime
        "max_over_time" => MaxOverTime
        "sum_over_time" => SumOverTime
        _ => HistogramOverTime
      }
      ignore(self.expect(LParen, "`(` after `\{fn_name}`"))
      let attr = self.parse_attr_ref()
      ignore(self.expect(RParen, "`)` after `\{fn_name}(...)`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(mfunc, Some(attr), group_by, tok.span)
    }
    Ident("quantile_over_time") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `quantile_over_time`"))
      let attr = self.parse_attr_ref()
      ignore(self.expect(Comma, "`,` between attribute and quantile value"))
      let quantiles : Array[Double] = []
      while true {
        let sign = if self.peek().kind == Minus {
          ignore(self.advance())
          -1.0
        } else {
          1.0
        }
        let q_tok = self.peek()
        let q = match q_tok.kind {
          FloatLit(f) => {
            ignore(self.advance())
            sign * f
          }
          IntLit(i) => {
            ignore(self.advance())
            sign * i.to_double()
          }
          _ =>
            raise self.error_at(
              q_tok.span,
              "Expected numeric quantile (e.g., 0.95) in `quantile_over_time`",
            )
        }
        quantiles.push(q)
        if self.peek().kind == Comma {
          ignore(self.advance())
        } else {
          break
        }
      }
      ignore(self.expect(RParen, "`)` after `quantile_over_time(...)`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(QuantileOverTime(quantiles), Some(attr), group_by, tok.span)
    }
    Ident("compare") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `compare`"))
      let (filter_expr, _) = self.parse_spanset_filter()
      let mut top_n : Int32 = 10
      let mut start_ns : Int64 = 0L
      let mut end_ns : Int64 = 0L
      if self.peek().kind == Comma {
        ignore(self.advance())
        let n_tok = self.peek()
        match n_tok.kind {
          IntLit(n) => {
            ignore(self.advance())
            top_n = n.to_int()
          }
          _ =>
            raise self.error_at(
              n_tok.span,
              "Expected integer `topN` in `compare(...)`",
            )
        }
        if self.peek().kind == Comma {
          ignore(self.advance())
          let s_tok = self.peek()
          match s_tok.kind {
            IntLit(sv) => {
              ignore(self.advance())
              start_ns = sv
            }
            _ =>
              raise self.error_at(
                s_tok.span,
                "Expected integer `start` timestamp in `compare(...)`",
              )
          }
          ignore(self.expect(Comma, "`,` before `end` timestamp in `compare`"))
          let e_tok = self.peek()
          match e_tok.kind {
            IntLit(ev) => {
              ignore(self.advance())
              end_ns = ev
            }
            _ =>
              raise self.error_at(
                e_tok.span,
                "Expected integer `end` timestamp in `compare(...)`",
              )
          }
        }
      }
      let close = self.expect(RParen, "`)` after `compare(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      MetricsOp(Compare(filter_expr, top_n, start_ns, end_ns), None, [], span)
    }
    _ => raise self.error_at(tok.span, "Expected TraceQL metrics function")
  }
}

///|
fn Parser::parse_metrics_second_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  let op : @ast.MetricsSecondStageOp = match tok.kind {
    Ident("topk") => {
      ignore(self.advance())
      TopK
    }
    Ident("bottomk") => {
      ignore(self.advance())
      BottomK
    }
    _ => raise self.error_at(tok.span, "Expected `topk` or `bottomk`")
  }
  ignore(self.expect(LParen, "`(` after `topk`/`bottomk`"))
  let lim_tok = self.peek()
  let limit = match lim_tok.kind {
    IntLit(n) => {
      ignore(self.advance())
      n.to_int()
    }
    _ =>
      raise self.error_at(
        lim_tok.span,
        "Expected non-negative integer limit in `topk`/`bottomk`",
      )
  }
  let close = self.expect(RParen, "`)` after `topk`/`bottomk` limit")
  let span = @lexer.SourceSpan::new(
    tok.span.start,
    close.span.end,
    tok.span.line,
    tok.span.col,
  )
  MetricsSecondStage(op, limit, span)
}

///|
fn Parser::parse_agg_cmp_op(self : Parser) -> @ast.BinaryOp raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Eq => {
      ignore(self.advance())
      Eq
    }
    NotEq => {
      ignore(self.advance())
      NotEq
    }
    Lt => {
      ignore(self.advance())
      Lt
    }
    LtEq => {
      ignore(self.advance())
      LtEq
    }
    Gt => {
      ignore(self.advance())
      Gt
    }
    GtEq => {
      ignore(self.advance())
      GtEq
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected comparison operator (`=`, `!=`, `<`, `<=`, `>`, `>=`) in scalar filter",
      )
  }
}
