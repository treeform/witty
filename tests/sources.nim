import
  std/[os, osproc, strutils, tempfiles],
  ../src/witty

const Temp* = currentSourcePath.parentDir.parentDir / "tmp"

proc git(folder: string, args: varargs[string]): string =
  ## Runs Git in a single checkout and reports failed commands.
  let
    command = quoteShellCommand(@["git", "-C", folder] & @args)
    (output, status) = execCmdEx(command)
  if status != 0:
    raise newException(WittyError, "Failed to run " & command & "\n" & output)
  output.strip()

proc verify(folder, revision: string, paths: seq[string]) =
  ## Checks the revision and the files used by the test runner.
  if not (dirExists(folder / ".git") or fileExists(folder / ".git")) or
    folder.git("rev-parse", "HEAD") != revision:
      raise newException(
        WittyError,
        "Expected revision " & revision & " in " & folder
      )
  let changes = folder.git(
    @["status", "--porcelain", "--untracked-files=all", "--"] & paths
  )
  if changes.len > 0:
    raise newException(
      WittyError,
      "Changed or missing test files in " & folder & "\n" & changes
    )
  for path in paths:
    if not fileExists(folder / path) and not dirExists(folder / path):
      raise newException(WittyError, "Missing test files in " & folder / path)

proc checkout*(
  name, repository, revision: string,
  folder = "",
  paths: seq[string] = @[]
): string =
  ## Fetches pinned tests once, then verifies the cached files offline.
  if folder.len > 0:
    verify(folder, revision, paths)
    return folder
  result = Temp / name
  if dirExists(result):
    verify(result, revision, paths)
    return

  echo "Fetching ", name, " ", revision
  createDir(Temp)
  let stage = createTempDir(name & "-", "", Temp)
  defer:
    if dirExists(stage):
      removeDir(stage)
  discard stage.git("init", "--quiet")
  discard stage.git("config", "core.autocrlf", "false")
  discard stage.git("fetch", "--depth=1", "--no-tags", repository, revision)
  if paths.len > 0:
    var args = @["sparse-checkout", "set", "--no-cone"]
    for path in paths:
      args.add("/" & path)
    discard stage.git(args)
  discard stage.git("checkout", "--quiet", "--detach", revision)
  verify(stage, revision, paths)
  moveDir(stage, result)
