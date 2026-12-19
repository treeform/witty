import
  std/[algorithm, deques, strutils, unicode],
  widths

from ./colors import colorReply

const
  KeyUp* = "\e[A"
  KeyDown* = "\e[B"
  KeyRight* = "\e[C"
  KeyLeft* = "\e[D"
  KeyHome* = "\e[H"
  KeyEnd* = "\e[F"
  KeyInsert* = "\e[2~"
  KeyDelete* = "\e[3~"
  KeyBackspace* = "\x7f"
  KeyEscape* = "\e"
  KeyBackTab* = "\e[Z"
  KeyPageUp* = "\e[5~"
  KeyPageDown* = "\e[6~"
  KeyF1* = "\eOP"
  KeyF2* = "\eOQ"
  KeyF3* = "\eOR"
  KeyF4* = "\eOS"
  KeyF5* = "\e[15~"
  KeyF6* = "\e[17~"
  KeyF7* = "\e[18~"
  KeyF8* = "\e[19~"
  KeyF9* = "\e[20~"
  KeyF10* = "\e[21~"
  KeyF11* = "\e[23~"
  KeyF12* = "\e[24~"
  DecGraphics = " ◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·".toRunes
  MaxMarkBytes = 64
  MaxTitleBytes = 1024
  MaxQueryBytes = 6

type
  WittyError* = object of CatchableError

  ColorKind* = enum
    DefaultColor, IndexedColor, RgbColor

  TerminalColor* = object
    kind*: ColorKind
    value*: uint32

  UnderlineKind* = enum
    SingleUnderline, DoubleUnderline, CurlyUnderline,
    DottedUnderline, DashedUnderline

  CursorStyle* = enum
    DefaultCursor, BlinkingBlock, SteadyBlock, BlinkingUnderline,
    SteadyUnderline, BlinkingBar, SteadyBar

  CellSpan* = enum
    NormalCell, WideCell, WideSpacer

  CellStyle* = object
    foreground*, background*, underlineColor*: TerminalColor
    bold*, underline*, reverse*, italic*, strikeout*: bool
    dim*, blink*, concealed*: bool
    underlineKind*: UnderlineKind
    span*: CellSpan

  Line = object
    text: seq[Rune]
    styles: seq[CellStyle]
    marks: seq[string]

  ScrollChange* = object
    ## Describes whole-screen scrolling since the last input began.
    rows*: int
    reset*: bool

  ParseState = enum
    Ground, Escape, Charset, Csi, CsiIntermediate, IgnoreCsi, ControlString,
    StringEscape

  VideoTerminal* = ref object
    width*, height*: int
    cursorX*, cursorY*: int
    title*: string
    text*: seq[Rune]
    styles*: seq[CellStyle]
    marks: seq[string]
    bell*, cursorVisible*, applicationCursor*, bracketedPaste*: bool
    tabStops*: seq[int]
    prevRune*: Rune
    style: CellStyle
    saved*, primary, alternate, alternateSaved: VideoTerminal
    top, bottom, left, right: int
    origin, insertMode, marginMode, newLine*: bool
    cursorStyle*: CursorStyle
    payload: string
    graphics: array[4, bool]
    active: range[0 .. 3]
    intermediate: char
    wrap, pendingWrap, lineFeedReturns, allowChecksums: bool
    history: Deque[Line]
    historyLimit: int
    scrollChange*: ScrollChange
    state: ParseState
    params: array[32, int]
    subparams: set[range[0 .. 31]]
    last: int
    private: bool
    utf8: string
    remaining: int

template cursorVisable*(vt: VideoTerminal): untyped =
  ## Preserves the original spelling of the cursor flag.
  vt.cursorVisible

proc colors*(vt: VideoTerminal): seq[uint8] =
  ## Returns the original indexed foreground view of the screen.
  result = newSeq[uint8](vt.text.len)
  for i, style in vt.styles:
    if style.foreground.kind == IndexedColor:
      result[i] = style.foreground.value.uint8

proc alternateScreen*(vt: VideoTerminal): bool =
  ## Reports whether a full-screen program has hidden the primary screen.
  vt.primary != nil

proc historyLen*(vt: VideoTerminal): int =
  ## Counts retained lines above the current screen.
  if not vt.alternateScreen:
    result = vt.history.len

proc cell*(vt: VideoTerminal, x, y: int): tuple[rune: Rune, style: CellStyle] =
  ## Reads a screen cell or a negative row in scrollback, padding with blanks.
  if x < 0 or x >= vt.width or y < -vt.historyLen or y >= vt.height:
    return
  if y < 0:
    let i = vt.history.len + y
    if x < vt.history[i].text.len:
      if x == vt.width - 1 and vt.history[i].styles[x].span == WideCell:
        return
      return (vt.history[i].text[x], vt.history[i].styles[x])
  else:
    let i = y * vt.width + x
    return (vt.text[i], vt.styles[i])

proc combining*(vt: VideoTerminal, x, y: int): string =
  ## Returns the UTF-8 marks attached to a base cell, including scrollback.
  if x < 0 or x >= vt.width or y < -vt.historyLen or y >= vt.height:
    return
  if y < 0:
    let i = vt.history.len + y
    if x < vt.history[i].marks.len and
      (x < vt.width - 1 or vt.history[i].styles[x].span != WideCell):
        return vt.history[i].marks[x]
  elif vt.marks.len > 0:
    return vt.marks[y * vt.width + x]

proc remember(vt: VideoTerminal, row: int) =
  ## Keeps a bounded snapshot of a line leaving the primary screen.
  if vt.historyLimit <= 0 or vt.alternateScreen:
    return
  if vt.history.len == vt.historyLimit:
    discard vt.history.popFirst()
  let
    first = row * vt.width
    stop = first + vt.width
  vt.history.addLast(Line(
    text: vt.text[first ..< stop],
    styles: vt.styles[first ..< stop]
  ))
  if vt.marks.len > 0:
    vt.history[^1].marks = vt.marks[first ..< stop]

proc resetMargins(vt: VideoTerminal) =
  ## Restores a single scrolling region spanning the screen.
  vt.top = 0
  vt.bottom = vt.height - 1
  vt.left = 0
  vt.right = vt.width - 1

proc resize*(vt: VideoTerminal, width, height: int) =
  ## Preserves the overlapping cells and keeps the cursor in view.
  if width <= 0 or height <= 0 or
    width > high(int) div sizeof(CellStyle) div height:
      raise newException(WittyError, "Invalid terminal size.")
  if (width, height) == (vt.width, vt.height):
    return
  vt.scrollChange = ScrollChange(reset: true)
  if vt.alternateScreen:
    vt.primary.resize(width, height)
  let
    skip = max(0, vt.cursorY + 1 - height)
    columns = min(width, vt.width)
  for y in 0 ..< skip:
    vt.remember(y)
  var
    text = newSeq[Rune](width * height)
    styles = newSeq[CellStyle](width * height)
    marks: seq[string]
  if vt.marks.len > 0:
    marks.setLen(text.len)
  for y in 0 ..< min(height, vt.height - skip):
    let src = (y + skip) * vt.width
    for x in 0 ..< columns:
      if x == columns - 1 and vt.styles[src + x].span == WideCell:
        break
      text[y * width + x] = vt.text[src + x]
      styles[y * width + x] = vt.styles[src + x]
      if marks.len > 0:
        marks[y * width + x] = move(vt.marks[src + x])
  vt.text = move(text)
  vt.styles = move(styles)
  vt.marks = move(marks)
  while vt.tabStops.len > 0 and vt.tabStops[^1] >= width:
    discard vt.tabStops.pop()
  for x in countup(max(8, (vt.width + 7) div 8 * 8), width - 1, 8):
    vt.tabStops.add(x)
  vt.width = width
  vt.height = height
  vt.cursorX = min(vt.cursorX, width - 1)
  vt.cursorY -= skip
  if vt.saved != nil:
    vt.saved.cursorY = max(0, vt.saved.cursorY - skip)
  vt.pendingWrap = false
  vt.resetMargins()

proc newVideoTerminal*(
  width, height: int,
  historyLimit = 0,
  lineFeedReturns = true,
  allowChecksums = false
): VideoTerminal =
  ## Starts a blank screen with optional bounded scrollback.
  ## Plain text starts a new line at column zero. Set lineFeedReturns to
  ## false for PTYs where a separate carriage return controls the column.
  ## Only enable screen checksum and style readback for trusted programs.
  result = VideoTerminal(
    cursorVisible: true,
    wrap: true,
    lineFeedReturns: lineFeedReturns,
    allowChecksums: allowChecksums,
    historyLimit: historyLimit
  )
  result.resize(width, height)

proc clearCells(vt: VideoTerminal, first, stop: int, fill = Rune(0)) =
  ## Erases a half-open range using the current background color.
  for i in first ..< stop:
    vt.text[i] = fill
    vt.styles[i] = CellStyle(background: vt.style.background)
    if vt.marks.len > 0:
      vt.marks[i] = ""

proc splitWide(vt: VideoTerminal, boundary: int) =
  ## Removes a two-column glyph when an edit would cut it in half.
  if boundary > 0 and boundary < vt.styles.len and
    vt.styles[boundary].span == WideSpacer:
      vt.clearCells(boundary - 1, boundary + 1)

proc clear(vt: VideoTerminal, first, stop: int, fill = Rune(0)) =
  ## Extends erasure to include both cells of any wide glyph at the edges.
  if first == 0 and stop == vt.text.len:
    vt.scrollChange = ScrollChange(reset: true)
  vt.splitWide(first)
  vt.splitWide(stop)
  vt.clearCells(first, stop, fill)

proc moveCells(vt: VideoTerminal, src, dest, length: int) =
  ## Moves a contiguous run, including owned strings in overlapping ranges.
  if length <= 0 or src == dest:
    return
  moveMem(addr vt.text[dest], addr vt.text[src], length * sizeof(Rune))
  moveMem(
    addr vt.styles[dest],
    addr vt.styles[src],
    length * sizeof(CellStyle)
  )
  if vt.marks.len > 0:
    if dest < src:
      for i in 0 ..< length:
        vt.marks[dest + i] = move(vt.marks[src + i])
    else:
      for i in countdown(length - 1, 0):
        vt.marks[dest + i] = move(vt.marks[src + i])

proc shift(vt: VideoTerminal, first, stop, delta: int, fill = Rune(0)) =
  ## Moves cells horizontally or shifts a full-width block of lines.
  let
    count = min(abs(delta), stop - first)
    src = first + (if delta < 0: count else: 0)
    dest = first + (if delta > 0: count else: 0)
    length = stop - first - count
  vt.splitWide(first)
  vt.splitWide(stop)
  if length > 0:
    vt.splitWide(if delta > 0: stop - count else: first + count)
    vt.moveCells(src, dest, length)
  if delta < 0:
    vt.clearCells(stop - count, stop, fill)
  else:
    vt.clearCells(first, first + count, fill)

proc moveLines(vt: VideoTerminal, top, lines: int) =
  ## Shifts a rectangle up or down without touching neighboring panes.
  let
    rows = vt.bottom - top + 1
    count = min(abs(lines), rows)
    columns = vt.right - vt.left + 1
  if columns == vt.width:
    vt.shift(top * vt.width, (vt.bottom + 1) * vt.width, -lines * vt.width)
    return
  for y in top .. vt.bottom:
    let first = y * vt.width + vt.left
    vt.splitWide(first)
    vt.splitWide(first + columns)
  for i in 0 ..< rows:
    let
      y = if lines > 0: top + i else: vt.bottom - i
      dest = y * vt.width + vt.left
    if i < rows - count:
      vt.moveCells(dest + lines * vt.width, dest, columns)
    else:
      vt.clearCells(dest, dest + columns)

proc fullScreen(vt: VideoTerminal): bool =
  ## Reports whether output can move the entire primary grid.
  vt.top == 0 and vt.bottom == vt.height - 1 and vt.left == 0 and
    vt.right == vt.width - 1 and not vt.alternateScreen

proc scroll(vt: VideoTerminal, lines: int) =
  ## Only whole-screen upward scrolling enters the history.
  if lines > 0 and vt.fullScreen:
    # Count even when older rows are already falling out of the history.
    let count = min(lines, vt.height)
    vt.scrollChange.rows += count
    for y in 0 ..< count:
      vt.remember(y)
  else:
    vt.scrollChange = ScrollChange(reset: true)
  vt.moveLines(vt.top, lines)

proc plainLines(vt: VideoTerminal, data: string, start: int): int =
  ## Counts complete non-wrapping ASCII lines following a bottom-row LF.
  ## Stop at any control that could change the screen or cursor state.
  var pos = start
  while result < vt.height - 1 and pos < data.len:
    let first = pos
    while pos < data.len and data[pos] in {' ' .. '~'}:
      inc pos
      if pos - first > vt.width:
        return
    if pos < data.len and data[pos] == '\r':
      inc pos
    elif pos != first and not (vt.lineFeedReturns or vt.newLine):
      return
    if pos == data.len or data[pos] != '\n':
      return
    inc pos
    inc result

proc lineFeed(vt: VideoTerminal) =
  ## Scrolls at the bottom margin only when the cursor is inside the region.
  vt.pendingWrap = false
  if vt.cursorY == vt.bottom:
    if vt.cursorX in vt.left .. vt.right:
      vt.scroll(1)
  else:
    vt.cursorY = min(vt.height - 1, vt.cursorY + 1)

proc firstColumn(vt: VideoTerminal): int =
  ## Returns the column for carriage return in the current origin mode.
  if vt.origin: vt.left else: 0

proc lastColumn(vt: VideoTerminal): int =
  ## Allows addressing the rest of a line when starting past the margin.
  if vt.cursorX <= vt.right: vt.right else: vt.width - 1

proc combine(vt: VideoTerminal, rune: Rune) =
  ## Attaches a mark to the preceding glyph without triggering a wrap.
  let first = if vt.cursorX >= vt.left: vt.left else: 0
  var i = vt.cursorY * vt.width + vt.cursorX
  if not vt.pendingWrap and vt.cursorX > first:
    dec i
  if vt.styles[i].span == WideSpacer:
    if i == vt.cursorY * vt.width + first:
      return
    dec i
  if vt.marks.len == 0:
    vt.marks.setLen(vt.text.len)
  if vt.marks[i].len + rune.size <= MaxMarkBytes:
    vt.marks[i].add(rune)

proc put(vt: VideoTerminal, rune: Rune) =
  ## Writes a glyph, wrapping only when its first cell needs a new line.
  let columns = rune.cellWidth()
  if columns == 0:
    if rune.int > 0x9f:
      vt.combine(rune)
    return
  var last = vt.lastColumn()
  let width = min(columns, vt.width)
  if (vt.pendingWrap and vt.wrap) or vt.cursorX + width > last + 1:
    if not vt.wrap:
      return
    if not vt.pendingWrap:
      let endCell = vt.cursorY * vt.width + last
      vt.clear(endCell, endCell + 1)
    vt.lineFeed()
    vt.cursorX = vt.left
    last = vt.right
  let i = vt.cursorY * vt.width + vt.cursorX
  if vt.insertMode:
    vt.shift(i, vt.cursorY * vt.width + last + 1, width)
  else:
    vt.splitWide(i)
    vt.splitWide(i + width)
  if width < columns:
    vt.text[i] = Rune(0xfffd)
  elif vt.graphics[vt.active] and rune.int in 95 .. 126:
    vt.text[i] = DecGraphics[rune.int - 95]
  else:
    vt.text[i] = rune
  vt.styles[i] = vt.style
  if vt.marks.len > 0:
    vt.marks[i] = ""
  if width == 2:
    vt.styles[i].span = WideCell
    vt.text[i + 1] = Rune(0)
    vt.styles[i + 1] = vt.style
    vt.styles[i + 1].span = WideSpacer
    if vt.marks.len > 0:
      vt.marks[i + 1] = ""
  vt.prevRune = rune
  vt.cursorX += width
  if vt.cursorX == last + 1:
    dec vt.cursorX
    # A following combining mark still belongs here with wrapping disabled.
    vt.pendingWrap = true

proc tab(vt: VideoTerminal, count: int) =
  ## Moves to the requested tab stop, clamping to the screen edges.
  vt.pendingWrap = false
  let
    i =
      if count > 0:
        vt.tabStops.upperBound(vt.cursorX) + count - 1
      else:
        vt.tabStops.lowerBound(vt.cursorX) + count
    first = vt.firstColumn()
    last = vt.lastColumn()
  if i < 0:
    vt.cursorX = first
  elif i >= vt.tabStops.len:
    vt.cursorX = last
  else:
    vt.cursorX = clamp(vt.tabStops[i], first, last)

proc copyCursor(vt, source: VideoTerminal) =
  ## Copies a cursor and its character sets into the current dimensions.
  vt.cursorX = min(vt.width - 1, source.cursorX)
  vt.cursorY = min(vt.height - 1, source.cursorY)
  vt.style = source.style
  vt.graphics = source.graphics
  vt.active = source.active
  vt.origin = source.origin
  if vt.origin:
    vt.cursorX = clamp(vt.cursorX, vt.left, vt.right)
    vt.cursorY = clamp(vt.cursorY, vt.top, vt.bottom)
  vt.pendingWrap = source.pendingWrap and vt.cursorX == vt.lastColumn()

proc saveCursor(vt: VideoTerminal) =
  ## Saves the cursor and rendition independently of the screen contents.
  vt.saved = VideoTerminal(
    cursorX: vt.cursorX,
    cursorY: vt.cursorY,
    style: vt.style,
    graphics: vt.graphics,
    active: vt.active,
    origin: vt.origin,
    pendingWrap: vt.pendingWrap
  )

proc restoreCursor(vt: VideoTerminal) =
  ## Restores the cursor within the possibly resized screen.
  if vt.saved == nil:
    vt.saved = VideoTerminal()
  vt.copyCursor(vt.saved)

proc switchScreen(vt: VideoTerminal, enable: bool, mode = 1049) =
  ## Mode 47 retains the alternate buffer. Mode 1049 also saves the cursor.
  if enable == vt.alternateScreen:
    return
  vt.scrollChange = ScrollChange(reset: true)
  if enable:
    if mode == 1049:
      vt.saveCursor()
      vt.alternate = nil
    if vt.alternate == nil:
      vt.primary = newVideoTerminal(vt.width, vt.height)
      if vt.style.background.kind != DefaultColor:
        vt.primary.clear(0, vt.text.len)
    else:
      vt.primary = move(vt.alternate)
      vt.primary.resize(vt.width, vt.height)
    vt.primary.saved = vt.saved
    vt.saved = move(vt.alternateSaved)
  else:
    vt.alternateSaved = vt.saved
    vt.saved = move(vt.primary.saved)
  swap(vt.text, vt.primary.text)
  swap(vt.styles, vt.primary.styles)
  swap(vt.marks, vt.primary.marks)
  swap(vt.history, vt.primary.history)
  swap(vt.historyLimit, vt.primary.historyLimit)
  swap(vt.top, vt.primary.top)
  swap(vt.bottom, vt.primary.bottom)
  swap(vt.left, vt.primary.left)
  swap(vt.right, vt.primary.right)
  swap(vt.marginMode, vt.primary.marginMode)
  vt.primary.cursorX = vt.cursorX
  vt.primary.cursorY = vt.cursorY
  # Preserve delayed wrap only if the cursor is still at a line end.
  vt.pendingWrap = vt.pendingWrap and vt.cursorX == vt.lastColumn()
  if vt.origin:
    vt.cursorX = clamp(vt.cursorX, vt.left, vt.right)
    vt.cursorY = clamp(vt.cursorY, vt.top, vt.bottom)
  if not enable:
    if mode == 47:
      vt.alternate = move(vt.primary)
    else:
      vt.primary = nil
    if mode == 1049:
      vt.restoreCursor()

proc indexed(index: int): TerminalColor =
  ## Encodes a palette entry, including index zero for black.
  TerminalColor(kind: IndexedColor, value: index.uint32)

proc rendition(vt: VideoTerminal) =
  ## Applies the style parameters in order, including extended colors.
  var
    i = 0
    explicitUnderline = false
  while i <= vt.last:
    let code = vt.params[i]
    var last = i
    while last < vt.last and last + 1 in vt.subparams:
      inc last
    case code
    of 0:
      vt.style = CellStyle()
      explicitUnderline = false
    of 1:
      vt.style.bold = true
    of 2:
      vt.style.dim = true
    of 22:
      vt.style.bold = false
      vt.style.dim = false
    of 5, 25:
      vt.style.blink = code == 5
    of 8, 28:
      vt.style.concealed = code == 8
    of 3, 23:
      vt.style.italic = code == 3
    of 21:
      # An explicit 4:n style in the same SGR takes precedence over legacy 21.
      if not explicitUnderline:
        vt.style.underline = true
        vt.style.underlineKind = DoubleUnderline
    of 4, 24:
      let kind =
        if code == 24:
          0
        elif last > i:
          vt.params[i + 1]
        else:
          1
      if kind <= ord(high(UnderlineKind)) + 1:
        explicitUnderline = last > i
        vt.style.underline = kind > 0
        vt.style.underlineKind = UnderlineKind(max(0, kind - 1))
    of 7, 27:
      vt.style.reverse = code == 7
    of 9, 29:
      vt.style.strikeout = code == 9
    of 30 .. 37:
      vt.style.foreground = indexed(code - 30)
    of 40 .. 47:
      vt.style.background = indexed(code - 40)
    of 90 .. 97:
      vt.style.foreground = indexed(code - 90 + 8)
    of 100 .. 107:
      vt.style.background = indexed(code - 100 + 8)
    of 39:
      vt.style.foreground = TerminalColor()
    of 49:
      vt.style.background = TerminalColor()
    of 59:
      vt.style.underlineColor = TerminalColor()
    of 38, 48, 58:
      # Only colon groups may include a color space before the RGB triplet.
      let limit = if last == i: vt.last else: last
      var color: TerminalColor
      if i + 2 <= limit and vt.params[i + 1] == 5:
        color = indexed(min(vt.params[i + 2], 255))
        last = max(last, i + 2)
      elif i + 4 <= limit and vt.params[i + 1] == 2:
        color.kind = RgbColor
        let first = if last >= i + 5: i + 3 else: i + 2
        for j in first .. first + 2:
          color.value = color.value shl 8 or min(255, vt.params[j]).uint32
        last = max(last, first + 2)
      else:
        i = limit + 1
        continue
      if code == 38:
        vt.style.foreground = color
      elif code == 48:
        vt.style.background = color
      else:
        vt.style.underlineColor = color
    else:
      discard
    i = last + 1

include renditions

proc address(vt: VideoTerminal, row, column: int) =
  ## Interprets zero-based cursor addresses relative to the active origin.
  vt.pendingWrap = false
  if vt.origin:
    vt.cursorX = clamp(vt.left + column, vt.left, vt.right)
    vt.cursorY = clamp(vt.top + row, vt.top, vt.bottom)
  else:
    vt.cursorX = clamp(column, 0, vt.width - 1)
    vt.cursorY = clamp(row, 0, vt.height - 1)

proc reportMode(vt: VideoTerminal, replies: var string) =
  ## Reports the live mode state or zero for unrecognized modes.
  if vt.last != 0:
    return
  let mode = vt.params[0]
  var status = 0
  template report(enabled: bool) =
    ## Encodes a recognized setting for a DECRPM reply.
    status = if enabled: 1 else: 2
  if vt.private:
    case mode
    of 1:
      report(vt.applicationCursor)
    of 6:
      report(vt.origin)
    of 7:
      report(vt.wrap)
    of 25:
      report(vt.cursorVisible)
    of 47, 1047, 1049:
      report(vt.alternateScreen)
    of 69:
      report(vt.marginMode)
    of 2004:
      report(vt.bracketedPaste)
    else:
      discard
  else:
    case mode
    of 4:
      report(vt.insertMode)
    of 20:
      report(vt.newLine)
    else:
      discard
  replies.add(if vt.private: "\e[?" else: "\e[")
  replies.add($mode & ";" & $status & "$y")

proc setModes(vt: VideoTerminal, enable: bool) =
  ## Applies ANSI and DEC private modes used by full-screen programs.
  for i in 0 .. vt.last:
    if not vt.private:
      case vt.params[i]
      of 4:
        vt.insertMode = enable
      of 20:
        vt.newLine = enable
      else:
        discard
      continue
    case vt.params[i]
    of 1:
      vt.applicationCursor = enable
    of 3:
      # Keep the PTY dimensions while resetting the display and margins.
      vt.resetMargins()
      vt.address(0, 0)
      vt.clear(0, vt.text.len)
    of 6:
      vt.origin = enable
      vt.address(0, 0)
    of 7:
      vt.wrap = enable
      vt.pendingWrap = false
    of 25:
      vt.cursorVisible = enable
    of 47, 1047, 1049:
      vt.switchScreen(enable, vt.params[i])
    of 69:
      vt.marginMode = enable
      if not enable:
        vt.left = 0
        vt.right = vt.width - 1
        vt.pendingWrap = false
    of 1048:
      if enable:
        vt.saveCursor()
      else:
        vt.restoreCursor()
    of 2004:
      vt.bracketedPaste = enable
    else:
      discard

proc softReset(vt: VideoTerminal) =
  ## Resets modes and saved cursor state without moving or erasing the cursor.
  vt.origin = false
  vt.insertMode = false
  vt.newLine = false
  vt.marginMode = false
  vt.cursorStyle = DefaultCursor
  vt.resetMargins()
  vt.wrap = true
  vt.pendingWrap = false
  vt.cursorVisible = true
  vt.applicationCursor = false
  vt.bracketedPaste = false
  vt.style = CellStyle()
  vt.graphics = default(typeof(vt.graphics))
  vt.active = 0
  vt.saved = VideoTerminal()
  vt.prevRune = Rune(0)

proc checksum(vt: VideoTerminal, replies: var string) =
  ## Reports a rectangular character sum using the xterm 279 convention.
  if not vt.allowChecksums or vt.last != 5 or vt.params[1] > 1:
    return
  let (top, left, bottom, right) = vt.reportBounds(2)
  var sum = 0
  for y in top ..< bottom:
    for x in left ..< right:
      sum = (sum + vt.text[y * vt.width + x].int) and 0xffff
  replies.add("\eP" & $vt.params[0] & "!~" & sum.toHex(4) & "\e\\")

proc dispatch(vt: VideoTerminal, code: char, replies: var string) =
  ## Executes a complete control sequence with one-based cursor parameters.
  if code != 'm' and vt.subparams != {}:
    return
  if code in {'h', 'l'}:
    vt.setModes(code == 'h')
    return
  if vt.private:
    return
  let
    param = vt.params[0]
    count = max(1, param)
    start = vt.cursorY * vt.width
    stop = start + vt.width
    at = start + vt.cursorX
    inside = vt.cursorX in vt.left .. vt.right
  if code in {'@' .. 'J', 'L', 'M', 'P', 'S', 'T', 'X', 'Z', '`', 'a', 'e'}:
    vt.pendingWrap = false
  case code
  of 'A', 'F':
    let first = if vt.cursorY >= vt.top: vt.top else: 0
    vt.cursorY = max(first, vt.cursorY - count)
    if code == 'F':
      vt.cursorX = vt.firstColumn()
  of 'B', 'E', 'e':
    let last = if vt.cursorY <= vt.bottom: vt.bottom else: vt.height - 1
    vt.cursorY = min(last, vt.cursorY + count)
    if code == 'E':
      vt.cursorX = vt.firstColumn()
  of 'C', 'a':
    vt.cursorX = min(vt.lastColumn(), vt.cursorX + count)
  of 'D':
    let first = if vt.cursorX >= vt.left: vt.left else: 0
    vt.cursorX = max(first, vt.cursorX - count)
  of 'G', '`':
    let last = if vt.origin: vt.right else: vt.width - 1
    vt.cursorX = min(vt.firstColumn() + count - 1, last)
  of 'd':
    vt.pendingWrap = false
    vt.cursorY =
      if vt.origin:
        min(vt.top + count - 1, vt.bottom)
      else:
        min(count, vt.height) - 1
  of 'H', 'f':
    vt.address(count - 1, vt.params[1] - 1)
  of 'I':
    vt.tab(count)
  of 'Z':
    vt.tab(-count)
  of 'J', 'K':
    let
      first = if code == 'J': 0 else: start
      last = if code == 'J': vt.text.len else: stop
    case param
    of 0:
      if code != 'K' or not vt.wrap or not vt.pendingWrap:
        vt.clear(at, last)
    of 1:
      vt.clear(first, start)
      vt.clear(start, at + 1, Rune(' '))
    of 2:
      vt.clear(first, last)
    of 3:
      if code == 'J' and not vt.alternateScreen:
        vt.history.clear()
        vt.scrollChange = ScrollChange(reset: true)
    else:
      discard
  of 'L', 'M':
    if inside and vt.cursorY in vt.top .. vt.bottom:
      let lines = min(count, vt.height)
      vt.moveLines(vt.cursorY, if code == 'L': -lines else: lines)
      vt.cursorX = vt.left
  of 'S':
    vt.scroll(min(count, vt.height))
  of 'T':
    vt.scroll(-min(count, vt.height))
  of 'X':
    vt.clear(at, min(at + count, stop), Rune(' '))
  of '@':
    if inside:
      vt.shift(at, start + vt.right + 1, count, Rune(' '))
  of 'P':
    if inside:
      vt.shift(at, start + vt.right + 1, -count)
  of 'b':
    if vt.prevRune != Rune(0):
      for i in 0 ..< min(count, vt.text.len):
        vt.put(vt.prevRune)
  of 'c':
    replies.add("\e[?6c")
  of 'g':
    if param == 3:
      vt.tabStops.setLen(0)
    elif param == 0:
      let i = vt.tabStops.find(vt.cursorX)
      if i >= 0:
        vt.tabStops.delete(i)
  of 'm':
    vt.rendition()
  of 'n':
    if param == 5:
      replies.add("\e[0n")
    elif param == 6:
      let
        row = vt.cursorY - (if vt.origin: vt.top else: 0)
        column = vt.cursorX - vt.firstColumn()
      replies.add("\e[" & $max(1, row + 1) & ";" & $max(1, column + 1) & "R")
  of 't':
    if param == 18 and vt.last == 0:
      replies.add("\e[8;" & $vt.height & ";" & $vt.width & "t")
  of 'r':
    let bottom =
      if vt.params[1] == 0:
        vt.height
      else:
        vt.params[1]
    if count < min(bottom, vt.height):
      vt.top = count - 1
      vt.bottom = min(bottom, vt.height) - 1
      vt.address(0, 0)
  of 's':
    if vt.marginMode:
      let right = if vt.params[1] == 0: vt.width else: vt.params[1]
      if count < min(right, vt.width):
        vt.left = count - 1
        vt.right = min(right, vt.width) - 1
        vt.address(0, 0)
    elif vt.last == 0 and param == 0:
      vt.saveCursor()
  of 'u':
    vt.restoreCursor()
  else:
    discard

proc escape(vt: VideoTerminal, code: char) =
  ## Starts a control sequence or handles a single escape command.
  vt.state = Ground
  case code
  of '[':
    vt.state = Csi
    vt.last = 0
    vt.params[0] = 0
    vt.params[1] = 0
    vt.subparams = {}
    vt.private = false
  of ']', 'P', '^', '_', 'X':
    vt.intermediate = code
    vt.payload.setLen(0)
    vt.state = ControlString
  of '(', ')', '*', '+', '#', '%':
    vt.intermediate = code
    vt.state = Charset
  of 'n', 'o':
    vt.active = 2 + ord(code) - ord('n')
  of '7':
    vt.saveCursor()
  of '8':
    vt.restoreCursor()
  of 'D', 'E':
    vt.lineFeed()
    if code == 'E':
      vt.cursorX = vt.firstColumn()
  of 'M':
    vt.pendingWrap = false
    if vt.cursorY == vt.top:
      if vt.cursorX in vt.left .. vt.right:
        vt.scroll(-1)
    else:
      vt.cursorY = max(0, vt.cursorY - 1)
  of 'H':
    if vt.cursorX notin vt.tabStops:
      vt.tabStops.insert(vt.cursorX, vt.tabStops.lowerBound(vt.cursorX))
  of 'c':
    vt.switchScreen(false)
    vt[] = newVideoTerminal(
      vt.width,
      vt.height,
      vt.historyLimit,
      vt.lineFeedReturns,
      vt.allowChecksums
    )[]
  else:
    discard

proc titlePrefix(vt: VideoTerminal): int =
  ## Recognizes OSC 0 and 2, including an omitted zero.
  if vt.intermediate == ']':
    if vt.payload.startsWith(";"):
      return 1
    if vt.payload.startsWith("0;") or vt.payload.startsWith("2;"):
      return 2

proc applyTitle(vt: VideoTerminal, first: int) =
  ## Keeps native titles on one line and strips directional overrides.
  let value = vt.payload[first .. ^1]
  if value.validateUtf8() != -1:
    return
  var title = newStringOfCap(value.len)
  for rune in value.runes:
    case rune.int
    of 0 .. 31, 127 .. 159, 0x2028 .. 0x202e, 0x2066 .. 0x2069:
      discard
    of 0xd800 .. 0xdfff, 0x110000 .. high(int):
      return
    else:
      title.add(rune)
  vt.title = strutils.strip(title)

proc finishString(vt: VideoTerminal, replies: var string, bell = false) =
  ## Applies a complete title or answers a bounded OSC or DECRQSS query.
  vt.state = Ground
  if vt.intermediate == ']':
    let first = vt.titlePrefix()
    if first > 0:
      vt.applyTitle(first)
    else:
      replies.add(colorReply(vt.payload, bell))
  elif vt.intermediate == 'P' and not bell and vt.payload.startsWith("$q"):
    case vt.payload
    of "$qm":
      replies.add("\eP1$r")
      replies.addRendition(vt.style)
    of "$qr":
      replies.add("\eP1$r" & $(vt.top + 1) & ";" & $(vt.bottom + 1) & "r")
    of "$qs":
      replies.add("\eP1$r" & $(vt.left + 1) & ";" & $(vt.right + 1) & "s")
    of "$q q":
      replies.add("\eP1$r" & $ord(vt.cursorStyle) & " q")
    else:
      replies.add("\eP0$r")
    replies.add("\e\\")

proc input*(vt: VideoTerminal, s: string): string =
  ## Consumes arbitrary PTY chunks and returns all replies in order.
  vt.scrollChange = ScrollChange()
  for i, c in s:
    if vt.remaining > 0:
      if c in {'\x80' .. '\xbf'}:
        vt.utf8.add(c)
        dec vt.remaining
        if vt.remaining == 0:
          let rune = vt.utf8.runeAt(0)
          if vt.utf8.validateUtf8() == -1 and rune.int <= 0x10ffff and
            rune.int notin 0xd800 .. 0xdfff:
              vt.put(rune)
          else:
            vt.put(Rune(0xfffd))
        continue
      vt.remaining = 0
      vt.put(Rune(0xfffd))
    if c in {'\x18', '\x1a'}:
      vt.state = Ground
    elif c == '\e':
      vt.state = if vt.state == ControlString: StringEscape else: Escape
    elif vt.state == StringEscape:
      if c == '\\':
        vt.finishString(result)
      else:
        vt.escape(c)
    elif vt.state == ControlString:
      if c == '\a':
        vt.finishString(result, bell = true)
      elif vt.intermediate in {']', 'P'}:
        if vt.payload.len >= MaxQueryBytes:
          let first = vt.titlePrefix()
          if first == 0 or vt.payload.len >= first + MaxTitleBytes:
            # Discard the entire oversized string, including its prefix.
            vt.intermediate = '\0'
            continue
        vt.payload.add(c)
    elif c < ' ' or c == '\x7f':
      case c
      of '\a':
        vt.bell = true
      of '\b':
        vt.pendingWrap = false
        if vt.cursorX != vt.left:
          vt.cursorX = max(0, vt.cursorX - 1)
      of '\t':
        vt.tab(1)
      of '\n', '\v', '\f':
        # Move a burst's rows together, then parse each byte as usual.
        if c == '\n' and vt.state == Ground and vt.cursorY == vt.bottom and
          (vt.cursorX == 0 or vt.newLine or vt.lineFeedReturns) and
          vt.fullScreen:
            let extra = vt.plainLines(s, i + 1)
            vt.pendingWrap = false
            vt.scroll(1 + extra)
            vt.cursorY -= extra
        else:
          vt.lineFeed()
        if vt.newLine or (c == '\n' and vt.lineFeedReturns):
          vt.cursorX = vt.firstColumn()
      of '\r':
        vt.pendingWrap = false
        vt.cursorX = vt.firstColumn()
      of '\x0e', '\x0f':
        vt.active = ord(c == '\x0e')
      else:
        discard
    else:
      case vt.state
      of Ground:
        if c < '\x80':
          vt.put(Rune(c))
        elif c in {'\xc2' .. '\xf4'}:
          vt.utf8 = $c
          vt.remaining = vt.utf8.runeLenAt(0) - 1
        else:
          vt.put(Rune(0xfffd))
      of Escape:
        vt.escape(c)
      of Charset:
        vt.state = Ground
        if vt.intermediate == '#' and c == '8':
          # As in Alacritty, alignment leaves the cursor and pen in place.
          vt.scrollChange = ScrollChange(reset: true)
          vt.resetMargins()
          vt.pendingWrap = false
          vt.marks.setLen(0)
          for i in 0 ..< vt.text.len:
            vt.text[i] = Rune('E')
            vt.styles[i] = CellStyle()
        elif vt.intermediate in {'(' .. '+'} and c in {'0', 'B'}:
          vt.graphics[ord(vt.intermediate) - ord('(')] = c == '0'
      of Csi:
        case c
        of '0' .. '9':
          let value = vt.params[vt.last] * 10 + ord(c) - ord('0')
          vt.params[vt.last] = min(65535, value)
        of ';', ':':
          if vt.last == vt.params.high:
            vt.state = IgnoreCsi
          else:
            inc vt.last
            vt.params[vt.last] = 0
            if c == ':':
              vt.subparams.incl(vt.last)
        of '?':
          vt.private = true
        of '!', '*', '$', '#', ' ':
          vt.intermediate = c
          vt.state = CsiIntermediate
        of '@' .. '~':
          vt.state = Ground
          vt.dispatch(c, result)
        else:
          vt.state = IgnoreCsi
      of CsiIntermediate:
        if c in {'@' .. '~'}:
          vt.state = Ground
          if vt.intermediate == '$' and c == 'p' and vt.subparams == {}:
            vt.reportMode(result)
          elif not vt.private and vt.subparams == {}:
            if vt.intermediate == '!' and c == 'p':
              vt.softReset()
            elif vt.intermediate == '*' and c == 'y':
              vt.checksum(result)
            elif vt.intermediate == '#' and c == '|' and vt.allowChecksums:
              vt.reportRendition(result)
            elif vt.intermediate == ' ' and c == 'q' and
              vt.last == 0 and vt.params[0] <= ord(high(CursorStyle)):
                vt.cursorStyle = CursorStyle(vt.params[0])
        else:
          vt.state = IgnoreCsi
      of IgnoreCsi:
        if c in {'@' .. '~'}:
          vt.state = Ground
      of ControlString, StringEscape:
        discard

proc dump*(vt: VideoTerminal) =
  ## Prints the current terminal window inside a border.
  echo "╔" & "═".repeat(vt.width) & "╗"
  for y in 0 ..< vt.height:
    var row = "║"
    for x in 0 ..< vt.width:
      let c = vt.text[y * vt.width + x]
      if vt.styles[y * vt.width + x].span == WideSpacer:
        continue
      if c != Rune(0):
        row.add(c)
      else:
        row.add(' ')
      row.add(vt.combining(x, y))
    row.add("║")
    echo row
  echo "╚" & "═".repeat(vt.width) & "╝"
