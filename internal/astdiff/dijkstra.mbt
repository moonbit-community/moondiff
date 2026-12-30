///|UUID(58abb95f-c5cc-4ced-8d34-ca251ed41672)
#valtype
priv struct WeightedVertex {
  node : SearchNode
  distance : @cmp.Reverse[UInt32]
}

///|
impl Eq for WeightedVertex with fn equal(self, other) {
  self.distance == other.distance
}

///|UUID(5b821e8f-5dc5-43ea-b19b-6473450629cd)
impl Compare for WeightedVertex with fn compare(self, other) {
  self.distance.compare(other.distance)
}

///|
/// All mutable state belongs to one search. Neither the start nor the
/// returned vertices can retain the search graph.
priv struct SearchNode {
  vertex : Vertex
  second : Bool
  mut distance : UInt32
  mut predecessor : (Edge, SearchNode)?
}

///|
fn SearchNode::new(vertex : Vertex, second~ : Bool = false) -> SearchNode {
  { vertex, second, distance: 0, predecessor: None, }
}

///|
priv struct Search {
  seen : HashMap[Vertex, SearchNode]
  heap : PriorityQueue[WeightedVertex]
}

///|UUID(2898523a-ab3c-40d8-83a2-2815eae2e728)
fn Search::intern(self : Search, v : Vertex) -> SearchNode {
  let node = self.seen.get_or_init(v, () => SearchNode::new(v))
  // Keep at most two delimiter stacks per key. Once the second stack
  // appears, all subsequent visits to this key use that state.
  if node.second || node.vertex.parents == v.parents {
    return node
  }
  let second = SearchNode::new(v, second=true)
  self.seen[v] = second
  second
}

///|
fn Search::relax(
  self : Search,
  current : SearchNode,
  edge : Edge,
  vertex : Vertex,
) -> Unit {
  let next = self.intern(vertex)
  let distance = current.distance + edge.cost()
  if next.predecessor is None || distance < next.distance {
    next.distance = distance
    next.predecessor = Some((edge, current))
    self.heap.push({ node: next, distance: Reverse(distance), })
  }
}

///|UUID(bc2f5db2-b5a0-442c-80b0-f377da42303c)
/// Find the lowest-cost `(Edge, Vertex)` path from `start` to the end vertex,
/// enforcing both `graph_limit` and `budget`.
///
/// The returned array has `N - 1` entries for a route of `N` vertices (omitting
/// the terminal end vertex, which has no outgoing edge).
pub fn shortest_path_with_budget(
  start : Vertex,
  size_hint : Int32,
  graph_limit : Int32,
  budget : @computation.ScopeBudget,
) -> GraphLimitResult[Array[(Edge, Vertex)]] raise @computation.ScopeLimitExceeded {
  // PriorityQueue is a max-heap, so reverse the distance ordering.
  let search : Search = {
    seen: HashMap([], capacity=size_hint),
    heap: PriorityQueue([]),
  }
  search.heap.push({ node: SearchNode::new(start), distance: Reverse(0), })
  while search.heap.pop() is Some({ node, distance: Reverse(distance), }) {
    // A shorter route may have been queued after this entry. Expanding
    // it again would also charge the string comparison budget twice.
    if distance != node.distance {
      continue
    }
    if node.vertex.is_end() {
      let route = Array()
      let mut current = node
      while current.predecessor is Some((edge, prev)) {
        route.push((edge, prev.vertex))
        current = prev
      }
      route.rev_in_place()
      return WithinLimit(route)
    }
    search.expand(node, budget)
    if search.seen.length() > graph_limit {
      return GraphLimitExceeded
    }
  }
  panic() // Ran out of graph nodes before reaching end
}

///|UUID(a896833c-4b57-407b-a10b-a4e42597340c)
/// A search often visits only a narrow band of the node pairs. Bound
/// both the estimate and the initial allocation, then grow on demand.
const MAX_INITIAL_VERTICES = 4096U

///|
fn node_count_hint(root : Syntax?) -> UInt32 {
  let mut count = 0U
  let mut current = root
  while current is Some(node) {
    count += match node {
      List(num_descendants~, ..) => num_descendants + 1
      Atom(..) => 1
    }
    if count >= MAX_INITIAL_VERTICES {
      return MAX_INITIAL_VERTICES
    }
    current = node.next_sibling()
  }
  count
}

///|UUID(a24b0dfa-1df3-4fcb-b1c2-4355dd4083a5)
fn mark_syntax_with_budget(
  lhs_syntax : Syntax?,
  rhs_syntax : Syntax?,
  change_map : ChangeMap,
  graph_limit : UInt32,
  budget : @computation.ScopeBudget,
) -> GraphLimitResult[Unit] raise @computation.ScopeLimitExceeded {
  let pairs = node_count_hint(lhs_syntax) * node_count_hint(rhs_syntax)
  let size_hint = pairs
    .min(graph_limit)
    .min(MAX_INITIAL_VERTICES)
    .reinterpret_as_int()
  let start = Vertex::new(lhs=lhs_syntax, rhs=rhs_syntax)
  match
    shortest_path_with_budget(
      start,
      size_hint,
      graph_limit.reinterpret_as_int(),
      budget,
    ) {
    WithinLimit(route) => {
      populate_change_map(route, change_map)
      WithinLimit(())
    }
    GraphLimitExceeded => GraphLimitExceeded
  }
}
