## Array elements have plenty of input after their closing quote. Unlike a
## standalone token, they exercise block speculation even on short strings.
import std/[strutils, streams]
import sersir, sersir_json, sersir_json/io, measure

type Items = array[128, string]
type Views = array[128, TextSpan]
var wire {.threadvar.}: string

proc readItems(): int =
  try:
    let x = fromJson(wire, Items)
    result = x[0].len+x[127].len
  except SerdeFailure as e: panic diagnostic(e).message

proc readViews(): int =
  try:
    let v = fromJsonBorrowed(wire, Views)
    result = v[v.value[0]].len+v[v.value[127]].len
  except SerdeFailure as e: panic diagnostic(e).message

proc streamItems(): int =
  try:
    let x = readJson(newStringStream(wire), Items)
    result = x[0].len+x[127].len
  except SerdeFailure as e: panic diagnostic(e).message

for n in [7, 8, 10, 20, 36, 39, 40, 41, 71, 72, 73, 256]:
  let value = "\"" & repeat("a", n) & "\""
  wire = "[" & repeat(value & ",", 127) & value & "]"
  if readItems() != 2*n or readViews() != 2*n or streamItems() != 2*n: panic "wrong value"
  let count = 14000 div (n+15)
  measure("fromJson/" & $n, count, readItems)
  measure("borrowed/" & $n, count, readViews, noAlloc = true)
  measure("readJson/" & $n, count, streamItems)
