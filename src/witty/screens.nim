import
  std/[algorithm, deques, strutils, unicode],
  widths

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

  CellSpan* = enum
    NormalCell, WideCell, WideSpacer

  CellStyle* = object
    foreground*, background*, underlineColor*: TerminalColor
    bold*, underline*, reverse*, italic*, strikeout*: bool
    underlineKind*: UnderlineKind
    span*: CellSpan

  Line = object
    text: seq[Rune]
    styles: seq[CellStyle]
    marks: seq[string]

  ParseState = enum
    Ground, Escape, Charset, Csi, CsiIntermediate, IgnoreCsi, ControlString

  VideoTerminal* = ref object
    width*, height*: int
    cursorX*, cursorY*: int
    text*: seq[Rune]
    styles*: seq[CellStyle]
    marks: seq[string]
    bell*, cursorVisible*, applicationCursor*, bracketedPaste*: bool
    tabStops*: seq[int]
    prevRune*: Rune
    style: CellStyle
    saved*, primary, alternateSaved: VideoTerminal
    top, bottom: int
    origin, insertMode: bool
    graphics: array[4, bool]
    active: range[0 .. 3]
    intermediate: char
    wrap, pendingWrap, lineFeedReturns, allowChecksums: bool
    history: Deque[Line]
    historyLimit: int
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

proc resize*(vt: VideoTerminal, width, height: int) =
  ## Preserves the overlapping cells and keeps the cursor in view.
  if width <= 0 or height <= 0 or
    width > high(int) div sizeof(CellStyle) div height:
      raise newException(WittyError, "Invalid terminal size.")
  if (width, height) == (vt.width, vt.height):
    return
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
  vt.pendingWrap = false
  vt.top = 0
  vt.bottom = height - 1

proc newVideoTerminal*(
  width, height: int,
  historyLimit = 0,
  lineFeedReturns = true,
  allowChecksums = false
): VideoTerminal =
  ## Starts a blank screen with optional bounded scrollback.
  ## Plain text starts a new line at column zero. Set lineFeedReturns to
  ## false for PTYs where a separate carriage return controls the column.
  ## Only enable screen checksum replies for trusted test programs.
  result = VideoTerminal(
    cursorVisible: true,
    wrap: true,
    lineFeedReturns: lineFeedReturns,
    allowChecksums: allowChecksums,
    historyLimit: historyLimit
  )
  result.resize(width, height)

proc clearCells(vt: VideoTerminal, first, stop: int) =
  ## Erases a half-open range using the current background color.
  for i in first ..< stop:
    vt.text[i] = Rune(0)
    vt.styles[i] = CellStyle(background: vt.style.background)
    if vt.marks.len > 0:
      vt.marks[i] = ""

proc splitWide(vt: VideoTerminal, boundary: int) =
  ## Removes a two-column glyph when an edit would cut it in half.
  if boundary > 0 and boundary < vt.styles.len and
    vt.styles[boundary].span == WideSpacer:
      vt.clearCells(boundary - 1, boundary + 1)

proc clear(vt: VideoTerminal, first, stop: int) =
  ## Extends erasure to include both cells of any wide glyph at the edges.
  vt.splitWide(first)
  vt.splitWide(stop)
  vt.clearCells(first, stop)

proc shift(vt: VideoTerminal, first, stop, delta: int) =
  ## Moves a range of plain cells and erases the vacated cells.
  let
    count = min(abs(delta), stop - first)
    src = first + (if delta < 0: count else: 0)
    dest = first + (if delta > 0: count else: 0)
    length = stop - first - count
  vt.splitWide(first)
  vt.splitWide(stop)
  if length > 0:
    vt.splitWide(if delta > 0: stop - count else: first + count)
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
  if delta < 0:
    vt.clearCells(stop - count, stop)
  else:
    vt.clearCells(first, first + count)

proc scroll(vt: VideoTerminal, lines: int) =
  ## Scrolls the active region up for positive counts or down for negative.
  if lines > 0 and vt.top == 0 and vt.bottom == vt.height - 1:
    for y in 0 ..< min(lines, vt.height):
      vt.remember(y)
  vt.shift(vt.top * vt.width, (vt.bottom + 1) * vt.width, -lines * vt.width)

proc lineFeed(vt: VideoTerminal) =
  ## Advances one row, scrolling only at the bottom margin.
  vt.pendingWrap = false
  if vt.cursorY == vt.bottom:
    vt.scroll(1)
  else:
    vt.cursorY = min(vt.height - 1, vt.cursorY + 1)

proc combine(vt: VideoTerminal, rune: Rune) =
  ## Attaches a mark to the preceding glyph without triggering a wrap.
  var i = vt.cursorY * vt.width + vt.cursorX
  if not vt.pendingWrap and vt.cursorX > 0:
    dec i
  if vt.styles[i].span == WideSpacer:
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
  let width = min(columns, vt.width)
  if vt.pendingWrap and vt.wrap:
    vt.cursorX = 0
    vt.lineFeed()
  elif vt.cursorX + width > vt.width:
    if not vt.wrap:
      return
    let last = (vt.cursorY + 1) * vt.width
    vt.clear(last - 1, last)
    vt.cursorX = 0
    vt.lineFeed()
  let i = vt.cursorY * vt.width + vt.cursorX
  if vt.insertMode:
    vt.shift(i, (vt.cursorY + 1) * vt.width, width)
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
  if vt.cursorX == vt.width:
    dec vt.cursorX
    # A following combining mark still belongs here with wrapping disabled.
    vt.pendingWrap = true

proc tab(vt: VideoTerminal, count: int) =
  ## Moves to the requested tab stop, clamping to the screen edges.
  vt.pendingWrap = false
  let i =
    if count > 0:
      vt.tabStops.upperBound(vt.cursorX) + count - 1
    else:
      vt.tabStops.lowerBound(vt.cursorX) + count
  if i < 0:
    vt.cursorX = 0
  elif i >= vt.tabStops.len:
    vt.cursorX = vt.width - 1
  else:
    vt.cursorX = vt.tabStops[i]

proc copyCursor(vt, source: VideoTerminal) =
  ## Copies a cursor and its character sets into the current dimensions.
  vt.cursorX = min(vt.width - 1, source.cursorX)
  vt.cursorY = min(vt.height - 1, source.cursorY)
  vt.style = source.style
  vt.graphics = source.graphics
  vt.pendingWrap = source.pendingWrap and vt.cursorX == vt.width - 1

proc saveCursor(vt: VideoTerminal) =
  ## Saves the cursor and rendition independently of the screen contents.
  vt.saved = VideoTerminal(
    cursorX: vt.cursorX,
    cursorY: vt.cursorY,
    style: vt.style,
    graphics: vt.graphics,
    pendingWrap: vt.pendingWrap
  )

proc restoreCursor(vt: VideoTerminal) =
  ## Restores the cursor within the possibly resized screen.
  if vt.saved != nil:
    vt.copyCursor(vt.saved)

proc switchScreen(vt: VideoTerminal, enable: bool, save = false) =
  ## Starts the blank alternate screen at the primary cursor position.
  if enable == vt.alternateScreen:
    return
  if enable:
    if save:
      vt.saveCursor()
    vt.primary = newVideoTerminal(vt.width, vt.height)
    vt.primary.copyCursor(vt)
    vt.primary.saved = vt.saved
    vt.saved = vt.alternateSaved
    if vt.style.background.kind != DefaultColor:
      vt.primary.clear(0, vt.text.len)
  else:
    vt.alternateSaved = vt.saved
    vt.saved = vt.primary.saved
    vt.copyCursor(vt.primary)
  swap(vt.text, vt.primary.text)
  swap(vt.styles, vt.primary.styles)
  swap(vt.marks, vt.primary.marks)
  swap(vt.history, vt.primary.history)
  swap(vt.historyLimit, vt.primary.historyLimit)
  swap(vt.top, vt.primary.top)
  swap(vt.bottom, vt.primary.bottom)
  if not enable:
    vt.primary = nil

proc indexed(index: int): TerminalColor =
  ## Encodes a palette entry, including index zero for black.
  TerminalColor(kind: IndexedColor, value: index.uint32)

proc rendition(vt: VideoTerminal) =
  ## Applies the style parameters in order, including extended colors.
  var i = 0
  while i <= vt.last:
    let code = vt.params[i]
    var last = i
    while last < vt.last and last + 1 in vt.subparams:
      inc last
    case code
    of 0:
      vt.style = CellStyle()
    of 1, 22:
      vt.style.bold = code == 1
    of 3, 23:
      vt.style.italic = code == 3
    of 4, 24:
      let kind =
        if code == 24:
          0
        elif last > i:
          vt.params[i + 1]
        else:
          1
      if kind <= ord(high(UnderlineKind)) + 1:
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

proc address(vt: VideoTerminal, row, column: int) =
  ## Interprets zero-based cursor addresses relative to the active origin.
  vt.pendingWrap = false
  vt.cursorX = clamp(column, 0, vt.width - 1)
  if vt.origin:
    vt.cursorY = clamp(vt.top + row, vt.top, vt.bottom)
  else:
    vt.cursorY = clamp(row, 0, vt.height - 1)

proc setModes(vt: VideoTerminal, enable: bool) =
  ## Applies ANSI and DEC private modes used by full-screen programs.
  for i in 0 .. vt.last:
    if not vt.private:
      if vt.params[i] == 4:
        vt.insertMode = enable
      continue
    case vt.params[i]
    of 1:
      vt.applicationCursor = enable
    of 3:
      # Keep the PTY dimensions while resetting the display and margins.
      vt.top = 0
      vt.bottom = vt.height - 1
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
      vt.switchScreen(enable, save = vt.params[i] == 1049)
    of 2004:
      vt.bracketedPaste = enable
    else:
      discard

proc softReset(vt: VideoTerminal) =
  ## Resets modes and saved cursor state without moving or erasing the cursor.
  vt.origin = false
  vt.insertMode = false
  vt.top = 0
  vt.bottom = vt.height - 1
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
  let
    origin = if vt.origin: vt.top else: 0
    limit = if vt.origin: vt.bottom + 1 else: vt.height
    top = origin + max(0, vt.params[2] - 1)
    left = max(0, vt.params[3] - 1)
    bottom = min(limit, origin + vt.params[4])
    right = min(vt.width, vt.params[5])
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
  if code in {'@' .. 'J', 'L', 'M', 'P', 'S', 'T', 'X', 'Z', '`', 'r'}:
    vt.pendingWrap = false
  case code
  of 'A', 'F':
    let first = if vt.origin: vt.top else: 0
    vt.cursorY = max(first, vt.cursorY - count)
    if code == 'F':
      vt.cursorX = 0
  of 'B', 'E':
    let last = if vt.origin: vt.bottom else: vt.height - 1
    vt.cursorY = min(last, vt.cursorY + count)
    if code == 'E':
      vt.cursorX = 0
  of 'C':
    vt.cursorX = min(vt.width - 1, vt.cursorX + count)
  of 'D':
    vt.cursorX = max(0, vt.cursorX - count)
  of 'G', '`':
    vt.cursorX = min(count, vt.width) - 1
  of 'd':
    vt.address(count - 1, vt.cursorX)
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
      vt.clear(first, at + 1)
    of 2:
      vt.clear(first, last)
    of 3:
      if code == 'J' and not vt.alternateScreen:
        vt.history.clear()
    else:
      discard
  of 'L', 'M':
    if vt.cursorY in vt.top .. vt.bottom:
      let
        length = min(count, vt.height) * vt.width
        delta = if code == 'L': length else: -length
      vt.shift(start, (vt.bottom + 1) * vt.width, delta)
      vt.cursorX = 0
  of 'S':
    vt.scroll(min(count, vt.height))
  of 'T':
    vt.scroll(-min(count, vt.height))
  of 'X':
    vt.clear(at, min(at + count, stop))
  of '@':
    vt.shift(at, stop, count)
  of 'P':
    vt.shift(at, stop, -count)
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
      let row = vt.cursorY - (if vt.origin: vt.top else: 0)
      replies.add("\e[" & $(max(0, row) + 1) & ";" & $(vt.cursorX + 1) & "R")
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
      vt.cursorX = 0
  of 'M':
    vt.pendingWrap = false
    if vt.cursorY == vt.top:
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

proc input*(vt: VideoTerminal, s: string): string =
  ## Consumes arbitrary PTY chunks and returns all replies in order.
  for c in s:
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
      vt.state = Escape
    elif vt.state == ControlString:
      # Consume titles and other payloads without storing unbounded data.
      if c == '\a':
        vt.state = Ground
    elif c < ' ' or c == '\x7f':
      case c
      of '\a':
        vt.bell = true
      of '\b':
        vt.pendingWrap = false
        vt.cursorX = max(0, vt.cursorX - 1)
      of '\t':
        vt.tab(1)
      of '\n', '\v', '\f':
        if c == '\n' and vt.lineFeedReturns:
          vt.cursorX = 0
        vt.lineFeed()
      of '\r':
        vt.pendingWrap = false
        vt.cursorX = 0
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
          # The DEC alignment pattern leaves the cursor and pen unchanged.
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
        of '!', '*':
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
          if not vt.private and vt.subparams == {}:
            if vt.intermediate == '!' and c == 'p':
              vt.softReset()
            elif vt.intermediate == '*' and c == 'y':
              vt.checksum(result)
        else:
          vt.state = IgnoreCsi
      of IgnoreCsi:
        if c in {'@' .. '~'}:
          vt.state = Ground
      of ControlString:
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
