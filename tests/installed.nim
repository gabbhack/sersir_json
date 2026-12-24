## Standalone consumer compiled by pnak.sh with the allocation counter enabled.
import std/strutils
import sersir, sersir/keys, sersir_json

when not declared(plannedIndex):
  {.error: "Expected Sersir with planned key lookup".}

type Record {.serde.} = object
  id: int
  ok: bool

let input = "{" & repeat("\"this-is-an-unknown-key-longer-than-inline-storage\":[1],", 8) & "\"id\":42,\"ok\":true}"
try:
  let before = allocations()
  let record = fromJson(input, Record)
  if allocations() != before: panic "skipping unknown keys allocated memory"
  if record.id != 42 or not record.ok or toJson(record) != """{"id":42,"ok":true}""":
    panic "unexpected record"
except SerdeFailure as failure: panic diagnostic(failure).message
