## Run the same fixtures on both revisions. Build inputs outside the timed loops.
import std/[strutils, streams]
import sersir, sersir_json, sersir_json/io
import measure

type
  Row {.serde.} = object
    id: int
    name: string
    active: bool
  Batch = array[32, Row]
  Integers = array[128, int64]
  Decimals = array[128, float64]
  Singles = array[128, float32]

var
  rows {.threadvar.}: Batch
  ints {.threadvar.}: Integers
  decimals {.threadvar.}: Decimals
  rowsWire {.threadvar.}: string
  intsWire {.threadvar.}: string
  floatWire {.threadvar.}: string
  skipped {.threadvar.}: string
  text {.threadvar.}: string
  wire {.threadvar.}: string
  output {.threadvar.}: string

proc prepare() {.raises: SerdeFailure.} =
  for i in 0 ..< rows.len:
    rows[i] = Row(id: i, name: "short tag", active: i mod 2 == 0)
  for i in 0 ..< ints.len:
    ints[i] = int64(i - 64) * 123456789'i64
    decimals[i] = float64(i - 64) * 0.125
  rowsWire = toJson(rows)
  intsWire = toJson(ints)
  floatWire = toJson(decimals)
  skipped = "{\"extra\":" & rowsWire & ",\"id\":7,\"name\":\"Ada\",\"active\":true}"
  if toJson(fromJson(rowsWire, Batch)) != rowsWire or toJson(fromJson(intsWire, Integers)) != intsWire or
      toJson(fromJson(floatWire, Decimals)) != floatWire or toJson(readJson(newStringStream(rowsWire), Batch)) != rowsWire:
    panic "bad input"

template operation(name, body: untyped) {.untyped.} =
  proc name(): int =
    try: result = body
    except SerdeFailure as failure: panic diagnostic(failure).message

operation(readRows, fromJson(rowsWire, Batch)[31].id)
operation(streamRows, readJson(newStringStream(rowsWire), Batch)[31].id)
operation(writeRows, toJson(rows).len)
operation(streamWrite, writeJson(newStringStream(), rows))
operation(skipRows, fromJson(skipped, Row).id)
operation(readInts, int(fromJson(intsWire, Integers)[127]))
operation(writeInts, toJson(ints).len)
operation(readFloats, abs(int(fromJson(floatWire, Decimals)[127] * 8.0)))
operation(readSingles, abs(int(fromJson(floatWire, Singles)[127] * 8.0'f32)))
operation(writeFloats, toJson(decimals).len)
operation(readText, fromJson(wire, string).len)
operation(streamText, readJson(newStringStream(wire), string).len)
operation(writeText, toJson(text).len)
operation(reuseText, (toJsonInto(output, text); output.len))

proc strings(label, payload: string; iterations: int) {.raises: SerdeFailure.} =
  text = payload
  wire = toJson(text)
  if fromJson(wire, string) != text or readJson(newStringStream(wire), string) != text or
      reuseText() != wire.len or output != wire: panic "bad string"
  measure(label & "/read", iterations, readText)
  measure(label & "/write", iterations, writeText)
  measure(label & "/reuse", iterations, reuseText, noAlloc = true)
  measure(label & "/stream-read", iterations, streamText)

try:
  prepare()
  measure("rows/read", 800, readRows)
  measure("rows/write", 800, writeRows)
  measure("rows/skip", 800, skipRows)
  measure("rows/stream-read", 400, streamRows)
  measure("rows/stream-write", 400, streamWrite)
  measure("int64/read", 1200, readInts, noAlloc = true)
  measure("int64/write", 1200, writeInts)
  measure("float64/read", 600, readFloats, noAlloc = true)
  measure("float64/write", 600, writeFloats)
  # Exercise the exact-operand boundary separately from the short decimals.
  floatWire = "[" & repeat("-3.141592653589793,", 127) & "-3.141592653589793]"
  if fromJson(floatWire, Decimals)[127] != -3.141592653589793: panic "bad double"
  measure("float64/16-digits", 600, readFloats, noAlloc = true)
  floatWire = "[" & repeat("-123456.78,", 127) & "-123456.78]"
  if fromJson(floatWire, Singles)[127] != -123456.78'f32: panic "bad single"
  measure("float32/8-digits", 600, readSingles, noAlloc = true)
  strings("ascii", repeat("abcdefgh", 1024), 500)
  strings("utf8", repeat("Привет 🌍", 256), 300)
  strings("sparse", "\n" & repeat("abcdefgh", 512) & "\t", 300)
  strings("escape", repeat("one\n\"two\"\\", 128), 300)
except SerdeFailure as failure: panic diagnostic(failure).message
