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

The PTY tests run on macOS and Linux. For a separate comparison against
recorded Alacritty sessions, run the following from the Witty checkout.

```sh
nim r tools/reference/compare.nim --help
```

Follow the printed Git commands to fetch the pinned recordings, then run
`nim r -d:release tools/reference/compare.nim`. Open
`tmp/reference/report.html` to inspect cell differences. The report compares
visible text and five style fields. The runner also checks that replaying one
byte at a time produces the same screen, history, cursor and replies as
reading each recording all at once.
