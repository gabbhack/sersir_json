# Keep constant evaluation independent of Sersir to avoid rebuilding its plugins.
include escapechars

const hexDigits* = digits

func shortEscapes(): array[256, char] =
  # Zero marks an invalid code. Unicode escapes are decoded separately.
  result = default(array[256, char])
  for c in ['"', '\\', '/']: result[ord(c)] = c
  result[ord('t')] = '\t'
  result[ord('n')] = '\n'
  result[ord('r')] = '\r'
  result[ord('b')] = '\b'
  result[ord('f')] = '\f'

const unescaped* = shortEscapes()

func escapeTable(): array[256, char] =
  result = default(array[256, char])
  for i in 0 .. 31: result[i] = escapeCode(char(i))
  for c in ['"', '\\']: result[ord(c)] = escapeCode(c)

const escapeCodes* = escapeTable()
