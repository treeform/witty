import
  std/[math, monotimes, os, strutils, terminal, times],
  telemetry

from ../src/witty import WittyError

const Usage = """Aurora | Witty terminal stress test
Usage
  stress [speed [width [lines]]]
  stress [--speed N] [--width N] [--lines N]

  -s, --speed    Lines per second, including fractions (18 by default).
                 Use 0 for maximum throughput.
  -w, --width    Columns per line, from 1 to 4096. Defaults to the terminal
                 width or 80 when redirected. Wider rows deliberately wrap.
  -n, --lines    Total lines (540 by default). Use 0 to run until Ctrl+C.
  -h, --help     Show this help.

Examples
  stress 5 80 270
  stress --speed 0 --width 132 --lines 100000
"""

type Settings = object
  speed: float
  width, lines: int

proc configure(settings: var Settings, name, value: string) =
  ## Parses one option and reports invalid input without starting the stream.
  try:
    case name
    of "--speed", "-s":
      let speed = parseFloat(value)
      if speed < 0 or speed.classify in {fcNan, fcInf, fcNegInf}:
        raise newException(WittyError, "Speed must be finite and nonnegative.")
      settings.speed = speed
    of "--width", "--length", "-w":
      let width = parseInt(value)
      if width notin 1 .. MaxWidth:
        raise newException(WittyError, "Width must be between 1 and 4096.")
      settings.width = width
    of "--lines", "-n":
      let lines = parseInt(value)
      if lines < 0:
        raise newException(WittyError, "Line count cannot be negative.")
      settings.lines = lines
    else:
      raise newException(WittyError, "Unknown option " & name & ".")
  except ValueError:
    raise newException(WittyError, "Expected a number for " & name & ".")

proc options(): Settings =
  ## Accepts named options or the short positional form.
  const Names = ["--speed", "--width", "--lines"]
  let args = commandLineParams()
  result = Settings(speed: 18, lines: 540)
  var
    positional = 0
    i = 0
  while i < args.len:
    let arg = args[i]
    inc i
    if arg in ["-h", "--help"]:
      stdout.write(Usage)
      quit(QuitSuccess)
    elif arg.startsWith("-"):
      let parts = arg.split({'=', ':'}, maxsplit = 1)
      if parts.len == 2:
        result.configure(parts[0], parts[1])
      elif i < args.len:
        result.configure(arg, args[i])
        inc i
      else:
        raise newException(WittyError, "Missing value for " & arg & ".")
    else:
      if positional == Names.len:
        raise newException(WittyError, "Expected speed, width and line count.")
      result.configure(Names[positional], arg)
      inc positional

proc stream(settings: Settings) =
  ## Schedules from one monotonic clock so rendering time never adds drift.
  let
    start = getMonoTime()
    autoWidth = settings.width == 0 and stdout.isatty()
  var
    index = 0
    width = if settings.width == 0: 80 else: settings.width
  while settings.lines == 0 or index < settings.lines:
    if settings.speed > 0:
      let due = index.float / settings.speed
      while true:
        let
          elapsed = (getMonoTime() - start).inNanoseconds.float / 1e9
          wait = due - elapsed
        if wait <= 0:
          break
        stdout.flushFile()
        sleep(ceil(min(1.0, wait) * 1000).int)
    if autoWidth and index mod PacketRows == 0:
      width = clamp(terminalWidth(), 1, MaxWidth)
    stdout.writeLine(telemetryLine(index, width))
    inc index
  stdout.flushFile()

try:
  stream(options())
except WittyError as error:
  quit("stress: " & error.msg & " Try --help.", QuitFailure)
