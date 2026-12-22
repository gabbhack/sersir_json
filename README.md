# sersir_json

> [!WARNING]
> This is an experimental library for testing ideas in Nimony.
> It is under active development and **not production-ready**.

JSON adapter for Sersir on **Nimony 0.6.5** (Sersir 0.2, protocol 1). No DOM. `import sersir_json`
loads the in-memory API. Import `sersir` for models and `sersir_json/io` for streams.

## Build

Use two independent checkouts. Point `SERSIR` at the core **root** (default
`../sersir`). Applications only need the two `src` directories. No vendored core,
package manager, global compiler flags or network access at build time.

```sh
export SERSIR=../sersir NIMONY=../nimony/bin/nimony
"$NIMONY" c -r --path:src --path:"$SERSIR/src" example.nim
"$SERSIR/tools/ci.sh" test .
bench/run.sh
```

## Define once, choose ownership at the call site

```nim
import std/assertions
import sersir
import sersir_json

type User[T] {.serde(renameAll(SnakeCase)).} = object
  firstName {.aliases("name", SnakeCase).}: T
  visits {.defaultValue.}: uint32
let input = """{"name":"Ada"}"""
case fromJson(input, User[string])
of Ok(user):
  assert user.firstName == "Ada" and user.visits == 0
  case toJson(user)
  of Ok(wire): assert wire == """{"first_name":"Ada","visits":0}"""
  of Err(e): assert false, e.message
of Err(e): assert false, e.message

case fromJsonBorrowed(input, User[TextSpan])
of Ok(doc):
  assert doc[doc.value.firstName] == "Ada"
  discard toJson(doc) # pass the document, not its detached spans
of Err(e): assert false, e.message
```

| Call | Lifetime and cost |
|---|---|
| `fromJson(input, T)` | Owned result. `string` materializes its value. No retained input. |
| `fromJsonView(input, T)` | `TextView` retains a COW string and a range. Short inline strings copy. Escapes need decoded storage; `copyEscapes = false` rejects them. |
| `fromJsonBorrowed(input, T)` | One input borrow; resolve `TextSpan` as `doc[part]`. Reject escaped spans. Use `string` for fields that must decode escapes. |
| `borrowJsonString(input)` | One plain JSON string → direct read-only `openArray[char]`; raises `SerdeFailure` instead of returning a `Result`. |
| `toJson(value)` | Compact UTF-8 output. Accepts owned values, views, write-only slices and complete borrowed documents. |

`TextView.chars` borrows UTF-8 bytes from the view. `$view` returns a standalone
string. `sharesInput` means a range, not a guarantee of pointer identity for
inline strings. Retaining one field may retain the entire input. No extra
`ref` owner. Borrowed documents are **experimental**: keep the original input
stable, keep the document by value and never mix spans from different documents.
Do not store raw slices behind a `seq` or `ref`. See Nimony [#3575](https://github.com/nim-lang/nimony/issues/3575)
and [#3576](https://github.com/nim-lang/nimony/issues/3576).

## Blocking streams

```nim
import std/[streams, assertions]
import sersir_json
import sersir_json/io

proc add(total: var int; n: sink int) {.raises: SerdeFailure.} = total += n
proc next(n: var int): int {.raises: SerdeFailure.} =
  inc n
  result = n

var n = 0
let output = newStringStream()
case writeJsonArray(output, 3, n, next)
of Ok(bytes): assert bytes == 7 and output.data == "[1,2,3]"
of Err(e): assert false, e.message

var total = 0
case readJsonArray(newStringStream(output.data), int, total, add)
of Ok(count): assert count == 3 and total == 6
of Err(e): assert false, e.message
```

- `readJson(stream, T)` decodes one complete message through EOF. `writeJson(stream, value)`
  writes one message and returns the byte count. Both leave the stream open.
- `readJsonArray` and `writeJsonArray` keep only the current item, not a `seq`.
  They use Sersir's `readSeries` / `writeSeries`. Producers supply an exact count.
  Readers return the number of items; writers return bytes. No input borrowing
  from a refill buffer. More detail in [architecture](docs/architecture.md).
- A stream may already contain a prefix on error. Earlier consumer effects stand.
  The caller owns flushing, closing and any outer transport framing.

## Wire rules

One value, no comments, trailing commas or extra input. Reject invalid Unicode,
non-finite floats and integer overflow. Bytes are arrays of integers, tuples
are arrays, ordinal enum values are strings. `Table[string,T]` needs
`import sersir/maps`. `none` is `null`; `some(none)` cannot be distinguished
and is rejected on write. Native sums use exactly one external tag. See
[nested models](docs/models.md).

Except for `borrowJsonString`, entry points return `Result[..., SerdeError]`.
`e.path` is an RFC 6901 pointer, e.g. `/0/scores/1`. Error kind may differ
between malformed and mistyped values. This is not a canonical encoder.
