## Independent scalar oracle for the checked blocks and optional raw scanner.
import std/[assertions, strutils]
import sersir_json/[scan, fastscan]

proc compare(text: openArray[char]; first: int) =
  var expected = first
  var high = false
  while expected < text.len:
    let c = text[expected]
    if c < ' ' or c == '"' or c == '\\': break
    if c >= '\x80': high = true
    inc expected
  var plain = not high
  var fast = not high
  let stop = scan.scanRun(text, first, plain)
  assert stop == expected and plain == high
  assert fastscan.scanRun(text, first, fast) == expected and fast == high

# Offset each slice and vary the prefix before the first full block. Neither
# bytes before first nor high bytes beyond the first stop may affect the flag.
for n in [0, 1, 7, 8, 9, 15, 16, 17, 31, 32, 33, 39, 40, 41, 63, 64, 65, 71, 72, 73, 103, 104, 105, 127, 128, 129, 135, 136, 137]:
  let first = n mod 7
  var text = repeat("\x80", first + 1) & repeat("a", n) & "\""
  let last = first + n
  compare(text, text.len)
  compare(text.toOpenArray(1, last), first)
  for i in first ..< last:
    for code in 0 .. 255:
      text[i + 1] = char(code)
      compare(text.toOpenArray(1, last), first)
      if i + 1 < last:
        text[i + 2] = '\x80'
        compare(text.toOpenArray(1, last), first)
        text[i + 2] = 'a'
    text[i + 1] = 'a'

# Preserve high bytes from previous blocks when replaying the final block.
for split in [7, 8, 9, 15, 16, 17, 39, 40, 41, 63, 64, 65, 71, 72, 73, 103, 104, 105, 127, 128, 129, 135, 136, 137]:
  for stop in ['"', '\\', '\0', '\x1f']:
    compare("\x80" & repeat("a", split - 1) & $stop & repeat("b", 128), 0)
    compare(repeat("a", split) & $stop & repeat("\x80", 128), 0)

# A high byte in the first full block must survive a later delimiter, even
# when the scalar prefix is entirely ASCII.
for split in [16, 17, 72, 73, 136, 137]:
  compare(repeat("a", 8) & "\x80" & repeat("b", split - 9) & "\"" & repeat("c", 128), 0)

# On C the first full block starts at 40, not 8. Force a clean first block
# and a delimiter inside the next one, well before the end of the buffer.
for split in [72, 73, 104, 105, 136, 137]:
  compare(repeat("a", 40) & "\x80" & repeat("b", split - 41) & "\"" & repeat("c", 128), 0)

# A later token can fill the slice even if this run ends at the SIMD handoff.
for n in [2047, 2048, 2049, 2063, 2064, 2065, 2175, 2176, 4095, 4096]:
  let run = repeat("q", n)
  let tail = repeat("\x80", 129)
  for stop in ['"', '\\', '\0', '\x1f']:
    compare("\x80" & run & $stop & tail, 1)
    compare("x\x80" & run & $stop & tail, 1)
    compare("x" & run & "\x80" & $stop & tail, 1)
  compare(run & "\x80", 0)

for remaining in 32 .. 39:
  compare("ab\"" & repeat(" ", remaining - 3), 0)
