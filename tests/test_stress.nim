import
  std/[sets, strutils, unicode],
  ../src/witty, rows, telemetry

block:
  echo "Testing telemetry widths and style resets"
  for width in [1, 2, 7, 24, 40, 64, 80, 89, 132, 4096]:
    let vt = newVideoTerminal(width + 1, 2)
    for i in 0 ..< 128:
      let line = telemetryLine(i, width)
      doAssert '\n' notin line
      discard vt.input("\r\e[2K" & line)
      doAssert (vt.cursorX, vt.cursorY) == (width, 0),
        "Unexpected cursor after row " & $i & " at width " & $width
      discard vt.input("!")
      doAssert vt.cell(width, 0) == (Rune('!'), CellStyle())

block:
  echo "Testing telemetry colors and full-width scrolling"
  const Count = 200
  let vt = newVideoTerminal(
    80,
    4,
    historyLimit = Count,
    lineFeedReturns = false
  )
  var
    colors: set[ColorKind]
    lines: HashSet[string]
  for i in 0 ..< Count:
    discard vt.input(telemetryLine(i, vt.width))
    lines.incl(vt.row(vt.cursorY))
    for x in 0 ..< vt.width:
      let style = vt.cell(x, vt.cursorY).style
      colors.incl(style.foreground.kind)
      colors.incl(style.background.kind)
    discard vt.input("\r\n")
  doAssert vt.historyLen == Count + 1 - vt.height
  doAssert {IndexedColor, RgbColor} <= colors
  doAssert lines.len >= 24

block:
  echo "Testing in-place status edits and compact table columns"
  for width in [40, 58, 80, 132]:
    let vt = newVideoTerminal(width, 1)
    discard vt.input(telemetryLine(16, width))
    let text = vt.row(0)
    doAssert "Prometheus " in text
    doAssert text.endsWith("+ READY   ")
    discard vt.input(telemetryLine(3 * PacketRows + 17, width))
    doAssert vt.row(0).endsWith("! CHECK   ")
