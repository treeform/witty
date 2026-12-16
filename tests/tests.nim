import
  std/[strutils, unicode],
  ../src/witty

proc row(vt: VideoTerminal, y: int): string =
  ## Reads one screen row with spaces for empty cells.
  for x in 0 ..< vt.width:
    let rune = vt.text[y * vt.width + x]
    if rune == Rune(0):
      result.add ' '
    else:
      result.add rune

block:
  echo "Testing Unicode text and carriage returns"
  let screen = newVideoTerminal(10, 2)
  discard screen.input("hello\rHi")
  discard screen.input("\nλ")
  doAssert screen.text[0 .. 4] == "Hillo".toRunes
  doAssert screen.text[10] == "λ".runeAt(0)
  doAssert (screen.cursorX, screen.cursorY) == (1, 1)

block:
  echo "Testing erasure and terminal identification"
  let screen = newVideoTerminal(4, 2)
  discard screen.input("abc\e[2J")
  doAssert screen.text == newSeq[Rune](8)
  doAssert screen.input("\e[c") == "\e[?6c"

block:
  echo "Testing independent PTY line feeds and carriage returns"
  let screen = newVideoTerminal(5, 2, lineFeedReturns = false)
  for prefix in ["", "\ec", "\e[?1049h", "\e[?1049l\e[H"]:
    discard screen.input(prefix & "ab\nc")
    doAssert screen.row(1) == "  c  "

block:
  echo "Testing byte-at-a-time UTF-8, titles and cursor reports"
  let vt = newVideoTerminal(6, 2)
  var replies: string
  for c in "é\e]0;title\x07\e[2;3Hλ\e]2;title\e\\\e[6n!\e[6n":
    replies.add vt.input($c)
  doAssert replies == "\e[2;4R\e[2;5R"
  doAssert vt.row(0) == "é     "
  doAssert vt.row(1) == "  λ!  "
  doAssert not vt.bell

block:
  echo "Testing delayed wrap and scrolling"
  let vt = newVideoTerminal(3, 2)
  discard vt.input("one\r\ntwo")
  doAssert vt.row(0) == "one"
  doAssert vt.row(1) == "two"
  discard vt.input("x")
  doAssert vt.row(0) == "two"
  doAssert vt.row(1) == "x  "
  discard vt.input("\r\ny")
  doAssert vt.row(0) == "x  "
  doAssert vt.row(1) == "y  "

block:
  echo "Testing cursor restoration without undoing writes"
  let vt = newVideoTerminal(4, 2)
  discard vt.input("a\e7\e[2;2Hb\e8c")
  doAssert vt.row(0) == "ac  "
  doAssert vt.row(1) == " b  "

block:
  echo "Testing insert, delete and erase"
  let vt = newVideoTerminal(8, 2)
  discard vt.input("abcde\e[3G\e[2@XY\e[P")
  doAssert vt.row(0) == "abXYde  "
  discard vt.input("\e[X")
  doAssert vt.row(0) == "abXY e  "
  doAssert vt.cursorX == 4
  discard vt.input("!\e[1K")
  doAssert vt.row(0) == "        "

block:
  echo "Testing private modes and alternate screen"
  let vt = newVideoTerminal(6, 2)
  discard vt.input("sh\e[?1049h\e[?25l\e[?1h\e[?2004h")
  doAssert vt.alternateScreen and not vt.cursorVisible
  doAssert vt.applicationCursor and vt.bracketedPaste
  doAssert vt.row(0) == "      "
  discard vt.input("edit\e[?2004l\e[?1l\e[?25h\e[?1049l$")
  doAssert not vt.alternateScreen and vt.cursorVisible
  doAssert not vt.applicationCursor and not vt.bracketedPaste
  doAssert vt.row(0) == "sh$   "

block:
  echo "Testing resize, oversized parameters and cursor bounds"
  let vt = newVideoTerminal(4, 2)
  discard vt.input("ab\r\ncd")
  vt.resize(6, 3)
  doAssert vt.row(0) == "ab    "
  doAssert vt.row(1) == "cd    "
  vt.resize(1, 1)
  doAssert vt.text.len == 1
  doAssert vt.cursorX == 0 and vt.cursorY == 0
  discard vt.input("\e[" & repeat('9', 200) & "B\e[1$2X\e[;H\e[A\e[D\t!")
  doAssert vt.row(0) == "!"
  doAssert vt.cursorX == 0 and vt.cursorY == 0

block:
  echo "Testing colors and moving styled cells"
  let vt = newVideoTerminal(5, 2)
  discard vt.input("\e[1;4;7;38;5;201;48;2;16;128;240mabc\e[0m!\r\e[P")
  let style = vt.cell(0, 0).style
  doAssert vt.row(0) == "bc!  "
  doAssert style.bold and style.underline and style.reverse
  doAssert style.foreground == TerminalColor(kind: IndexedColor, value: 201)
  doAssert style.background == TerminalColor(kind: RgbColor, value: 0x1080f0)
  doAssert vt.cell(2, 0).style == CellStyle()
  doAssert vt.colors[0] == 201

block:
  echo "Testing bounded scrollback across screen changes"
  let vt = newVideoTerminal(3, 2, historyLimit = 2)
  discard vt.input("a\r\nb\r\nc\r\nd\r\ne")
  doAssert vt.historyLen == 2
  doAssert vt.cell(0, -2).rune == Rune('b')
  discard vt.input("\e[?1049h")
  vt.resize(6, 1)
  discard vt.input("temp\r\nrows")
  doAssert vt.historyLen == 0
  discard vt.input("\e[?1049l")
  doAssert vt.row(0) == "e     "
  doAssert vt.cell(0, -1).rune == Rune('d')
  doAssert vt.cell(4, -1).rune == Rune(0)
  discard vt.input("\e[3J")
  doAssert vt.historyLen == 0

block:
  echo "Testing scroll margins, interrupted controls and invalid text"
  let vt = newVideoTerminal(4, 4, historyLimit = 3)
  discard vt.input("head\r\na\r\nb\r\nfoot\e[2;3r\e[3;1H\nc")
  doAssert vt.row(0) == "head" and vt.row(3) == "foot"
  doAssert vt.row(1) == "b   " and vt.row(2) == "c   "
  doAssert vt.historyLen == 0
  discard vt.input("\e]0;incomplete\ecok\xc2!\a")
  doAssert vt.row(0) == "ok�!"
  doAssert vt.bell and vt.cursorVisable
  discard vt.input("\e[" & "1;".repeat(100) & "m\r#")
  doAssert vt.row(0) == "#k�!"

block:
  echo "Testing invalid dimensions"
  for width in [0, -1, high(int)]:
    try:
      discard newVideoTerminal(width, 1)
      doAssert false
    except WittyError:
      discard
