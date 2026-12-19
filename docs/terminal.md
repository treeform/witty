# Witty desktop terminal

Witty opens a single Silky window with an interactive shell in the current
directory. On Windows 10 version 1809 and later, Witty uses ConPTY and starts
Windows PowerShell. Run `witty -- cmd.exe` to open Command Prompt.
On macOS and Linux, Witty uses `$SHELL` or falls back to `/bin/sh`. Exiting
the shell closes the window.

## Build and run

Use Nim 2.2.4 or newer, a C compiler, Nimby and Git. From a fresh directory
containing the Witty checkout, set up the pinned desktop dependencies.

```sh
nimby create
nimby sync witty/nimby.lock
cd witty
nim r -d:release src/witty.nim
```

In an existing Nimby workspace, skip `nimby create`. Use a separate workspace
if the pinned versions would change another project's dependencies.

On macOS, run `tools/build_macos.sh` from the repository root to build a
locally signed `bin/Witty.app`. The executable embeds JuliaMono, so it can
run from any folder.

On Windows, run `nim c -d:release -o:bin/witty.exe src/witty.nim` from the
repository root. Add the folder containing `witty.exe` to PATH to start Witty
from any directory.

## Invisible screenshots

Run Witty with `--invisible` to save a single PNG to `tmp/witty.png` and
exit. Use `--screenshot=path.png` to choose a different file. Either flag
keeps the window hidden from creation. Pass a program and its arguments
after `--` to run it in place of the interactive shell.

```sh
bin/witty --invisible --screenshot=tmp/hello.png -- printf 'Hello from Witty'
```

Witty reads the Silky OpenGL framebuffer directly. It needs a graphical
session even though it never shows the window. Capture happens when the
child exits or after 250 ms of quiet with text on screen. The capture
times out after ten seconds. Witty closes the PTY after capture, so use
this mode only for programs that can be stopped at the first screen.

## Controls

- Scroll through up to 2,000 lines with the wheel or Shift+Page Up and
  Shift+Page Down. Typing returns to the live prompt.
- Drag to select text. Use Command+C and Command+V on macOS or Ctrl+Shift+C
  and Ctrl+Shift+V on Linux.
- Ctrl+C interrupts the foreground command. Ctrl+D at an empty prompt
  usually exits the shell.

## Tests

Importing `witty` exposes the in-memory screen without opening a window or
loading the desktop libraries. The default screen treats a newline as a
carriage return and a line feed. For raw PTY output, pass
`lineFeedReturns = false` to `newVideoTerminal`.

```sh
nim r tests/tests.nim
nim r tests/test_ptys.nim
```

The Windows PTY tests exercise PowerShell and Command Prompt. The macOS and
Linux PTY tests exercise an interactive POSIX shell.

## Alacritty reference tests

From the Witty checkout, replay the 45 pinned Alacritty recordings with Nim
and Git. This test runs without a window or a Rust toolchain.

```sh
nim r -d:release tests/alacritty/tests.nim
```

The first run fetches the manifest and fixtures into `tmp/alacritty`.
Later runs verify the revision and fixture files and work offline. Pass
`--fetch-only` to prepare the cache, or pass a path to an existing checkout
of the pinned revision. If the cache is incomplete or modified, move it
aside and rerun the command. Git ignores the checkout and generated reports.

Open `tmp/reference/report.html` to inspect visible differences by cell,
or read `tmp/reference/results.json`. The runner compares text including
combining marks, cell width, foreground and background colors, bold, italic,
strikeout, reverse video and underline style and color. It checks scrollback
separately for the five recordings with history. Blank cells and tab
placeholders count as spaces.

Every recording must match. The runner also feeds each recording to Witty
one byte at a time and checks the screen, scrollback, cursor and replies
against the whole recording. These checks cover the terminal model. They
exclude hyperlink metadata, soft wrap flags, keyboard input and native font
rendering. To generate the report alone, run
`nim r -d:release tools/reference/compare.nim`.

## Live terminal tests

The other two suites run real programs on a controlling PTY on macOS or
Linux. Witty processes their output and sends its replies to the programs.
Both runners accept `--fetch-only` and `--help`. Git fetches the pinned
sources into `tmp/esctest2` and `tmp/vttest`. Later runs verify the local
sources and work offline. All checkouts, builds and results stay under
the ignored `tmp` directory.

### esctest2

Run all 640 [esctest2](https://github.com/ThomasDickey/esctest2) cases
with Python 3, or select tests by name with a Python regular expression.

```sh
nim r -d:release tests/esctest2/tests.nim
nim r -d:release tests/esctest2/tests.nim '--include=^DECSTBMTests[.]'
```

Open `tmp/esctest2-results/report.html` to filter the results and expand
individual test logs. The same directory contains `results.json` and
`esctest.log`. Filtered runs use the `filtered` subdirectory.

The runner uses the xterm profile at VT level 5 on an 80 by 25 grid.
It enables xterm 279 character checksums for this isolated terminal so the
suite can read the cells. The desktop terminal leaves checksums disabled.
Window operations, color queries and other unsupported features can fail
or hit the 100 ms reply timeout. Expected failures follow the upstream
xterm profile, including its disabled options. They count separately from
passes.

The command exits with an error for unexpected test failures. Add
`--report-only` to collect results without failing on those differences.
An incomplete run or an empty selection still fails. Linux CI runs 29
cases covering tabs, cursor positioning, scrolling margins, mode resets
and control strings.

### vttest

The [vttest](https://invisible-island.net/vttest/) runner requires a C
compiler and Make. It builds the pinned snapshot under `tmp/vttest-build`.

```sh
nim r -d:release tests/vttest/tests.nim
nim r -d:release -d:screenshots tests/vttest/tests.nim
nim r -d:release tests/vttest/manual_vttest.nim
```

The first command drives the cursor movement menu at 80 by 24 and checks
six screens. Witty checks the borders, alignment pattern, wrapping, control
characters and zero-padded cursor addresses. Both column mode passes keep
the fixed window width. Linux CI runs the same checks without a display.

The second command captures each page in an invisible Witty window when
vttest prompts for input. Open `tmp/vttest-results/report.html` to review
the six pages as screenshots or raw text. The score comes from the cell
checks. The third command opens the full menu in a visible Witty window.
Use the numbered choices to inspect the other visual and keyboard tests.
Enter 0 at the main menu to exit. The second and third commands require
the desktop dependencies.
