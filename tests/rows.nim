import
  std/unicode,
  ../src/witty

proc row*(vt: VideoTerminal, y: int): string =
  ## Reads one screen row with spaces for empty cells.
  for x in 0 ..< vt.width:
    let rune = vt.text[y * vt.width + x]
    if rune == Rune(0):
      result.add ' '
    else:
      result.add rune
