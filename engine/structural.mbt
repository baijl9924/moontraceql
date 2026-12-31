///|
/// O(N) Euler-preorder sweep: marks spans that have at least one strict ancestor in `in_set`.
fn compute_has_ancestor(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  let active_rights : Array[Int32] = []
  for k = 0; k < trace.dfs_order.length(); k = k + 1 {
    let idx = trace.dfs_order[k]
    let sp = trace.spans[idx]
    while active_rights.length() > 0 &&
          active_rights[active_rights.length() - 1] < sp.nested_set_right {
      ignore(active_rights.pop())
    }
    if active_rights.length() > 0 {
      result[idx] = true
    }
    if in_set[idx] {
      active_rights.push(sp.nested_set_right)
    }
  }
  result
}

///|
/// O(N) reverse Euler-order sweep: marks spans that have at least one strict descendant in `in_set`.
fn compute_has_descendant(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let has_desc : Array[Bool] = Array::make(n, false)
  let in_subtree : Array[Bool] = Array::make(n, false)
  for k = trace.dfs_order.length() - 1; k >= 0; k = k - 1 {
    let idx = trace.dfs_order[k]
    let sp = trace.spans[idx]
    let children = sp.children
    let mut found = false
    for j = 0; j < children.length(); j = j + 1 {
      let c = children[j]
      let csp = trace.spans[c]
      if sp.nested_set_left < csp.nested_set_left &&
        csp.nested_set_right < sp.nested_set_right &&
        in_subtree[c] {
        found = true
        break
      }
    }
    has_desc[idx] = found
    in_subtree[idx] = found || in_set[idx]
  }
  has_desc
}

///|
/// O(N) direct-parent check: marks spans whose direct parent is in `in_set`.
fn compute_has_parent_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    let p = trace.spans[i].parent_index
    if p >= 0 && p < n && in_set[p] {
      result[i] = true
    }
  }
  result
}

///|
/// O(N) direct-child check: marks spans that have at least one direct child in `in_set`.
fn compute_has_child_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let n = trace.spans.length()
  let result : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    if in_set[i] {
      let p = trace.spans[i].parent_index
      if p >= 0 && p < n {
        result[p] = true
      }
    }
  }
  result
}

///|
/// Numbers the families of a trace: spans with the same parent ID share one,
/// also when that parent was never recorded, and so do all roots.
fn number_families(trace : @model.Trace) -> Array[Int32] {
  let n = trace.spans.length()
  let missing : Map[String, Int32] = Map([])
  trace.spans.map(span => {
    if span.parent_index >= 0 {
      span.parent_index
    } else if span.parent_span_id == "" {
      n
    } else {
      missing.get_or_init(span.parent_span_id, () => n + 1 + missing.length())
    }
  })
}

///|
/// Marks the spans that have a sibling, other than themselves, in `in_set`.
fn compute_has_sibling_in(
  trace : @model.Trace,
  in_set : Array[Bool],
) -> Array[Bool] {
  let family = number_families(trace)
  // One number per span, one for the roots
  let counts : Array[Int32] = Array::make(2 * family.length() + 1, 0)
  for i, number in family {
    if in_set[i] {
      counts[number] = counts[number] + 1
    }
  }
  family.mapi((i, number) => counts[number] > (if in_set[i] { 1 } else { 0 }))
}

///|
/// After `select()` an operator only knows positions fetched before it.
fn FetchPlan::positions_known(self : FetchPlan, op : @ast.StructuralOp) -> Bool {
  positions_used_by(op)
  .iter()
  .all(fn(position) { self.loaded_positions.contains(position) })
}

///|
/// Spans of `spans` that take part in structural joins. A span whose ancestors
/// are incomplete has no tree position, so it relates to nothing; the extended
/// dialect treats it as the root of its own tree instead.
fn FetchPlan::placed_members(
  self : FetchPlan,
  trace : @model.Trace,
  op : @ast.StructuralOp,
  spans : Array[Int32],
) -> Array[Bool] {
  let mask : Array[Bool] = Array::make(trace.spans.length(), false)
  let known = self.positions_known(op)
  for i = 0; i < spans.length(); i = i + 1 {
    let idx = spans[i]
    mask[idx] = self.dialect == Extended || (known && trace.spans[idx].in_tree)
  }
  mask
}

///|
/// Collects spans in order of first appearance.
priv struct OrderedSpans {
  seen : Array[Bool]
  spans : Array[Int32]
}

///|
fn OrderedSpans::new(size : Int32) -> OrderedSpans {
  { seen: Array::make(size, false), spans: [], }
}

///|
fn OrderedSpans::add(self : OrderedSpans, idx : Int32) -> Unit {
  if !self.seen[idx] {
    self.seen[idx] = true
    self.spans.push(idx)
  }
}

///|
/// Tree position used by joins. Spans outside the tree sit at 0, ahead of all.
fn left_position(trace : @model.Trace, idx : Int32) -> Int32 {
  let span = trace.spans[idx]
  if span.in_tree {
    span.nested_set_left
  } else {
    0
  }
}

///|
fn right_position(trace : @model.Trace, idx : Int32) -> Int32 {
  let span = trace.spans[idx]
  if span.in_tree {
    span.nested_set_right
  } else {
    0
  }
}

///|
fn parent_position(trace : @model.Trace, idx : Int32) -> Int32 {
  let span = trace.spans[idx]
  if span.in_tree {
    span.nested_set_parent
  } else {
    0
  }
}

///|
fn sort_by_position(
  trace : @model.Trace,
  spans : Array[Int32],
  position : (@model.Trace, Int32) -> Int32,
) -> Unit {
  spans
  .mut_view()
  .stable_sort_by(fn(a, b) { position(trace, a).compare(position(trace, b)) })
}

///|
/// v2.9.5 sorts the left side in place before it walks the tree. When neither
/// filter dropped a span, both sides are the same list, so the right side, and
/// with it the result, takes that order too.
fn sort_for_walk(
  trace : @model.Trace,
  op : @ast.StructuralOp,
  lhs : Array[Int32],
) -> Unit {
  match op {
    Descendant | NotDescendant =>
      sort_by_position(trace, lhs, fn(t, idx) { -left_position(t, idx) })
    Ancestor | NotAncestor | Child | NotChild =>
      sort_by_position(trace, lhs, left_position)
    Parent | NotParent | Sibling | NotSibling =>
      sort_by_position(trace, lhs, parent_position)
    _ => ()
  }
}

///|
/// Members of `ancestors &>> descendants` as Tempo v2.9.5 returns them.
///
/// The exact union is every candidate ancestor with a descendant on the other
/// side plus every such descendant. Tempo v2.9.5 finds it in one walk over the
/// tree and drops some members on the way:
///
/// - an ancestor that matched is lost when the walk leaves it while still under
///   another candidate: for `a -> (b -> c, d)`, `{a, b} &>> {c, d}` gives a, c, d;
/// - a descendant is lost when the outermost open candidate ended before it: for
///   siblings `b` and `c -> d`, `{b, c} &>> {d}` gives c only.
///
/// The walk below was fitted to the answers for every pair of subsets of small
/// trees (`conformance/README.md`), and reproduces all of them.
fn walk_union(
  trace : @model.Trace,
  ancestors : Array[Int32],
  descendants : Array[Int32],
) -> Array[Int32] {
  let left = fn(idx : Int32) { left_position(trace, idx) }
  let right = fn(idx : Int32) { right_position(trace, idx) }
  sort_by_position(trace, ancestors, left_position)
  sort_by_position(trace, descendants, left_position)
  let out = OrderedSpans::new(trace.spans.length())
  let matched : Array[Bool] = Array::make(trace.spans.length(), false)
  let open : Array[Int32] = []
  let mut bottom = 0 // `open` starts here
  let mut pending = 0 // every entry of `open` before this one is matched
  let mut next = 0
  for k = 0; k < descendants.length(); k = k + 1 {
    let idx = descendants[k]
    if k > 0 && right(descendants[k - 1]) < left(idx) {
      while next < ancestors.length() &&
            left(ancestors[next]) <= right(descendants[k - 1]) {
        open.push(ancestors[next])
        next = next + 1
      }
      while bottom < open.length() {
        if matched[open[bottom]] {
          out.add(open[bottom])
        }
        if right(open[bottom]) >= left(idx) {
          break
        }
        bottom = bottom + 1
      }
      while open.length() > bottom && right(open[open.length() - 1]) < left(idx) {
        ignore(open.pop())
      }
      if pending > open.length() {
        pending = open.length()
      }
    }
    while next < ancestors.length() && left(ancestors[next]) < left(idx) {
      open.push(ancestors[next])
      next = next + 1
    }
    if pending < bottom {
      pending = bottom
    }
    for i = pending; i < open.length(); i = i + 1 {
      if right(idx) < right(open[i]) {
        matched[open[i]] = true
      }
      if i == pending && matched[open[i]] {
        pending = pending + 1
      }
    }
    if bottom < open.length() && right(idx) < right(open[bottom]) {
      out.add(idx)
    }
  }
  for i = bottom; i < open.length(); i = i + 1 {
    if matched[open[i]] {
      out.add(open[i])
    }
  }
  out.spans
}

///|
/// Members of `parents &> children`: for each parent in tree order its
/// children, then the parent.
fn children_and_parents(
  trace : @model.Trace,
  parents : Array[Int32],
  children : Array[Int32],
) -> Array[Int32] {
  sort_by_position(trace, parents, left_position)
  sort_by_position(trace, children, parent_position)
  let families : Map[Int32, Array[Int32]] = Map([])
  for i = 0; i < children.length(); i = i + 1 {
    let child = trace.spans[children[i]]
    if child.in_tree && child.parent_index >= 0 {
      families.get_or_init(child.parent_index, () => []).push(children[i])
    }
  }
  let out = OrderedSpans::new(trace.spans.length())
  // Sorting the children reorders the parents when both are the same list
  let parents = parents.copy()
  sort_by_position(trace, parents, left_position)
  for i = 0; i < parents.length(); i = i + 1 {
    if families.get(parents[i]) is Some(family) {
      for j = 0; j < family.length(); j = j + 1 {
        out.add(family[j])
      }
      out.add(parents[i])
    }
  }
  out.spans
}

///|
/// Members of `left &~ right`: for each right-hand span its siblings on the
/// left, then the span itself.
fn siblings_of_both(
  trace : @model.Trace,
  lhs : Array[Int32],
  rhs : Array[Int32],
) -> Array[Int32] {
  sort_by_position(trace, lhs, parent_position)
  sort_by_position(trace, rhs, parent_position)
  let families : Map[Int32, Array[Int32]] = Map([])
  for i = 0; i < lhs.length(); i = i + 1 {
    let span = trace.spans[lhs[i]]
    if span.in_tree {
      families.get_or_init(span.parent_index, () => []).push(lhs[i])
    }
  }
  let out = OrderedSpans::new(trace.spans.length())
  // Once a whole family is listed, later members only add themselves
  let listed : Map[Int32, Int32] = Map([])
  for i = 0; i < rhs.length(); i = i + 1 {
    let idx = rhs[i]
    if !trace.spans[idx].in_tree {
      continue
    }
    let parent = trace.spans[idx].parent_index
    let family = match families.get(parent) {
      Some(members) if !(members is [only] && only == idx) => members
      _ => continue
    }
    let rounds = listed.get(parent).unwrap_or(0)
    if rounds < 2 {
      for j = 0; j < family.length(); j = j + 1 {
        if family[j] != idx {
          out.add(family[j])
        }
      }
      listed[parent] = rounds + 1
    }
    out.add(idx)
  }
  out.spans
}

///|
/// Joins two spansets of one trace by their position in the span tree.
///
/// `>>`, `>`, `<<`, `<` and `~` keep right-hand spans related to some left-hand
/// span, their `!` forms keep the right-hand spans that are not, and their `&`
/// forms keep the related spans of both sides.
fn FetchPlan::join_structurally(
  self : FetchPlan,
  trace : @model.Trace,
  op : @ast.StructuralOp,
  left : Array[EvalSpanset],
  right : Array[EvalSpanset],
) -> Array[Int32] raise EvalError {
  if right.length() == 0 {
    return []
  }
  if left.length() > 1 || right.length() > 1 {
    raise InvalidQuery(
      "Structural spanset joins require at most one spanset per side; apply coalesce() before joining grouped spansets",
    )
  }
  let rhs = right[0].spans
  let lhs : Array[Int32] = if left.length() == 1 { left[0].spans } else { [] }
  match op {
    UnionDescendant | UnionChild | UnionAncestor | UnionParent | UnionSibling =>
      return self.join_union(trace, op, lhs, rhs)
    _ => ()
  }
  if self.dialect == Tempo295 {
    sort_for_walk(trace, op, lhs)
  }
  let in_left = self.placed_members(trace, op, lhs)
  let related_to_left = match op {
    Descendant | NotDescendant => compute_has_ancestor(trace, in_left)
    Child | NotChild => compute_has_parent_in(trace, in_left)
    Ancestor | NotAncestor => compute_has_descendant(trace, in_left)
    Parent | NotParent => compute_has_child_in(trace, in_left)
    _ => compute_has_sibling_in(trace, in_left)
  }
  let placed_right = self.placed_members(trace, op, rhs)
  match op {
    NotDescendant | NotChild | NotAncestor | NotParent | NotSibling =>
      rhs.filter(fn(idx) { !(placed_right[idx] && related_to_left[idx]) })
    _ => rhs.filter(fn(idx) { placed_right[idx] && related_to_left[idx] })
  }
}

///|
/// The `&` operators, which keep the related spans of both sides.
fn FetchPlan::join_union(
  self : FetchPlan,
  trace : @model.Trace,
  op : @ast.StructuralOp,
  lhs : Array[Int32],
  rhs : Array[Int32],
) -> Array[Int32] {
  if self.dialect == Tempo295 {
    if !self.positions_known(op) {
      return []
    }
    return match op {
      UnionDescendant => walk_union(trace, lhs, rhs)
      UnionAncestor => walk_union(trace, rhs, lhs)
      UnionChild => children_and_parents(trace, lhs, rhs)
      UnionParent => children_and_parents(trace, rhs, lhs)
      _ => siblings_of_both(trace, lhs, rhs)
    }
  }
  let in_left = self.placed_members(trace, op, lhs)
  let in_right = self.placed_members(trace, op, rhs)
  let (left_related, right_related) = match op {
    UnionDescendant =>
      (
        compute_has_descendant(trace, in_right),
        compute_has_ancestor(trace, in_left),
      )
    UnionAncestor =>
      (
        compute_has_ancestor(trace, in_right),
        compute_has_descendant(trace, in_left),
      )
    UnionChild =>
      (
        compute_has_child_in(trace, in_right),
        compute_has_parent_in(trace, in_left),
      )
    UnionParent =>
      (
        compute_has_parent_in(trace, in_right),
        compute_has_child_in(trace, in_left),
      )
    _ =>
      (
        compute_has_sibling_in(trace, in_right),
        compute_has_sibling_in(trace, in_left),
      )
  }
  let out : Array[Int32] = []
  for idx = 0; idx < trace.spans.length(); idx = idx + 1 {
    if (in_left[idx] && left_related[idx]) ||
      (in_right[idx] && right_related[idx]) {
      out.push(idx)
    }
  }
  out
}
