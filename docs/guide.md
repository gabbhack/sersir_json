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

## Read an order

[Install Sersir JSON](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/start.md#install)
and run the checkout example above. Replace `id` with `orderId`.
Both spellings read into the same field. Send them together and the
second key gives `duplicateField`. [Check the round trip](../examples/reading.nim).

| Task | Use |
|---|---|
| Read a batch | `fromJson(input, seq[Order])` |
| Read an address inside an order | [Nested models](models.md) |
| Supply a missing field | [Defaults and optional keys](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/annotations.md#presence-and-visibility) |
| Track unexpected keys | [Unknown key policies](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/annotations.md#unknown-keys) |
| Process a large array one order at a time | [Blocking streams](architecture.md) |
| Bound input or diagnose an error | [Stream limits](architecture.md#limit-a-json-stream) and [error paths](../examples/README.md) |
| Write one order per line | [Reuse an output string](performance.md) |
| Read or write long ASCII or Unicode fields | [Try Simdfony on amd64 C](performance.md#use-simdfony-for-long-strings) |

## Choose a string lifetime

| Need | Use |
|---|---|
| Store independently | `fromJson` with `string` |
| Share plain text and decode escapes | [`fromJsonView` with `TextView`](performance.md#keep-a-view-of-plain-text) |
| Refer to input by offset | [`fromJsonBorrowed` with `TextSpan`](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/ownership.md#borrow-a-document) |
| Inspect one plain string | [`borrowJsonString(input)`](recipes.md#check-a-status-string) |

## JSON representations

| Model | JSON |
|---|---|
| Tuple or `seq[byte]` | Array, with integers for bytes |
| `Table[string, T]` | [Object with dynamic keys](recipes.md#read-dynamic-keys) |
| Enum | Declared string or exact member name |
| `Opt[T]` | Value or `null`. See [nested options](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/annotations.md#presence-and-visibility). |
| Native sum | One [constructor key and its payload](models.md) by default |

The parser rejects comments, trailing commas, extra input, invalid Unicode,
integer overflow and non-finite floats. An unquoted object key produces
`invalidSyntax`. A valid JSON value of the wrong type produces `wrongType`.

A custom reader must consume a complete value and close every container
it opens. Empty or whitespace-only input produces `invalidSyntax`. When
reading a streamed array, the adapter checks for a missing read or an
unfinished container before passing the item to the consumer.

A [custom codec](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/codecs.md)
must emit exactly one complete value per call. An empty value, a second
value, a missing child after `writePresence(true)` or an open container
gives `invalidValue`.
