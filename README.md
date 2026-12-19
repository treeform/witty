![A vintage terminal displaying witty](docs/wittyBanner.png)

# witty

VT100 terminal emulation in pure Nim.

[![Github Actions](https://github.com/treeform/witty/actions/workflows/build.yml/badge.svg)](https://github.com/treeform/witty/actions/workflows/build.yml)
![GitHub release](https://img.shields.io/github/v/release/treeform/witty)
![GitHub stars](https://img.shields.io/github/stars/treeform/witty)
![GitHub license](https://img.shields.io/github/license/treeform/witty)
![GitHub issues](https://img.shields.io/github/issues/treeform/witty)

`nimby install https://github.com/treeform/witty.git`

[API reference](https://treeform.github.io/witty/)

[Build and run the desktop terminal](docs/terminal.md) on Windows, macOS or Linux.

## About

Witty reads text and VT100 escape sequences into a grid of Unicode characters.
You can inspect the screen and cursor in memory or print the screen with
`dump()`. The name plays on VT and TTY. Witty is based on
[vt100terminal](https://github.com/treeform/vt100terminal).

## Example

```nim
import witty

let screen = newVideoTerminal(20, 4)
discard screen.input("ready\rR")
screen.dump()
```

The carriage return moves the cursor to the start of the line. The first row
now reads `Ready`.
