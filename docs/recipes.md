# JSON recipes

Save one example as `example.nim` in a [project with Sersir JSON](../README.md#install).
Run `nimony c -r example.nim` or `nimony n -r example.nim`.

## Handle missing fields

An order line without a quantity means one item. Leave out an absent
coupon when writing the order.

```nim
import sersir, sersir_json
import std/[opt, syncio]

type Line {.serde.} = object
  sku: string
  quantity {.defaultValue: 1.}: int
  coupon {.omitNone.}: Opt[string]

let input = """{"sku":"lamp"}"""
try:
  let line = fromJson(input, Line)
  echo toJson(line)
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `{"sku":"lamp","quantity":1}`

A default applies only to a missing field. An ordinary `Opt[string]`
requires its key and accepts `null`. Use `omitNone` when a missing key
should also mean `none`.

## Read owned and borrowed fields

Borrow the product code from the input. Store the decoded product name
as a string because it may contain escapes.

```nim
import sersir, sersir_json
import std/[assertions, syncio]

type Product[T] {.serde.} = object
  sku: T
  name: string

let input = """{"sku":"L-42","name":"Desk\u0020lamp"}"""
try:
  let doc = fromJsonBorrowed(input, Product[TextSpan])
  assert doc[doc.value.sku] == "L-42"
  echo toJson(doc)
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `{"sku":"L-42","name":"Desk lamp"}`

Pass the whole borrowed document to the writer. Use
`fromJson(input, Product[string])` to keep both fields independently.
See [string lifetimes](guide.md#choose-a-string-lifetime).

## Project a record

Keep an invoice ID in a shared header while reading and writing a flat
JSON object. `flatten` exposes the header fields and `transparent` unwraps
the ID.

```nim
import sersir, sersir_json
import std/syncio

type
  InvoiceId {.serde(transparent).} = object
    value: int
  Header {.serde(flattenable).} = object
    id: InvoiceId
  Invoice {.serde.} = object
    header {.flatten.}: Header
    paid: bool

let input = """{"id":731,"paid":false}"""
try:
  var invoice = fromJson(input, Invoice)
  invoice.paid = true
  echo toJson(invoice)
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `{"id":731,"paid":true}`

A bad ID has the path `/id`. See the [rules for wrappers and flat records](https://github.com/gabbhack/sersir/blob/96204f2361a50448ca4532f968c076cedda4f55a/docs/annotations.md#transparent-wrappers-and-flat-records).

## Reuse output storage

[Write successive messages](performance.md) into a separate string with
`toJsonInto(output, value)`. Consume each message before the next write.

## Bound untrusted input

Pass `limits = policy` to a reader. [Set limits](architecture.md#decode-limits)
for the whole document, including fields your model skips.

## Read and write a stream

[Process an array](architecture.md) one item at a time with
`readJsonArray` and `writeJsonArray` from `sersir_json/io`.
