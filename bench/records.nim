## Schema-sensitive workloads. Keep the fixtures independent of key dispatch.
import std/[streams, strutils]
import sersir, sersir_json, sersir_json/io
import sersir/keys
import measure

func zero(x: int): bool = x == 0

type
  Tiny {.serde.} = object
    id: int
    ok: bool
  Identity {.flattenable.} = object
    accountId {.aliases("old/~id").}: int
    label {.renamed("user\"name").}: string
  Profile {.serde.} = object
    hidden {.skipSerializeIf(zero), defaultValue: 0.}: int
    person {.flatten.}: Identity
    hits, age, month, day, score, quota: int
    enabled: bool
    note {.skipDeserializing.}: string
  Wide {.serde.} = object
    field00, field01, field02, field03, field04, field05, field06, field07: int
    field08, field09, field10, field11, field12, field13, field14, field15: int
    field16, field17, field18, field19, field20, field21, field22, field23: int
    field24, field25, field26, field27, field28, field29, field30, field31: int
    field32, field33, field34, field35, field36, field37, field38, field39: int
    field40, field41, field42, field43, field44, field45, field46, field47: int
    field48, field49, field50, field51, field52, field53, field54, field55: int
    field56, field57, field58, field59, field60, field61, field62, field63: int
  Large = seq[Profile]

var
  tiny {.threadvar.}: Tiny
  medium {.threadvar.}: Profile
  wide {.threadvar.}: Wide
  large {.threadvar.}: Large
  wire {.threadvar.}: string
  output {.threadvar.}: string

template operation(name, body: untyped) {.untyped.} =
  proc name(): int =
    try: result = body
    except SerdeFailure as failure: panic diagnostic(failure).message

operation(readTiny, fromJson(wire, Tiny).id)
operation(streamTiny, readJson(newStringStream(wire), Tiny).id)
operation(writeTiny, (toJsonInto(output, tiny); output.len))
operation(readProfile, fromJson(wire, Profile).person.accountId)
operation(writeProfile, (toJsonInto(output, medium); output.len))
operation(readWide, fromJson(wire, Wide).field63)
operation(writeWide, (toJsonInto(output, wide); output.len))
operation(readLarge, fromJson(wire, Large)[1023].hidden)
operation(writeLarge, (toJsonInto(output, large); output.len))

proc run() {.raises: SerdeFailure.} =
  when not declared(matchKey):
    panic "The records benchmark requires Sersir with matchKey"
  tiny = Tiny(id: 42, ok: true)
  wire = toJson(tiny)
  if wire != """{"id":42,"ok":true}""" or readTiny() != 42 or writeTiny() != wire.len or output != wire:
    panic "tiny fixture"
  measure("tiny/read", 30000, readTiny, noAlloc = true)
  measure("tiny/write", 30000, writeTiny, noAlloc = true)
  wire = """{ "ok" : true, "\u0069d":42 }"""
  if readTiny() != 42: panic "escaped fixture"
  measure("tiny/escaped", 20000, readTiny)
  wire = "{" & repeat("\"this-is-an-unknown-key-longer-than-inline-storage\":[1],", 8) & "\"id\":42,\"ok\":true}"
  if readTiny() != 42 or streamTiny() != 42: panic "miss fixture"
  measure("tiny/misses", 3000, readTiny, noAlloc = not defined(sersirJsonOwnedKeys))
  measure("tiny/stream-misses", 2000, streamTiny)
  medium = Profile(person: Identity(accountId: 7, label: "Ada"), hits: 8, enabled: true)
  wire = toJson(medium)
  if readProfile() != 7 or writeProfile() != wire.len or output != wire: panic "profile fixture"
  measure("profile/read", 5000, readProfile)
  measure("profile/write", 5000, writeProfile, noAlloc = true)
  wire = wire.replace("accountId", "old/~id")
  if readProfile() != 7: panic "alias fixture"
  measure("profile/alias", 5000, readProfile)
  wide = Wide(field63: 63)
  wire = toJson(wide)
  if readWide() != 63 or writeWide() != wire.len or output != wire: panic "wide fixture"
  measure("wide/read", 900, readWide, noAlloc = true)
  measure("wide/write", 900, writeWide, noAlloc = true)
  let fields = wire[1 .. ^2].split(',')
  wire = "{"
  for i in 0 ..< fields.len:
    if i != 0: wire.add ','
    wire.add fields[fields.len - 1 - i]
  wire.add '}'
  if readWide() != 63: panic "reversed fixture"
  measure("wide/reversed", 900, readWide, noAlloc = true)
  large = @[]
  for i in 0 ..< 1024:
    medium.hidden = i mod 2
    large.add medium
  wire = toJson(large)
  if readLarge() != 1 or writeLarge() != wire.len or output != wire: panic "array fixture"
  measure("large/read", 6, readLarge)
  measure("large/write", 6, writeLarge, noAlloc = true)

try: run()
except SerdeFailure as failure: panic diagnostic(failure).message
