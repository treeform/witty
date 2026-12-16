import
  std/[json, os, strutils, unicode],
  ../../src/witty, fixtures

const
  Report = staticRead("report.html").replace("REVISION", Revision)
  Colors = [
    "Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White",
    "BrightBlack", "BrightRed", "BrightGreen", "BrightYellow", "BrightBlue",
    "BrightMagenta", "BrightCyan", "BrightWhite"
  ]
  Underlines = [
    "UNDERLINE", "DOUBLE_UNDERLINE", "UNDERCURL", "DOTTED_UNDERLINE",
    "DASHED_UNDERLINE"
  ]
  Output = Temp / "reference"
  Usage = """nim r tests/alacritty/tests.nim [--fetch-only | checkout]
Fetch and replay the pinned Alacritty reference tests under tmp/alacritty.
Pass --fetch-only to prepare the cache without running the comparisons.
Pass an existing Alacritty checkout to use it without fetching."""

type Cell = tuple[
  text: string,
  foreground, background, bold, underline, reverse, underlineColor: int,
  italic, strikeout, span: int
]

proc `%`(value: Cell): JsonNode =
  ## Preserves the order of the fields used by the report.
  result = newJArray()
  for field in fields(value):
    result.add(%field)

proc color(value: JsonNode, role: string): int =
  ## Encodes default, indexed and RGB colors in disjoint numeric ranges.
  if "Named" in value:
    let name = value["Named"].getStr()
    if name == role:
      return -1
    result = Colors.find(name)
    doAssert result >= 0, "Unknown Alacritty color " & name
  elif "Indexed" in value:
    result = value["Indexed"].getInt()
  else:
    let rgb = value["Spec"]
    result = 256 + rgb["r"].getInt() * 65536 +
      rgb["g"].getInt() * 256 + rgb["b"].getInt()

proc color(value: TerminalColor): int =
  ## Applies the same color encoding to the Witty screen.
  case value.kind
  of DefaultColor:
    -1
  of IndexedColor:
    value.value.int
  of RgbColor:
    value.value.int + 256

proc reference(cell: JsonNode): Cell =
  ## Includes combining marks and treats tab placeholders as blank cells.
  let flags = cell["flags"].getStr().split(" | ")
  result.text = cell["c"].getStr()
  if result.text in ["\t", "\0"]:
    result.text = " "
  result.foreground = color(cell["fg"], "Foreground")
  result.background = color(cell["bg"], "Background")
  result.bold = int("BOLD" in flags)
  result.italic = int("ITALIC" in flags)
  result.strikeout = int("STRIKEOUT" in flags)
  result.reverse = int("INVERSE" in flags)
  if "WIDE_CHAR" in flags:
    result.span = 1
  elif "WIDE_CHAR_SPACER" in flags:
    result.span = 2
  for i, flag in Underlines:
    if flag in flags:
      result.underline = i + 1
  result.underlineColor = -1
  if cell["extra"].kind == JObject:
    for mark in cell["extra"]["zerowidth"]:
      result.text.add(mark.getStr())
    let underlineColor = cell["extra"]["underline_color"]
    if underlineColor.kind == JObject:
      result.underlineColor = color(underlineColor, "Foreground")

proc observed(vt: VideoTerminal, x, y: int): Cell =
  ## Converts Witty's glyph and rendition to the same report fields.
  let (rune, style) = vt.cell(x, y)
  result.text = if rune.int in [0, 9]: " " else: $rune
  result.text.add(vt.combining(x, y))
  result.foreground = color(style.foreground)
  result.background = color(style.background)
  result.bold = style.bold.int
  result.italic = style.italic.int
  result.strikeout = style.strikeout.int
  result.reverse = style.reverse.int
  result.span = ord(style.span)
  if style.underline:
    result.underline = ord(style.underlineKind) + 1
  result.underlineColor = color(style.underlineColor)

proc compare(folder: string): JsonNode =
  ## Checks the reference grid, scrollback and equivalence of chunked input.
  let
    size = parseFile(folder / "size.json")
    config = parseFile(folder / "config.json")
    width = size["columns"].getInt()
    height = size["screen_lines"].getInt()
    limit = config["history_size"].getInt()
    data = readFile(folder / "alacritty.recording")
    full = newVideoTerminal(width, height, limit, lineFeedReturns = false)
    split = newVideoTerminal(width, height, limit, lineFeedReturns = false)
    replies = full.input(data)
  var splitReplies: string
  for c in data:
    splitReplies.add(split.input($c))
  doAssert replies == splitReplies, folder
  doAssert full.cursorX == split.cursorX and full.cursorY == split.cursorY
  doAssert full.historyLen == split.historyLen, folder

  let
    grid = parseFile(folder / "grid.json")
    raw = grid["raw"]
    lines = newJArray()
    diff = newJArray()
  doAssert grid["columns"].getInt() == width
  doAssert grid["lines"].getInt() == height
  doAssert raw["zero"].getInt() == 0 and grid["display_offset"].getInt() == 0
  doAssert raw["inner"].len == height + limit
  var textErrors, historyErrors: int
  # The reference grid pads unused history with blank cells.
  for y in -limit ..< height:
    if y >= 0:
      lines.add(newJArray())
    for x in 0 ..< width:
      doAssert full.cell(x, y) == split.cell(x, y), folder
      doAssert full.combining(x, y) == split.combining(x, y), folder
      # Alacritty stores visible rows from bottom to top before history.
      let
        expected = reference(raw["inner"][height - 1 - y]["inner"][x])
        actual = full.observed(x, y)
      if y < 0:
        if expected != actual:
          if historyErrors == 0:
            echo folder.lastPathPart, " scrollback differs at row ", y,
              ", column ", x + 1
          inc historyErrors
        continue
      lines[y].add(%expected.text)
      if expected != actual:
        diff.add(%*[y + 1, x + 1, expected, actual])
        if actual.text != expected.text:
          inc textErrors
  result = %*{
    "case": folder.lastPathPart, "columns": width, "rows": height,
    "bytes": data.len, "lines": lines, "diff": diff, "text": textErrors,
    "history": limit, "historyErrors": historyErrors
  }

proc replay*(): tuple[text, combined, history: seq[string]] =
  ## Writes a comparison report and returns the names of mismatched cases.
  let
    args = commandLineParams()
    fetchOnly = args == @["--fetch-only"]
    folder = if args.len == 1 and not fetchOnly: args[0] else: ""
  if args == @["--help"]:
    echo Usage
    return
  if args.len > 1 or folder.startsWith("-"):
    quit(Usage)
  let tests =
    try:
      fixtures(folder)
    except WittyError as error:
      quit(error.msg)
  if fetchOnly:
    echo "Fixtures ready in ", tests
    return
  let
    manifest = readFile(tests / "ref.rs")
    names = manifest.split("ref_tests! {")[1].split('}')[0]
    cases = strutils.splitWhitespace(names)
    rows = newJArray()
  doAssert cases.len == 45, "Unexpected Alacritty reference catalog"
  var histories = 0
  for name in cases:
    let row = compare(tests / "ref" / name)
    rows.add(row)
    if row["history"].getInt() > 0:
      inc histories
    if row["historyErrors"].getInt() > 0:
      result.history.add(name)
    if row["text"].getInt() > 0:
      result.text.add(name)
    if row["diff"].len > 0:
      result.combined.add(name)
      echo name, " differs in ", row["diff"].len, " cells"
  let
    json = $rows
    data = json.replace("<", "\\u003c")
  createDir(Output)
  writeFile(Output / "results.json", json)
  writeFile(Output / "report.html", Report.replace("RECORDINGS", data))
  let total = cases.len
  echo total - result.text.len, "/", total, " text matches"
  echo total - result.combined.len, "/", total, " text and style matches"
  echo histories - result.history.len, "/", histories, " scrollback matches"
  echo total, "/", total, " whole and bytewise replays agree"
  echo Output / "report.html"
