## An in-memory screen for text and VT100 escape sequences.
import witty/screens

export screens

when isMainModule and not defined(nimdoc):
  when defined(macosx) or defined(linux):
    import witty/consoles

    run()
  else:
    {.error: "The Witty desktop terminal requires macOS or Linux.".}
