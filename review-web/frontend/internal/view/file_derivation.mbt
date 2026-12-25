///|
priv struct CachedRows {
  document : @model.HunkDocument
  items : Array[@review.ReviewItem]
}

///|
/// Derived data owned by one mount. No business state or cross-file references.
struct FileDerivation {
  mut source : ApiFile?
  mut patch : @review.CanonicalPatch
  rows : Map[String, CachedRows]
  mut visibility : (FileState, ViewMode, DiffAlgorithm, Bool, Bool)?
  mut projection : ReviewProjection
}

///|
#alias(new, pending_deprecated="Use `FileDerivation(...)` instead")
pub fn FileDerivation::FileDerivation() -> FileDerivation {
  {
    source: None,
    patch: NotCommentable,
    rows: Map([]),
    visibility: None,
    projection: { lines: Map([]), editors: Map([]), },
  }
}

///|
fn canonical_patch(
  cache : FileDerivation?,
  file : ApiFile,
) -> @review.CanonicalPatch {
  if cache is Some(cache) {
    if cache.source is Some(source) && @identity.same(source, file) {
      return cache.patch
    }
    cache.source = Some(file)
    cache.rows.clear()
    @metrics.count(file.filename, "patch")
    cache.patch = parse_canonical_patch(file.filename, file.patch)
    cache.patch
  } else {
    parse_canonical_patch(file.filename, file.patch)
  }
}

///|
fn review_items(
  cache : FileDerivation?,
  file : ApiFile,
  index : Int32,
  document : @model.HunkDocument,
  old_base : Int32,
  new_base : Int32,
  fragment : String,
) -> Array[@review.ReviewItem] {
  let patch = canonical_patch(cache, file)
  let key = "\{fragment}:\{old_base}:\{new_base}"
  if cache is Some(cache) &&
    cache.rows.get(key) is Some(rows) &&
    @identity.same(rows.document, document) {
    return rows.items
  }
  @metrics.count(file.filename, "rows")
  let items = project_review_items(
    index,
    file.filename,
    document,
    patch,
    old_base~,
    new_base~,
  )
  if cache is Some(cache) {
    cache.rows[key] = { document, items, }
  }
  items
}
