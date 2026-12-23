import sersir
import sersir_json
import measure

type Row[T] {.serde.} = object
  id {.aliases("legacy_account_number").}: uint64
  name {.renamed("account_display_name").}: T
  quantity {.renamed("available_item_count").}: int
  active {.renamed("is_currently_active").}: bool
const wire = """{"is_currently_active":true,"available_item_count":3,"account_display_name":"a-long-label-not-an-inline-string","legacy_account_number":7}"""
proc readOwned(): int =
  try:
    let v = fromJson(wire, Row[string])
    result = v.name.len + int(v.id) + v.quantity + ord(v.active)
  except SerdeFailure as failure: panic diagnostic(failure).message
proc readRetained(): int =
  try:
    let v = fromJsonView(wire, Row[TextView])
    result = v.name.chars.len + int(v.id) + v.quantity + ord(v.active)
  except SerdeFailure as failure: panic diagnostic(failure).message
proc readBorrowed(): int =
  try:
    let d = fromJsonBorrowed(wire, Row[TextSpan])
    result = d[d.value.name].len + int(d.value.id) + d.value.quantity + ord(d.value.active)
  except SerdeFailure as failure: panic diagnostic(failure).message
const sample = Row[string](id: 7, name: "a-long-label-not-an-inline-string", active: true, quantity: 3)
var output {.threadvar.}: string
proc write(): int =
  try:
    result = toJson(sample).len
  except SerdeFailure as failure: panic diagnostic(failure).message
proc writeReused(): int =
  try:
    toJsonInto(output, sample)
    result = output.len
  except SerdeFailure as failure: panic diagnostic(failure).message
if readOwned() != readBorrowed() or readOwned() != readRetained(): panic "different values"
if write() != writeReused(): panic "different output lengths"
measure("owned", 10000, readOwned)
measure("retained", 10000, readRetained)
measure("borrowed", 10000, readBorrowed, noAlloc = not defined(sersirJsonOwnedKeys))
measure("write", 10000, write)
measure("write-reused", 10000, writeReused, noAlloc = true)
