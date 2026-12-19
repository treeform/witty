import std/[os, winlean]

const
  InputLimit = 1024 * 1024
  ReadLimit = 64 * 1024
  ExtendedStartupInfo = 0x00080000
  PseudoConsoleAttribute = 0x00020016
  PipeClosed = [109'i32, 232'i32, 233'i32]

type
  PtyError* = object of CatchableError
  ConsoleSize = object
    columns, rows: int16
  ConsoleStartup = object
    info: StartupInfo
    attributes: pointer
  Pty* = object
    console, process, input, output: Handle
    closer: ref Thread[Handle]
    pending: string
    offset: int
    exitCode*: int

{.push stdcall, dynlib: "kernel32", raises: [].}
proc createConsole(size: ConsoleSize, input, output: Handle, flags: int32,
    console: var Handle): int32 {.importc: "CreatePseudoConsole".}
proc resizeConsole(console: Handle, size: ConsoleSize): int32 {.
    importc: "ResizePseudoConsole".}
proc closeConsole(console: Handle) {.importc: "ClosePseudoConsole".}
proc initAttributes(attributes: pointer, count, flags: int32,
    size: var csize_t): int32 {.importc: "InitializeProcThreadAttributeList".}
proc setAttribute(attributes: pointer, flags: int32, key: csize_t,
    value: Handle, size: csize_t, previous, length: pointer): int32 {.
    importc: "UpdateProcThreadAttribute".}
proc deleteAttributes(attributes: pointer) {.importc: "DeleteProcThreadAttributeList".}
proc setPipeMode(pipe: Handle, mode: var int32, maxCount, timeout: pointer): int32 {.
    importc: "SetNamedPipeHandleState".}
{.pop.}

proc failure(action: string, code = osLastError()): ref PtyError =
  newException(PtyError, action & ": " & osErrorMsg(code))

proc dimensions(columns, rows: int): ConsoleSize =
  ConsoleSize(columns: clamp(columns, 1, high(int16).int).int16,
    rows: clamp(rows, 1, high(int16).int).int16)

proc launch(console: Handle, command: openArray[string]): Handle =
  var
    startup: ConsoleStartup
    process: ProcessInformation
    bytes: csize_t
  startup.info.cb = sizeof(startup).int32
  # Let ConPTY supply all three streams even if Witty's caller redirected I/O.
  startup.info.dwFlags = STARTF_USESTDHANDLES
  startup.info.hStdInput = INVALID_HANDLE_VALUE
  startup.info.hStdOutput = INVALID_HANDLE_VALUE
  startup.info.hStdError = INVALID_HANDLE_VALUE
  discard initAttributes(nil, 1, 0, bytes)
  if bytes == 0:
    raise failure("Cannot size terminal startup attributes")
  var storage = newSeq[byte](bytes.int)
  startup.attributes = addr storage[0]
  if initAttributes(startup.attributes, 1, 0, bytes) == 0:
    raise failure("Cannot initialize terminal startup attributes")
  defer: deleteAttributes(startup.attributes)
  if setAttribute(startup.attributes, 0, PseudoConsoleAttribute, console,
      sizeof(Handle).csize_t, nil, nil) == 0:
    raise failure("Cannot attach terminal")
  if createProcessW(newWideCString(command[0]), newWideCString(quoteShellCommand(command)),
      nil, nil, 0, ExtendedStartupInfo, nil, nil, startup.info, process) == 0:
    raise failure("Cannot launch " & command[0])
  discard closeHandle(process.hThread)
  process.hProcess

proc release(handle: var Handle) =
  if handle != 0:
    discard closeHandle(handle)
    handle = 0

proc closed*(pty: Pty): bool =
  pty.output == 0

proc close*(pty: var Pty) =
  # Closing the output first also unblocks ConPTY on pre-24H2 Windows.
  release(pty.output)
  release(pty.input)
  if pty.console != 0:
    closeConsole(pty.console)
    pty.console = 0
  if pty.closer != nil:
    joinThread(pty.closer[])
    pty.closer = nil
  release(pty.process)
  pty.pending.setLen(0)
  pty.offset = 0

proc openPty*(columns, rows: int, command: openArray[string]): Pty =
  if command.len == 0 or command[0].len == 0:
    raise newException(PtyError, "Missing terminal command.")
  result.exitCode = -1
  var
    security = SecurityAttributes(nLength: sizeof(SecurityAttributes).int32)
    childInput, childOutput: Handle
    mode = PIPE_NOWAIT
  try:
    try:
      if createPipe(childInput, result.input, security, ReadLimit) == 0 or
          createPipe(result.output, childOutput, security, ReadLimit) == 0:
        raise failure("Cannot open terminal pipes")
      # Only the host writes in nonblocking mode. ConPTY uses synchronous I/O.
      if setPipeMode(result.input, mode, nil, nil) == 0:
        raise failure("Cannot configure terminal input")
      let hr = createConsole(dimensions(columns, rows), childInput, childOutput,
        0, result.console)
      if hr < 0:
        raise failure("Cannot create terminal", OSErrorCode(hr and 0xffff))
      result.process = launch(result.console, command)
    finally:
      release(childInput)
      release(childOutput)
  except:
    result.close()
    raise

proc openPty*(columns, rows: int): Pty =
  let shell = getEnv("SystemRoot") / "System32" / "WindowsPowerShell" /
    "v1.0" / "powershell.exe"
  openPty(columns, rows, [shell, "-NoLogo"])

proc resize*(pty: var Pty, columns, rows: int) =
  if pty.console != 0:
    let hr = resizeConsole(pty.console, dimensions(columns, rows))
    if hr < 0:
      raise failure("Cannot resize terminal", OSErrorCode(hr and 0xffff))

proc send*(pty: var Pty, data: string) =
  if pty.console == 0 or data.len == 0:
    return
  if data.len > InputLimit - (pty.pending.len - pty.offset):
    raise newException(PtyError, "Terminal input exceeds 1 MiB.")
  if pty.pending.len + data.len > InputLimit:
    pty.pending = pty.pending[pty.offset .. ^1]
    pty.offset = 0
  pty.pending.add(data)

proc flushInput(pty: var Pty) =
  if pty.pending.len > 0 and pty.input != 0:
    var written: int32
    if winlean.writeFile(pty.input, addr pty.pending[pty.offset],
        min(pty.pending.len - pty.offset, ReadLimit).int32, addr written, nil) == 0:
      let code = osLastError()
      if code.int32 notin PipeClosed:
        raise failure("Cannot write terminal input", code)
      return
    pty.offset += written
    if pty.offset == pty.pending.len:
      pty.pending.setLen(0)
      pty.offset = 0

proc finishConsole(console: Handle) {.thread.} =
  closeConsole(console)

proc read*(pty: var Pty): string =
  if pty.closed:
    return
  if pty.console != 0:
    if waitForSingleObject(pty.process, 0) == WAIT_OBJECT_0:
      var code: int32
      if getExitCodeProcess(pty.process, code) == 0:
        raise failure("Cannot get terminal exit status")
      pty.exitCode = code.int
      # Keep draining the final frame until EOF, including on Windows 10
      # where ClosePseudoConsole can block until the host reads its output.
      let closer = new(Thread[Handle])
      createThread(closer[], finishConsole, pty.console)
      pty.closer = closer
      pty.console = 0
    else:
      pty.flushInput()
  var waiting, received: int32
  if not peekNamedPipe(pty.output, lpTotalBytesAvail = addr waiting):
    let code = osLastError()
    if code.int32 notin PipeClosed:
      raise failure("Cannot inspect terminal output", code)
    pty.close()
  elif waiting > 0:
    result = newString(min(waiting.int, ReadLimit))
    if winlean.readFile(pty.output, addr result[0], result.len.int32,
        addr received, nil) == 0:
      raise failure("Cannot read terminal output")
    result.setLen(received.int)
