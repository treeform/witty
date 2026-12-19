import std/[math, strutils]

const
  PacketRows* = 27
  MaxWidth* = 4096
  Reset = "\e[0m"
  Ink = "\e[38;2;229;239;255m"
  Muted = "\e[38;2;139;159;187m"
  Grid = "\e[38;2;64;83;111m"
  Panel = "\e[48;2;32;44;63m"
  Mint = "\e[38;2;85;235;195m"
  Gold = "\e[38;2;255;193;87m"
  Coral = "\e[38;2;255;115;120m"
  Sky = "\e[38;2;106;194;255m"
  Lilac = "\e[38;2;192;156;255m"
  Bold = "\e[1m"
  Reverse = "\e[7m"
  Accents = [Mint, Sky, Gold]
  Meters = [Mint, Sky, Lilac, Gold, Coral]
  Ramps = [
    [30, 36, 43, 49], [25, 32, 39, 81], [97, 134, 141, 183],
    [130, 172, 214, 222], [124, 160, 203, 210]
  ]
  Subjects = ["MECH SYSTEMS", "ORBITAL SURVEY", "NUCLEAR REACTOR"]
  Names = ["KESTREL", "SATURN", "HELIOS"]
  Details = [
    "Heavy lift frame  /  Dock 07",
    "Ring survey  /  Cassini gap",
    "Fusion core  /  Deck 09"
  ]
  Gauges = [
    ["Armor", "Shields", "Servos", "Battery", "Heat"],
    ["Signal", "Radar", "Relay", "Optics", "Noise"],
    ["Output", "Cooling", "Field", "Storage", "Thermal"]
  ]
  Pictures = [
    [
      "   w       w   ",
      "   s  aaa  s   ",
      "   wsswwwssw   ",
      "    wdddddw    ",
      "   swdaaadws   ",
      "    swsssws    ",
      " aww dsasd wwa ",
      "awwssdddddsswwa",
      "asswwwodowwwssa",
      "ddsswwaaawwssdd"
    ],
    [
      "          *    ",
      "  *   oooo     ",
      "    owwwwooo aa",
      "   oooowwwwsaa ",
      "   rrrrooaaaw  ",
      "   oooaaaoos   ",
      "   aaaooooss   ",
      "aa oowwwoss    ",
      "aa   ossss  *  ",
      "    *          "
    ],
    [
      "    s wsw s    ",
      "   swsdddsws   ",
      "  wsdooaoodsw  ",
      " ssdoaawaaodss ",
      "wddoawwwwwaoddw",
      "wddoawwwwwaoddw",
      " ssdoaawaaodss ",
      "  wsdooaoodsw  ",
      "   swsdddsws   ",
      "    s wsw s    "
    ]
  ]
  Tables = ["NUCLEAR REACTORS", "MECH HANGAR", "ORBITAL FLEET"]
  Units = [
    ["Helios", "Prometheus", "Solstice"],
    ["Kestrel", "Mantis", "Atlas"],
    ["Pioneer", "Odyssey", "Kepler"]
  ]
  Columns = [
    ["POWER", "TEMP", "LOAD"],
    ["MASS", "DRIVE", "ARMOR"],
    ["ALTITUDE", "SPEED", "FUEL"]
  ]
  Files = ["flight.nim", "docking.nim", "sensors.nim"]
  Traces = ["THRUST", "RADAR", "FLUX"]
  Listings = [
    [
      "proc takeOff(ship: var Ship) =",
      "  let target = orbit(\"Titan\")",
      "  ship.vector = target.bearing",
      "  ship.thrust = 0.82",
      "  ship.launch()",
      "  echo \"Flight path locked\""
    ],
    [
      "proc dock(mech: var Mech) =",
      "  let bay = findBay(7)",
      "  if bay.ready:",
      "    mech.grapple(bay)",
      "    mech.mode = Standby",
      "    echo \"Docking complete\""
    ],
    [
      "proc readCore(core: Core) =",
      "  let flux = core.sample()",
      "  plot(flux, color = Gold)",
      "  if core.online:",
      "    emit(\"Telemetry live\")",
      "  log(core.callsign)"
    ]
  ]

type Line = object
  width, column: int
  bytes: string

proc add(line: var Line, text: string, style = "") =
  ## Clips printable ASCII before adding the escape sequences around it.
  let count = min(text.len, line.width - line.column)
  if count <= 0:
    return
  line.bytes.add(style)
  if count == text.len:
    line.bytes.add(text)
  else:
    line.bytes.add(text[0 ..< count])
  if style.len > 0:
    line.bytes.add(Reset)
  line.column += count

proc pad(line: var Line, column: int, style = "") =
  ## Pads up to an absolute column without moving backwards.
  if column > line.column:
    line.add(" ".repeat(column - line.column), style)

proc digits(number, size: int): string =
  ## Writes zero-padded instrument and packet identifiers.
  align($number, size, '0')

proc picture(line: var Line, subject, row: int) =
  ## Draws a small pixel illustration with paired background cells.
  let pixels = Pictures[subject][row]
  line.add("  ")
  for c in pixels:
    let color =
      case c
      of 'w': Ink
      of 's': "\e[38;5;67m"
      of 'd': "\e[38;2;44;59;81m"
      of 'r': "\e[38;5;209m"
      of 'o':
        if subject == 2: Coral else: Gold
      of 'a': Accents[subject]
      else: ""
    if c == '*':
      line.add("+ ", Ink)
    elif c == ' ':
      line.add("  ")
    else:
      line.add("  ", color & Reverse)

proc meter(line: var Line, level, gauge: int) =
  ## Scales the filled and empty sections to the available space.
  let
    width = max(0, line.width - line.column - 8)
    filled = (width * level + 50) div 100
  for i, color in Ramps[gauge]:
    let count = (i + 1) * filled div 4 - i * filled div 4
    line.add("#".repeat(count), "\e[38;5;" & $color & "m")
  line.add("-".repeat(width - filled), Grid)
  line.add(align($level, 5) & "%", Meters[gauge] & Bold)

proc instruments(line: var Line, subject, packet, row: int) =
  ## Pairs the illustration with a changing set of subsystem readings.
  let
    accent = Accents[subject]
    number = digits(packet mod 99 + 1, 2)
  if line.width >= 64:
    line.picture(subject, row)
    line.pad(min(line.width - 30, 36))
  else:
    line.pad(2)
  case row
  of 0:
    line.add(Names[subject] & " / " & number, Ink & Bold)
    line.pad(line.width - 10)
    line.add(" ONLINE ", Mint & Reverse)
  of 1:
    line.add(Details[subject], Muted & "\e[3m")
  of 3 .. 7:
    let
      i = row - 3
      level = 31 + (packet * 17 + (4 - i) * 13 + subject * 7) mod 68
    line.add(alignLeft(Gauges[subject][i], 10), Ink)
    line.meter(level, i)
  of 9:
    line.add("LINK  ", Muted)
    line.add($((packet * 11) mod 45 + 4) & " ms", accent)
    line.add("  /  ", Grid)
    line.add("RX  ", Muted)
    line.add($(512 + (packet * 41) mod 4096) & " KiB/s", accent)
  else:
    discard

proc divider(line: var Line, name, tag, color: string) =
  ## Places a colored section title and a right-aligned source label.
  line.add("  // ", color & Bold)
  line.add(name, Ink & Bold)
  line.add("  ")
  let count = max(0, line.width - line.column - tag.len - 4)
  line.add("-".repeat(count), Grid)
  line.add("  " & tag, color)

proc tableRow(line: var Line, subject, packet, row: int) =
  ## Prints a reactor, hangar or orbital fleet manifest.
  let
    header = row == 0
    compact = line.width < 58
    sample = (packet * 37 + row * 59) mod 300
    load = (sample + row * 11) mod 66 + 31
    values =
      if header:
        Columns[subject]
      else:
        case subject
        of 0: [$(740 + sample) & " MW", $(310 + sample) & " K", $load & "%"]
        of 1: [$(30 + sample div 4) & " t", $(80 + sample) & " kW", $load & "%"]
        else:
          [$(720 + sample) & " km", $(22 + sample div 8) & " km/s", $load & "%"]
  line.pad(2)
  if header:
    line.add("UNIT", Muted)
  else:
    if not compact:
      line.add(digits(row, 2) & "  ", Grid & Bold)
    line.add(Units[subject][row - 1], Ink)
  if compact:
    if line.width >= 30:
      line.pad(14)
      line.add(values[0], if header: Muted else: Sky)
    line.pad(if line.width >= 30: 24 else: 14)
    line.add(values[2], if header: Muted else: Gold)
    if line.width < 40:
      return
  else:
    let
      nameWidth = clamp(line.width div 4, 18, 22)
      step = (line.width - nameWidth - 12) div 3
    for i, value in values:
      line.pad(nameWidth + i * step)
      line.add(value, if header: Muted else: Meters[i + 1])
  line.pad(line.width - 10)
  if header:
    line.add("STATUS", Muted)
  else:
    # Insert the marker after writing the label to exercise in-place edits.
    let
      warning = load > 85
      color = if warning: Gold & Bold & "\e[4:3;58;5;203m" else: Mint
    line.add(if warning: " CHECK" else: " READY", color)
    line.bytes.add("\e[6D\e[1@")
    line.add(if warning: "!" else: "+", color)
    line.bytes.add("\e[6C")

proc listing(line: var Line, subject, row, limit: int) =
  ## Highlights source tokens while leaving room for the scope trace.
  let
    source = Listings[subject][row]
    width = line.width
  line.width = limit
  line.add("  " & digits(row + 1, 2) & "  ", Grid & Bold)
  var i = 0
  while i < source.len:
    let start = i
    inc i
    var color = Ink
    case source[start]
    of 'a' .. 'z', 'A' .. 'Z':
      while i < source.len and source[i] in Letters:
        inc i
      let token = source[start ..< i]
      if token in ["proc", "var", "if", "let", "echo"]:
        color = Lilac & Bold
      elif i < source.len and source[i] == '(':
        color = Sky
      elif source[start] in 'A' .. 'Z':
        color = Gold
    of '0' .. '9':
      while i < source.len and source[i] in Digits + {'.'}:
        inc i
      color = Coral
    of '"':
      while i < source.len and source[i] != '"':
        inc i
      i = min(i + 1, source.len)
      color = Mint
    else:
      color = Muted
    line.add(source[start ..< i], color)
  line.width = width

proc trace(line: var Line, packet, row: int) =
  ## Plots two ASCII waves over a dotted six-row oscilloscope grid.
  line.add("| ", Grid)
  let width = max(0, line.width - line.column - 2)
  for x in 0 ..< width:
    let
      phase = x.float * 12.0 / max(1, width).float + (packet mod 100).float
      a = round(2.5 + 2.35 * sin(phase)).int
      b = round(2.5 + 1.55 * cos(phase * 1.6)).int
    if row == a and row == b:
      line.add("X", Ink & Bold)
    elif row == a:
      line.add("*", Mint & Bold)
    elif row == b:
      line.add("+", Gold)
    elif x mod 8 == 0:
      line.add(":", Grid)
    else:
      line.add(".", Grid)

proc telemetryLine*(index, width: int): string =
  ## Emits one fixed-width ANSI row with no newline or persistent attributes.
  doAssert index >= 0 and width in 1 .. MaxWidth
  let
    packet = index div PacketRows
    subject = packet mod Subjects.len
    row = index mod PacketRows
    accent = Accents[subject]
  var line = Line(width: width, bytes: Reset & "\e[1G\e[2K")
  case row
  of 0:
    line.add(" /// AURORA ", accent & Reverse & Bold)
    line.add("  " & Subjects[subject], Panel & Ink & Bold)
    line.pad(width - 17, Panel)
    let number = digits((packet + 1) mod 1_000_000, 6)
    line.add("   PKT " & number & "    ", Panel & accent)
  of 2 .. 11:
    line.instruments(subject, packet, row - 2)
  of 13:
    line.divider(Tables[subject], "BUS " & digits(subject + 1, 2), Gold)
  of 14 .. 17:
    line.tableRow(subject, packet, row - 14)
  of 19:
    line.divider(Files[subject], Traces[subject] & " / 6 s", Sky)
  of 20 .. 25:
    let limit = if width >= 56: max(39, width div 2) else: width
    line.listing(subject, row - 20, limit)
    if limit < width:
      line.pad(limit)
      line.trace(packet, row - 20)
  else:
    discard
  line.pad(width)
  line.bytes & Reset
