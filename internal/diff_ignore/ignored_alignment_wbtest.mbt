///|
test "exact alignment breaks a tie by skipping the old line" {
  let old : Array[IgnoredLine] = [
    for index, text in ["start", "left", "right", "end"] => {
      { index, text, first_slot: 0, last_slot: 1, }
    }
  ]
  let new : Array[IgnoredLine] = [
    for index, text in ["start", "right", "left", "end"] => {
      { index, text, first_slot: 0, last_slot: 1, }
    }
  ]
  let (pairs, _) = exact_ignored_pairs(
    old[:],
    new[:],
    IGNORED_ALIGNMENT_CELL_LIMIT,
  )
  assert_eq(pairs, [(0, 0), (2, 1), (3, 3)])
}

///|
test "exact alignment keeps the ends when the hunk has exhausted the matrix budget" {
  let old : Array[IgnoredLine] = [
    for index in 0..<257 => {
      {
        index,
        text: if index == 0 || index == 128 || index == 256 {
          index.to_string()
        } else {
          "old"
        },
        first_slot: 0,
        last_slot: 1,
      }
    }
  ]
  let new : Array[IgnoredLine] = [
    for line in old => {
      { ..line, text: if line.text == "old" { "new" } else { line.text }, }
    }
  ]
  let (pairs, remaining) = exact_ignored_pairs(
    old[:],
    new[:],
    IGNORED_ALIGNMENT_CELL_LIMIT,
  )
  assert_eq(pairs, [(0, 0), (128, 128), (256, 256)])
  assert_eq(remaining, 0)
  let (pairs, remaining) = exact_ignored_pairs(old[:], new[:], remaining)
  assert_eq(pairs, [(0, 0), (256, 256)])
  assert_eq(remaining, 0)
}
