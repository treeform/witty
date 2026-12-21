import std/unicode, ./screens

type Selection* = object
  ## Cell boundaries in the displayed viewport, in drag order.
  anchor*, head*: int

proc columns*(selection: Selection, vt: VideoTerminal, y, offset: int): Slice[int] =
  ## Intersects the drag with the text on one displayed row.
  let
    row = y - offset
    base = y * vt.width
    first = max(0, min(selection.anchor, selection.head) - base)
    limit = min(vt.width, max(selection.anchor, selection.head) - base)
  if first >= limit:
    return 0 ..< 0

  # ConPTY can paint padding with literal spaces; erased cells contain NUL.
  # Scan beyond the drag so spaces within indented or tabular text survive.
  var stop = vt.width
  while stop > first:
    let (rune, style) = vt.cell(stop - 1, row)
    if style.span == WideSpacer or rune notin [Rune(0), Rune(' ')] or
        vt.combining(stop - 1, row).len > 0:
      break
    dec stop
  if stop == first:
    return 0 ..< 0

  var start = first
  stop = min(stop, limit)
  if start > 0 and vt.cell(start, row).style.span == WideSpacer:
    dec start
  if stop < vt.width and vt.cell(stop, row).style.span == WideSpacer:
    inc stop
  start ..< stop

proc finishDrag*(selection: var Selection, vt: VideoTerminal, offset: int) =
  ## Keep later output in previously empty cells outside a completed drag.
  var trimmed: Selection
  for y in 0 ..< vt.height:
    let selected = selection.columns(vt, y, offset)
    if selected.len > 0:
      if trimmed.head == trimmed.anchor:
        trimmed.anchor = y * vt.width + selected.a
      trimmed.head = y * vt.width + selected.b + 1
  if selection.anchor > selection.head:
    swap(trimmed.anchor, trimmed.head)
  selection = trimmed

proc selectedText*(selection: Selection, vt: VideoTerminal, offset: int): string =
  ## Retains empty lines between selected text and skips unused screen rows.
  var lastRow = -1
  for y in 0 ..< vt.height:
    let selected = selection.columns(vt, y, offset)
    if selected.len == 0:
      continue
    if lastRow >= 0:
      for line in lastRow ..< y:
        result.add('\n')
    lastRow = y
    for x in selected:
      let (rune, style) = vt.cell(x, y - offset)
      if style.span != WideSpacer:
        result.add(if rune == Rune(0): Rune(' ') else: rune)
        result.add(vt.combining(x, y - offset))

proc trackOutput*(selection: var Selection, vt: VideoTerminal, offset: var float32) =
  ## Keep the selected viewport on the same lines as new rows enter history.
  if vt.scrollChange.reset:
    reset(selection)
  elif vt.scrollChange.rows > 0:
    let anchored = offset + vt.scrollChange.rows.float32
    offset = min(anchored, vt.historyLen.float32)
    let lost = (anchored.int - offset.int) * vt.width
    selection.anchor = max(0, selection.anchor - lost)
    selection.head = max(0, selection.head - lost)
