import
  std/[json, os, strutils],
  ../../src/witty

const
  Report = staticRead("report.html")
  Start = "\nRun test: "

type Outcome = enum
  Passed, Failed, Expected, Skipped

proc report*(folder, revision, pattern: string): int =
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
  var counts: array[Outcome, int]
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
    inc counts[status]
    cases.add(%*{"name": name, "status": $status, "details": details})

  if cases.len == 0:
    raise newException(WittyError, "No matching esctest2 tests. See " & log)
  if summary.len != 11 or summary[10] != "***" or
    summary[1] != $counts[Passed] or
    summary[4] != $(counts[Expected] + counts[Skipped]) or
    summary[7] != $counts[Failed]:
      raise newException(WittyError, "Invalid esctest2 summary. See " & log)
  if pattern == ".*" and cases.len != 640:
    raise newException(WittyError, "Incomplete esctest2 test catalog.")
  let
    results = %*{"revision": revision, "pattern": pattern, "cases": cases}
    json = $results
    html = Report.replace("RESULTS", json.replace("<", "\\u003c"))
  writeFile(folder / "results.json", json)
  writeFile(folder / "report.html", html)
  echo counts[Passed], "/", cases.len, " esctest2 tests passed"
  echo counts[Failed], " failed, ", counts[Expected], " expected failures, ",
    counts[Skipped], " skipped"
  echo folder / "report.html"
  counts[Failed]
