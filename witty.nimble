version     = "0.1.0"
author      = "Andre von Houck"
description = "A Silky desktop terminal and a pure Nim terminal emulator."
license     = "MIT"
srcDir      = "src"

when defined(macosx) or defined(linux) or defined(windows):
  binDir = "bin"
  bin = @["witty"]

requires "nim >= 2.2.4"
requires "silky >= 0.2.0"
requires "windy >= 0.5.0"
requires "pixie >= 6.1.0"
requires "chroma"
requires "vmath"
