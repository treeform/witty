import
  std/[monotimes, os, strutils, times],
  ../../src/witty, ../../src/witty/ptys, ../sources, profiles, reports

const
  Repository = "https://github.com/ThomasDickey/esctest2.git"
  Revision = "82893b9fcf97cedc5c856d70dc2fbfde8a3bc6bb"
  Output = Temp / "esctest2-results"
  Columns = 80
  Rows = 25
  Usage = """nim r -d:release tests/esctest2/tests.nim [options]
Run the pinned esctest2 suite in a headless Witty terminal.
By default only Witty's core terminal tests run.
Pass --full for every upstream test, including window operations.
Pass --include=regex to select any tests by their upstream names.
Pass --strict to fail even on known differences in the core profile.
Pass --report-only to report test failures without exiting with an error.
Pass --fetch-only to download the tests without running them."""

proc runSuite(source, pattern, log: string) =
  ## Runs upstream Python on a PTY and forwards Witty's responses verbatim.
  let
    python = findExe("python3")
    script = source / "esctest" / "esctest.py"
    terminal = newVideoTerminal(
      Columns,
      Rows,
      lineFeedReturns = false,
      allowChecksums = true
    )
  if python.len == 0:
    raise newException(WittyError, "esctest2 requires Python 3.")
  let
    command = [
      python, "-B", "-s", script, "--expected-terminal=xterm",
      "--xterm-checksum=279", "--max-vt-level=5", "--timeout=0.1",
      "--no-print-logs", "--logfile=" & log, "--include=" & pattern
    ]
    deadline = getMonoTime() + initDuration(minutes = 5)
  var pty = openPty(Columns, Rows, command)
  defer:
    pty.close()
  while not pty.closed:
    if getMonoTime() >= deadline:
      raise newException(WittyError, "esctest2 timed out. See " & log)
    let data = pty.read()
    if data.len > 0:
      pty.send(terminal.input(data))
    else:
      sleep(1)
  if pty.exitCode != 0:
    raise newException(WittyError, "esctest2 exited " & $pty.exitCode)

proc testEsctest() =
  ## Selects the pinned suite or a subset by its upstream test names.
  let args = commandLineParams()
  var
    pattern = Core
    selected = false
    strict = false
    reportOnly = false
  if args == @["--help"]:
    echo Usage
    return
  for arg in args:
    if not selected and arg == "--full":
      pattern = ".*"
      selected = true
    elif not selected and arg.startsWith("--include=") and
      arg.len > "--include=".len:
        pattern = arg["--include=".len .. ^1]
        selected = true
    elif arg == "--strict" and not reportOnly:
      strict = true
    elif arg == "--report-only" and not strict:
      reportOnly = true
    elif args != @["--fetch-only"]:
      quit(Usage)
  let source = checkout("esctest2", Repository, Revision)
  if args == @["--fetch-only"]:
    echo "esctest2 sources ready in ", source
    return
  let
    folder =
      case pattern
      of Core: Output
      of ".*": Output / "full"
      else: Output / "filtered"
    log = folder / "esctest.log"
  createDir(folder)
  for name in ["esctest.log", "report.html", "results.json"]:
    removeFile(folder / name)
  if pattern == Core:
    echo Scope
    echo FullCount - CoreCount, " out of scope. Use --full for all tests."
  echo "Running esctest2 in Witty with the xterm profile"
  runSuite(source, pattern, log)
  let failures = report(folder, Revision, pattern, strict)
  if failures > 0 and not reportOnly:
    quit(QuitFailure)

try:
  testEsctest()
except WittyError, PtyError:
  quit(getCurrentExceptionMsg())
