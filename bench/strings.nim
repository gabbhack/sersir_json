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
  case fromJson(wire, Row[string])
  of Ok(v): result = v.name.len + int(v.id) + v.quantity + ord(v.active)
  of Err(e): panic e.message
proc readRetained(): int =
  case fromJsonView(wire, Row[TextView])
  of Ok(v): result = v.name.chars.len + int(v.id) + v.quantity + ord(v.active)
  of Err(e): panic e.message
proc readBorrowed(): int =
  case fromJsonBorrowed(wire, Row[TextSpan])
  of Ok(d): result = d[d.value.name].len + int(d.value.id) + d.value.quantity + ord(d.value.active)
  of Err(e): panic e.message
proc write(): int =
  case toJson(Row[string](id: 7, name: "a-long-label-not-an-inline-string", active: true, quantity: 3))
  of Ok(buf): result = buf.len
  of Err(e): panic e.message
if readOwned() != readBorrowed() or readOwned() != readRetained(): panic "different values"
measure("owned", 10000, readOwned)
measure("retained", 10000, readRetained)
measure("borrowed", 10000, readBorrowed, noAlloc = not defined(sersirJsonOwnedKeys))
measure("write", 10000, write)
