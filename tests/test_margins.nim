{.used.}

import
  std/unicode,
  ../src/witty, rows

block:
  echo "Testing partial scrolling without moving adjacent columns or history"
  let vt = newVideoTerminal(6, 3, historyLimit = 3)
  discard vt.input("012345\r\nAb\e[1mc\u0301\e[0mdeF\r\nGHIJKL")
  discard vt.input("\e[?69h\e[2;5s\e[S")
  doAssert vt.row(0) == "0bcde5"
  doAssert vt.row(1) == "AHIJKF"
  doAssert vt.row(2) == "G    L"
  doAssert vt.cell(2, 0).style.bold and vt.combining(2, 0) == "\u0301"
  doAssert not vt.cell(2, 1).style.bold and vt.combining(2, 1) == ""
  doAssert vt.historyLen == 0
  discard vt.input("\e[T")
  doAssert vt.row(0) == "0    5"
  doAssert vt.row(1) == "AbcdeF"
  doAssert vt.row(2) == "GHIJKL"
  doAssert vt.combining(2, 1) == "\u0301"

block:
  echo "Testing delayed wrap and a combining mark at the right margin"
  let vt = newVideoTerminal(6, 2)
  discard vt.input("a....b\r\nc....d\e[?69h\e[2;5s\e[?6hxy界\u0301z")
  doAssert vt.row(0) == "axy界 b"
  doAssert vt.row(1) == "cz...d"
  doAssert vt.cell(3, 0).style.span == WideCell
  doAssert vt.cell(4, 0).style.span == WideSpacer
  doAssert vt.combining(3, 0) == "\u0301"
  discard vt.input("\e[H\e[@")
  doAssert vt.row(0) == "a xy b"
  doAssert vt.cell(4, 0).style.span == NormalCell
  doAssert vt.combining(3, 0) == "" and vt.combining(4, 0) == ""

block:
  echo "Testing edits inside and outside the horizontal margins"
  let vt = newVideoTerminal(6, 2)
  discard vt.input("abcdef\e[?69h\e[2;5s\e[H\e[99P\e[99@")
  doAssert vt.row(0) == "abcdef"
  discard vt.input("\e[1;3H\e[@")
  doAssert vt.row(0) == "ab cdf"
  discard vt.input("\e[2P")
  doAssert vt.row(0) == "abd  f"
  discard vt.input("\e[?69l\e[H123456")
  doAssert vt.row(0) == "123456"

block:
  echo "Testing margin-relative cursor and checksum reports across resize"
  let vt = newVideoTerminal(6, 4, allowChecksums = true)
  discard vt.input("\e[2;3r\e[?69h\e[3;5s\e[?6hAB")
  doAssert vt.row(1) == "  AB  "
  doAssert vt.input("\e[6n") == "\e[1;3R"
  doAssert vt.input("\e[7;0;1;1;1;2*y") == "\eP7!~0083\e\\"
  vt.resize(4, 2)
  discard vt.input("\e[H12345")
  doAssert vt.row(0) == "1234"
  doAssert vt.row(1) == "5 AB"

block:
  echo "Testing isolation at the left edge of a pane"
  let vt = newVideoTerminal(8, 3)
  discard vt.input("ab\e[?69h\e[3;6s\e[?6h\u0301")
  doAssert vt.combining(1, 0) == ""
  discard vt.input("1234\e[?1049hx")
  doAssert vt.cell(5, 0).rune == Rune('x')
  discard vt.input("\e[?1049ly")
  doAssert vt.row(0) == "ab1234  "
  doAssert vt.row(1) == "  y     "

block:
  echo "Testing movement at the bottom margin and beyond it"
  let vt = newVideoTerminal(8, 6, lineFeedReturns = false)
  discard vt.input("\e[2;4r\e[3;2H\e[99B")
  doAssert vt.input("\e[6n") == "\e[4;2R"
  discard vt.input("\e[5;2H\e[99e")
  doAssert vt.input("\e[6n") == "\e[6;2R"
  discard vt.input("\e[?69h\e[3;6s\e[4;4Hxy\e[4;7H\n")
  doAssert vt.input("\e[6n") == "\e[4;7R"
  doAssert vt.row(3) == "   xy   "
