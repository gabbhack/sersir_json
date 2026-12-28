# JSON guide

<!-- cover -->

Read an old order and return it with the new field name.

```nim
import sersir, sersir_json
import std/syncio

type Order {.serde.} = object
  orderId {.aliases("id").}: int
  status: string

let input = """{"id":731,"status":"paid"}"""
try:
  echo toJson(fromJson(input, Order))
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.path, " ", e.message
```

Output: `{"orderId":731,"status":"paid"}`

<!-- cover -->

## Read and write a record

Save the example above as `example.nim`. With [Nimony and Pnak](https://github.com/gabbhack/sersir/blob/96204f2361a50448ca4532f968c076cedda4f55a/docs/compiler.md)
installed, run these commands in a new directory for the 1.0 release candidate.

```sh
echo 'requires "https://github.com/gabbhack/sersir_json#release/1.0-work"' >> app.nimble
pnak fetch
nimony c -r example.nim
```

Once 1.0 reaches `main`, omit `#release/1.0-work`. See [installation](../README.md#install)
for an existing project.

A checkout service renamed `id` to `orderId`. The `aliases` annotation
accepts either key. Writing the model always uses `orderId`.

Change `id` to `orderId` and the output stays the same. Send both keys
and the second gives `duplicateField`. The [order example](../examples/reading.nim)
also checks the result by reading it back.

| Task | Call |
|---|---|
| Read one complete document | `fromJson(input, Order)` |
| Return compact UTF-8 JSON | `toJson(order)` |
| Replace a separate output buffer | [`toJsonInto(output, order)`](performance.md) |
| Read an array of records | `fromJson(input, seq[Order])` |
| Read a record with nested objects | [Declare a type for each object](models.md) |

Unknown fields are validated and skipped by default. Choose
`denyUnknownFields` to reject them. Comments, trailing commas, extra
input, invalid Unicode, integer overflow and non-finite floats fail.

## Choose a string lifetime

| Need | Use |
|---|---|
| Keep a string independently | `fromJson` with `string` |
| Share plain text and decode escapes | `fromJsonView` with `TextView` |
| Read a field while the input is available | `fromJsonBorrowed` with `TextSpan` |
| Inspect one plain JSON string | `borrowJsonString(input)` returns a read-only slice |

A `TextView` can retain the complete input. `view.chars` borrows its text.
Use `$view` for a standalone string. Escaped text gets separate storage
unless `copyEscapes = false` rejects it.

Borrowed documents are experimental. Keep the document by value and the
input alive and unchanged. Resolve a span through its original document,
as in `doc[doc.value.sku]`. Escapes in a span field fail. Pass the whole
document to the writer. Avoid storing raw slices in a `seq` or `ref`.
See [strings.nim](../examples/strings.nim) for both representations.

## Process a stream

Import `sersir_json/io` for blocking streams. Use `readJson` and
`writeJson` for a complete document, or [process an array one item at a
time](architecture.md) with `readJsonArray` and `writeJsonArray`.

## Decode limits and diagnostics

Catch `SerdeFailure` around a message. Use `diagnostic(failure).kind` for
control flow, `path` to locate the value and `message` to explain the
failure. Set [decode limits](architecture.md#decode-limits) on all inputs
you receive from other systems.

## JSON representations

| Model | JSON |
|---|---|
| Tuple or `seq[byte]` | Array, with integers for bytes |
| `Table[string, T]` | Object with unspecified output order. Import `sersir/maps`. |
| Enum | Declared string or exact member name |
| `Opt[T]` | Value or `null`. Writing `some(none)` fails because it would lose the outer option. |
| Native sum | One [constructor key and its payload](models.md) by default |

A [custom codec](https://github.com/gabbhack/sersir/blob/96204f2361a50448ca4532f968c076cedda4f55a/docs/codecs.md)
must emit exactly one complete value per call. An empty value, a second
value, a missing child after `writePresence(true)` or an open container
gives `invalidValue`.
