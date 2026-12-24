## Differential oracle for the optional optimized scanner. A byte after the
## first delimiter must affect neither the offset nor the high-byte flag.
import std/[assertions, strutils]
import sersir_json/[scan, fastscan]

proc compare(text: openArray[char]; first: int) =
  var plain = true
  var fast = false
  let stop = scan.scanRun(text, first, plain)
  assert fastscan.scanRun(text, first, fast) == stop
  assert fast == plain

for n in [0, 1, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127]:
  var text = repeat("a", n + 2)
  text[0] = '\x80'
  text[n + 1] = '"'
  compare(text, n + 1)
  let first = n mod 7
  for i in first ..< n:
    for code in 0 .. 255:
      text[i + 1] = char(code)
      compare(text.toOpenArray(1, n), first)
      if i + 1 < n:
        text[i + 2] = '\x80'
        compare(text.toOpenArray(1, n), first)
        text[i + 2] = 'a'
    text[i + 1] = 'a'
