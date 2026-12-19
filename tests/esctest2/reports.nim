import
  std/[json, os, strutils],
  ../../src/witty, profiles

const
  Report = staticRead("report.html")
  Start = "\nRun test: "

type Outcome = enum
  Passed, Failed, Expected, Skipped

proc report*(folder, revision, pattern: string, strict = false): int =
  ## Verifies per-test outcomes against the upstream summary before scoring.
  let
    log = folder / "esctest.log"
    data = readFile(log)
    stop = data.rfind("\n*** ")
  if stop < 0:
    raise newException(WittyError, "Incomplete esctest2 run. See " & log)
  let
    summary = data[stop + 1 .. ^1].splitLines()[0].splitWhitespace()
    sections = data[0 ..< stop].split(Start)
    cases = newJArray()
    core = pattern == Core
  var
    counts: array[Outcome, int]
    known = 0
  for i in 1 ..< sections.len:
    let
      section = sections[i]
      name = section.splitLines()[0]
      details = section[name.len .. ^1].strip()
      status =
        if details == "Passed.":
          Passed
        elif details.startsWith("*** TEST " & name & " FAILED:"):
          Failed
        elif details.startsWith("Fails as expected:"):
          Expected
        elif details.startsWith("Skipped because terminal lacks"):
          Skipped
        else:
          raise newException(WittyError, "Missing result for " & name)
      note =
        if core and status == Failed:
          difference(name, details)
        else:
          ""
    if note.len > 0:
      inc known
    if status == Failed and core:
      echo name, (if note.len > 0: "  " & note else: "  Failed")
    inc counts[status]
    cases.add(%*{
      "name": name, "status": $status, "details": details, "note": note
    })

  if cases.len == 0:
    raise newException(WittyError, "No matching esctest2 tests. See " & log)
  if summary.len != 11 or summary[10] != "***" or
    summary[1] != $counts[Passed] or
    summary[4] != $(counts[Expected] + counts[Skipped]) or
    summary[7] != $counts[Failed]:
      raise newException(WittyError, "Invalid esctest2 summary. See " & log)
  if (pattern == ".*" and cases.len != FullCount) or
    (pattern == Core and cases.len != CoreCount):
      raise newException(WittyError, "Incomplete esctest2 test catalog.")
  let
    results = %*{
      "revision": revision,
      "pattern": pattern,
      "scope": (if core: Scope else: ""),
      "excluded": FullCount - cases.len,
      "cases": cases
    }
    json = $results
    html = Report.replace("RESULTS", json.replace("<", "\\u003c"))
  writeFile(folder / "results.json", json)
  writeFile(folder / "report.html", html)
  echo counts[Passed], "/", counts[Passed] + counts[Failed],
    " scored esctest2 tests passed (", cases.len, " selected)"
  echo counts[Failed], " failed, ", counts[Expected], " expected, ",
    counts[Skipped], " skipped"
  if known > 0:
    echo known, " known differences included in the failure count"
  echo folder / "report.html"
  if strict: counts[Failed] else: counts[Failed] - known
