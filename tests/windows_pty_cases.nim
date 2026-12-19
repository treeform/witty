import std/[os, strutils, unicode]
import ../src/witty/[ptys, screens]

proc interact(pty: var Pty, screen: VideoTerminal, marker = ""): string =
  for i in 0 ..< 3000:
    let output = pty.read()
    pty.send(screen.input(output))
    if output.len > 0:
      result.setLen(0)
      for y in 0 ..< screen.height:
        for x in 0 ..< screen.width:
          result.add(screen.cell(x, y).rune)
        result.add('\n')
    if pty.closed or (marker.len > 0 and marker in result):
      return
    sleep(5)
  doAssert false, "Timed out waiting for terminal output: " & result

if paramCount() > 0 and paramStr(1) == "--echo-argument":
  echo paramStr(2)
  quit(7)

echo "Testing argument quoting and final output on exit"
block:
  const argument = "two words, a \"quote\" and a trailing slash\\"
  var pty = openPty(80, 24, [getAppFilename(), "--echo-argument", argument])
  defer: pty.close()
  let output = pty.interact(newVideoTerminal(80, 24))
  doAssert argument in output, output.escape & " exit " & $pty.exitCode
  doAssert pty.closed and pty.exitCode == 7

echo "Testing interactive PowerShell, resizing and input bounds"
block:
  var pty = openPty(80, 24)
  defer: pty.close()
  let screen = newVideoTerminal(100, 32)
  discard pty.interact(screen, "PS ")
  pty.resize(100, 32)
  pty.send("Write-Output ([Console]::WindowWidth * [Console]::WindowHeight + 17)\r")
  doAssert "3217" in pty.interact(screen, "3217")
  try:
    pty.send("x".repeat(1024 * 1024 + 1))
    doAssert false
  except PtyError:
    discard
  pty.send("exit 3\r")
  discard pty.interact(screen)
  doAssert pty.closed and pty.exitCode == 3

echo "Testing Command Prompt and explicit close"
block:
  var pty = openPty(80, 24, [getEnv("ComSpec"), "/d", "/q"])
  defer: pty.close()
  let screen = newVideoTerminal(80, 24)
  pty.send("set /a 1234 * 7\r")
  doAssert "8638" in pty.interact(screen, "8638")
  pty.close()
  doAssert pty.closed and pty.read() == ""
