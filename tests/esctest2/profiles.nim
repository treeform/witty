import std/strutils

const
  CoreCount* = 298
  FullCount* = 640
  Scope* = "Witty tests text editing, movement, scrolling, screen buffers, " &
    "styles and mode reports. The remaining tests cover features outside " &
    "this scope, including X11 window controls, palette changes, legacy " &
    "hardware, protected fields, reverse wrapping and rectangle editing."

  # Select by feature before upstream executes or logs any tests.
  # Some backspace and cursor tests enable xterm reverse wrapping.
  Core* = "(?i)^" &
    "(?!.*(?:_8bit$|Protection|ReverseWrap|After.*WrappedInline|" &
    "WrapsInWraparoundMode))" &
    "(?:" &
      "(?:APC|BS|CBT|CHA|CHT|CNL|CPL|CR|CUB|CUD|CUF|CUP|CUU|DCH|DCS|" &
      "DECALN|DECRC|DECSET_(?:DECAWM|DECLRMM|DECOM|TiteInhibit)_|" &
      "DECSTBM|DL|ECH|ED|EL|FF|HPA|HPR|HTS|HVP|ICH|IL|IND|LF|NEL|PM|" &
      "REP|RI|RM|SCORC|SD|SM|SOS|SU|TBC|VPA|VPR|VT|" &
      "(?:DirectColor|IndexedColor|NonColor)SGR)Tests[.]|" &
      "DECSETTests[.]test_DECSET_(?:ALTBUF|OPT_ALTBUF|SaveRestoreCursor)|" &
      "DECSTRTests[.]test_DECSTR_(?:Cursor|DECAWM|DECLRMM|DECOM|DECSC$|" &
      "IRM|STBM)|" &
      "RISTests[.]test_RIS_(?:Clear|Cursor|ExitAlt|RemoveMargins|" &
      "ResetDECOM|ResetTabs)|" &
      "DECRQMTests[.]test_DECRQM(?:$|_ANSI_(?:IRM|LNM)|" &
      "_DEC_(?:DECAWM|DECCKM|DECLRMM|DECOM|DECTCEM))|" &
      "DECRQSSTests[.]test_DECRQSS_(?:DECSTBM|DECSLRM|DECSCUSR|SGR)" &
    ")"

proc difference*(name, details: string): string =
  ## Documents exact, reproducible differences without changing their score.
  case name
  of "DECALNTests.test_DECALN_MovesCursorHome":
    if details.endsWith("expected 'Point(x=1, y=1)' but got 'Point(x=5, y=5)'"):
      return "Witty preserves the alignment cursor position like Alacritty."
  of "SMTests.test_SM_LNM_LR", "SMTests.test_SM_LNM_TB":
    let
      x = if name.endsWith("_LR"): "10" else: "5"
      mismatch = " expected ' ' (0x20) but got '?' (0x00)\n"
      suffix = "Checksum failed at the following locations:\n" &
        "At Point(x=" & x & ", y=9)" & mismatch &
        "At Point(x=" & x & ", y=10)" & mismatch &
        "Actual:\n.\n.\n\nExpected:"
    if details.endsWith(suffix):
      return "Scrolled rows contain empty cells where xterm expects spaces."
  else:
    discard
