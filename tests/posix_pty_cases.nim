import
  std/[os, strutils],
  ../src/witty/ptys

proc readUntil(pty: var Pty, marker: string): string =
  ## Polls for a marker or shell exit with a bounded number of attempts.
  for i in 0 ..< 1000:
    result.add(pty.read())
    if pty.closed or (marker.len > 0 and marker in result):
      return
    sleep(5)
  doAssert false, "Timed out waiting for the shell. Output: " & result

putEnv("SHELL", "/bin/sh")

echo "Testing program arguments and exit status"
block:
  let command = ["/bin/sh", "-c", "echo \"$1\"; exit 7", "sh", "a b;$TERM"]
  var pty = openPty(80, 24, command)
  defer:
    pty.close()
  doAssert pty.exitCode == -1
  doAssert "a b;$TERM" in pty.readUntil("")
  doAssert pty.closed and pty.exitCode == 7

echo "Testing interactive shell, environment and resizing"
block:
  var pty = openPty(91, 27)
  defer:
    pty.close()
  pty.send("test -t 0 && test -t 1 && echo $TERM && stty size\r")
  let startup = pty.readUntil("27 91")
  doAssert "xterm-256color" in startup
  doAssert "27 91" in startup
  pty.resize(104, 35)
  pty.send("stty size; exit\r")
  doAssert "35 104" in pty.readUntil("")
  doAssert pty.closed
  doAssert pty.read() == ""

echo "Testing Ctrl-C on the foreground job"
block:
  var pty = openPty(80, 24)
  defer:
    pty.close()
  pty.send("sh -c 'echo $TERM; exec sleep 30'\r")
  doAssert "xterm-256color" in pty.readUntil("xterm-256color")
  pty.send("\x03")
  discard pty.read()
  pty.send("echo $COLORTERM; exit\r")
  doAssert "truecolor" in pty.readUntil("")

echo "Testing partial writes and input bounds"
block:
  var pty = openPty(80, 24)
  defer:
    pty.close()
  try:
    pty.send("x".repeat(1024 * 1024 + 1))
    doAssert false
  except PtyError:
    discard
  pty.send("stty raw -echo; echo $TERM; head -c 65536 | wc -c; exit\r")
  doAssert "xterm-256color" in pty.readUntil("xterm-256color")
  pty.send("x".repeat(65536))
  doAssert "65536" in pty.readUntil("")
  doAssert pty.closed

echo "Testing manual hangup"
block:
  var pty = openPty(80, 24)
  pty.close()
  doAssert pty.closed
  pty.close()
