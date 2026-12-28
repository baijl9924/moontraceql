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
priv struct Parser {
  source : String
  tokens : Array[@lexer.Token]
  mut pos : Int32
}

///|
fn Parser::new(source : String, tokens : Array[@lexer.Token]) -> Parser {
  { source, tokens, pos: 0, }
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
    "trace:id" | "traceID" => Some(TraceId)
    "rootName" | "trace:rootName" => Some(RootName)
    "rootServiceName" | "trace:rootService" | "trace:rootServiceName" =>
      Some(RootServiceName)
    "traceDuration" | "trace:duration" => Some(TraceDuration)
    "nestedSetLeft" | "span:nestedSetLeft" => Some(NestedSetLeft)
    "nestedSetRight" | "span:nestedSetRight" => Some(NestedSetRight)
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
/// Parses a dotted attribute key segment sequence such as `http.response.status_code`
/// or `span."custom-header"`.
fn Parser::parse_attr_path_segments(self : Parser) -> String raise ParseError {
  let buf = StringBuilder()
  let first = self.peek()
  match first.kind {
    Ident(seg) => {
      ignore(self.advance())
      buf.write_string(seg)
    }
    StringLit(seg) => {
      ignore(self.advance())
      buf.write_string(seg)
    }
    _ =>
      raise self.error_at(first.span, "Expected attribute identifier after `.`")
  }
  while self.peek().kind == Dot {
    ignore(self.advance())
    let next = self.peek()
    match next.kind {
      Ident(seg) => {
        ignore(self.advance())
        buf.write_char('.')
        buf.write_string(seg)
      }
      StringLit(seg) => {
        ignore(self.advance())
        buf.write_char('.')
        buf.write_string(seg)
      }
      _ =>
        raise self.error_at(next.span, "Expected attribute segment after `.`")
    }
  }
  buf.to_string()
}

///|
/// Parses an attribute reference: `.attr`, `span.a.b`, `resource.service.name`,
/// `parent.duration`, `parent.resource.service.name`, or an intrinsic like `duration`.
fn Parser::parse_attr_ref(self : Parser) -> @ast.AttributeRef raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Dot => {
      ignore(self.advance())
      let path = self.parse_attr_path_segments()
      ScopedAttr(Unscoped, path)
    }
    Ident(head) => {
      ignore(self.advance())
      if head == "parent" && self.peek().kind == Dot {
        ignore(self.advance())
        let sub = self.peek()
        match sub.kind {
          Dot => {
            ignore(self.advance())
            let path = self.parse_attr_path_segments()
            ParentScopedAttr(Unscoped, path)
          }
          Ident(next_head) =>
            match resolve_scope(next_head) {
              Some(scope) if self.peek_at(1).kind == Dot => {
                ignore(self.advance())
                ignore(self.advance())
                let path = self.parse_attr_path_segments()
                ParentScopedAttr(scope, path)
              }
              _ =>
                match resolve_intrinsic(next_head) {
                  Some(intr) if self.peek_at(1).kind != Dot => {
                    ignore(self.advance())
                    ParentIntrinsic(intr)
                  }
                  _ => {
                    let path = self.parse_attr_path_segments()
                    ParentScopedAttr(Unscoped, path)
                  }
                }
            }
          StringLit(_) => {
            let path = self.parse_attr_path_segments()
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
            ignore(self.advance())
            let path = self.parse_attr_path_segments()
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
/// Parses a complete TraceQL v2 query string into an AST.
pub fn parse(input : String) -> @ast.Query raise ParseError {
  let tokens = @lexer.tokenize(input) catch {
    err => raise LexFailure(err, input)
  }
  let p = Parser::new(input, tokens)
  let spanset = p.parse_spanset_or()
  let pipeline : Array[@ast.PipelineStage] = []
  while p.peek().kind == Pipe {
    ignore(p.advance())
    pipeline.push(p.parse_pipeline_stage())
  }
  let trailing = p.peek()
  if trailing.kind != Eof {
    raise p.error_at(
      trailing.span,
      "Unexpected trailing token in TraceQL query",
    )
  }
  { spanset, pipeline, source: input, }
}

///|
fn Parser::parse_spanset_or(self : Parser) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_spanset_and()
  while self.peek().kind == Or {
    let op_tok = self.advance()
    let right = self.parse_spanset_and()
    left = BinarySpanset(Or, left, right, op_tok.span)
  }
  left
}

///|
fn Parser::parse_spanset_and(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_spanset_structural()
  while self.peek().kind == And {
    let op_tok = self.advance()
    let right = self.parse_spanset_structural()
    left = BinarySpanset(Union, left, right, op_tok.span)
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
fn Parser::parse_spanset_primary(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LBrace => {
      let open = self.advance()
      if self.peek().kind == RBrace {
        let close = self.advance()
        let span = @lexer.SourceSpan::new(
          open.span.start,
          close.span.end,
          open.span.line,
          open.span.col,
        )
        Selector(Empty, span)
      } else {
        let expr = self.parse_field_or()
        let close = self.expect(RBrace, "`}` to close spanset selector")
        let span = @lexer.SourceSpan::new(
          open.span.start,
          close.span.end,
          open.span.line,
          open.span.col,
        )
        Selector(expr, span)
      }
    }
    LParen => {
      ignore(self.advance())
      let inner = self.parse_spanset_or()
      ignore(self.expect(RParen, "`)` to close grouped spanset expression"))
      inner
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected `{ ... }` spanset selector or `(`",
      )
  }
}

///|
fn Parser::parse_field_or(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_and()
  while self.peek().kind == Or {
    ignore(self.advance())
    let right = self.parse_field_and()
    left = Binary(Or, left, right)
  }
  left
}

///|
fn Parser::parse_field_and(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_cmp()
  while self.peek().kind == And {
    ignore(self.advance())
    let right = self.parse_field_cmp()
    left = Binary(And, left, right)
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
  let mut left = self.parse_field_add()
  while true {
    match token_to_cmp_op(self.peek().kind) {
      Some(op) => {
        ignore(self.advance())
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
  let mut left = self.parse_field_pow()
  while true {
    match self.peek().kind {
      Star => {
        ignore(self.advance())
        left = Binary(Mul, left, self.parse_field_pow())
      }
      Slash => {
        ignore(self.advance())
        left = Binary(Div, left, self.parse_field_pow())
      }
      Percent => {
        ignore(self.advance())
        left = Binary(Mod, left, self.parse_field_pow())
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_field_pow(self : Parser) -> @ast.FieldExpr raise ParseError {
  let base = self.parse_field_unary()
  if self.peek().kind == Caret {
    ignore(self.advance())
    let exp = self.parse_field_pow()
    Binary(Pow, base, exp)
  } else {
    base
  }
}

///|
fn Parser::parse_field_unary(self : Parser) -> @ast.FieldExpr raise ParseError {
  match self.peek().kind {
    Bang => {
      ignore(self.advance())
      Unary(Not, self.parse_field_unary())
    }
    Minus => {
      ignore(self.advance())
      Unary(Neg, self.parse_field_unary())
    }
    _ => self.parse_field_primary()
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
    NilLit => {
      ignore(self.advance())
      Literal(Nil)
    }
    LParen => {
      ignore(self.advance())
      let inner = self.parse_field_or()
      ignore(self.expect(RParen, "`)` to close parenthesized expression"))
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
    NilLit => {
      ignore(self.advance())
      Nil
    }
    _ => raise self.error_at(tok.span, "Expected literal value")
  }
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
      if self.peek().kind != RParen {
        attrs.push(self.parse_attr_ref())
        while self.peek().kind == Comma {
          ignore(self.advance())
          attrs.push(self.parse_attr_ref())
        }
      }
      ignore(self.expect(RParen, "`)` after `by(...)` attribute list"))
    }
    _ => ()
  }
  attrs
}

///|
fn Parser::parse_pipeline_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("select") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `select`"))
      let attrs : Array[@ast.AttributeRef] = []
      if self.peek().kind != RParen {
        attrs.push(self.parse_attr_ref())
        while self.peek().kind == Comma {
          ignore(self.advance())
          attrs.push(self.parse_attr_ref())
        }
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
      let attr = self.parse_attr_ref()
      let close = self.expect(RParen, "`)` after `by(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      By(attr, span)
    }
    Ident("count") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `count`"))
      ignore(self.expect(RParen, "`)` after `count(`"))
      let cmp = self.parse_agg_cmp_op()
      let val = self.parse_literal_value()
      AggregateFilter(Count, None, cmp, val, tok.span)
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
      let attr = self.parse_attr_ref()
      ignore(self.expect(RParen, "`)` after `\{fn_name}(...)`"))
      let cmp = self.parse_agg_cmp_op()
      let val = self.parse_literal_value()
      AggregateFilter(func, Some(attr), cmp, val, tok.span)
    }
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
              "Expected numeric quantile in `quantile_over_time(attr, p1, ...)`",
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
    _ =>
      raise self.error_at(
        tok.span,
        "Unknown pipeline stage (expected select, coalesce, by, count/avg/min/max/sum, or TraceQL metric function)",
      )
  }
}

///|
fn Parser::parse_agg_cmp_op(self : Parser) -> @ast.BinaryOp raise ParseError {
  let tok = self.peek()
  match token_to_cmp_op(tok.kind) {
    Some(op) => {
      ignore(self.advance())
      op
    }
    None =>
      raise self.error_at(
        tok.span,
        "Expected comparison operator (`=`, `!=`, `<`, `<=`, `>`, `>=`) after aggregate",
      )
  }
}
