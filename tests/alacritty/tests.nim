import recordings

const
  TextDifferences = [
    "colored_underline", "decaln_reset", "deccolm_reset", "erase_in_line",
    "origin_goto", "saved_cursor", "saved_cursor_alt",
    "vttest_cursor_movement_1", "vttest_insert", "vttest_origin_mode_1",
    "vttest_scroll", "zerowidth"
  ]
  StyleDifferences = ["sgr", "underline"]

proc testAlacritty() =
  ## Allow known differences while catching regressions in individual cases.
  let differences = replay()
  for name in differences.text:
    doAssert name in TextDifferences, "New text difference in " & name
  for name in differences.combined:
    doAssert name in TextDifferences or name in StyleDifferences,
      "New cell difference in " & name

testAlacritty()
