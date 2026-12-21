# Witty desktop terminal

Witty opens a single Silky window with an interactive shell in the current
directory. On Windows 10 version 1809 and later, Witty uses ConPTY and starts
Windows PowerShell. Run `witty -- cmd.exe` to open Command Prompt.
On macOS and Linux, Witty uses `$SHELL` or falls back to `/bin/sh`. Exiting
the shell closes the window.

Programs can set the window title with OSC 0 or OSC 2. For example,
`printf '\033]2;Aurora\007'` sets the title to `Witty (Aurora)`.
An empty title restores `Witty`. The terminal library exposes the text
without the app name as `vt.title`.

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
locally signed `bin/Witty.app`. The executable embeds JuliaMono for the
terminal and Rubik for the zoom toast, so it can run from any folder.

On Windows, run `nim c -d:release -o:bin/witty.exe src/witty.nim` from the
repository root. Add the folder containing `witty.exe` to PATH to start Witty
from any directory. The executable embeds the Windows icon for Explorer, the
taskbar and the terminal window. After changing the Mac artwork, regenerate
the Windows sizes with ImageMagick from the repository root.

```sh
magick data/app-icon.png -define icon:auto-resize=256,128,64,48,40,32,24,20,16 data/witty.ico
```

## Smooth output

When new output pushes lines off the top of the screen, Witty glides to
the latest row in 300 ms. Lines arriving during a glide share its deadline.
The shell keeps running while Witty draws the animation. Bursts larger
than the 2,000-line scrollback skip rows that have already been discarded.
Full-screen programs using the alternate screen update immediately.

Set `WittyScrollMs` at compile time to change the duration. Use zero for
instant scrolling.

```sh
nim c -d:release -d:WittyScrollMs=0 -o:bin/witty src/witty.nim
```

## Aurora terminal stress test

Aurora prints fictional mech, spacecraft and nuclear reactor telemetry.
Each 27-line packet combines ASCII charts, instrument tables, pixel art
and syntax-highlighted Nim. The generator writes ANSI to standard output
and runs in Witty or another terminal.

```sh
nim c -d:release -o:bin/stress tests/stress.nim
bin/stress --speed 12 --width 80 --lines 540
bin/stress 0 132 100000
```

The positional arguments are lines per second, columns per line and total
lines. The default is 18 lines per second for 540 lines. Set speed to zero
for maximum throughput or line count to zero to run until Ctrl+C.

Without an explicit width, Aurora checks the terminal size at the start
of each packet and uses 80 columns when redirected. Use 64 or more columns
to see the art. Set a width larger than the window to test wrapping.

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

- Use Ctrl+Plus or Ctrl+Minus to zoom from 50% to 200% in 10% steps.
  Ctrl+= also zooms in. Ctrl+0 resets to 100%. On macOS, Command works
  too. A toast shows the new zoom for three seconds.
- Scroll through up to 2,000 lines with the wheel or Shift+Page Up and
  Shift+Page Down. Typing returns to the live prompt.
- Drag to select text. The highlight ends at the last character on each row.
  Copying multiple lines preserves indentation and blank lines between them.
- On Windows, Ctrl+C copies the selection. With no text selected, Ctrl+C
  interrupts the foreground command. Ctrl+V pastes. Ctrl+Shift+C and
  Ctrl+Shift+V also copy and paste.
- On macOS, use Command+C and Command+V. On Linux, use Ctrl+Shift+C and
  Ctrl+Shift+V. Ctrl+C interrupts the foreground command on both platforms.
  Ctrl+D at an empty shell prompt usually exits the shell.

## Tests

Importing `witty` exposes the in-memory screen without opening a window or
loading the desktop libraries. The default screen treats a newline as a
carriage return and a line feed. For raw PTY output, pass
`lineFeedReturns = false` to `newVideoTerminal`.

```sh
nim r tests/tests.nim
nim r tests/test_ptys.nim
nim r tests/test_zooms.nim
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

The default [esctest2](https://github.com/ThomasDickey/esctest2) run uses
Python 3 and selects 298 cases by feature before upstream runs or logs them.
It covers movement, scrolling, margins, editing, screen buffers, styles and
queries for Witty's modes. The same selection runs in Linux CI.

The other 342 tests cover features outside Witty's scope, including X11
window controls, title queries, palette changes, legacy device identification,
8-bit controls, reverse wrapping, protected fields and rectangle editing.
The desktop ignores requests to move or resize the window, change colors
or access the clipboard. Programs can query the default foreground and
background colors with OSC 10 and 11.

```sh
nim r -d:release tests/esctest2/tests.nim
nim r -d:release tests/esctest2/tests.nim --full --report-only
nim r -d:release tests/esctest2/tests.nim '--include=^DECSTBMTests[.]'
```

Open `tmp/esctest2-results/report.html` to filter the results and expand
individual test logs. The same directory contains `results.json` and
`esctest.log`. The optional 640-case run writes to `full` and custom Python
regular expressions write to `filtered`.

All runs use the upstream xterm profile at VT level 5 on an 80 by 25 grid.
Only the isolated test terminal enables xterm 279 character checksums and
cell style readback. The score divides passes by passes plus failures.
Upstream expected failures and skipped tests appear separately.

The core profile counts three known differences as failures and shows them
in the report. Witty follows Alacritty in keeping the cursor in place during
screen alignment. Two newline mode tests expect spaces where scrolled rows
contain empty cells. CI accepts only the specific reported differences and
fails on new errors. Use `--strict` to fail on every scored difference.
Full and custom runs are strict by default. Use `--report-only` to collect
results without failing on differences. Incomplete runs and empty selections
always fail.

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
