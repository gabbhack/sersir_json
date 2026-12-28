# JSON guide

Import `sersir` for model annotations and `sersir_json` for complete
documents. [Run the examples](../examples/README.md) from this repository.

## Read and write a record

[reading.nim](../examples/reading.nim) accepts `{"sensor":7,"label":"OK","delta":-2}`.
The field `channel {.aliases("sensor").}` accepts either spelling. The writer
uses `channel`. Sending both names for the same field causes `duplicateField`.

- `fromJson(input, T)` reads one complete value. It rejects comments,
  trailing commas and extra data. Unknown fields are validated and skipped
  by default. Use `denyUnknownFields` to reject them.
- `toJson(value)` returns compact UTF-8. Output order for tables can vary.
- `toJsonInto(output, value)` replaces a separate string buffer. Read or
  send the result before the next write. A `SerdeFailure` leaves the buffer
  empty and reusable. Keep it separate from the model and input.

The adapter rejects invalid Unicode, integer overflow and non-finite floats.
Tuples and byte sequences use JSON arrays. Import `sersir/maps` for
`Table[string, T]`. Enums use their declared strings or exact names.
`none` writes `null`. Writing `some(none)` fails because a single `null`
would lose the outer option.

When writing a custom codec, emit one complete value per call. Leaving a
value empty, writing a second value, omitting the child of `writePresence(true)`
or leaving a container open raises `invalidValue`.

Native sums use a single external tag by default. An ordinary `case kind: K`
can read its selector after the payload. Internal and adjacent tags must
come first. See [nested models](models.md) for a complete example.

## Choose a string lifetime

| Need | Use | Lifetime |
| --- | --- | --- |
| Keep a string independently | `fromJson` with `string` | Owns the decoded bytes. |
| Retain a range of a string input | `fromJsonView` with `TextView` | A plain view can keep the whole input alive. An escaped view owns decoded bytes. |
| Read plain fields while the input is available | `fromJsonBorrowed` with `TextSpan` | Resolve the span with `doc[doc.value.device]`. Escapes in a span field fail. |
| Inspect one plain JSON string | `borrowJsonString(input)` | Returns a read-only slice tied to the input. |

[strings.nim](../examples/strings.nim) borrows a plain device ID and decodes
an escaped label. Use `copyEscapes = false` with `fromJsonView` to reject
escapes in a view. `view.chars` borrows the view's bytes. `$view` produces
a standalone string.

Borrowed documents are experimental. Keep the document by value and the
input stable. Never mix spans from different documents or retain raw slices
inside a `seq` or `ref`. Pass the whole document to `toJson` or `toJsonInto`
so the writer can resolve its spans.

## Process a stream

Import `sersir_json/io` for blocking streams. `readJson(stream, T)` reads
through EOF. `writeJson(stream, value)` returns the byte count. The caller
handles framing, flushing and closing.

For large arrays, [streams.nim](../examples/streams.nim) shows how to use
`writeJsonArray` with a producer and an exact count. `readJsonArray` calls
a consumer for each item and returns the item count. The reader reuses
its input buffer, so stream results cannot borrow spans. On failure,
earlier callbacks may already have run and the output may contain a prefix.

## Decode limits and diagnostics

Pass `limits` to any reader. Only depth is bounded by default, at 128 open
containers. Set `maxInputBytes` for the entire message, `maxItems` per
container and `maxTotalItems` across containers. `maxStringBytes` counts
decoded UTF-8 bytes per key or value, including skipped text. JSON byte
arrays spend the item budgets. `maxBinaryBytes` has no effect here.

[diagnostics.nim](../examples/diagnostics.nim) sets a five-byte limit.
`"EUR\u20ac"` decodes to six bytes and fails at `/1/label`. Catch
`SerdeFailure` and call `diagnostic(failure)` for the kind, message and
JSON Pointer path. Limits are inclusive. Exceeding one gives `outOfRange`
even if a later closing quote is missing. A negative limit gives `invalidValue`.

See [limit accounting](architecture.md#decode-limits), [scanner measurements](performance.md)
and [writing a custom codec](https://github.com/gabbhack/sersir/blob/8f68e8ed0786a5ae5b4a61a0f5d2b7a2e3e1b49f/docs/codecs.md).
