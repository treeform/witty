import
  std/[os, osproc],
  ../../src/witty, ../sources

const
  Repository = "https://github.com/ThomasDickey/vttest-snapshots.git"
  Revision = "0229d7171a8574a2bf406c6ce14549f65d810e51"
  Build = Temp / "vttest-build" / Revision
  Columns* = 80
  Rows* = 24
  Geometry = $Rows & "x" & $Columns & "." & $Columns
  Usage = """nim r tests/vttest/tests.nim [--fetch-only]
Run six checks on the cursor movement pages at a fixed 80x24 size.
Pass --fetch-only to fetch the pinned sources without compiling.
Compile with -d:screenshots to capture each page in an invisible window.
Run nim r -d:release tests/vttest/manual_vttest.nim for the full menu."""

proc buildStep(args: varargs[string]) =
  ## Builds outside the pinned source tree and reports compiler diagnostics.
  let
    command = quoteShellCommand(args)
    (output, status) = execCmdEx(command, workingDir = Build)
  if status != 0:
    raise newException(WittyError, "Failed to run " & command & "\n" & output)

proc vttest*(): seq[string] =
  ## Prepares the pinned executable and its fixed-width terminal arguments.
  let args = commandLineParams()
  if args == @["--help"]:
    echo Usage
    quit(QuitSuccess)
  if args.len > 0 and args != @["--fetch-only"]:
    quit(Usage)
  let source = checkout("vttest", Repository, Revision)
  if args.len > 0:
    echo "vttest sources ready in ", source
    quit(QuitSuccess)

  createDir(Build)
  if not fileExists(Build / "makefile") or not fileExists(Build / "config.h"):
    echo "Configuring vttest ", Revision
    buildStep("sh", relativePath(source / "configure", Build))
  buildStep("make")
  @[Build / "vttest", "-u", Geometry]
