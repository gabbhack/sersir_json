## Standalone JSON consumer compiled by pnak.sh with the allocation counter enabled.
import std/[strutils, syncio]
import sersir, sersir/keys, sersir_json

when SersirProtocolVersion != 4 or not declared(matchKey):
  {.error: "Expected Sersir Protocol 4 with key lookup".}

type
  Record {.serde.} = object
    id: int
    ok: bool

  Strict {.serde(denyUnknownFields).} = object
    id: int

  Recipient = object
    case
    of ChatNumber: number: int64
    of Channel: username: string

proc deserialize*[D: KindReader](d: var D; t: typedesc[Recipient]): Recipient {.raises: SerdeFailure.} =
  case d.peekKind()
  of vkNumber: result = Recipient.ChatNumber(number: deserialize(d, int64))
  of vkString: result = Recipient.Channel(username: deserialize(d, string))
  else: reject(wrongType, "expected chat ID or username")

proc rejectedKeyCost(length: int): int =
  let wire = "{\"\\u0061" & repeat("a", length) & "\":0}"
  let before = allocations()
  try:
    discard fromJson(wire, Strict, DecodeLimits(maxStringBytes: 16))
    panic "accepted oversized key"
  except SerdeFailure as failure:
    if diagnostic(failure).kind != outOfRange: panic "wrong key limit error"
  result = allocations() - before

if rejectedKeyCost(200 * 1024) != rejectedKeyCost(16):
  panic "allocated beyond the escaped key budget"

let input = "{" & repeat("\"this-is-an-unknown-key-longer-than-inline-storage\":[1],", 8) & "\"id\":42,\"ok\":true}"
try:
  let before = allocations()
  let record = fromJson(input, Record)
  if allocations() != before: panic "skipping unknown keys allocated memory"
  if record.id != 42 or not record.ok or toJson(record) != """{"id":42,"ok":true}""":
    panic "unexpected record"
  case fromJson("\"@news\"", Recipient)
  of Channel(name):
    if name != "@news": panic "unexpected recipient"
  else: panic "expected Channel"
except SerdeFailure as failure: panic diagnostic(failure).message
echo "installed sersir_json OK"
