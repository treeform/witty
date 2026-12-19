## An in-memory screen for text and VT100 escape sequences.
import witty/screens

export screens

when isMainModule and not defined(nimdoc):
  when defined(macosx) or defined(linux) or defined(windows):
    import
      std/[os, strutils],
      witty/consoles

    const Usage = """witty [--invisible] [--screenshot=path.png] [-- program args...]
With no arguments, open an interactive shell.
--screenshot saves the first settled screen without showing the window.
--invisible alone saves tmp/witty.png."""

    when defined(macosx):
      proc prepareAppPath() =
        ## Dock launches can omit Homebrew from the shell's search path.
        if not getAppDir().endsWith(".app/Contents/MacOS"):
          return
        var path = getEnv("PATH")
        if path.len == 0:
          path = "/usr/bin:/bin:/usr/sbin:/sbin"
        for directory in ["/opt/homebrew/bin", "/usr/local/bin"]:
          if directory notin path.split(':') and dirExists(directory):
            path.add(":" & directory)
        putEnv("PATH", path)

    proc main() =
      ## Keeps application options separate from the child program's arguments.
      when defined(macosx):
        prepareAppPath()
      let args = commandLineParams()
      var
        path: string
        command: seq[string]
      for i, arg in args:
        if arg == "--help":
          echo Usage
          return
        elif arg == "--invisible":
          if path.len == 0:
            path = "tmp" / "witty.png"
        elif arg.startsWith("--screenshot="):
          path = arg["--screenshot=".len .. ^1]
          if not path.toLowerAscii().endsWith(".png"):
            quit("Specify a PNG file with --screenshot=path.png")
        elif arg == "--" and i + 1 < args.len:
          command = args[i + 1 .. ^1]
          let program = findExe(command[0])
          if program.len == 0:
            quit("Cannot find program " & command[0])
          command[0] = program
          break
        else:
          quit(Usage)
      run(command, screenshotPath = path)

    main()
  else:
    {.error: "The Witty desktop terminal requires Windows, macOS or Linux.".}
