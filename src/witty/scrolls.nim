import
  std/[monotimes, times],
  screens

const WittyScrollMs* {.intdefine.} = 300

static:
  doAssert WittyScrollMs >= 0, "Use zero to disable smooth scrolling."

type ScrollMotion* = object
  distance: float32
  start, deadline: MonoTime

proc lag*(motion: ScrollMotion, now: MonoTime): float32 {.raises: [].} =
  ## Eases the viewport toward the live screen in fractional rows.
  if motion.distance == 0 or now >= motion.deadline:
    return 0
  let
    remaining = (motion.deadline - now).inNanoseconds
    duration = (motion.deadline - motion.start).inNanoseconds
    fraction = min(1.0'f, remaining.float32 / duration.float32)
  motion.distance * fraction * fraction

proc advance*(
  motion: var ScrollMotion,
  change: ScrollChange,
  historyLen: int,
  now: MonoTime
) {.raises: [].} =
  ## Adds new output to the current glide without extending its deadline.
  when WittyScrollMs > 0:
    if change.reset or historyLen == 0:
      reset(motion)
    if change.rows == 0 or historyLen == 0:
      return
    let pending = motion.lag(now)
    if pending == 0:
      motion.deadline = now + initDuration(milliseconds = WittyScrollMs)
    motion.distance = min(historyLen.float32, pending + change.rows.float32)
    motion.start = now
