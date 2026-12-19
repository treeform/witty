import
  std/[math, monotimes, os, strutils, times, unicode],
  chroma, silky, vmath,
  ./colors, ptys, scrolls, zooms

from pixie import
  HorizontalAlignment, VerticalAlignment, flipVertical, newImage, parseTtf,
  rect, writeFile
from screens as terminal import
  VideoTerminal, TerminalColor, WittyError, newVideoTerminal, input, resize,
  cell, combining, historyLen, CursorStyle

when defined(macosx):
  import windy/platforms/macos/macdefs
elif defined(windows):
  from windy/platforms/win32/windefs import HICON, ICON_SMALL, ICON_BIG,
    GetModuleHandleW, LoadImageW, MAKEINTRESOURCE, IMAGE_ICON, SendMessageW,
    WM_SETICON, DestroyIcon

func opaque(value: int): ColorRGBX =
  ## Converts a packed RGB value to an opaque desktop color.
  rgbx((value shr 16).uint8, (value shr 8).uint8, value.uint8, 255)

const
  AppName = "Witty"
  OutputBudget = initDuration(milliseconds = 8)
  FontData = staticRead("../../data/JuliaMono-Regular.ttf")
  ToastFontData = staticRead("../../data/Rubik-Regular.ttf")
  Padding = 14.0'f
  Background = opaque(DefaultBackground)
  Foreground = opaque(DefaultForeground)
  CursorColor = rgbx(146, 220, 207, 255)
  ZoomToast = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 40">
      <rect width="48" height="40" rx="20" fill="#050505"/>
    </svg>"""
  Palette = [
    0x242833, 0xe87880, 0x95ce8a, 0xebc77e,
    0x7aa8ef, 0xc598e8, 0x77cecf, 0xd2d7e1,
    0x757e90, 0xff9295, 0xb0e5a0, 0xffda91,
    0x9dc2ff, 0xe4b6ff, 0x9ae9e6, 0xffffff
  ]
  FunctionKeys = [
    terminal.KeyF1, terminal.KeyF2, terminal.KeyF3, terminal.KeyF4,
    terminal.KeyF5, terminal.KeyF6, terminal.KeyF7, terminal.KeyF8,
    terminal.KeyF9, terminal.KeyF10, terminal.KeyF11, terminal.KeyF12
  ]

type
  ConsoleView* = object
    window: Window
    sk: Silky
    size: Vec2
    when defined(windows):
      icons: array[2, HICON]

  Selection = object
    anchor, head: int

proc bounds(selection: Selection): Slice[int] =
  ## Includes the cells between the two ends of a drag in either direction.
  let
    first = min(selection.anchor, selection.head)
    last = max(selection.anchor, selection.head)
  first ..< last

proc selected(vt: VideoTerminal, selection: Selection, offset: int): string =
  ## Copies visible rows without the blank padding at the right edge.
  let area = selection.bounds()
  for i in area:
    if i != area.a and i mod vt.width == 0:
      result.add('\n')
    let
      x = i mod vt.width
      y = i div vt.width - offset
      (rune, style) = vt.cell(x, y)
    if style.span != terminal.WideSpacer:
      result.add(if rune == Rune(0): Rune(' ') else: rune)
      result.add(vt.combining(x, y))
    if (i + 1) mod vt.width == 0 or i == area.b:
      while result.len > 0 and result[^1] == ' ':
        result.setLen(result.len - 1)

proc resolve(color: TerminalColor, fallback: ColorRGBX): ColorRGBX =
  ## Converts ANSI, xterm color cube, grayscale and true color cells.
  var value = color.value.int
  case color.kind
  of terminal.DefaultColor:
    return fallback
  of terminal.IndexedColor:
    if value < 16:
      value = Palette[value]
    elif value < 232:
      const Levels = [0'u8, 95, 135, 175, 215, 255]
      let index = value - 16
      return rgbx(
        Levels[index div 36],
        Levels[index div 6 mod 6],
        Levels[index mod 6],
        255
      )
    else:
      let level = (8 + (value - 232) * 10).uint8
      return rgbx(level, level, level, 255)
  of terminal.RgbColor:
    discard
  opaque(value)

proc key(button: Button, control, shift, application: bool): string =
  ## Encodes physical keys that do not produce printable text.
  if control:
    case button
    of KeyA .. KeyZ:
      return $char(ord(button) - ord(KeyA) + 1)
    of KeySpace, Key2:
      return "\0"
    of KeyLeftBracket:
      return "\e"
    of KeyBackslash:
      return "\x1c"
    of KeyRightBracket:
      return "\x1d"
    of Key6:
      return "\x1e"
    of KeyMinus:
      return "\x1f"
    else:
      discard
  case button
  of KeyEnter, NumpadEnter:
    result = "\r"
  of KeyTab:
    result = if shift: terminal.KeyBackTab else: "\t"
  of KeyEscape:
    result = terminal.KeyEscape
  of KeyBackspace:
    result = terminal.KeyBackspace
  of KeyInsert:
    result = terminal.KeyInsert
  of KeyDelete:
    result = terminal.KeyDelete
  of KeyPageUp:
    result = terminal.KeyPageUp
  of KeyPageDown:
    result = terminal.KeyPageDown
  of KeyF1 .. KeyF12:
    result = FunctionKeys[ord(button) - ord(KeyF1)]
  of KeyUp, KeyDown, KeyRight, KeyLeft, KeyHome, KeyEnd:
    let sequence =
      case button
      of KeyUp: terminal.KeyUp
      of KeyDown: terminal.KeyDown
      of KeyRight: terminal.KeyRight
      of KeyLeft: terminal.KeyLeft
      of KeyHome: terminal.KeyHome
      else: terminal.KeyEnd
    if control or shift:
      result = "\e[1;" & $(1 + ord(shift) + 4 * ord(control)) & sequence[^1]
    elif application:
      result = "\eO" & sequence[^1]
    else:
      result = sequence
  else:
    discard

proc drawUnderline(
  sk: Silky,
  pos, size: Vec2,
  style: terminal.CellStyle,
  foreground: ColorRGBX
) =
  ## Aligns patterned underlines across neighboring cells.
  let
    start = pos + vec2(0, size.y - 2)
    color = style.underlineColor.resolve(foreground)
    line = vec2(size.x, 1)
  case style.underlineKind
  of terminal.SingleUnderline:
    sk.drawRect(start, line, color)
  of terminal.DoubleUnderline:
    sk.drawRect(start - vec2(0, 2), line, color)
    sk.drawRect(start, line, color)
  of terminal.CurlyUnderline:
    const Wave = [0, -1, -1, 0, 1, 1]
    for x in 0 ..< size.x.int:
      let y = Wave[(pos.x.int + x) mod Wave.len]
      sk.drawRect(start + vec2(x.float32, y.float32), vec2(1), color)
  of terminal.DottedUnderline:
    for x in countup(pos.x.int mod 2, size.x.int - 1, 2):
      sk.drawRect(start + vec2(x.float32, 0), vec2(1), color)
  of terminal.DashedUnderline:
    sk.drawRect(start, vec2(floor(size.x * 0.6'f), 1), color)

proc draw(
  sk: Silky,
  vt: VideoTerminal,
  size: Vec2,
  offset: int,
  lag: float32,
  selection: Selection,
  focused, blinkOn: bool
): bool =
  ## Draws the grid and reports whether a blink timer needs to repaint it.
  sk.clearScreen(Background)
  let
    area = selection.bounds()
    rows = lag.int
    dy = round((lag - rows.float32) * size.y * sk.uiScale) / sk.uiScale
    cursorBlinks = focused and vt.cursorStyle in {
      BlinkingBlock, BlinkingUnderline, BlinkingBar
    }
  if dy > 0:
    sk.pushClipRect(rect(0, Padding, sk.rootSize.x, vt.height.float32 * size.y))
  # Include the outgoing row while the next one slides in at the bottom.
  for y in -ord(dy > 0) ..< vt.height:
    let row = y - offset - rows
    # Paint each wide glyph after its spacer's background.
    for x in countdown(vt.width - 1, 0):
      let
        (rune, style) = vt.cell(x, row)
        marks = vt.combining(x, row)
        pos = vec2(Padding, Padding + dy) + vec2(x.float32, y.float32) * size
        atCursor = offset == 0 and vt.cursorVisible and
          x == vt.cursorX and row == vt.cursorY
        blinkCursor = atCursor and cursorBlinks
        cursor = atCursor and (not blinkCursor or blinkOn)
        visible = not style.concealed and (not style.blink or blinkOn)
      if blinkCursor or style.blink:
        result = true
      var
        foreground = style.foreground.resolve(Foreground)
        background = style.background.resolve(Background)
      if style.reverse:
        swap(foreground, background)
      if style.dim:
        foreground = rgbx(
          ((foreground.r.int + background.r.int) div 2).uint8,
          ((foreground.g.int + background.g.int) div 2).uint8,
          ((foreground.b.int + background.b.int) div 2).uint8,
          255
        )
      if y * vt.width + x in area:
        background = rgbx(57, 79, 105, 255)
        foreground = Foreground
      elif cursor and focused and vt.cursorStyle <= SteadyBlock:
        background = CursorColor
        foreground = Background
      if background != Background:
        sk.drawRect(pos, size, background)
      if visible and style.span != terminal.WideSpacer and
        (rune.int > 32 or marks.len > 0):
          var glyph = if rune == Rune(0): " " else: $rune
          glyph.add(marks)
          discard sk.drawText("Default", glyph, pos, foreground, clip = false)
          if style.bold:
            let shifted = pos + vec2(1 / sk.uiScale, 0)
            discard sk.drawText(
              "Default",
              glyph,
              shifted,
              foreground,
              clip = false
            )
      if visible and style.strikeout:
        let middle = pos + vec2(0, floor(size.y / 2))
        sk.drawRect(middle, vec2(size.x, 1), foreground)
      if visible and style.underline:
        sk.drawUnderline(pos, size, style, foreground)
      if cursor:
        if not focused or
          vt.cursorStyle in {BlinkingUnderline, SteadyUnderline}:
            let bottom = pos + vec2(0, size.y - 2)
            sk.drawRect(bottom, vec2(size.x, 1), CursorColor)
        elif vt.cursorStyle in {BlinkingBar, SteadyBar}:
          sk.drawRect(pos, vec2(2, size.y), CursorColor)
  if dy > 0:
    sk.popClipRect()

when defined(macosx):
  objc:
    proc setProcessName(self: NSProcessInfo, x: NSString)
      ## Sets the name AppKit uses when creating the application menu.

proc openConsole*(
  initialColumns, initialRows: int,
  visible = true
): ConsoleView =
  ## Creates the same Silky renderer for interactive and invisible windows.
  when defined(macosx):
    # Windy builds its Quit menu from the process name on the first window.
    autoreleasepool:
      NSProcessInfo.processInfo.setProcessName(@AppName)
  let window = newWindow(
    AppName,
    ivec2(920, 560),
    visible = visible,
    vsync = false
  )
  defer:
    if result.window == nil:
      window.close()
  if not visible and window.visible:
    raise newException(WittyError, "Failed to create an invisible window.")
  let
    scale = max(1.0'f, window.contentScale)
    sources = newAtlasSources(1024, 2)
  window.size = (vec2(920, 560) * scale).ivec2
  window.makeContextCurrent()
  loadExtensions()
  sources.addSvg("toast.9patch", ZoomToast)
  sources.addFont(parseTtf(ToastFontData), "Toast", 17.0'f, dynamic = true)
  sources.addFont(
    parseTtf(FontData),
    "Default",
    16.0'f,
    dynamic = true,
    monospace = true
  )
  let
    sk = newSilky(window, sources, scale)
    font = sk.atlas.fonts["Default"]
    size = vec2(round(font.entries[" "][0].advance), ceil(font.lineHeight))
  if initialColumns > 0 and initialRows > 0:
    let grid = vec2(initialColumns.float32, initialRows.float32)
    window.size = ((grid * size + vec2(2 * Padding)) * scale).ivec2
  result = ConsoleView(window: window, sk: sk, size: size)
  when defined(windows):
    # Use the executable's icon group for the title bar and task switcher.
    for kind, logicalSize in [ICON_SMALL: 16, ICON_BIG: 32]:
      let pixels = round(logicalSize.float32 * scale).int32
      let icon = LoadImageW(GetModuleHandleW(nil), MAKEINTRESOURCE(1),
        IMAGE_ICON, pixels, pixels, 0)
      if icon != 0:
        discard SendMessageW(window.getHWND(), WM_SETICON, kind, icon)
        result.icons[kind] = icon

proc close*(view: ConsoleView) =
  ## Releases the window and its OpenGL context.
  view.window.close()
  when defined(windows):
    for icon in view.icons:
      if icon != 0:
        discard DestroyIcon(icon)

proc drawZoom(sk: Silky, label: string) =
  ## Matches Runway's zoom toast while keeping the terminal font separate.
  let
    size = vec2(sk.getTextSize("Toast", label).x + 40, 40)
    pos = vec2((sk.rootSize.x - size.x) / 2, sk.rootSize.y - size.y - 24)
  sk.pushLayer(PopupsLayer)
  sk.draw9Patch("toast.9patch", 0, 20, 0, 20, pos, size)
  discard sk.drawText(
    "Toast",
    label,
    pos,
    rgbx(255, 255, 255, 255),
    maxWidth = size.x,
    maxHeight = size.y,
    hAlign = CenterAlign,
    vAlign = MiddleAlign
  )
  sk.popLayer()

proc render(
  view: ConsoleView,
  vt: VideoTerminal,
  offset = 0,
  selection = Selection(),
  blinkOn = true,
  zoomLabel = "",
  lag = 0.0'f
): bool =
  ## Flushes a complete Silky frame into the window's back buffer.
  view.sk.beginUi(view.window, view.window.size)
  result = view.sk.draw(
    vt,
    view.size,
    offset,
    lag,
    selection,
    view.window.focused,
    blinkOn
  )
  if zoomLabel.len > 0:
    view.sk.drawZoom(zoomLabel)
  view.sk.endUi()

proc screenshot*(view: ConsoleView, vt: VideoTerminal, path: string) =
  ## Captures only the terminal framebuffer, before any buffer swap.
  view.window.makeContextCurrent()
  discard view.render(vt)
  let
    pixels = view.window.size
    image = newImage(pixels.x, pixels.y)
  glReadBuffer(GL_BACK)
  glReadPixels(
    0,
    0,
    pixels.x,
    pixels.y,
    GL_RGBA,
    GL_UNSIGNED_BYTE,
    addr image.data[0]
  )
  if glGetError() != GL_NO_ERROR:
    raise newException(WittyError, "Could not read the terminal framebuffer.")
  image.flipVertical()
  if path.parentDir.len > 0:
    createDir(path.parentDir)
  image.writeFile(path)

proc hasText(vt: VideoTerminal): bool =
  ## Ignores initialization queries before the program draws its first screen.
  for rune in vt.text:
    if rune.int > 32:
      return true

proc run*(
  command: seq[string] = @[],
  initialColumns = 0,
  initialRows = 0,
  screenshotPath = ""
) =
  ## Runs an interactive terminal or captures the first settled screen.
  let
    hidden = screenshotPath.len > 0
    view = openConsole(initialColumns, initialRows, visible = not hidden)
    window = view.window
    sk = view.sk
    size = view.size
  defer:
    view.close()

  proc dimensions(): tuple[columns, rows: int] =
    ## Fits complete cells within the window in logical pixels.
    let grid = (window.size.vec2 / sk.uiScale - vec2(2 * Padding)) / size
    (max(1, grid.x.int), max(1, grid.y.int))

  let
    (columns, rows) = dimensions()
    vt = newVideoTerminal(
      columns,
      rows,
      historyLimit = 2000,
      lineFeedReturns = false
    )
  var
    pty =
      if command.len > 0:
        openPty(columns, rows, command)
      else:
        openPty(columns, rows)
    selection: Selection
    zoom: Zoom
    lastTitle: string
    motion: ScrollMotion
    visibleLag = 0.0'f
    scroll = 0.0'f
    busy = false
    dirty = true
    blinking = false
    blinkOn = true
    lastBlink = getMonoTime()
  defer:
    pty.close()

  if hidden:
    let deadline = getMonoTime() + initDuration(seconds = 10)
    var lastOutput = deadline
    while true:
      let data = pty.read()
      if data.len > 0:
        pty.send(vt.input(data))
        lastOutput = getMonoTime()
      let
        now = getMonoTime()
        idle = (now - lastOutput).inMilliseconds >= 250
      if pty.closed or (idle and vt.hasText):
        view.screenshot(vt, screenshotPath)
        echo screenshotPath.absolutePath
        return
      if now >= deadline:
        raise newException(WittyError, "Timed out waiting for terminal output.")
      waitEvents(5)

  proc send(data: string) =
    ## Returns to the live prompt when the user types.
    if data.len > 0:
      try:
        pty.send(data)
      except PtyError as error:
        stderr.writeLine(error.msg)
        return
      selection = Selection()
      scroll = 0
      dirty = true

  proc mouseIndex(): int =
    ## Snaps the pointer to the nearest boundary between cells.
    let
      grid = (window.mousePos.vec2 / sk.uiScale - vec2(Padding)) / size
      x = clamp(round(grid.x).int, 0, vt.width)
      y = clamp(grid.y.int, 0, vt.height - 1)
    y * vt.width + x

  proc stopMotion() =
    ## Anchors manual scrolling and selection at the nearest displayed row.
    scroll += round(visibleLag)
    visibleLag = 0
    reset(motion)

  proc control(): bool =
    ## Reports whether either Control key is held.
    window.buttonDown[KeyLeftControl] or window.buttonDown[KeyRightControl]

  proc super(): bool =
    ## Reports whether either Command or Super key is held.
    window.buttonDown[KeyLeftSuper] or window.buttonDown[KeyRightSuper]

  window.runeInputEnabled = true
  window.onFocusChange = proc() =
    ## Resumes text input after Silky releases focus.
    window.runeInputEnabled = window.focused
    dirty = true

  window.onTextInput = proc(text: string) =
    ## Sends committed UTF-8 without duplicating physical control keys.
    if not control() and not super() and text.len > 0 and
      text[0] >= ' ' and text[0] != '\x7f':
        send(text)

  window.onMouseMove = proc() =
    ## Extends the selection while the primary mouse button is held.
    if window.buttonDown[MouseLeft]:
      selection.head = mouseIndex()
      dirty = true

  window.onButtonPress = proc(button: Button) =
    ## Routes shortcuts, including bracketed paste when the shell requests it.
    let
      shift = window.buttonDown[KeyLeftShift] or
        window.buttonDown[KeyRightShift]
      clipboard = super() or (control() and shift)
    if button == MouseLeft:
      stopMotion()
      let index = mouseIndex()
      selection = Selection(anchor: index, head: index)
      dirty = true
    elif button == KeyC and clipboard:
      if selection.head != selection.anchor:
        setClipboardString(vt.selected(selection, scroll.int))
    elif button == KeyV and clipboard:
      let text = getClipboardString().replace("\r\n", "\n").replace('\n', '\r')
      if vt.bracketedPaste:
        send("\e[200~" & text.replace("\e", "") & "\e[201~")
      else:
        send(text)
    elif (control() or super()) and zoom.handleKey(button, shift):
      dirty = true
    elif super():
      if button in {KeyQ, KeyW}:
        window.closeRequested = true
    elif shift and button in {KeyPageUp, KeyPageDown}:
      let page = max(1, vt.height - 1).float32
      stopMotion()
      selection = Selection()
      scroll += (if button == KeyPageUp: page else: -page)
      dirty = true
    elif vt.newLine and button in {KeyEnter, NumpadEnter}:
      send("\r\n")
    else:
      send(key(button, control(), shift, vt.applicationCursor))

  window.onResize = proc() =
    ## Requests a redraw for both window and display scale changes.
    dirty = true

  window.onFrame = proc() =
    ## Pumps the PTY even when the screen has not changed.
    if zoom.expire():
      dirty = true
    if dirty and not window.minimized:
      sk.uiScale = zoom.scale(window.contentScale)
      let (columns, rows) = dimensions()
      if (columns, rows) != (vt.width, vt.height):
        selection = Selection()
        reset(motion)
        visibleLag = 0
        vt.resize(columns, rows)
        pty.resize(columns, rows)
    # A busy PTY can yield as little as one kilobyte per read on macOS.
    let started = getMonoTime()
    busy = false
    while true:
      let data = pty.read()
      if data.len == 0:
        break
      selection = Selection()
      pty.send(vt.input(data))
      let now = getMonoTime()
      if scroll.int == 0 and not window.buttonDown[MouseLeft]:
        motion.advance(vt.scrollChange, vt.historyLen, now)
      dirty = true
      if now - started >= OutputBudget:
        busy = true
        break
    if vt.title != lastTitle:
      lastTitle = vt.title
      window.title =
        if lastTitle.len == 0:
          AppName
        else:
          AppName & " (" & lastTitle & ")"
    if pty.closed:
      window.closeRequested = true
    if window.scrollDelta.y != 0:
      stopMotion()
      selection = Selection()
      scroll += window.scrollDelta.y / 3
      dirty = true
    if blinking and (getMonoTime() - lastBlink).inMilliseconds >= 500:
      lastBlink = getMonoTime()
      blinkOn = not blinkOn
      dirty = true
    if dirty and not window.minimized:
      scroll = clamp(scroll, 0.0'f, vt.historyLen.float32)
      if not blinking:
        blinkOn = true
        lastBlink = getMonoTime()
      visibleLag = motion.lag(getMonoTime())
      blinking = view.render(
        vt,
        scroll.int,
        selection,
        blinkOn,
        zoom.label,
        visibleLag
      )
      window.swapBuffers()
      dirty = visibleLag > 0

  while not window.closeRequested:
    if busy:
      waitEvents(0)
    elif visibleLag > 0:
      waitEvents(8)
    else:
      waitEvents(12)
