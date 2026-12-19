import std/[monotimes, times]
from windy/common import Button

const
  MinSteps = -5
  MaxSteps = 10
  Step = 10
  ToastDuration = initDuration(seconds = 3)

type Zoom* = object
  steps: int
  label*: string
  deadline: MonoTime

proc percent(zoom: Zoom): int {.raises: [].} =
  ## Starts at native size and keeps repeated changes exact.
  100 + zoom.steps * Step

proc scale*(zoom: Zoom, density: float32): float32 {.raises: [].} =
  ## Keeps the user's zoom relative to the current display density.
  max(1.0'f, density) * zoom.percent.float32 / 100

proc handleKey*(
  zoom: var Zoom,
  button: Button,
  shift: bool,
  now = getMonoTime()
): bool {.raises: [].} =
  ## Consumes zoom keys while Control or Command is held.
  let previous = zoom.steps
  case button
  of KeyEqual, NumpadAdd:
    zoom.steps = min(MaxSteps, zoom.steps + 1)
  of KeyMinus, NumpadSubtract:
    if button == KeyMinus and shift:
      # Leave Ctrl+_ available to the shell.
      return false
    zoom.steps = max(MinSteps, zoom.steps - 1)
  of Key0, Numpad0:
    zoom.steps = 0
  else:
    return false
  if zoom.steps != previous:
    zoom.label = "Scaling: " & $zoom.percent & "%"
    zoom.deadline = now + ToastDuration
  true

proc expire*(zoom: var Zoom, now = getMonoTime()): bool {.raises: [].} =
  ## Requests one final redraw to clear the toast on an idle terminal.
  if zoom.label.len > 0 and now >= zoom.deadline:
    zoom.label = ""
    return true
