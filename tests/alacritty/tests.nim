import recordings

proc testAlacritty() =
  ## Requires every recording to match after writing the comparison report.
  let differences = replay()
  doAssert differences.text.len == 0, "Text differences in " & $differences.text
  doAssert differences.combined.len == 0,
    "Cell differences in " & $differences.combined
  doAssert differences.history.len == 0,
    "Scrollback differences in " & $differences.history

testAlacritty()
