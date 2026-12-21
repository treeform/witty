{.used.}

import ../src/witty/[screens, selections]

block:
  echo "Testing text selections over erased cells and space-padded rows"
  let vt = newVideoTerminal(12, 5)
  discard vt.input("PS>   \r\n\r\n  x  y")
  let all = Selection(anchor: 0, head: 60)
  doAssert all.columns(vt, 0, 0) == 0 .. 2
  doAssert all.columns(vt, 1, 0).len == 0
  doAssert all.columns(vt, 2, 0) == 0 .. 5
  doAssert all.selectedText(vt, 0) == "PS>\n\n  x  y"
  doAssert Selection(anchor: 60, head: 0).selectedText(vt, 0) ==
    all.selectedText(vt, 0)
  doAssert Selection(anchor: 3, head: 23).selectedText(vt, 0) == ""
  doAssert Selection(anchor: 27, head: 29).selectedText(vt, 0) == "  "
  doAssert Selection(anchor: 24, head: 27).selectedText(vt, 0) == "  x"
  doAssert Selection(anchor: 2, head: 2).selectedText(vt, 0) == ""
  var padding = Selection(anchor: 3, head: 22)
  padding.finishDrag(vt, 0)
  doAssert padding == Selection()
  var backwards = Selection(anchor: 11, head: 0)
  backwards.finishDrag(vt, 0)
  discard vt.input("\e[1;4Hnew output")
  doAssert backwards.selectedText(vt, 0) == "PS>"

block:
  echo "Testing wide character boundaries and combining marks"
  let vt = newVideoTerminal(10, 2)
  discard vt.input("a界\u0301b")
  for selection in [Selection(anchor: 1, head: 2), Selection(anchor: 3, head: 2)]:
    doAssert selection.columns(vt, 0, 0) == 1 .. 2
    doAssert selection.selectedText(vt, 0) == "界\u0301"

block:
  echo "Testing a selection through cursor updates, scrolling and history eviction"
  let vt = newVideoTerminal(8, 3, historyLimit = 2)
  discard vt.input("one\r\ntwo\r\nthree")
  var
    selection = Selection(anchor: 8, head: 13)
    offset = 0.0'f
  for bytes in ["\e[?25l", "\e[?25h", "\r\nfour", "\r\nfive", "\r\nsix"]:
    discard vt.input(bytes)
    selection.trackOutput(vt, offset)
    doAssert selection.selectedText(vt, offset.int) == "two"
  discard vt.input("\r\nseven")
  selection.trackOutput(vt, offset)
  doAssert selection.selectedText(vt, offset.int) == ""
  selection = Selection(anchor: 0, head: 3)
  discard vt.input("\e[?1049h")
  selection.trackOutput(vt, offset)
  doAssert selection == Selection()
