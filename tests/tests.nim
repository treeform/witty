import
  std/[unicode, unittest],
  ../src/witty

suite "Witty":
  test "store Unicode characters and overwrite from the start of a line":
    let screen = newVideoTerminal(10, 2)
    discard screen.input("hello\rHi")
    discard screen.input("\nλ")
    check screen.text[0 .. 4] == "Hillo".toRunes
    check screen.text[10] == "λ".runeAt(0)
    check (screen.cursorX, screen.cursorY) == (1, 1)

  test "clear the screen with an escape sequence":
    let screen = newVideoTerminal(4, 2)
    discard screen.input("abc\e[2J")
    check screen.text == newSeq[Rune](8)

  test "reply to a terminal identification request":
    let screen = newVideoTerminal(4, 2)
    check screen.input("\e[c") == "\e[?6c"
