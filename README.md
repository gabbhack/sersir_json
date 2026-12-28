# sersir_json

**[1.0.0-rc.1](sersir_json.nimble)** · [MIT](LICENSE)

JSON adapter for Sersir on **Nimony 0.6.5** (Protocol 4). No DOM. `import sersir_json`
loads the in-memory API. Import `sersir` for models and `sersir_json/io` for streams.

The default scanner uses checked array accesses. For long strings,
`-d:sersirJsonFastScan` opts into bounded raw loads (including SSE2 on
amd64 C); see [scanner trade-offs](docs/architecture.md).

## Install

With Nimony 0.6.5 (`e5cbbd77`), run in a new project directory:

```sh
echo 'requires "https://github.com/gabbhack/sersir_json"' >> app.nimble
pnak fetch
```

[Pnak](https://nimony.org/tools.html#pnak) fetches both `sersir_json` and the
[Sersir core](https://github.com/gabbhack/sersir) together. In an existing
project, add the dependency to its `.nimble` file instead. Refresh an existing
`pnak.nif` with `pnak pin` before `pnak fetch`.

Save the first example as `example.nim` and run `nimony c -r example.nim`.

## Define once, choose ownership at the call site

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
  discard toJson(doc) # pass the document, not its detached spans
except SerdeFailure as e: panic diagnostic(e).message
```

| Call | Lifetime and cost |
|---|---|
| `fromJson(input, T)` | Owned result. `string` materializes its value. No retained input. |
| `fromJsonView(input, T)` | `TextView` retains a COW string and a range. Short inline strings copy. Escapes need decoded storage; `copyEscapes = false` rejects them. |
| `fromJsonBorrowed(input, T)` | One input borrow; resolve `TextSpan` as `doc[part]`. Reject escaped spans. Use `string` for fields that must decode escapes. |
| `borrowJsonString(input)` | One plain JSON string → direct read-only `openArray[char]`. |
| `toJson(value)` | Compact UTF-8 output. Accepts owned values, views, write-only slices and complete borrowed documents. |

`TextView.chars` borrows UTF-8 bytes from the view. `$view` returns a standalone
string. `sharesInput` means a range, not a guarantee of pointer identity for
inline strings. Retaining one field may retain the entire input. No extra
`ref` owner. Borrowed documents are **experimental**: keep the original input
stable, keep the document by value and never mix spans from different documents.
Do not store raw slices behind a `seq` or `ref`. See Nimony [#3575](https://github.com/nim-lang/nimony/issues/3575)
and [#3576](https://github.com/nim-lang/nimony/issues/3576).

Message and stream calls return values directly. Propagate `{.raises: SerdeFailure.}`
or catch it and call `diagnostic(failure)` for an owned kind, message and path.
The adapter does not export the error kind names. For comparisons like
`diagnostic(failure).kind == trailingData`, also `import sersir/protocol`
(or `import sersir` for models). The adapter checks Protocol 4 at import.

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

`toJsonInto(output, value)` replaces the contents of a separate mutable
buffer. Pass the whole document for borrowed input. Keep the output distinct
from the model and its source. Consume each message before the next write.
A `SerdeFailure` leaves the output empty and reusable. Capacity can change.

## Bound untrusted input

Pass `limits` to any reader, including `readJsonArray`, `borrowJsonString` and
`fromJsonView`. One policy covers the entire message, including unknown fields.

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

By default only depth is bounded (128 containers). Set finite sizes and
counts for your workload. Each limit is inclusive and zero allows none
of that resource. A negative limit gives `invalidValue`. Exceeding a limit
gives `outOfRange`. Both errors use `SerdeFailure`.
See [accounting and stream behavior](docs/architecture.md#decode-limits).

## Project a record

The [core generator](https://github.com/gabbhack/sersir/blob/580197eadac5193667cdea50666e4581585ec85a/docs/annotations.md#transparent-wrappers-and-flat-records)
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
try:
  let bytes = writeJsonArray(output, 3, n, next)
  assert bytes == 7 and output.data == "[1,2,3]"
except SerdeFailure as e: panic diagnostic(e).message

var total = 0
try:
  let count = readJsonArray(newStringStream(output.data), int, total, add)
  assert count == 3 and total == 6
except SerdeFailure as e: panic diagnostic(e).message
```

- `readJson(stream, T)` decodes one complete message through EOF. `writeJson(stream, value)`
  writes one message and returns the byte count. Both leave the stream open.
- `readJsonArray` and `writeJsonArray` keep only the current item, not a `seq`.
  The adapter traverses the array directly. Producers supply an exact count.
  Readers return the number of items; writers return bytes. No input borrowing
  from a refill buffer. More detail in [architecture](docs/architecture.md).
- A stream may already contain a prefix on error. Earlier consumer effects stand.
  The caller owns flushing, closing and any outer transport framing.

## Wire rules

One value, no comments, trailing commas or extra input. Reject invalid Unicode,
non-finite floats and integer overflow. Bytes are arrays of integers, tuples
are arrays, and enums (including those with gaps) use their declared string
values or exact member names. `Table[string,T]` needs
`import sersir/maps`. `none` is `null`; `some(none)` cannot be distinguished
and is rejected on write. Native sums use an external tag by default. See
[nested models](docs/models.md).

String limits count decoded UTF-8 bytes. Exceeding the limit takes precedence
over a later missing quote or unescaped control character. A custom writer
must produce one value. A missing or extra value, an unfinished
`writePresence(true)` or an unclosed container raises `invalidValue`.

`diagnostic(failure).path` is an RFC 6901 pointer, e.g. `/0/scores/1`. Error kind may differ
between malformed and mistyped values. This is not a canonical encoder.

## Verify

For development, check out the [pinned core](.github/workflows/ci.yml)
beside this repository and run from the adapter root:

```sh
export SERSIR=../sersir NIMONY=../nimony/bin/nimony
"$SERSIR/tools/ci.sh" test .
"$SERSIR/tools/ci.sh" bench .  # manual only, on a stable host
tests/pnak.sh
```

`tests/pnak.sh` installs the adapter at the local Git `HEAD` in a fresh
project. It fetches Sersir from GitHub, checks its revision against the
core checkout and verifies a standalone record reader and writer using only
Pnak's paths. The test checks that skipping long unknown keys does not allocate.
