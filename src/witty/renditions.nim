proc reportBounds(
  vt: VideoTerminal,
  first: int
): tuple[top, left, bottom, right: int] =
  ## Converts one-based report coordinates to a clipped, half-open rectangle.
  let
    row = if vt.origin: vt.top else: 0
    column = if vt.origin: vt.left else: 0
  result.top = row + max(0, vt.params[first] - 1)
  result.left = column + max(0, vt.params[first + 1] - 1)
  result.bottom = if vt.origin: vt.bottom + 1 else: vt.height
  result.right = if vt.origin: vt.right + 1 else: vt.width
  if vt.last >= first + 2:
    result.bottom = min(result.bottom, row + vt.params[first + 2])
  if vt.last >= first + 3:
    result.right = min(result.right, column + vt.params[first + 3])

proc addColor(reply: var string, code: int, color: TerminalColor) =
  ## Uses short ANSI codes for the first 16 foreground and background colors.
  let value = color.value.int
  case color.kind
  of DefaultColor:
    discard
  of IndexedColor:
    if value < 16 and code != 58:
      let
        base = if code == 38: 30 else: 40
        bright = if value >= 8: 60 else: 0
      reply.add(";" & $(base + bright + value mod 8))
    else:
      reply.add(";" & $code & ":5:" & $value)
  of RgbColor:
    reply.add(";" & $code & ":2:")
    for shift in [16, 8, 0]:
      reply.add(":" & $((value shr shift) and 255))

proc addRendition(reply: var string, style: CellStyle) =
  ## Appends the SGR parameters and final byte for a single style.
  reply.add("0")
  if style.bold:
    reply.add(";1")
  if style.dim:
    reply.add(";2")
  if style.italic:
    reply.add(";3")
  if style.underline:
    case style.underlineKind
    of SingleUnderline:
      reply.add(";4")
    of DoubleUnderline:
      reply.add(";21")
    else:
      reply.add(";4:" & $(ord(style.underlineKind) + 1))
  if style.blink:
    reply.add(";5")
  if style.reverse:
    reply.add(";7")
  if style.concealed:
    reply.add(";8")
  if style.strikeout:
    reply.add(";9")
  reply.addColor(38, style.foreground)
  reply.addColor(48, style.background)
  reply.addColor(58, style.underlineColor)
  reply.add('m')

proc reportRendition(vt: VideoTerminal, replies: var string) =
  ## Reports only attributes shared by every cell in the requested rectangle.
  if vt.last > 3:
    return
  let (top, left, bottom, right) = vt.reportBounds(0)
  if top >= bottom or left >= right:
    return
  var common = vt.styles[top * vt.width + left]
  for y in top ..< bottom:
    for x in left ..< right:
      let style = vt.styles[y * vt.width + x]
      common.bold = common.bold and style.bold
      common.dim = common.dim and style.dim
      common.italic = common.italic and style.italic
      common.blink = common.blink and style.blink
      common.reverse = common.reverse and style.reverse
      common.concealed = common.concealed and style.concealed
      common.strikeout = common.strikeout and style.strikeout
      if not style.underline or common.underlineKind != style.underlineKind:
        common.underline = false
      if common.foreground != style.foreground:
        common.foreground = TerminalColor()
      if common.background != style.background:
        common.background = TerminalColor()
      if common.underlineColor != style.underlineColor:
        common.underlineColor = TerminalColor()
  replies.add("\e[")
  replies.addRendition(common)
