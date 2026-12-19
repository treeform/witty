import std/strutils

const
  DefaultForeground* = 0xdee2eb
  DefaultBackground* = 0x15181f

func report(code, color: int): string =
  ## Expands each RGB byte to a 16-bit channel for an OSC reply.
  result = "\e]" & $code & ";rgb:"
  for shift in [16, 8, 0]:
    if shift != 16:
      result.add('/')
    let channel = (color shr shift) and 255
    result.add((channel * 257).toHex(4).toLowerAscii())

proc colorReply*(payload: string, bell = false): string =
  ## Answers default color queries with the same terminator as the request.
  const
    Foreground = report(10, DefaultForeground)
    Background = report(11, DefaultBackground)
  let ending = if bell: "\a" else: "\e\\"
  case payload
  of "10;?":
    Foreground & ending
  of "11;?":
    Background & ending
  of "10;?;?":
    Foreground & ending & Background & ending
  else:
    ""
