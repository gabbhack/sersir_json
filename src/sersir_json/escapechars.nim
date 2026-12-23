## Shared by the compiler plugin and runtime writer. Only for characters
## that require escaping (control bytes, double quote and backslash).
const digits = "0123456789abcdef"

func escapeCode(c: char): char {.inline.} =
  case c
  of '"', '\\': result = c
  of '\n': result = 'n'
  of '\r': result = 'r'
  of '\t': result = 't'
  of '\b': result = 'b'
  of '\f': result = 'f'
  else: result = 'u' # Other control characters.
