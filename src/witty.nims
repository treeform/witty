when defined(windows):
  import std/os

  switch("app", "gui")
  if getCommand() in ["c", "cpp", "r", "compile"]:
    let assets = thisDir().parentDir / "data"
    let script = assets / "witty.rc"
    mkDir(nimcacheDir())
    when defined(vcc):
      let resource = nimcacheDir() / "witty-icon.res"
      exec quoteShellCommand(["rc", "/nologo", "/i", assets, "/fo", resource, script])
    else:
      let resource = nimcacheDir() / "witty-icon.o"
      exec quoteShellCommand(["windres", "-I", assets, "-i", script,
        "-O", "coff", "-o", resource])
    switch("link", resource)
