when defined(windows):
  import ./windowsptys
  export windowsptys
else:
  import ./posixptys
  export posixptys
