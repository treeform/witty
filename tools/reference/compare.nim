import
  std/[json, os, osproc, strutils, unicode],
  ../../src/witty

const
  Revision = "3eb15387addf2861e07fbc02c3aa628725199333"
  Report = staticRead("report.html")
  Colors = [
    "Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White",
    "BrightBlack", "BrightRed", "BrightGreen", "BrightYellow", "BrightBlue",
    "BrightMagenta", "BrightCyan", "BrightWhite"
  ]
  Output = "tmp/reference"
  Usage = """Replay the Alacritty reference tests from the Witty checkout.
git init -q tmp/alacritty
git -C tmp/alacritty fetch --depth=1 \
  https://github.com/alacritty/alacritty.git """ & Revision & "\n" & """
git -C tmp/alacritty checkout --detach FETCH_HEAD
nim r -d:release tools/reference/compare.nim
Alternatively, pass the path to a checkout of that revision as an argument."""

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

proc run() =
  ## Replays the pinned catalog and writes a local, self-contained report.
  let
    checkout = if paramCount() > 0: paramStr(1) else: "tmp/alacritty"
    tests = checkout / "alacritty_terminal/tests"
  if checkout == "--help":
    echo Usage
    return
  if paramCount() > 1 or not fileExists(tests / "ref.rs"):
    quit(Usage)
  let revision = execProcess(
    "git",
    args = ["-C", checkout, "rev-parse", "HEAD"],
    options = {poUsePath}
  )
  if strutils.strip(revision) != Revision:
    quit("Expected Alacritty revision " & Revision)
  let
    manifest = readFile(tests / "ref.rs")
    names = manifest.split("ref_tests! {")[1].split('}')[0]
    cases = strutils.splitWhitespace(names)
    rows = newJArray()
  var
    textMatches = 0
    matches = 0
  for name in cases:
    let row = compare(tests / "ref" / name)
    rows.add(row)
    if row["text"].getInt() == 0:
      inc textMatches
    if row["diff"].len == 0:
      inc matches
    else:
      echo name, " differs in ", row["diff"].len, " cells"
  let
    json = $rows
    data = json.replace("<", "\\u003c")
  createDir(Output)
  writeFile(Output / "results.json", json)
  writeFile(Output / "report.html", Report.replace("RECORDINGS", data))
  echo textMatches, "/", cases.len, " text matches"
  echo matches, "/", cases.len, " text and style matches"
  echo Output / "report.html"

run()
