when defined(windows):
  include windows_pty_cases
else:
  include posix_pty_cases
