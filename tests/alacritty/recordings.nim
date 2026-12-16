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
  Output = Temp / "reference"
  Usage = """nim r tests/alacritty/tests.nim [--fetch-only | checkout]
Fetch and replay the pinned Alacritty reference tests under tmp/alacritty.
Pass --fetch-only to prepare the cache without running the comparisons.
Pass an existing Alacritty checkout to use it without fetching."""

type Cell = (string, int, int, int, int, int)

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
  var text = cell["c"].getStr()
  if text in ["\t", "\0"]:
    text = " "
  if cell["extra"].kind == JObject:
    for mark in cell["extra"]["zerowidth"]:
      text.add(mark.getStr())
  (
    text, color(cell["fg"], "Foreground"), color(cell["bg"], "Background"),
    int("BOLD" in flags), int("UNDERLINE" in flags), int("INVERSE" in flags)
  )

proc compare(folder: string): JsonNode =
  ## Compares the visible grid and verifies that chunks give identical results.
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
  var textErrors = 0
  for y in -full.historyLen ..< height:
    if y >= 0:
      lines.add(newJArray())
    for x in 0 ..< width:
      let (rune, style) = full.cell(x, y)
      doAssert (rune, style) == split.cell(x, y), folder
      if y < 0:
        continue
      # Alacritty stores visible rows from bottom to top before history.
      let
        expected = reference(raw["inner"][height - 1 - y]["inner"][x])
        text = if rune.int in [0, 9]: " " else: $rune
        actual: Cell = (
          text, color(style.foreground), color(style.background),
          style.bold.int, style.underline.int, style.reverse.int
        )
      lines[y].add(%expected[0])
      if expected != actual:
        diff.add(%*[y + 1, x + 1, expected, actual])
        if text != expected[0]:
          inc textErrors
  result = %*{
    "case": folder.lastPathPart, "columns": width, "rows": height,
    "bytes": data.len, "lines": lines, "diff": diff, "text": textErrors
  }

proc replay*(): tuple[text, combined: seq[string]] =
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
  for name in cases:
    let row = compare(tests / "ref" / name)
    rows.add(row)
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
  echo total, "/", total, " whole and bytewise replays agree"
  echo Output / "report.html"
