import
  std/[strutils, unicode],
  ../src/witty,
  rows, test_colors, test_margins, test_renditions, test_scrolls, test_selections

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
  echo "Testing screen reports and opt-in checksum replies"
  let
    normal = newVideoTerminal(80, 25)
    vt = newVideoTerminal(6, 4, allowChecksums = true)
    query = "\e[17;0;1;1;1;3*y"
  doAssert normal.input("A " & query & "\e[18t") == "\e[8;25;80t"
  doAssert normal.input("\ec" & query) == ""
  discard vt.input("A ")
  var replies: string
  for c in query:
    replies.add(vt.input($c))
  doAssert replies == "\eP17!~0061\e\\"
  doAssert vt.input("\e[3;0;1;3;1;3*y") == "\eP3!~0000\e\\"
  doAssert vt.input("\e[1;2;1;1;1;3*y\e[1*y") == ""
  doAssert vt.input("\e[2;3r\e[?6hB\e[6n") == "\e[1;2R"
  doAssert vt.input(query) == "\eP17!~0042\e\\"
  doAssert vt.input("\ec" & query) == "\eP17!~0000\e\\"
  vt.resize(8, 5)
  doAssert vt.input("\e[18t") == "\e[8;5;8t"

block:
  echo "Testing soft reset without losing screen contents"
  let vt = newVideoTerminal(5, 4)
  discard vt.input("abcd\e[2;3r\e[?6h\e[?25l\e[?1h\e[4h\e[1m\e7\e[!p")
  doAssert vt.cursorVisible and not vt.applicationCursor
  doAssert vt.input("\e[6n") == "\e[2;1R"
  discard vt.input("\e8x")
  doAssert vt.row(0) == "xbcd " and vt.cell(0, 0).style == CellStyle()
  discard vt.input("\e[H!")
  doAssert vt.row(0) == "!bcd "

block:
  echo "Testing independent PTY line feeds and carriage returns"
  let screen = newVideoTerminal(5, 2, lineFeedReturns = false)
  for prefix in ["", "\ec", "\e[?1049h", "\e[?1049l"]:
    discard screen.input(prefix & "\e[Hab\nc")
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
  doAssert vt.title == "title"
  doAssert not vt.bell

block:
  echo "Testing terminal window titles"
  let vt = newVideoTerminal(8, 2)
  doAssert vt.title == ""
  doAssert vt.input("\e]0;Aurora\a") == ""
  for c in "\e]2;Orbit; 月 🌙\e":
    doAssert vt.input($c) == ""
    doAssert vt.title == "Aurora"
  doAssert vt.input("\\") == ""
  doAssert vt.title == "Orbit; 月 🌙"
  doAssert vt.input("\e]1;Icon only\a\e]52;c;ignored\a\e[21t") == ""
  doAssert vt.title == "Orbit; 月 🌙"
  doAssert vt.input("\e]2;cancelled\x18\e]0;partial\x1a") == ""
  doAssert vt.title == "Orbit; 月 🌙"
  doAssert vt.input("\e];  a\0b\r\nc\u202ed  \a") == ""
  doAssert vt.title == "abcd"
  doAssert vt.input("\e]2;\xff\a") == ""
  doAssert vt.title == "abcd"
  doAssert vt.input("\e]0;" & "x".repeat(1025) & "\a") == ""
  doAssert vt.title == "abcd"
  doAssert vt.input("\e]2;\e\\") == ""
  doAssert vt.title == ""
  doAssert (vt.cursorX, vt.cursorY) == (0, 0) and not vt.bell
  discard vt.input("\e]2;test\a\ec")
  doAssert vt.title == ""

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
  doAssert vt.saved.cell(0, 0).rune == Rune(0)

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
  echo "Testing DEC graphics and independent saved cursors"
  let vt = newVideoTerminal(4, 3)
  discard vt.input("\e)0\x0elqk_\x0f\r\nq")
  doAssert vt.row(0) == "┌─┐ " and vt.row(1) == "q   "
  discard vt.input("\ecab\e(0\e[?1049hxq\e7")
  doAssert vt.row(0) == "  │─"
  discard vt.input("\e[?1049l\e(B\e[H\e[?1049h!\e8x")
  doAssert vt.row(0) == "!   " and vt.row(1) == "│   "
  discard vt.input("\e[?1049l\e8x")
  doAssert vt.row(0) == "xb  "

block:
  echo "Testing alignment and DEC column mode resets"
  let vt = newVideoTerminal(3, 3)
  discard vt.input("\e[1m\e[2;2H\e#8")
  for y in 0 ..< vt.height:
    doAssert vt.row(y) == "EEE"
  doAssert vt.cell(1, 1).style == CellStyle()
  discard vt.input("a")
  doAssert vt.row(1) == "EaE" and vt.cell(1, 1).style.bold
  discard vt.input("\e[2;3r\e[?6h\e[?3h!")
  doAssert vt.row(0) == "!  " and vt.row(1) == "   "
  discard vt.input("\e[?3l")
  doAssert vt.row(0) == "   " and vt.cursorX == 0

block:
  echo "Testing origin mode and vertical cursor bounds"
  let vt = newVideoTerminal(4, 5)
  discard vt.input("\e[2;4r\e[?6ha\e[2;2Hb\e[100dc\e[100Ad")
  doAssert vt.row(1) == "a  d" and vt.row(2) == " b  "
  doAssert vt.row(3) == "  c "
  discard vt.input("\e[3;4re\e[?6l\e[Hf")
  doAssert vt.row(2) == "eb  " and vt.row(0) == "f   "

block:
  echo "Testing insert mode and line erasure after the last column"
  let vt = newVideoTerminal(4, 2)
  discard vt.input("abcd\r\e[4hX\e[4lY")
  doAssert vt.row(0) == "XYbc"
  for mode in ["", "0", "1", "2"]:
    discard vt.input("\e[Habcd\e[" & mode & "K!")
    doAssert vt.row(0) == (if mode in ["", "0"]: "abcd" else: "    ")
    doAssert vt.row(1) == "!   " and vt.cursorY == 1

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
  echo "Testing wide characters, marks and delayed wrap"
  let vt = newVideoTerminal(4, 2, historyLimit = 2)
  for c in "a\u0301 界\u0308\u0301":
    discard vt.input($c)
  doAssert vt.cursorX == 3 and vt.cursorY == 0
  doAssert vt.combining(0, 0) == "\u0301"
  doAssert vt.cell(2, 0).style.span == WideCell
  doAssert vt.cell(3, 0).style.span == WideSpacer
  doAssert vt.combining(2, 0) == "\u0308\u0301"
  discard vt.input("x\e[?1049h")
  doAssert vt.combining(0, 0) == ""
  discard vt.input("\e[?1049l\r\n")
  doAssert vt.cell(0, 0).rune == Rune('x')
  doAssert vt.combining(2, -1) == "\u0308\u0301"
  vt.resize(3, 2)
  doAssert vt.cell(2, -1).rune == Rune(0) and vt.combining(2, -1) == ""
  discard vt.input("\e[Hxy🦀")
  doAssert vt.cell(0, 1).rune == "🦀".runeAt(0)
  doAssert vt.cell(1, 1).style.span == WideSpacer
  vt.resize(1, 2)
  doAssert vt.cell(0, 1).style.span == NormalCell
  discard vt.input("界")
  doAssert vt.cell(0, 1).rune == Rune(0xfffd)

block:
  echo "Testing marks at the right margin with autowrap disabled"
  let vt = newVideoTerminal(3, 2)
  discard vt.input("abc\e7\e[?7l\e8X\u0301")
  doAssert vt.row(0) == "abX" and vt.cursorY == 0
  doAssert vt.combining(2, 0) == "\u0301"
  discard vt.input("y")
  doAssert vt.row(0) == "aby" and vt.combining(2, 0) == ""

block:
  echo "Testing edits through wide cells and combining marks"
  let vt = newVideoTerminal(6, 2)
  discard vt.input("a\u0301界b\u0302\r\e[4h字\e[4l")
  doAssert vt.combining(2, 0) == "\u0301" and vt.combining(5, 0) == "\u0302"
  discard vt.input("\r\e[2P")
  doAssert vt.combining(0, 0) == "\u0301" and vt.combining(3, 0) == "\u0302"
  discard vt.input("\e[3G!")
  doAssert vt.row(0) == "a !b  "
  discard vt.input("\r界\u0301\e[2G\e[X")
  doAssert vt.row(0) == "  !b  " and vt.combining(0, 0) == ""
  discard vt.input("\e#8")
  doAssert vt.combining(3, 0) == ""

block:
  echo "Testing colon colors and underline variants"
  let vt = newVideoTerminal(10, 2)
  discard vt.input("\e[3;9;38:2::17:34:51;48:5:25;4:3;58;2;12;34;56ma")
  let style = vt.cell(0, 0).style
  doAssert style.italic and style.strikeout
  doAssert style.foreground == TerminalColor(kind: RgbColor, value: 0x112233)
  doAssert style.background == TerminalColor(kind: IndexedColor, value: 25)
  doAssert style.underline and style.underlineKind == CurlyUnderline
  doAssert style.underlineColor ==
    TerminalColor(kind: RgbColor, value: 0x0c2238)
  discard vt.input("\e[23;29;39;49;59;4:0mb")
  doAssert vt.cell(1, 0).style == CellStyle()
  for kind in UnderlineKind:
    discard vt.input("\e[4:" & $(ord(kind) + 1) & ";58:5:42mu")
    let line = vt.cell(2 + ord(kind), 0).style
    doAssert line.underline and line.underlineKind == kind
    doAssert line.underlineColor == TerminalColor(kind: IndexedColor, value: 42)
  discard vt.input("\e[0;38;2;0;255;0;1mc\e[0;38:2:5;4md")
  doAssert vt.cell(7, 0).style.foreground.value == 0x00ff00
  doAssert vt.cell(7, 0).style.bold
  doAssert vt.cell(8, 0).style == CellStyle(underline: true)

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

block:
  echo "Testing bounded terminal queries and ignored window operations"
  let vt = newVideoTerminal(8, 4, lineFeedReturns = false)
  var reply: string
  for c in "\e]10;?\e\\\e]11;?\a\e[?7$p\e[20h\e[20$p\e[?9999$p":
    reply.add(vt.input($c))
  doAssert reply == "\e]10;rgb:dede/e2e2/ebeb\e\\" &
    "\e]11;rgb:1515/1818/1f1f\a\e[?7;1$y\e[20;1$y\e[?9999;0$y"
  doAssert vt.newLine and not vt.bell
  doAssert vt.input("a\vb\fc\nd") == ""
  doAssert vt.row(1) == "b       " and vt.row(3) == "d       "
  doAssert vt.input("\e]10;?;?" & "x".repeat(1024) & "\a") == ""
  doAssert vt.input("\e]10;?\x18\e]52;?\a\e]11;#fff\a") == ""
  doAssert vt.input("\e[8;10;90t\e[3;5;5t\e[21t\e[18t") == "\e[8;4;8t"
  doAssert vt.input("\e[?2004h\e[?2004$p") == "\e[?2004;1$y"
  doAssert vt.input("\e[!p\e[?2004$p") == "\e[?2004;2$y"
  doAssert not vt.newLine

block:
  echo "Testing cursor styles and current settings"
  let vt = newVideoTerminal(8, 4)
  discard vt.input("\e[5 q\e[2;4r\e[?69h\e[2;5s\e[1;3m")
  doAssert vt.cursorStyle == BlinkingBar
  doAssert vt.input("\eP$q q\e\\\eP$qm\e\\") ==
    "\eP1$r5 q\e\\\eP1$r0;1;3m\e\\"
  doAssert vt.input("\eP$qr\e\\\eP$qs\e\\") == "\eP1$r2;4r\e\\\eP1$r2;5s\e\\"
  doAssert vt.input("\eP$qz\e\\") == "\eP0$r\e\\"
  discard vt.input("\e[!p")
  doAssert vt.cursorStyle == DefaultCursor

block:
  echo "Testing a saved primary cursor through alternate screen resizes"
  let vt = newVideoTerminal(6, 5)
  discard vt.input("\e[5;1Hsh\e[?1049hedit")
  vt.resize(6, 2)
  vt.resize(6, 5)
  discard vt.input("\e[?1049l$")
  doAssert vt.row(1) == "sh$   "
  discard vt.input("\e[?47h\e[Htemp\e[?47l")
  doAssert vt.row(0) == "      "
  discard vt.input("\e[?47h")
  doAssert vt.row(0) == "temp  "
  discard vt.input("\e[?1047l\e[?47h")
  doAssert vt.row(0) == "      "
