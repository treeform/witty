{.used.}

import ../src/witty

block:
  echo "Testing opt-in style reports across input chunks"
  let
    normal = newVideoTerminal(4, 2)
    vt = newVideoTerminal(4, 2, allowChecksums = true)
    query = "\e[1;1;1;1#|"
  doAssert normal.input("\e[1mA" & query) == ""
  discard vt.input("\e[1;2;3;5;7;8;9;21mA\e[22;23;24;25;27;28;29mB")
  var reply: string
  for c in query:
    reply.add(vt.input($c))
  doAssert reply == "\e[0;1;2;3;21;5;7;8;9m"
  doAssert vt.input("\e[1;2;1;2#|\e[6n") == "\e[0m\e[1;3R"

block:
  echo "Testing common attributes across mixed cell styles"
  let vt = newVideoTerminal(2, 2, allowChecksums = true)
  discard vt.input("\e[1;31;48:5:15mAB\e[32mC\e[3mD")
  doAssert vt.input("\e[1;1;1;2#|") == "\e[0;1;31;107m"
  doAssert vt.input("\e[2;2;99;99#|") == "\e[0;1;3;32;107m"
  doAssert vt.input("\e[#|") == "\e[0;1;107m"
  doAssert vt.input("\e[3;3;9;9#|\e[2;2;1;1#|\e[1;1;1;1;2#|") == ""

block:
  echo "Testing indexed and RGB style reports within the active origin"
  let vt = newVideoTerminal(6, 4, allowChecksums = true)
  discard vt.input("\e[2;3r\e[?69h\e[2;5s\e[?6h")
  discard vt.input("\e[4:3;38:5:87;48;2;127;0;255;58:5:6mx")
  let reply = "\e[0;4:3;38:5:87;48:2::127:0:255;58:5:6m"
  doAssert vt.input("\e[1;1;1;1#|") == reply
  doAssert vt.input("\e[?6l\e[2;2;2;2#|") == reply
