import
  std/[os, osproc, strutils, tempfiles],
  ../../src/witty

const
  Revision* = "3eb15387addf2861e07fbc02c3aa628725199333"
  Repository = "https://github.com/alacritty/alacritty.git"
  Temp* = currentSourcePath.parentDir.parentDir.parentDir / "tmp"
  Checkout = Temp / "alacritty"
  Tests = "alacritty_terminal/tests"
  Manifest = Tests & "/ref.rs"
  Recordings = Tests & "/ref"

proc git(folder: string, args: varargs[string]): string =
  ## Runs Git in a single checkout and reports failed commands.
  let
    command = quoteShellCommand(@["git", "-C", folder] & @args)
    (output, status) = execCmdEx(command)
  if status != 0:
    raise newException(WittyError, "Failed to run " & command & "\n" & output)
  output.strip()

proc verify(folder: string) =
  ## Checks the pinned files without requiring an otherwise clean checkout.
  if not fileExists(folder / Manifest) or
    folder.git("rev-parse", "HEAD") != Revision:
      raise newException(
        WittyError,
        "Expected Alacritty " & Revision & " in " & folder
      )
  let changes = folder.git(
    "diff",
    "--name-only",
    "HEAD",
    "--",
    Manifest,
    Recordings
  )
  if changes.len > 0:
    raise newException(
      WittyError,
      "Changed or missing Alacritty fixtures in " & folder & "\n" & changes
    )

proc fixtures*(folder = ""): string =
  ## Fetches once into an ignored cache or verifies an explicit checkout.
  if folder.len > 0:
    verify(folder)
    return folder / Tests
  if dirExists(Checkout):
    verify(Checkout)
  else:
    echo "Fetching Alacritty ", Revision
    createDir(Temp)
    let stage = createTempDir("alacritty-", "", Temp)
    defer:
      if dirExists(stage):
        removeDir(stage)
    discard stage.git("init", "--quiet")
    discard stage.git("config", "core.autocrlf", "false")
    discard stage.git("fetch", "--depth=1", "--no-tags", Repository, Revision)
    discard stage.git(
      "sparse-checkout",
      "set",
      "--no-cone",
      "/" & Manifest,
      "/" & Recordings & "/"
    )
    discard stage.git("checkout", "--quiet", "--detach", Revision)
    verify(stage)
    moveDir(stage, Checkout)
  Checkout / Tests
