///|
// Slots count the one-sided code rows before an ignored line. Both ends of
// the range are inclusive and come from neighboring code on the same side.
priv struct IgnoredLine {
  index : Int32
  text : String
  first_slot : Int32
  last_slot : Int32
}

///|
fn IgnoredLine::overlaps(self : IgnoredLine, other : IgnoredLine) -> Bool {
  self.first_slot <= other.last_slot && other.first_slot <= self.last_slot
}

///|
fn IgnoredLine::matches(self : IgnoredLine, other : IgnoredLine) -> Bool {
  self.overlaps(other) && self.text == other.text
}

///|
const IGNORED_ALIGNMENT_CELL_LIMIT : Int32 = 65_536

///|
fn match_exact_middle(
  old : ArrayView[IgnoredLine],
  new : ArrayView[IgnoredLine],
  start : Int32,
  pairs : Array[(Int32, Int32)],
  cells_left : Int32,
) -> Int32 {
  let height = old.length() + 1
  let width = new.length() + 1
  if height == 1 || width == 1 || height > cells_left / width {
    return cells_left
  }
  let cells = height * width
  let scores = Array::make(cells, 0)
  for i = old.length() - 1; i >= 0; i = i - 1 {
    for j = new.length() - 1; j >= 0; j = j - 1 {
      let cell = i * width + j
      let skip = @cmp.maximum(scores[cell + width], scores[cell + 1])
      scores[cell] = if old[i].matches(new[j]) {
        @cmp.maximum(skip, 1 + scores[cell + width + 1])
      } else {
        skip
      }
    }
  }
  let mut i = 0
  let mut j = 0
  while i < old.length() && j < new.length() {
    let cell = i * width + j
    if old[i].matches(new[j]) && scores[cell] == 1 + scores[cell + width + 1] {
      pairs.push((start + i, start + j))
      i += 1
      j += 1
    } else if scores[cell + width] >= scores[cell + 1] {
      i += 1
    } else {
      j += 1
    }
  }
  cells_left - cells
}

///|
fn exact_ignored_pairs(
  old : ArrayView[IgnoredLine],
  new : ArrayView[IgnoredLine],
  cells_left : Int32,
) -> (Array[(Int32, Int32)], Int32) {
  let pairs : Array[(Int32, Int32)] = []
  let mut start = 0
  while start < old.length() &&
        start < new.length() &&
        old[start].matches(new[start]) {
    pairs.push((start, start))
    start += 1
  }
  let mut old_end = old.length()
  let mut new_end = new.length()
  while old_end > start &&
        new_end > start &&
        old[old_end - 1].matches(new[new_end - 1]) {
    old_end -= 1
    new_end -= 1
  }
  let cells_left = match_exact_middle(
    old[start:old_end],
    new[start:new_end],
    start,
    pairs,
    cells_left,
  )
  for offset in 0..<(old.length() - old_end) {
    pairs.push((old_end + offset, new_end + offset))
  }
  (pairs, cells_left)
}

///|
fn IgnoredLine::is_rewritable_comment(self : IgnoredLine) -> Bool {
  let text = self.text.trim()
  text.has_prefix("//") && text != "///|"
}

///|
fn comments_in_one_range(
  lines : ArrayView[IgnoredLine],
  start : Int32,
) -> Array[Int32]? {
  let comments : Array[Int32] = []
  for offset, line in lines {
    if line.is_rewritable_comment() {
      if comments.get(0) is Some(first) {
        let first = lines[first - start]
        if line.first_slot != first.first_slot ||
          line.last_slot != first.last_slot {
          return None
        }
      }
      comments.push(start + offset)
    }
  }
  Some(comments)
}

///|
fn append_rewritten_pairs(
  pairs : Array[(Int32, Int32)],
  old : ArrayView[IgnoredLine],
  new : ArrayView[IgnoredLine],
  old_start : Int32,
  old_end : Int32,
  new_start : Int32,
  new_end : Int32,
) -> Unit {
  guard old_start < old_end && new_start < new_end else { return }
  guard comments_in_one_range(old[old_start:old_end], old_start)
    is Some(old_comments) &&
    comments_in_one_range(new[new_start:new_end], new_start)
    is Some(new_comments) &&
    old_comments.get(0) is Some(old_first) &&
    new_comments.get(0) is Some(new_first) &&
    old[old_first].overlaps(new[new_first]) else {
    return
  }
  for index in 0..<@cmp.minimum(old_comments.length(), new_comments.length()) {
    pairs.push((old_comments[index], new_comments[index]))
  }
}

///|
fn append_unpaired_ignored_lines(
  rows : Array[(Int32, @model.DiffRow)],
  old : ArrayView[IgnoredLine],
  new : ArrayView[IgnoredLine],
  latest_slot : Int32,
) -> Unit {
  let mut i = 0
  let mut j = 0
  while i < old.length() || j < new.length() {
    let old_slot = old
      .get(i)
      .map(line => @cmp.minimum(line.last_slot, latest_slot))
    let new_slot = new
      .get(j)
      .map(line => @cmp.minimum(line.last_slot, latest_slot))
    if old_slot is Some(slot) && slot <= new_slot.unwrap_or(latest_slot) {
      let line = old[i]
      rows.push((slot, OldOnly(ignored_source_line(line.index, line.text))))
      i += 1
    } else {
      let line = new[j]
      rows.push(
        (new_slot.unwrap(), NewOnly(ignored_source_line(line.index, line.text))),
      )
      j += 1
    }
  }
}

///|
fn align_ignored_lines(
  old : ArrayView[IgnoredLine],
  new : ArrayView[IgnoredLine],
  last_slot : Int32,
  cells_left : Int32,
) -> (Array[(Int32, @model.DiffRow)], Int32) {
  let (exact, cells_left) = exact_ignored_pairs(old, new, cells_left)
  exact.push((old.length(), new.length()))
  let pairs : Array[(Int32, Int32)] = []
  let mut old_start = 0
  let mut new_start = 0
  for pair in exact {
    let (old_end, new_end) = pair
    append_rewritten_pairs(
      pairs, old, new, old_start, old_end, new_start, new_end,
    )
    pairs.push((old_end, new_end))
    old_start = old_end + 1
    new_start = new_end + 1
  }
  let rows : Array[(Int32, @model.DiffRow)] = []
  old_start = 0
  new_start = 0
  for pair in pairs {
    let (old_end, new_end) = pair
    let slot = if old_end == old.length() {
      last_slot
    } else {
      @cmp.minimum(old[old_end].last_slot, new[new_end].last_slot)
    }
    // Ranges are monotone on each side, so capping at the next pair's slot
    // preserves the earlier lines' lower bounds and keeps placements sorted.
    append_unpaired_ignored_lines(
      rows,
      old[old_start:old_end],
      new[new_start:new_end],
      slot,
    )
    if old_end < old.length() {
      let old_line = old[old_end]
      let new_line = new[new_end]
      rows.push(
        (
          slot,
          Paired(
            ignored_source_line(old_line.index, old_line.text),
            ignored_source_line(new_line.index, new_line.text),
          ),
        ),
      )
    }
    old_start = old_end + 1
    new_start = new_end + 1
  }
  (rows, cells_left)
}
