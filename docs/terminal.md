# Witty desktop terminal

Witty opens a single Silky window with an interactive shell on macOS and
Linux. It uses `$SHELL` or falls back to `/bin/sh`. The shell starts in the
current directory. Exiting the shell closes the window.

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

The PTY tests run on macOS and Linux.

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
