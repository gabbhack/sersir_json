## Differential mutations across the in-memory scanner and single-byte refills.
import std/[assertions, streams, strutils]
import checkcalls
import sersir, sersir_json, sersir_json/io

type
  Row {.deserialize.} = object
    name: string
    xs: seq[int]
  OneByte = ref object of StreamObj
    source: Stream

proc readOne(s: Stream; buffer: pointer; count: int): int {.nimcall, raises, tags: [ReadIOEffect].} =
  let src: nil OneByte = OneByte(s)
  if src == nil: raise IOError
  result = src.source.readData(buffer, min(count, 1))

proc split(text: string): Stream =
  # Exercise the readDataStr fallback with no readDataStrImpl.
  OneByte(source: newStringStream(text), readDataImpl: readOne)

proc compare(text: string) =
  var expected: Row
  try: expected = fromJson(text, Row)
  except SerdeFailure as failure:
    let error = diagnostic(failure)
    let actual = rejected(readJson(split(text), Row))
    assert actual.kind == error.kind and actual.path == error.path, text
    return
  let actual = must(readJson(split(text), Row))
  assert actual.name == expected.name and actual.xs == expected.xs, text

let prefix = repeat("a", 80)
let seed = """{"na\u006de":"""" & prefix & """λ\n\uD83C\uDF0D","xs":[-12,0,9],"x/~":[true,false,null,1.2e-3]}"""
let row = must(readJson(split(seed), Row))
assert row.name == prefix & "λ\n🌍" and row.xs == @[-12, 0, 9]
compare(seed)
for i in 0 ..< seed.len:
  compare(seed[0 ..< i])
  for c in ['\0', '\x1f', ' ', '"', '\\', '[', '}', ':', ',', '0', '-', 'u', '\x80', '\xff']:
    var changed = seed
    changed[i] = c
    compare(changed)
