{.used.}

import ../src/witty/colors

block:
  echo "Testing read-only default color queries"
  const
    Foreground = "\e]10;rgb:dede/e2e2/ebeb\e\\"
    Background = "\e]11;rgb:1515/1818/1f1f\e\\"
  doAssert colorReply("10;?") == Foreground
  doAssert colorReply("11;?") == Background
  doAssert colorReply("10;?;?") == Foreground & Background
  doAssert colorReply("10;?;?", bell = true) ==
    "\e]10;rgb:dede/e2e2/ebeb\a\e]11;rgb:1515/1818/1f1f\a"
  for payload in ["", "10", "10;?x", "11;#000", "10;?;#fff", "12;?", "52;?"]:
    doAssert colorReply(payload) == ""
