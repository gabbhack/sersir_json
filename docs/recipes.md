# JSON recipes

Each block is a complete program. After [installing the adapter](../README.md#install),
save one as `example.nim` and run `nimony c -r example.nim`.

## Read owned and borrowed fields

The same generic model accepts the alias `name`, defaults a missing count
and writes `first_name` in both modes.

```nim
import std/assertions
import sersir
import sersir_json

type User[T] {.serde(renameAll(SnakeCase)).} = object
  firstName {.aliases("name").}: T
  visits {.defaultValue.}: uint32
let input = """{"name":"Ada"}"""
try:
  let user = fromJson(input, User[string])
  assert user.firstName == "Ada" and user.visits == 0
  let wire = toJson(user)
  assert wire == """{"first_name":"Ada","visits":0}"""

  let doc = fromJsonBorrowed(input, User[TextSpan])
  assert doc[doc.value.firstName] == "Ada"
  assert toJson(doc) == wire
except SerdeFailure as e: panic diagnostic(e).message
```

Pass the whole borrowed document to the writer so it can resolve each span.
See the [guide](guide.md) for lifetimes and restrictions.

## Reuse output storage

```nim
import std/assertions
import sersir_json

var output = newStringOfCap(128)
try:
  for n in 1..3:
    toJsonInto(output, n)
    assert output == toJson(n)
except SerdeFailure as failure: panic diagnostic(failure).message
```

Consume each message before the next write. Keep the output separate from
the source. A failed write leaves the buffer empty and ready for reuse.

## Bound untrusted input

This policy limits the entire message, including unknown fields.

```nim
import std/assertions
import sersir_json

let policy = DecodeLimits(maxDepth: 8, maxItems: 100, maxTotalItems: 500,
    maxStringBytes: 256, maxInputBytes: 16384)
try:
  let names = fromJson("""["Hi"]""", seq[string], limits = policy)
  assert names == @["Hi"]
except SerdeFailure as failure: panic diagnostic(failure).message
```

## Project a record

The [core generator](https://github.com/gabbhack/sersir/blob/a35fe821367b33aca4d4cde7f58b15755c244497/docs/annotations.md#transparent-wrappers-and-flat-records)
exposes `id` directly. Neither `header` nor `value` adds a key, path
segment or level of nesting. Borrowed fields still point into the input.

```nim
import sersir, sersir_json, std/assertions
type
  Id {.serde(transparent).} = object
    value: int
  Header {.serde(flattenable).} = object
    id: Id
  Row {.serde.} = object
    header {.flatten.}: Header
let row = Row(header: Header(id: Id(value: 7)))
try:
  let wire = """{"id":7}"""
  assert toJson(row) == wire
  assert fromJson(wire, Row).header.id.value == 7
except SerdeFailure as failure:
  panic diagnostic(failure).message
```

## Read and write a stream

[Stream a sequence](../examples/streams.nim) one item at a time with
`readJsonArray` and `writeJsonArray`. For a single complete message, use
`readJson` and `writeJson` from `sersir_json/io`.
