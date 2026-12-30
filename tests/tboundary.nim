import std/[assertions, streams]
import sersir_json, sersir_json/io, checkcalls
import sersir
from boundarymodel import Reading, Packet, Cursor

let input = "7"
assert int(must(fromJson(input, Reading))) == 8
assert int(must(fromJsonView(input, Reading))) == 8
assert int(must(readJson(newStringStream(input), Reading))) == 8
assert must(toJson(Reading(8))) == input
assert rejected(fromJson("false", Reading)).kind == wrongType
assert rejected(fromJson("7 8", Reading)).kind == trailingData
assert rejected(fromJsonView("7 8", Reading)).kind == trailingData
assert rejected(fromJsonBorrowed("7 8", Reading)).kind == trailingData
assert rejected(readJson(newStringStream("7 8"), Reading)).kind == trailingData
try:
  let doc = fromJsonBorrowed(input, Reading)
  assert int(doc.value) == 8 and toJson(doc) == input
except SerdeFailure as failure: panic diagnostic(failure).message

let wire = "{\"x\":7}"
let target = newStringStream()
assert must(writeJson(target, Packet(x: Reading(8)))) == wire.len
assert target.data == wire
try:
  let doc = fromJsonBorrowed(wire, Packet)
  let copy = newStringStream()
  assert writeJson(copy, doc) == wire.len and copy.data == wire
except SerdeFailure as failure: panic diagnostic(failure).message

let read = rejected(readJson(newStringStream("{\"x\":0}"), Packet))
assert read.kind == invalidValue and read.path == "/x" and read.message == "zero on wire"
let write = rejected(toJson(@[Reading(8), Reading(0)]))
assert write.kind == invalidValue and write.path == "/1" and write.message == "empty reading"

proc add(state: var Cursor; item: sink Reading) {.raises: SerdeFailure.} =
  if int(item) == 10: reject(invalidValue, "stop read")
  state.count += int(item)

proc next(state: var Cursor): Reading {.raises: SerdeFailure.} =
  if state.count == 2: reject(invalidValue, "stop write")
  inc state.count
  result = Reading(state.count + 1)

var consumed, sent, stopped: Cursor
assert must(readJsonArray(newStringStream("[1,2]"), Reading, consumed, add)) == 2
assert consumed.count == 5
assert rejected(readJsonArray(newStringStream("[]!"), Reading, consumed, add)).kind == trailingData
let failedRead = rejected(readJsonArray(newStringStream("[1,9]"), Reading, consumed, add))
assert failedRead.path == "/1" and failedRead.message == "stop read" and consumed.count == 7
let output = newStringStream()
assert must(writeJsonArray(output, 2, sent, next)) == 5
assert sent.count == 2 and output.data == "[1,2]"
let failedWrite = rejected(writeJsonArray(newStringStream(), 3, stopped, next))
assert failedWrite.path == "/2" and failedWrite.message == "stop write" and stopped.count == 2

type NoRead = object
type OpenArrayOnly = object

proc deserialize*[D: Deserializer](d: var D; t: typedesc[NoRead]): NoRead {.raises: SerdeFailure.} = NoRead()
proc deserialize*[D: Deserializer](d: var D; t: typedesc[OpenArrayOnly]): OpenArrayOnly {.raises: SerdeFailure.} =
  discard d.openSeq()
  result = OpenArrayOnly()

template incomplete(text, T: untyped) {.untyped.} =
  assert rejected(fromJson(text, T)).kind == invalidSyntax
  assert rejected(fromJsonView(text, T)).kind == invalidSyntax
  assert rejected(fromJsonBorrowed(text, T)).kind == invalidSyntax
  assert rejected(readJson(newStringStream(text), T)).kind == invalidSyntax

incomplete("", NoRead)
incomplete(" \t", NoRead)
incomplete("[", OpenArrayOnly)

proc count[T](n: var int; item: sink T) {.raises: SerdeFailure.} = inc n

var delivered = 0
let unclosed = rejected(readJsonArray(newStringStream("[[]"), OpenArrayOnly, delivered, count[OpenArrayOnly]))
assert unclosed.kind == invalidSyntax and unclosed.path == "/0" and delivered == 0
let unread = rejected(readJsonArray(newStringStream("[1]"), NoRead, delivered, count[NoRead]))
assert unread.kind == invalidSyntax and unread.path == "/0" and delivered == 0
