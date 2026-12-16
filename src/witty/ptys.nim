import std/[os, posix]

when defined(macosx):
  const PtyHeader = "<util.h>"
elif defined(linux):
  const PtyHeader = "<pty.h>"
  {.passL: "-lutil".}
else:
  {.error: "Witty PTYs require macOS or Linux.".}

const
  InputLimit = 1024 * 1024
  ReadLimit = 64 * 1024

type
  PtyError* = object of CatchableError
  Pty* = object
    child: Pid
    master: cint
    active: bool
    exitCode*: int
    pending: string
    offset: int
  WindowSize {.importc: "struct winsize", header: "<sys/ioctl.h>".} = object
    rows {.importc: "ws_row".}: cushort
    columns {.importc: "ws_col".}: cushort

var setWindowSize {.importc: "TIOCSWINSZ", header: "<sys/ioctl.h>".}: culong

proc forkPty(
  master: var cint,
  name, settings: pointer,
  size: var WindowSize
): Pid {.importc: "forkpty", header: PtyHeader, raises: [].}
  ## Creates a new session with all three standard streams on the slave.

proc setSize(master: cint, request: culong, size: var WindowSize): cint {.
  importc: "ioctl", header: "<sys/ioctl.h>", raises: [].}
  ## Updates the terminal size and signals its foreground job.

proc failure(action: string): ref PtyError {.raises: [].} =
  ## Attaches the system error to the failed operation.
  newException(PtyError, action & ": " & osErrorMsg(osLastError()))

proc windowSize(columns, rows: int): WindowSize {.raises: [].} =
  ## Keeps the kernel dimensions in the valid terminal range.
  result.columns = clamp(columns, 1, high(cushort).int).cushort
  result.rows = clamp(rows, 1, high(cushort).int).cushort

proc reap(pty: var Pty, flags: cint) {.raises: [PtyError].} =
  ## Forgets the child's process ID as soon as it is reaped.
  var status: cint
  while pty.child > 0:
    let pid = waitpid(pty.child, status, flags)
    if pid == 0:
      break
    if pid > 0:
      if WIFEXITED(status):
        pty.exitCode = WEXITSTATUS(status).int
      elif WIFSIGNALED(status):
        pty.exitCode = 128 + WTERMSIG(status).int
      pty.child = 0
    elif errno == ECHILD:
      pty.child = 0
    elif errno != EINTR:
      raise failure("Cannot wait for the shell")

proc close*(pty: var Pty) {.raises: [PtyError].} =
  ## Hangs up the terminal and gives the shell time to exit before reaping.
  if pty.active:
    discard posix.close(pty.master)
    pty.active = false
    pty.pending = ""
    pty.offset = 0
  for i in 0 ..< 20:
    pty.reap(WNOHANG)
    if pty.child == 0:
      return
    sleep(5)
  discard kill(pty.child, SIGKILL)
  pty.reap(0)

proc openPty*(
  columns, rows: int,
  command: openArray[string]
): Pty {.raises: [PtyError].} =
  ## Starts an executable with its argument vector on a controlling PTY.
  if command.len == 0:
    raise newException(PtyError, "Missing terminal command.")
  let executable = command[0].cstring
  if access(executable, X_OK) != 0:
    raise failure("Cannot run " & command[0])
  result.exitCode = -1

  # Prepare the arguments and environment before forking the GUI process.
  var environment = @["TERM=xterm-256color", "COLORTERM=truecolor"]
  for key, value in envPairs():
    if key notin ["TERM", "COLORTERM", "LINES", "COLUMNS"]:
      environment.add(key & "=" & value)
  let
    env = allocCStringArray(environment)
    args = allocCStringArray(command)
  defer:
    deallocCStringArray(args)
    deallocCStringArray(env)

  var
    size = windowSize(columns, rows)
    mask, previous: Sigset
  discard sigemptyset(mask)
  result.child = forkPty(result.master, nil, nil, size)
  if result.child < 0:
    raise failure("Cannot create the terminal")
  if result.child == 0:
    # Only use async-signal-safe calls between fork and exec.
    discard sigprocmask(SIG_SETMASK, mask, previous)
    for kind in [SIGINT, SIGQUIT, SIGPIPE, SIGTSTP, SIGTTIN, SIGTTOU]:
      signal(kind, SIG_DFL)
    discard execve(executable, args, env)
    exitnow(127)

  result.active = true
  let flags = fcntl(result.master, F_GETFL)
  if flags < 0 or
    fcntl(result.master, F_SETFL, flags or O_NONBLOCK) < 0 or
    fcntl(result.master, F_SETFD, FD_CLOEXEC) < 0:
      let error = failure("Cannot configure the terminal")
      result.close()
      raise error

proc openPty*(columns, rows: int): Pty {.raises: [PtyError].} =
  ## Starts the user's interactive shell in the current directory.
  let shell = getEnv("SHELL")
  openPty(columns, rows, [if shell.len == 0: "/bin/sh" else: shell, "-i"])

proc closed*(pty: Pty): bool {.raises: [].} =
  ## Reports whether the output stream has ended.
  not pty.active

proc resize*(pty: var Pty, columns, rows: int) {.raises: [PtyError].} =
  ## Updates the size visible to the shell and terminal applications.
  if pty.active:
    var size = windowSize(columns, rows)
    if setSize(pty.master, setWindowSize, size) < 0 and errno != EIO:
      raise failure("Cannot resize the terminal")

proc send*(pty: var Pty, data: string) {.raises: [PtyError].} =
  ## Queues keystrokes and paste data for the next nonblocking write.
  if not pty.active or data.len == 0:
    return
  if data.len > InputLimit - (pty.pending.len - pty.offset):
    raise newException(PtyError, "Terminal input exceeds 1 MiB.")
  if pty.pending.len + data.len > InputLimit:
    pty.pending = pty.pending[pty.offset .. ^1]
    pty.offset = 0
  pty.pending.add(data)

proc read*(pty: var Pty): string {.raises: [PtyError].} =
  ## Pumps input and drains a bounded amount of shell output each frame.
  if not pty.active:
    return
  pty.reap(WNOHANG)
  if pty.child > 0 and pty.pending.len > 0:
    let count = posix.write(
      pty.master,
      addr pty.pending[pty.offset],
      pty.pending.len - pty.offset
    )
    if count > 0:
      pty.offset += count
      if pty.offset == pty.pending.len:
        pty.pending.setLen(0)
        pty.offset = 0
    elif count < 0 and errno notin [EAGAIN, EWOULDBLOCK, EINTR, EIO]:
      raise failure("Cannot write terminal input")

  var buffer {.noinit.}: array[8192, char]
  while result.len < ReadLimit:
    let count = posix.read(
      pty.master,
      addr buffer[0],
      min(buffer.len, ReadLimit - result.len)
    )
    if count > 0:
      let start = result.len
      result.setLen(start + count)
      copyMem(addr result[start], addr buffer[0], count)
    elif count == 0 or errno == EIO:
      pty.close()
      break
    elif errno in [EAGAIN, EWOULDBLOCK]:
      if pty.child == 0:
        pty.close()
      break
    elif errno != EINTR:
      raise failure("Cannot read terminal output")
