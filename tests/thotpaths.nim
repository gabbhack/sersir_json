## Word and refill boundaries are independent of JSON token boundaries.
import checkcalls, std/[assertions, streams, strutils, parseutils]
import sersir, sersir_json, sersir_json/io

template streamed(wire, T: untyped): untyped = readJson(newStringStream(wire), T)

proc checkText(value, wire: string) =
  var output = "previous output stored here"
  let alias = output
  must(toJsonInto(output, value))
  assert output == wire and alias == "previous output stored here"
  assert must(toJson(value)) == wire
  let stream = newStringStream()
  assert must(writeJson(stream, value)) == wire.len and stream.data == wire
  assert must(fromJson(wire, string)) == value
  assert must(streamed(wire, string)) == value
  assert $must(fromJsonView(wire, TextView)) == value

for i in 0 .. 32:
  let prefix = repeat("a", i)
  for item in [("\0", "\\u0000"), ("\x1f", "\\u001f"), ("\b", "\\b"), ("\t", "\\t"), ("\n", "\\n"),
      ("\r", "\\r"), ("\f", "\\f"), ("\\", "\\\\"), ("\"", "\\\""), ("λ🌍", "λ🌍")]:
    let tail = "#]!@0123456789"
    checkText(prefix & item[0] & tail, "\"" & prefix & item[1] & tail & "\"")
  let raw = "\"" & prefix & "\x1f0123456789\""
  assert rejected(fromJson(raw, string)).kind == invalidSyntax
  assert rejected(streamed(raw, string)).kind == invalidSyntax
  let bad = prefix & "\x80abcdefghi"
  assert rejected(toJson(bad)).kind == invalidValue
  assert rejected(fromJson("\"" & bad & "\"", string)).kind == invalidValue
  assert rejected(streamed("\"" & bad & "\"", string)).kind == invalidValue
  # Delimiters after a slice are not part of the input, even on unaligned reads.
  let source = prefix & "\"abcdefgh\"\x80"
  assert must(fromJson(source.toOpenArray(i, i + 9), string)) == "abcdefgh"
  assert rejected(fromJson(source.toOpenArray(i, i + 8), string)).kind == invalidSyntax

# Split a four-byte sequence across 16-byte blocks at the UTF-8 threshold.
for n in [63, 64, 65]:
  let head = repeat("x", 47)
  let tail = repeat("y", n - head.len - 4)
  let value = head & "\xf4\x8f\xbf\xbf" & tail
  checkText(value, "\"" & value & "\"")
  for bad in [head & "\xf4\x90\x80\x80" & tail, repeat("x", n - 1) & "\xc2"]:
    let wire = "\"" & bad & "\""
    assert rejected(fromJson(wire, string)).kind == invalidValue
    assert rejected(streamed(wire, string)).kind == invalidValue
    assert rejected(toJson(bad)).kind == invalidValue
    assert rejected(writeJson(newStringStream(), bad)).kind == invalidValue

# The long writer path is selected by input length, before escaping.
for n in [511, 512, 513, 2047, 2048, 2049, 8192]:
  let fill = repeat("x", n - 2)
  checkText(fill & " /", "\"" & fill & " /\"")
  checkText(fill & "λ", "\"" & fill & "λ\"")
  checkText(fill & "\0\"", "\"" & fill & "\\u0000\\\"\"")
  checkText("\\" & fill & "\t", "\"\\\\" & fill & "\\t\"")
  let head = repeat("x", 47)
  let tail = repeat("x", n - 49)
  checkText(head & "\x1f\"" & tail, "\"" & head & "\\u001f\\\"" & tail & "\"")
  var output = newStringOfCap(n + 2)
  for bad in ["\x80" & fill & "\n", head & "\x80" & tail & "\n", fill & "\x80\n",
      "\n" & fill & "\x80", fill & "x\x80"]:
    assert rejected(toJson(bad)).kind == invalidValue
    let dest = newStringStream()
    assert rejected(writeJson(dest, bad)).kind == invalidValue and dest.data.len == 0
    must(toJsonInto(output, fill & " /"))
    assert output == "\"" & fill & " /\""
    try:
      toJsonInto(output, bad)
      panic "expected invalid UTF-8"
    except SerdeFailure as failure:
      assert diagnostic(failure).kind == invalidValue and output.len == 0

# Validate UTF-8 across the 2048-byte scan boundary, including the stream path.
for n in [0, 2047, 2048, 2064, 4095]:
  let head = repeat("x", n)
  let tail = repeat("y", 8192 - n)
  let value = head & "🌍" & tail
  checkText(value, "\"" & value & "\"")
  let bad = "\"" & head & "\x80" & tail & "\""
  assert rejected(fromJson(bad, string)).kind == invalidValue
  assert rejected(fromJsonBorrowed(bad, TextSpan)).kind == invalidValue
  assert rejected(streamed(bad, string)).kind == invalidValue

# Cross the staging boundary with two- and six-byte escapes. Vary both
# the available tail and the length of the following unescaped run.
for n in [0, 1, 2, 60, 61, 62, 63, 64, 65, 122, 123, 124, 125, 126, 127, 128, 129, 511, 4095]:
  let input = repeat("\n", n)
  let wire = repeat("\\n", n)
  for k in 0 .. 7:
    let run = repeat("x", k)
    let tail = repeat("a", 257) & "🌍"
    checkText(input & run & "\x1f\"" & tail & "\t",
      "\"" & wire & run & "\\u001f\\\"" & tail & "\\t\"")

# The first error (broken UTF-8 before an escape) wins over later bad syntax.
assert rejected(fromJson("\"\\n\x80\\z\"", string)).kind == invalidValue
for n in [510, 511, 512, 513, 4092, 4093, 4094, 4095, 4096, 4097, 8191]:
  let fill = repeat("z", n)
  checkText(fill & "\"\\λ🌍\t", "\"" & fill & "\\\"\\\\λ🌍\\t\"")
  let escaped = "\"\\n" & fill & "\\uD83C\\uDF0D\""
  assert must(streamed(escaped, string)) == "\n" & fill & "🌍"
  let limits = DecodeLimits(maxStringBytes: n + 4)
  assert rejected(fromJson(escaped, string, limits)).kind == outOfRange
  assert rejected(readJson(newStringStream(escaped), string, limits)).kind == outOfRange
  assert rejected(streamed("\"" & fill & "\xc2\"", string)).kind == invalidValue

type Row {.serde.} = object
  id: int
  label: string
for i in 0 .. 48:
  let wire = repeat(" ", 4096 - i) & """{"label":"λ🌍","\u0069d":12345678901234567}"""
  let row = must(streamed(wire, Row))
  assert row.id == 12345678901234567 and row.label == "λ🌍"
  let invalid = repeat(" ", 4096 - i) & """{"id":1,"\u0069d":2}"""
  let error = rejected(streamed(invalid, Row))
  assert error.kind == duplicateField and error.path == "/id"

for x in [0'u64, 1, 9999999, 10000000, 12345678, 99999999, 1234567890123456789'u64, high(uint64)]:
  let wire = $x
  assert must(fromJson(wire, uint64)) == x
  assert must(streamed(wire, uint64)) == x
for wire in ["18446744073709551616", "20000000000000000000", "100000000000000000000", "-0", repeat("9", 1000)]:
  assert rejected(fromJson(wire, uint64)).kind == outOfRange
  assert rejected(streamed(wire, uint64)).kind == outOfRange
for wire in ["9223372036854775808", "-9223372036854775809", "-18446744073709551616", repeat("9", 32)]:
  assert rejected(fromJson(wire, int64)).kind == outOfRange
assert must(fromJson("-9223372036854775808", int64)) == low(int64)
assert must(fromJson("9223372036854775807", int64)) == high(int64)
for wire in ["-", "-01", "00", "1.", "12345678e-", "-0.e1", "18446744073709551616.0e"]:
  assert rejected(fromJson(wire, int64)).kind == invalidSyntax
  assert rejected(fromJson(wire, float64)).kind == invalidSyntax
for wire in ["12345678.0", "18446744073709551616e1"]:
  assert rejected(fromJson(wire, uint64)).kind == wrongType
for wire in ["-0", "-0.0", "1.234567", "9999999", "99999999", "0.00000000000001", "999999999999999",
    "16777216", "16777217", "-167772.15", "0.0000000001", "0.00000000001", "-3.141592653589793",
    "9007199254740992", "-9007199254740993", "-0.000000000000000000", "0.000000000000000001",
    "0.0000000000000000001", "18446744073709551616.0", "184467440737095516.16", "1.40129846e-45",
    "1.234567890123456789e+12"]:
  var f = 0'f32
  var g = 0'f64
  assert parseFloat(wire, f) == wire.len and parseFloat(wire, g) == wire.len
  assert cast[uint32](must(fromJson(wire, float32))) == cast[uint32](f)
  assert cast[uint64](must(fromJson(wire, float64))) == cast[uint64](g)
  assert cast[uint32](must(streamed(wire, float32))) == cast[uint32](f)
  assert cast[uint64](must(streamed(wire, float64))) == cast[uint64](g)

# A high byte after an escape, including an escaped run crossing the block
# boundary, must not bypass validation even when the prefix is all ASCII.
for n in [0, 7, 8, 15, 16, 510, 511, 512, 513, 8192]:
  let fill = repeat("a", n)
  checkText("\n" & fill & "🌍\t", "\"\\n" & fill & "🌍\\t\"")
  let bad = "\n" & fill & "\x80"
  assert rejected(toJson(bad)).kind == invalidValue
  assert rejected(writeJson(newStringStream(), bad)).kind == invalidValue
  let invalid = "\"\\n" & fill & "\x80\""
  assert rejected(fromJson(invalid, string)).kind == invalidValue
  assert rejected(streamed(invalid, string)).kind == invalidValue

let floats = [1.2345678901234567, -0.0, 7.89e-123, 123.0, 1.7976931348623157e308]
let floatStream = newStringStream()
let expected = must(toJson(floats))
assert must(writeJson(floatStream, floats)) == expected.len and floatStream.data == expected
let uintStream = newStringStream()
assert must(writeJson(uintStream, high(uint64))) == 20 and uintStream.data == $high(uint64)

# Leave one byte in the first block for the number. Checking only the final
# contents would not catch a writer appending a whole number before draining.
type Recorder = ref object of StreamObj
  writes: seq[int]
  bytes: string

proc record(s: Stream; data: pointer; count: int) {.nimcall, raises, tags: [WriteIOEffect].} =
  let outp: nil Recorder = Recorder(s)
  if outp == nil: raise IOError
  assert count > 0 and count <= 4096
  outp.writes.add count
  let first = outp.bytes.len
  let dest = beginStore(outp.bytes, first + count, first)
  if dest == nil: raise IOError
  copyMem(dest, data, count)
  endStore(outp.bytes)

template checkBlocks(number: untyped) =
  block:
    let pair = (repeat("x", 4091), number)
    let wire = must(toJson(pair))
    let stream = Recorder(writeDataImpl: record)
    assert must(writeJson(stream, pair)) == wire.len
    assert stream.writes == @[4096, wire.len - 4096]
    assert stream.bytes == wire

checkBlocks(high(uint64))
checkBlocks(-1.2345678901234567e-120)

# An exact fit drains once. Only the remaining bytes start a new block.
for n in [0, 4093, 4094, 4095, 4096, 8190]:
  let value = repeat("a", n)
  let stream = Recorder(writeDataImpl: record)
  assert must(writeJson(stream, value)) == n + 2
  assert stream.bytes == "\"" & value & "\""
  if n + 2 <= 4096: assert stream.writes == @[n + 2]
  else: assert stream.writes == @[4096, n + 2 - 4096]
