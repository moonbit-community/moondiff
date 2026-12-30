///|UUID(a1293b4c-0874-4fc4-9902-e44b8cf7e8c8)
using @span {type SingleLineSpan}

///|
/// The exact parser CST kind of a list node.
///
/// `ListKind` participates in structural matching but is not rendered. Use
/// `ListKind::from_node_kind` to retain a CST node's identity.
#derive(Eq)
struct ListKind {
  node_kind : @cst.NodeKind
}

///|
/// Wraps a parser CST node kind for use as a syntax list identity.
pub fn ListKind::from_node_kind(node_kind : @cst.NodeKind) -> Self {
  { node_kind, }
}

///|UUID(36f67f34-7466-4f61-8b3d-4216a8be8dee)
/// Non-zero unique identifier for a syntax node within one side of a diff.
pub type SyntaxId = UInt32

///|UUID(d2ebef10-67f2-4bb6-ba40-9cb123ae7006)
pub struct SyntaxInfo {
  /// The next node with the same parent as this one.
  mut next_sibling : Syntax?
  /// Keep only the ID so a child cannot retain its parent.
  mut parent_id : SyntaxId?
  /// The number of nodes that are ancestors of this one.
  mut num_ancestors : UInt32
  /// A number that uniquely identifies this syntax node.
  mut unique_id : SyntaxId
  /// A sequential id for the normalized content key used by matching. This may
  /// be the same as nodes on the other side of the diff, or nodes at different
  /// positions. Multiline comment indentation is normalized before keying.
  ///
  /// Values are sequential key ids, not hashes.
  mut content_id : UInt32
}

///|UUID(2204ecdf-1b80-4a4d-b16d-f52f9c7f4a08)
#alias(new, pending_deprecated="Use `SyntaxInfo(...)` instead")
pub fn SyntaxInfo::SyntaxInfo() -> Self {
  {
    next_sibling: None,
    parent_id: None,
    num_ancestors: 0,
    unique_id: @uint.MAX_VALUE,
    content_id: 0,
  }
}

///|UUID(525b78cc-a805-4f38-9a3f-ac7213295ac4)
pub impl Default for SyntaxInfo with fn default() {
  SyntaxInfo::new()
}

///|UUID(f227a0b2-d44e-4afd-9d4b-ddbdb0f533d5)
pub enum Syntax {
  Atom(
    info~ : SyntaxInfo,
    position~ : Array[SingleLineSpan],
    content~ : String,
    kind~ : AtomKind,
  )
  List(
    info~ : SyntaxInfo,
    // Parser CST kind. It participates in structural identity but is never
    // rendered, allowing similarly delimited constructs to remain distinct.
    kind~ : ListKind?,
    open_position~ : Array[SingleLineSpan],
    open_content~ : String,
    // Treat as immutable after construction.
    children~ : Array[Syntax],
    close_position~ : Array[SingleLineSpan],
    close_content~ : String,
    // Total number of descendant nodes in this subtree.
    num_descendants~ : UInt32,
  )
}

///|UUID(bec402de-e38b-45ca-9ae4-48b52e8ac3c7)
let default_syntax_atom : Syntax = Atom(
  info=Default::default(),
  content="",
  position=[],
  kind=Normal,
)

///|UUID(7d58b16e-9242-4fa3-8465-80ac36208f17)
pub impl Eq for Syntax with fn equal(self, other) {
  self.info().content_id == other.info().content_id
}

///|UUID(1bc380e9-1250-41bf-8703-71257c729027)
pub impl Default for Syntax with fn default() {
  // will be optimized by Syntax::list() constructor
  return default_syntax_atom
}

///|UUID(c58acc73-ea64-47b3-99e9-b20192be0386)
pub impl @pp.Pretty for Syntax with fn pretty(syntax : Syntax) {
  match syntax {
    Atom(content~, ..) => @pp.text(content)
    List(children~, ..) => {
      let children = children.map(@pp.Pretty::pretty)
      @pp.group(
        @pp.text("(") +
        @pp.nest(indent=2, @pp.separate(@pp.line, children)) +
        @pp.char(')'),
      )
    }
  }
}

///|UUID(434529a4-abd1-4b42-aebc-b2312b92f78d)
pub fn Syntax::list(
  open_content~ : String,
  open_position~ : Array[SingleLineSpan],
  children~ : Array[Syntax],
  close_content~ : String,
  close_position~ : Array[SingleLineSpan],
  kind? : ListKind,
) -> Self {
  // Skip empty atoms: they aren't displayed, so there's no
  // point making our syntax tree bigger. These occur when we're
  // parsing incomplete or malformed programs.
  let children = children.filter(fn(n) {
    match n {
      List(..) => true
      Atom(content~, ..) => !content.is_empty()
    }
  })
  // Don't bother creating a list if we have no open/close and
  // there's only one child. 
  if children.length() == 1 &&
    open_content.is_empty() &&
    close_content.is_empty() &&
    kind is None {
    return children[0]
  }
  let mut num_descendants : UInt32 = 0
  for child in children {
    match child {
      List(..) as child => num_descendants += child.num_descendants + 1
      Atom(..) => num_descendants += 1
    }
  }
  List(
    info=Default::default(),
    kind~,
    open_position~,
    open_content~,
    children~,
    close_content~,
    close_position~,
    num_descendants~,
  )
}

///|UUID(06de1333-a230-4628-a342-85e995108456)
pub fn Syntax::simple_list(
  open_position~ : Array[SingleLineSpan],
  children~ : Array[Syntax],
  close_position~ : Array[SingleLineSpan],
  kind? : ListKind,
) -> Self {
  // This is a convenience function for creating lists without
  // open/close content.
  let open_content = ""
  let close_content = ""
  Syntax::list(
    open_content~,
    open_position~,
    children~,
    close_content~,
    close_position~,
    kind?,
  )
}

///|UUID(bfca4574-c7ee-49ba-856d-5ae9151f2ec8)
pub fn Syntax::atom(
  content~ : String,
  position~ : Array[SingleLineSpan],
  kind~ : AtomKind,
) -> Self {
  Atom(info=Default::default(), position~, content~, kind~)
}

///|UUID(d98843b3-75e9-4a9a-8a4c-9f21308b9dca)
pub fn Syntax::info(self : Self) -> SyntaxInfo {
  match self {
    Atom(info~, ..) => info
    List(info~, ..) => info
  }
}

///|UUID(63faddb5-ec57-421e-8d80-2160c468f15a)
pub fn Syntax::parent_id(self : Self) -> SyntaxId? {
  self.info().parent_id
}

///|UUID(f4599ca6-61ca-4410-a414-792ba1f82156)
pub fn Syntax::next_sibling(self : Self) -> Syntax? {
  self.info().next_sibling
}

///|UUID(81d457d8-2c84-4076-b781-bf24684aac2b)
pub fn Syntax::id(self : Self) -> SyntaxId {
  self.info().unique_id
}

///|UUID(1c5505ee-407a-4d91-8da0-f0c51d55de76)
pub fn Syntax::content_id(self : Self) -> UInt32 {
  self.info().content_id
}

///|UUID(bead19e5-664b-4f68-8928-0fe34ed94f36)
pub fn Syntax::num_ancestors(self : Self) -> UInt32 {
  self.info().num_ancestors
}

///|UUID(9e566b27-2a0c-4777-8ae0-07fdf04f1cff)
pub fn init_all_info(
  lhs_roots : ArrayView[Syntax],
  rhs_roots : ArrayView[Syntax],
) -> Unit {
  let id = Ref(1U)
  init_info_on_side(lhs_roots, id, None, 0)
  init_info_on_side(rhs_roots, id, None, 0)
  init_content_ids(lhs_roots, rhs_roots)
}

///|
/// Exact and fuzzy declaration matching only need a shared content ID space.
/// Skip parent IDs and sibling links until AST matching needs to navigate the trees.
pub fn init_content_ids(
  lhs_roots : ArrayView[Syntax],
  rhs_roots : ArrayView[Syntax],
) -> Unit {
  let existing = @hashmap.HashMap([])
  let list_kinds = ListKindInterner::new()
  set_content_id(lhs_roots, existing, list_kinds)
  set_content_id(rhs_roots, existing, list_kinds)
}

///|
/// Detach sibling chains and reset parent IDs after matching.
/// Traverse only the owning child edges.
pub fn clear_navigation_links(roots : ArrayView[Syntax]) -> Unit {
  for node in roots {
    let info = node.info()
    info.parent_id = None
    info.next_sibling = None
    if node is List(children~, ..) {
      clear_navigation_links(children)
    }
  }
}

///|UUID(786c3580-5508-4015-af34-6476af74ce5a)
type ContentKey = (String?, String?, UInt32?, Array[UInt32], Bool, Bool)

///|
priv struct ListKindInterner {
  kinds : Array[ListKind]
}

///|
fn ListKindInterner::new() -> Self {
  { kinds: [], }
}

///|
fn ListKindInterner::intern(self : Self, kind : ListKind) -> UInt32 {
  for i, existing_kind in self.kinds.iter2() {
    if existing_kind == kind {
      return i.reinterpret_as_uint()
    }
  }
  let id = self.kinds.length().reinterpret_as_uint()
  self.kinds.push(kind)
  id
}

///|UUID(31918e2f-f46e-4be9-9922-71a56ffaa181)
fn set_content_id(
  nodes : ArrayView[Syntax],
  existing : @hashmap.HashMap[ContentKey, UInt32],
  list_kinds : ListKindInterner,
) -> Unit {
  for node in nodes {
    let key = match node {
      Atom(content~, kind=highlight, ..) => {
        let is_comment = highlight == Comment
        let clean_content = if is_comment && content.split("\n").count() > 1 {
          content
          .split("\n")
          .map(l => l.trim_start(chars=" "))
          .collect()
          .join("\n")
        } else {
          content
        }
        (Some(clean_content), None, None, [], false, is_comment)
      }
      List(kind~, open_content~, close_content~, children~, ..) => {
        // Recurse first, so children all have their content_id set.
        set_content_id(children, existing, list_kinds)
        let children_content_ids = children
          .iter()
          .map(c => c.info().content_id)
          .collect()
        let kind_id = if kind is Some(kind) {
          Some(list_kinds.intern(kind))
        } else {
          None
        }
        (
          Some(open_content),
          Some(close_content),
          kind_id,
          children_content_ids,
          true,
          true,
        )
      }
    }

    // Ensure the ID is always greater than zero, so we can
    // distinguish an uninitialised SyntaxInfo value.
    let next_id = existing.length().reinterpret_as_uint() + 1
    let content_id = existing.get_or_init(key, () => next_id)
    node.info().content_id = content_id
  }
}

///|UUID(052df6b4-380a-4f31-9675-a03d9695b370)
fn init_info_on_side(
  roots : ArrayView[Syntax],
  next_id : Ref[SyntaxId],
  parent_id : SyntaxId?,
  depth : UInt32,
) -> Unit {
  for i, node in roots.iter2() {
    let info = node.info()
    info.unique_id = next_id.val
    next_id.val += 1
    info.parent_id = parent_id
    info.num_ancestors = depth
    info.next_sibling = roots.get(i + 1)
    if node is List(children~, ..) {
      init_info_on_side(children, next_id, Some(info.unique_id), depth + 1)
    }
  }
}

///|UUID(3d751dbd-a05e-46c7-aa9c-f7d1bfb5f5a9)
#derive(Eq)
pub(all) enum StringKind {
  StringLiteral
  Text
}

///|UUID(557e87f3-ee91-4143-9426-2a2cbaa54578)
#derive(Eq)
pub(all) enum AtomKind {
  Normal
  String(StringKind)
  Type
  Comment
  Keyword
}
