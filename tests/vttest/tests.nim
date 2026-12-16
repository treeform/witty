import
  std/[json, monotimes, os, strutils, times, unicode],
  ../../src/witty, ../../src/witty/ptys, ../sources, programs

when defined(screenshots):
  import ../../src/witty/consoles
  from pixie import readImage

const
  Output = Temp / "vttest-results"
  Report = staticRead("report.html")
  Menu = "Enter choice number (0 - 12): "
  Prompt = "Push <RETURN>"

type
  Page = enum
    AlignmentReset, AlignmentSet, AutowrapReset, AutowrapSet, Controls, Zeros

  Screen = array[1 .. Rows, string]

when defined(screenshots):
  proc checkCapture(path: string) =
    ## Rejects a blank framebuffer even when the terminal cell checks pass.
    let image = readImage(path)
    var ink = 0
    for pixel in image.data:
      if pixel.r > 128 and pixel.g > 128 and pixel.b > 128:
        inc ink
    doAssert ink > Columns, "Missing text in " & path

proc waitFor(pty: var Pty, terminal: VideoTerminal, marker: string) =
  ## Feeds the PTY output to Witty until a new prompt or the expected EOF.
  let deadline = getMonoTime() + initDuration(seconds = 10)
  var pending: string
  while getMonoTime() < deadline:
    let data = pty.read()
    if data.len > 0:
      pty.send(terminal.input(data))
      if marker.len > 0:
        pending.add(data)
        if marker in pending:
          return
        if pending.len > marker.len:
          pending = pending[^marker.len .. ^1]
    if pty.closed:
      if marker.len == 0:
        return
      raise newException(WittyError, "vttest exited before " & marker)
    if data.len == 0:
      sleep(2)
  let expected = if marker.len > 0: marker else: "exit"
  raise newException(WittyError, "Timed out waiting for vttest " & expected)

proc snapshot(terminal: VideoTerminal): Screen =
  ## Captures all cells with one-based row numbers for the VT test patterns.
  for row in 1 .. Rows:
    for x in 0 ..< Columns:
      let rune = terminal.cell(x, row - 1).rune
      result[row].add(if rune == Rune(0): Rune(' ') else: rune)
      result[row].add(terminal.combining(x, row - 1))

proc matches(screen: Screen, page: Page): bool =
  ## Checks the visual invariants of one page in the cursor movement menu.
  for line in screen:
    if line.len != Columns:
      return false
  case page
  of AlignmentReset, AlignmentSet:
    # Both DECCOLM settings use the same geometry on a fixed-width terminal.
    for row in 1 .. Rows:
      let line = screen[row]
      case row
      of 1, Rows:
        if line != '*'.repeat(Columns):
          return false
      of 2, Rows - 1:
        if line != "*" & '+'.repeat(Columns - 2) & "*":
          return false
      else:
        if not line.startsWith("*+        ") or not line.endsWith("        +*"):
          return false
        let center = line[10 .. 69]
        case row
        of 9, 16:
          if center != 'E'.repeat(60):
            return false
        of 10, 15:
          if center != "E" & ' '.repeat(58) & "E":
            return false
        of 11 .. 14:
          if not center.startsWith("E ") or not center.endsWith(" E"):
            return false
        else:
          if center != ' '.repeat(60):
            return false
  of AutowrapReset, AutowrapSet:
    # The last eighteen letters remain in the scrolling region.
    for row in 3 .. 20:
      let
        left = chr(ord('I') + row - 3)
        right = chr(ord('i') + row - 3)
      if screen[row] != left & ' '.repeat(Columns - 2) & right:
        return false
    if screen[21] != ' '.repeat(Columns):
      return false
  of Controls:
    for row in 4 .. 7:
      if screen[row] != "A B C D E F G H I".alignLeft(Columns):
        return false
  of Zeros:
    if screen[4] != "This is a correct sentence".alignLeft(Columns):
      return false
  true

proc testVttest() =
  ## Advances only on fresh prompts since vttest discards typeahead.
  let
    command = vttest()
    terminal = newVideoTerminal(Columns, Rows, lineFeedReturns = false)
    pages = newJArray()
  when defined(screenshots):
    let view = openConsole(Columns, Rows, visible = false)
    defer:
      view.close()
  var
    pty = openPty(Columns, Rows, command)
    passed = 0
  defer:
    pty.close()
  createDir(Output)
  pty.waitFor(terminal, Menu)
  pty.send("1\r")
  for page in Page:
    pty.waitFor(terminal, Prompt)
    let
      screen = terminal.snapshot()
      text = screen.join("\n")
      matched = screen.matches(page)
    var image: string
    when defined(screenshots):
      image = $page & ".png"
      view.screenshot(terminal, Output / image)
      checkCapture(Output / image)
    writeFile(Output / ($page & ".txt"), text & "\n")
    pages.add(%*{
      "name": $page, "matched": matched, "text": text, "image": image
    })
    if matched:
      echo "PASS ", page
      inc passed
    else:
      echo "FAIL ", page
    pty.send("\r")
  pty.waitFor(terminal, Menu)
  pty.send("0\r")
  pty.waitFor(terminal, "That's all, folks!")
  pty.waitFor(terminal, "")
  doAssert pty.exitCode == 0, "vttest exit code " & $pty.exitCode
  let data = ($pages).replace("<", "\\u003c")
  writeFile(Output / "report.html", Report.replace("PAGES", data))
  echo passed, "/", Page.high.ord + 1, " vttest cursor movement pages matched"
  echo Output / "report.html"
  doAssert passed == Page.high.ord + 1, "See vttest snapshots in " & Output

testVttest()
