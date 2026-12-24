## Find quotes, backslashes and control bytes without requiring a padded input.
{.feature: "staticContracts".}

func scanRun*(text: openArray[char]; first: int; nonAscii: var bool): int
    {.requires: first >= 0 and first <= text.len,
      ensures: result >= first and result <= text.len.} =
  ## Return the exclusive end; high bytes after the delimiter do not count.
  var seen = 0
  for i in first ..< text.len:
    let c = text[i]
    if c < ' ' or c == '"' or c == '\\':
      nonAscii = seen >= 128
      return i
    seen = seen or ord(c)
  nonAscii = seen >= 128
  result = text.len
