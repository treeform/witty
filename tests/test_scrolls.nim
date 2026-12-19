{.used.}

import
  std/[monotimes, strutils, times, unicode],
  ../src/witty, ../src/witty/scrolls

block:
  echo "Testing full-screen output after history fills"
  let vt = newVideoTerminal(4, 2, historyLimit = 2)
  discard vt.input("abcd\nefgh")
  doAssert vt.scrollChange.rows == 0
  discard vt.input("i")
  doAssert vt.scrollChange.rows == 1
  doAssert vt.cell(0, -1).rune == Rune('a')
  discard vt.input("\nj\nk\nl")
  doAssert vt.historyLen == 2
  doAssert vt.scrollChange.rows == 3
  doAssert vt.cell(0, -2).rune == Rune('i')
  discard vt.input("\e[2S")
  doAssert vt.scrollChange.rows == 2
  discard vt.input("\r")
  doAssert vt.scrollChange == ScrollChange()

block:
  echo "Testing replacement screens and scrolling regions"
  let vt = newVideoTerminal(8, 4, historyLimit = 4)
  for code in [
    "\e[2J", "\e[3J", "\e[?1049h\n\n\n\n\e[?1049l", "\ec", "\e[T", "\e#8"
  ]:
    discard vt.input("\e[S" & code)
    doAssert vt.scrollChange == ScrollChange(reset: true), code
  discard vt.input("\e[2;3r\e[S")
  doAssert vt.scrollChange.rows == 0
  discard vt.input("\e[r\e[?69h\e[2;5s\e[S")
  doAssert vt.scrollChange.rows == 0
  discard vt.input("\e[?69l\e[2J\e[4H\n")
  doAssert vt.scrollChange == ScrollChange(rows: 1, reset: true)
  vt.resize(8, 2)
  doAssert vt.scrollChange == ScrollChange(reset: true)

block:
  echo "Testing burst scrolling against byte-at-a-time input"
  for lineFeedReturns in [false, true]:
    let
      batch = newVideoTerminal(6, 4, 7, lineFeedReturns)
      single = newVideoTerminal(6, 4, 7, lineFeedReturns)
    for data in [
      "界\u0301\r\n\e[44m012345\r\nabc\r\nend",
      "\r\n123456\r\n\r\n12\r\n1234567\r\na\r\n\e[0m",
      "\n1\n2\n3\n4\n5\n6\n7\n8\n9\n",
      "\r\n1\r\n2\r\n\e[1m3\r\n4\r\n界\r\n5\r\n\e[6n"
    ]:
      var
        replies: string
        rows = 0
      for c in data:
        replies.add(single.input($c))
        rows += single.scrollChange.rows
      doAssert batch.input(data) == replies
      doAssert batch.scrollChange.rows == rows
      doAssert batch.historyLen == single.historyLen
      doAssert batch.cursorX == single.cursorX
      doAssert batch.cursorY == single.cursorY
      for y in -batch.historyLen ..< batch.height:
        for x in 0 ..< batch.width:
          doAssert batch.cell(x, y) == single.cell(x, y)
          doAssert batch.combining(x, y) == single.combining(x, y)

block:
  echo "Testing a fixed scroll duration for one, ten and 100,000 lines"
  let
    start = getMonoTime()
    duration = initDuration(milliseconds = WittyScrollMs)
  for count in [1, 10, 100_000]:
    let vt = newVideoTerminal(4, 2, historyLimit = 2000)
    var motion: ScrollMotion
    discard vt.input("\e[2H" & "\n".repeat(count))
    doAssert vt.scrollChange.rows == count
    motion.advance(vt.scrollChange, vt.historyLen, start)
    when WittyScrollMs > 0:
      let rows = min(count, 2000).float32
      doAssert motion.lag(start) == rows
      doAssert motion.lag(start + duration div 2) == rows / 4
    else:
      doAssert motion.lag(start) == 0
    doAssert motion.lag(start + duration) == 0

when WittyScrollMs > 0:
  block:
    echo "Testing a single scroll deadline across multiple reads"
    let
      start = getMonoTime()
      duration = initDuration(milliseconds = WittyScrollMs)
      midway = start + duration div 2
    var motion: ScrollMotion
    motion.advance(ScrollChange(rows: 4), 4, start)
    doAssert motion.lag(midway) == 1
    motion.advance(ScrollChange(rows: 9), 13, midway)
    doAssert motion.lag(midway) == 10
    doAssert motion.lag(start + duration) == 0
    motion.advance(ScrollChange(rows: 1), 14, start + duration)
    doAssert motion.lag(start + duration) == 1
    motion.advance(ScrollChange(reset: true), 14, start + duration)
    doAssert motion.lag(start + duration) == 0
