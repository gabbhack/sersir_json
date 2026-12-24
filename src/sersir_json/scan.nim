## Find quotes, backslashes and control bytes without requiring a padded input.
{.feature: "staticContracts".}

const
  Stop = 1'u8
  HighByte = 128'u8

func classify(c: char): uint8 {.inline.} =
  # Keep the stop bit independent of the high bit for a single OR reduction.
  (uint8(ord(c)) and HighByte) or uint8(c < ' ') or uint8(c == '"') or uint8(c == '\\')

when defined(nimNativeBackend):
  # No auto-vectorizer here. Classify eight bytes with a small constant table.
  const Prefix = 8
  const BlockSize = 8
  func classes(): array[256, uint8] =
    result = default(array[256, uint8])
    for i in 0 .. 255: result[i] = classify(char(i))
  const flags = classes()
else:
  # Runs inside arrays often end a few bytes past the native prefix.
  # Keep those scalar and limit the cost of replaying the first block.
  const Prefix = 40
  const BlockSize = 32

func scanRun*(text: openArray[char]; first: int; nonAscii: var bool): int
    {.requires: first >= 0 and first <= text.len,
      ensures: result >= first and result <= text.len.} =
  ## Return the exclusive end; high bytes after the delimiter do not count.
  var seen = 0
  var start = first
  template visit(i: int) =
    let c = text[i]
    if c < ' ' or c == '"' or c == '\\':
      nonAscii = seen >= 128
      return i
    seen = seen or ord(c)

  # In a stream, even a short run can have a whole refill behind it.
  # Stop at an early escape or quote without scanning a whole block.
  if first <= text.len - Prefix:
    for j in first ..< first + Prefix: visit(j)
    start += Prefix
  # Only speculate after consuming the prefix. On C a full block may fit
  # even when fewer than Prefix bytes remain.
  while start > first and start <= text.len - BlockSize:
    when defined(nimNativeBackend):
      let mask = flags[ord(text[start])] or flags[ord(text[start + 1])] or
          flags[ord(text[start + 2])] or flags[ord(text[start + 3])] or
          flags[ord(text[start + 4])] or flags[ord(text[start + 5])] or
          flags[ord(text[start + 6])] or flags[ord(text[start + 7])]
    else:
      # Fixed trip count, no branches or early exits: the C compiler can vectorize this.
      var mask = 0'u8
      for k in start ..< start + BlockSize:
        mask = mask or classify(text[k])
    # Replay a block containing a stop byte in the scalar tail. Do not merge
    # its high bit: that byte might belong to the next token.
    if (mask and Stop) != 0: break
    seen = seen or int(mask)
    start += BlockSize
  for i in start ..< text.len: visit(i)
  nonAscii = seen >= 128
  result = text.len
