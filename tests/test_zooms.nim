import
  std/[monotimes, times],
  ../src/witty/zooms

from windy/common import Button

block:
  echo "Testing zoom shortcuts and display density"
  var zoom: Zoom
  doAssert zoom.label == ""
  doAssert zoom.scale(2) == 2
  doAssert not zoom.handleKey(KeyC, false)
  doAssert not zoom.handleKey(KeyMinus, true)
  doAssert zoom.handleKey(Key0, false)
  doAssert zoom.label == ""
  doAssert zoom.handleKey(KeyEqual, true)
  doAssert zoom.label == "Scaling: 110%"
  doAssert zoom.scale(1) == 1.1'f
  doAssert zoom.scale(2) == 2.2'f
  doAssert zoom.handleKey(KeyEqual, false)
  doAssert zoom.label == "Scaling: 120%"
  doAssert zoom.handleKey(KeyMinus, false)
  doAssert zoom.label == "Scaling: 110%"
  doAssert zoom.handleKey(Key0, false)
  doAssert zoom.label == "Scaling: 100%"

block:
  echo "Testing keypad zoom bounds and reset"
  var zoom: Zoom
  for i in 0 ..< 20:
    doAssert zoom.handleKey(NumpadAdd, false)
  doAssert zoom.scale(1) == 2
  for i in 0 ..< 20:
    doAssert zoom.handleKey(NumpadSubtract, false)
  doAssert zoom.scale(1) == 0.5'f
  doAssert zoom.handleKey(Numpad0, false)
  doAssert zoom.scale(1) == 1

block:
  echo "Testing toast replacement and idle redraw"
  let
    start = getMonoTime()
    second = initDuration(seconds = 1)
  var zoom: Zoom
  doAssert not zoom.expire(start)
  doAssert zoom.handleKey(KeyMinus, false, start)
  doAssert zoom.handleKey(KeyMinus, false, start + second)
  doAssert not zoom.expire(start + 3 * second)
  doAssert zoom.label == "Scaling: 80%"
  doAssert zoom.expire(start + 4 * second)
  doAssert zoom.label == ""
  doAssert not zoom.expire(start + 5 * second)
  doAssert zoom.scale(1) == 0.8'f
