import std/[algorithm, deques, strutils, unicode]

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

type
  WittyError* = object of CatchableError

  ColorKind* = enum
    DefaultColor, IndexedColor, RgbColor

  TerminalColor* = object
    kind*: ColorKind
    value*: uint32

  CellStyle* = object
    foreground*, background*: TerminalColor
    bold*, underline*, reverse*: bool

  Line = object
    text: seq[Rune]
    styles: seq[CellStyle]

  ParseState = enum
    Ground, Escape, Charset, Csi, IgnoreCsi, ControlString

  VideoTerminal* = ref object
    width*, height*: int
    cursorX*, cursorY*: int
    text*: seq[Rune]
    styles*: seq[CellStyle]
    bell*, cursorVisible*, applicationCursor*, bracketedPaste*: bool
    tabStops*: seq[int]
    prevRune*: Rune
    style: CellStyle
    saved*, primary: VideoTerminal
    top, bottom: int
    wrap, pendingWrap, lineFeedReturns: bool
    history: Deque[Line]
    historyLimit: int
    state: ParseState
    params: array[32, int]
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
      return (vt.history[i].text[x], vt.history[i].styles[x])
  else:
    let i = y * vt.width + x
    return (vt.text[i], vt.styles[i])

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
  for y in 0 ..< min(height, vt.height - skip):
    let src = (y + skip) * vt.width
    for x in 0 ..< columns:
      text[y * width + x] = vt.text[src + x]
      styles[y * width + x] = vt.styles[src + x]
  vt.text = move(text)
  vt.styles = move(styles)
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
  lineFeedReturns = true
): VideoTerminal =
  ## Starts a blank screen with optional bounded scrollback.
  ## Plain text starts a new line at column zero. Set lineFeedReturns to
  ## false for PTYs where a separate carriage return controls the column.
  result = VideoTerminal(
    cursorVisible: true,
    wrap: true,
    lineFeedReturns: lineFeedReturns,
    historyLimit: historyLimit
  )
  result.resize(width, height)

proc clear(vt: VideoTerminal, first, stop: int) =
  ## Erases a half-open range using the current background color.
  for i in first ..< stop:
    vt.text[i] = Rune(0)
    vt.styles[i] = CellStyle(background: vt.style.background)

proc shift(vt: VideoTerminal, first, stop, delta: int) =
  ## Moves a range of plain cells and erases the vacated cells.
  let
    count = min(abs(delta), stop - first)
    src = first + (if delta < 0: count else: 0)
    dest = first + (if delta > 0: count else: 0)
    length = stop - first - count
  if length > 0:
    moveMem(addr vt.text[dest], addr vt.text[src], length * sizeof(Rune))
    moveMem(
      addr vt.styles[dest],
      addr vt.styles[src],
      length * sizeof(CellStyle)
    )
  if delta < 0:
    vt.clear(stop - count, stop)
  else:
    vt.clear(first, first + count)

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

proc put(vt: VideoTerminal, rune: Rune) =
  ## Defers wrapping until a printable character follows the rightmost cell.
  if vt.pendingWrap:
    vt.cursorX = 0
    vt.lineFeed()
  let i = vt.cursorY * vt.width + vt.cursorX
  vt.text[i] = rune
  vt.styles[i] = vt.style
  vt.prevRune = rune
  if vt.cursorX < vt.width - 1:
    inc vt.cursorX
  else:
    vt.pendingWrap = vt.wrap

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

proc saveCursor(vt: VideoTerminal) =
  ## Saves the cursor and rendition independently of the screen contents.
  vt.saved = VideoTerminal(
    cursorX: vt.cursorX,
    cursorY: vt.cursorY,
    style: vt.style,
    pendingWrap: vt.pendingWrap
  )

proc restoreCursor(vt: VideoTerminal) =
  ## Restores the cursor within the possibly resized screen.
  if vt.saved != nil:
    vt.cursorX = min(vt.width - 1, vt.saved.cursorX)
    vt.cursorY = min(vt.height - 1, vt.saved.cursorY)
    vt.style = vt.saved.style
    vt.pendingWrap = vt.saved.pendingWrap and vt.cursorX == vt.width - 1

proc switchScreen(vt: VideoTerminal, enable: bool) =
  ## Exchanges the main buffer with a blank alternate screen.
  if enable == vt.alternateScreen:
    return
  if enable:
    vt.primary = newVideoTerminal(vt.width, vt.height)
  swap(vt.text, vt.primary.text)
  swap(vt.styles, vt.primary.styles)
  swap(vt.history, vt.primary.history)
  swap(vt.historyLimit, vt.primary.historyLimit)
  swap(vt.style, vt.primary.style)
  swap(vt.saved, vt.primary.saved)
  swap(vt.cursorX, vt.primary.cursorX)
  swap(vt.cursorY, vt.primary.cursorY)
  swap(vt.pendingWrap, vt.primary.pendingWrap)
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
    case code
    of 0:
      vt.style = CellStyle()
    of 1, 22:
      vt.style.bold = code == 1
    of 4, 24:
      vt.style.underline = code == 4
    of 7, 27:
      vt.style.reverse = code == 7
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
    of 38, 48:
      var color: TerminalColor
      if i + 2 <= vt.last and vt.params[i + 1] == 5:
        color = indexed(min(vt.params[i + 2], 255))
        i += 2
      elif i + 4 <= vt.last and vt.params[i + 1] == 2:
        color.kind = RgbColor
        for j in i + 2 .. i + 4:
          color.value = color.value shl 8 or min(255, vt.params[j]).uint32
        i += 4
      else:
        break
      if code == 38:
        vt.style.foreground = color
      else:
        vt.style.background = color
    else:
      discard
    inc i

proc setModes(vt: VideoTerminal, enable: bool) =
  ## Applies DEC private modes used by shells and full-screen programs.
  for i in 0 .. vt.last:
    case vt.params[i]
    of 1:
      vt.applicationCursor = enable
    of 7:
      vt.wrap = enable
      vt.pendingWrap = false
    of 25:
      vt.cursorVisible = enable
    of 47, 1047, 1049:
      vt.switchScreen(enable)
    of 2004:
      vt.bracketedPaste = enable
    else:
      discard

proc dispatch(vt: VideoTerminal, code: char, replies: var string) =
  ## Executes a complete control sequence with one-based cursor parameters.
  if vt.private:
    if code in {'h', 'l'}:
      vt.setModes(code == 'h')
    return
  let
    param = vt.params[0]
    count = max(1, param)
    start = vt.cursorY * vt.width
    stop = start + vt.width
    at = start + vt.cursorX
  if code in {'@' .. 'M', 'P', 'S', 'T', 'X', 'Z', '`', 'd', 'f', 'r'}:
    vt.pendingWrap = false
  case code
  of 'A', 'F':
    vt.cursorY = max(0, vt.cursorY - count)
    if code == 'F':
      vt.cursorX = 0
  of 'B', 'E':
    vt.cursorY = min(vt.height - 1, vt.cursorY + count)
    if code == 'E':
      vt.cursorX = 0
  of 'C':
    vt.cursorX = min(vt.width - 1, vt.cursorX + count)
  of 'D':
    vt.cursorX = max(0, vt.cursorX - count)
  of 'G', '`':
    vt.cursorX = min(count, vt.width) - 1
  of 'd':
    vt.cursorY = min(count, vt.height) - 1
  of 'H', 'f':
    vt.cursorY = min(count, vt.height) - 1
    vt.cursorX = clamp(vt.params[1], 1, vt.width) - 1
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
      replies.add("\e[" & $(vt.cursorY + 1) & ";" & $(vt.cursorX + 1) & "R")
  of 'r':
    let bottom =
      if vt.params[1] == 0:
        vt.height
      else:
        vt.params[1]
    if count < bottom and bottom <= vt.height:
      vt.top = count - 1
      vt.bottom = bottom - 1
      vt.cursorX = 0
      vt.cursorY = 0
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
    vt.private = false
  of ']', 'P', '^', '_', 'X':
    vt.state = ControlString
  of '(', ')', '*', '+', '#', '%':
    vt.state = Charset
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
      vt.lineFeedReturns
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
      of Csi:
        case c
        of '0' .. '9':
          let value = vt.params[vt.last] * 10 + ord(c) - ord('0')
          vt.params[vt.last] = min(65535, value)
        of ';':
          if vt.last == vt.params.high:
            vt.state = IgnoreCsi
          else:
            inc vt.last
            vt.params[vt.last] = 0
        of '?':
          vt.private = true
        of '@' .. '~':
          vt.state = Ground
          vt.dispatch(c, result)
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
      if c != Rune(0):
        row.add(c)
      else:
        row.add(' ')
    row.add("║")
    echo row
  echo "╚" & "═".repeat(vt.width) & "╝"
