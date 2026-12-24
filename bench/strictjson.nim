## RFC 8259 syntax gate for the external corpus. The pinned std/json accepts
## comments, trailing commas and non-JSON numbers, even in otherwise valid data.
## Keep this separate from both the adapter and the semantic comparison.
import std/unicode

func take(s: string; i: var int; c: char): bool =
  result = i < s.len and s[i] == c
  if result: inc i

func spaces(s: string; i: var int) =
  while i < s.len and s[i] in {' ', '\t', '\r', '\n'}: inc i

func quoted(s: string; i: var int): bool =
  if not s.take(i, '"'): return false
  while i < s.len:
    let c = s[i]
    inc i
    if c == '"': return true
    if c < ' ': return false
    if c == '\\':
      if i == s.len: return false
      let escape = s[i]
      inc i
      if escape == 'u':
        for digit in 0 ..< 4:
          if i == s.len or s[i] notin {'0'..'9', 'a'..'f', 'A'..'F'}: return false
          inc i
      elif escape notin {'"', '\\', '/', 'b', 'f', 'n', 'r', 't'}: return false
  result = false

func digits(s: string; i: var int): bool =
  let start = i
  while i < s.len and s[i] in {'0'..'9'}: inc i
  result = i > start

func number(s: string; i: var int): bool =
  discard s.take(i, '-')
  if not s.take(i, '0') and not s.digits(i): return false
  if s.take(i, '.') and not s.digits(i): return false
  if s.take(i, 'e') or s.take(i, 'E'):
    if not s.take(i, '+'): discard s.take(i, '-')
    if not s.digits(i): return false
  result = true

func value(s: string; i: var int; depth: int): bool =
  s.spaces(i)
  if i == s.len or depth > 512: return false
  case s[i]
  of '"': result = s.quoted(i)
  of '-', '0'..'9': result = s.number(i)
  of 't', 'f', 'n':
    let word = if s[i] == 't': "true" elif s[i] == 'f': "false" else: "null"
    for c in word:
      if not s.take(i, c): return false
    result = true
  of '[', '{':
    let obj = s[i] == '{'
    let close = if obj: '}' else: ']'
    inc i
    s.spaces(i)
    if s.take(i, close): return true
    while true:
      if obj:
        if not s.quoted(i): return false
        s.spaces(i)
        if not s.take(i, ':'): return false
      if not s.value(i, depth + 1): return false
      s.spaces(i)
      if s.take(i, close): return true
      if not s.take(i, ','): return false
      s.spaces(i)
  else: result = false

func validJson*(s: string): bool =
  var i = 0
  if validateUtf8(s) != -1 or not s.value(i, 0): return false
  s.spaces(i)
  result = i == s.len
