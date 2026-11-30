///|
fn push_segment(
  segments : Array[@model.DiffSegment],
  kind : @model.DiffSegmentKind,
  text : String,
) -> Unit {
  if text == "" {
    return
  }
  let last = segments.length() - 1
  if last >= 0 && segments[last].kind == kind {
    let previous = segments[last]
    segments[last] = { kind, text: previous.text + text, }
  } else {
    segments.push({ kind, text, })
  }
}

///|
fn ignored_source_line(index : Int32, text : String) -> @model.DiffLine {
  let segments : Array[@model.DiffSegment] = if text == "" {
    []
  } else {
    [{ kind: Ignored, text, }]
  }
  { index, segments: segments[:], intraline: NotComputed, }
}

///|
fn unchanged_visible_line(index : Int32, text : String) -> @model.DiffLine {
  let segments : Array[@model.DiffSegment] = if text == "" {
    []
  } else {
    [{ kind: Unchanged, text, }]
  }
  { index, segments: segments[:], intraline: Computed, }
}

///|
// Reinsert every filtered character at its original position. Visible text
// keeps its calculated segment kind, while excluded text is always neutral.
fn restore_visible_line(
  line : @model.DiffLine,
  view : SourceLineView,
  source_index : Int32,
) -> @model.DiffLine {
  let visible_kinds : Array[@model.DiffSegmentKind] = []
  for segment in line.segments {
    for _ in segment.text {
      visible_kinds.push(segment.kind)
    }
  }
  let chars = view.source.to_array()
  let segments : Array[@model.DiffSegment] = []
  let mut visible_index = 0
  for index, ch in chars {
    let kind = if view.ignored[index] {
      @model.DiffSegmentKind::Ignored
    } else {
      let kind = visible_kinds.get(visible_index).unwrap_or(Unchanged)
      visible_index += 1
      kind
    }
    push_segment(segments, kind, ch.to_string())
  }
  { ..line, index: source_index, segments: segments[:], }
}

///|
fn append_ignored_source_gap(
  blocks : Array[@model.DiffBlock],
  old : SourceView,
  new : SourceView,
  old_start : Int32,
  old_end : Int32,
  new_start : Int32,
  new_end : Int32,
) -> Unit {
  let rows : Array[@model.DiffRow] = []
  let old_len = old_end - old_start
  let new_len = new_end - new_start
  let row_count = @cmp.maximum(old_len, new_len)
  for offset in 0..<row_count {
    let old_line = if offset < old_len {
      old.source_lines.get(old_start + offset)
    } else {
      None
    }
    let new_line = if offset < new_len {
      new.source_lines.get(new_start + offset)
    } else {
      None
    }
    match (old_line, new_line) {
      (Some(old_line), Some(new_line)) =>
        rows.push(
          Paired(
            ignored_source_line(old_start + offset, old_line),
            ignored_source_line(new_start + offset, new_line),
          ),
        )
      (Some(old_line), None) =>
        rows.push(OldOnly(ignored_source_line(old_start + offset, old_line)))
      (None, Some(new_line)) =>
        rows.push(NewOnly(ignored_source_line(new_start + offset, new_line)))
      (None, None) => ()
    }
  }
  if !rows.is_empty() {
    blocks.push(IgnoredBlock(rows[:]))
  }
}

///|
fn view_source_cursor(view : SourceView, index : Int32) -> Int32 {
  if index < view.source_indices.length() {
    view.source_indices[index]
  } else {
    view.source_lines.length()
  }
}

///|
fn view_hunk_start(view : SourceView, index : Int32) -> Int32 {
  if index == 0 {
    0
  } else {
    view.source_indices[index - 1] + 1
  }
}

///|
fn append_mapped_context_lines(
  blocks : Array[@model.DiffBlock],
  lines : ArrayView[@model.ContextLine],
  old : SourceView,
  new : SourceView,
  old_cursor : Int32,
  new_cursor : Int32,
) -> (Int32, Int32) {
  let mapped : Array[@model.ContextLine] = []
  let ignored : Array[@model.DiffRow] = []
  let mut old_cursor = old_cursor
  let mut new_cursor = new_cursor
  fn flush_context(
    blocks : Array[@model.DiffBlock],
    mapped : Array[@model.ContextLine],
  ) -> Unit {
    if !mapped.is_empty() {
      blocks.push(ContextBlock(mapped.copy()[:]))
      mapped.clear()
    }
  }
  fn flush_ignored(
    blocks : Array[@model.DiffBlock],
    ignored : Array[@model.DiffRow],
  ) -> Unit {
    if !ignored.is_empty() {
      blocks.push(IgnoredBlock(ignored.copy()[:]))
      ignored.clear()
    }
  }
  for line in lines {
    let old_target = old.source_indices[line.old_index]
    let new_target = new.source_indices[line.new_index]
    if old_cursor < old_target || new_cursor < new_target {
      flush_context(blocks, mapped)
      flush_ignored(blocks, ignored)
      append_ignored_source_gap(
        blocks, old, new, old_cursor, old_target, new_cursor, new_target,
      )
    }
    let old_view = old.line_views[old_target]
    let new_view = new.line_views[new_target]
    if old_view.has_ignored || new_view.has_ignored {
      flush_context(blocks, mapped)
      ignored.push(
        Paired(
          restore_visible_line(
            unchanged_visible_line(line.old_index, line.text),
            old_view,
            old_target,
          ),
          restore_visible_line(
            unchanged_visible_line(line.new_index, line.text),
            new_view,
            new_target,
          ),
        ),
      )
    } else {
      flush_ignored(blocks, ignored)
      mapped.push({
        old_index: old_target,
        new_index: new_target,
        text: old_view.source,
      })
    }
    old_cursor = old_target + 1
    new_cursor = new_target + 1
  }
  flush_context(blocks, mapped)
  flush_ignored(blocks, ignored)
  (old_cursor, new_cursor)
}

///|
priv struct PendingRow {
  row : @model.DiffRow
  block_index : Int32
  ignored : Bool
}

///|
priv struct HunkRestore {
  old : SourceView
  new : SourceView
  blocks : Array[@model.DiffBlock]
  rows : Array[@model.DiffRow]
  pending : Array[PendingRow]
  mut old_cursor : Int32
  mut new_cursor : Int32
  mut block_index : Int32
  mut rows_ignored : Bool
  mut cells_left : Int32
}

///|
fn HunkRestore::flush_rows(self : HunkRestore) -> Unit {
  if !self.rows.is_empty() {
    let rows = self.rows.copy()
    self.blocks.push(
      if self.rows_ignored {
        IgnoredBlock(rows[:])
      } else {
        ChangeBlock(rows[:])
      },
    )
    self.rows.clear()
  }
}

///|
fn HunkRestore::append_row(
  self : HunkRestore,
  row : @model.DiffRow,
  block_index : Int32,
  ignored : Bool,
) -> Unit {
  if block_index != self.block_index || ignored != self.rows_ignored {
    self.flush_rows()
    self.block_index = block_index
    self.rows_ignored = ignored
  }
  self.rows.push(row)
}

///|
fn append_ignored_range(
  lines : Array[IgnoredLine],
  view : SourceView,
  start : Int32,
  end_ : Int32,
  first_slot : Int32,
  last_slot : Int32,
) -> Unit {
  for index in start..<end_ {
    lines.push({ index, text: view.source_lines[index], first_slot, last_slot, })
  }
}

///|
fn HunkRestore::append_interval(
  self : HunkRestore,
  old_end : Int32,
  new_end : Int32,
) -> Unit {
  if self.pending.is_empty() {
    if self.old_cursor < old_end || self.new_cursor < new_end {
      self.flush_rows()
      append_ignored_source_gap(
        self.blocks,
        self.old,
        self.new,
        self.old_cursor,
        old_end,
        self.new_cursor,
        new_end,
      )
    }
    return
  }

  let old_lines : Array[IgnoredLine] = []
  let new_lines : Array[IgnoredLine] = []
  let mut old_start = self.old_cursor
  let mut new_start = self.new_cursor
  let mut old_first_slot = 0
  let mut new_first_slot = 0
  for slot, entry in self.pending {
    match entry.row {
      OldOnly(line) => {
        let index = line.index
        append_ignored_range(
          old_lines,
          self.old,
          old_start,
          index,
          old_first_slot,
          slot,
        )
        old_start = index + 1
        old_first_slot = slot + 1
      }
      NewOnly(line) => {
        let index = line.index
        append_ignored_range(
          new_lines,
          self.new,
          new_start,
          index,
          new_first_slot,
          slot,
        )
        new_start = index + 1
        new_first_slot = slot + 1
      }
      Paired(_, _) => abort("expected a one-sided code row")
    }
  }
  let last_slot = self.pending.length()
  append_ignored_range(
    old_lines,
    self.old,
    old_start,
    old_end,
    old_first_slot,
    last_slot,
  )
  append_ignored_range(
    new_lines,
    self.new,
    new_start,
    new_end,
    new_first_slot,
    last_slot,
  )
  let (ignored, cells_left) = align_ignored_lines(
    old_lines[:],
    new_lines[:],
    last_slot,
    self.cells_left,
  )
  self.cells_left = cells_left

  let mut next_ignored = 0
  for slot in 0..<=last_slot {
    if next_ignored < ignored.length() && ignored[next_ignored].0 == slot {
      self.flush_rows()
      let rows : Array[@model.DiffRow] = []
      while next_ignored < ignored.length() && ignored[next_ignored].0 == slot {
        rows.push(ignored[next_ignored].1)
        next_ignored += 1
      }
      self.blocks.push(IgnoredBlock(rows[:]))
    }
    if slot == last_slot {
      break
    }
    let entry = self.pending[slot]
    self.append_row(entry.row, entry.block_index, entry.ignored)
  }
  self.pending.clear()
}

///|
fn HunkRestore::append_code_row(
  self : HunkRestore,
  row : @model.DiffRow,
  block_index : Int32,
  as_ignored : Bool,
) -> Unit {
  guard row is Paired(old, new) else {
    let row : @model.DiffRow = match row {
      OldOnly(line) => {
        let index = self.old.source_indices[line.index]
        OldOnly(restore_visible_line(line, self.old.line_views[index], index))
      }
      NewOnly(line) => {
        let index = self.new.source_indices[line.index]
        NewOnly(restore_visible_line(line, self.new.line_views[index], index))
      }
      Paired(_, _) => abort("expected a one-sided code row")
    }
    self.pending.push({ row, block_index, ignored: as_ignored, })
    return
  }
  let old_index = self.old.source_indices[old.index]
  let new_index = self.new.source_indices[new.index]
  self.append_interval(old_index, new_index)
  let old_view = self.old.line_views[old_index]
  let new_view = self.new.line_views[new_index]
  let ignored = as_ignored ||
    (
      (old_view.has_ignored || new_view.has_ignored) &&
      old_view.visible == new_view.visible &&
      old.text() == new.text()
    )
  self.append_row(
    Paired(
      restore_visible_line(old, old_view, old_index),
      restore_visible_line(new, new_view, new_index),
    ),
    block_index,
    ignored,
  )
  self.old_cursor = old_index + 1
  self.new_cursor = new_index + 1
}

///|
/// Restore original text and indexes after comparison on a filtered source
/// view. Removed lines and fragments are emitted only inside visible,
/// code-driven hunks and are always neutral, so they cannot create a hunk.
pub fn restore_document(
  document : @model.HunkDocument,
  old~ : SourceView,
  new~ : SourceView,
) -> @model.HunkDocument {
  let hunks : Array[@model.DiffHunk] = []
  for hunk in document.hunks {
    let old_start = view_hunk_start(old, hunk.old_start)
    let new_start = view_hunk_start(new, hunk.new_start)
    let old_end = view_source_cursor(old, hunk.old_start + hunk.old_len)
    let new_end = view_source_cursor(new, hunk.new_start + hunk.new_len)
    let restore : HunkRestore = {
      old,
      new,
      blocks: [],
      rows: [],
      pending: [],
      old_cursor: old_start,
      new_cursor: new_start,
      block_index: -1,
      rows_ignored: false,
      cells_left: IGNORED_ALIGNMENT_CELL_LIMIT,
    }
    for block_index, block in hunk.blocks {
      match block {
        ContextBlock(lines) =>
          if lines.get(0) is Some(first) {
            let old_target = old.source_indices[first.old_index]
            let new_target = new.source_indices[first.new_index]
            restore.append_interval(old_target, new_target)
            restore.flush_rows()
            let (old_cursor, new_cursor) = append_mapped_context_lines(
              restore.blocks,
              lines,
              old,
              new,
              old_target,
              new_target,
            )
            restore.old_cursor = old_cursor
            restore.new_cursor = new_cursor
          }
        ChangeBlock(rows) | IgnoredBlock(rows) =>
          for row in rows {
            restore.append_code_row(row, block_index, block is IgnoredBlock(_))
          }
      }
    }
    restore.append_interval(old_end, new_end)
    restore.flush_rows()
    hunks.push({
      old_start,
      old_len: old_end - old_start,
      new_start,
      new_len: new_end - new_start,
      blocks: restore.blocks[:],
    })
  }
  { hunks: hunks[:], }
}
