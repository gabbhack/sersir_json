# Streams and limits

## Process an array

Count paid orders as they arrive. `readJsonArray` calls the consumer
for each order, so the application only keeps a counter.

```nim
import sersir, sersir_json/io
import std/[streams, syncio]

type Order {.deserialize.} = object
  status: string

proc countPaid(paid: var int; order: sink Order) {.raises: SerdeFailure.} =
  if order.status == "paid":
    inc paid

let input = """[
  {"status":"paid"},
  {"status":"pending"},
  {"status":"paid"}
]"""

var paid = 0
try:
  let stream = newStringStream(input)
  let count = readJsonArray(stream, Order, paid, countPaid)
  echo paid, " of ", count, " orders paid"
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `2 of 3 orders paid`

The example uses a string stream so you can run it anywhere. A blocking
file stream works with the same consumer. Keep each item only as long
as needed. Memory use also depends on the largest token, the current
item and your callback's state.

To produce an array, call `writeJsonArray(output, count, state, produce)`.
Supply an exact nonnegative count. The producer receives `state` by
`var` and returns one item per call. See [streams.nim](../examples/streams.nim).

## Read and write a document

Use `readJson` and `writeJson` when you need the whole object. This
example marks a shipment as dispatched before forwarding it.

```nim
import sersir, sersir_json/io
import std/[streams, syncio]

type Shipment {.serde.} = object
  orderId: int
  dispatched: bool

let input = """{"orderId":731,"dispatched":false}"""
try:
  var parcel = readJson(newStringStream(input), Shipment)
  parcel.dispatched = true
  let output = newStringStream()
  discard writeJson(output, parcel)
  echo output.data
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `{"orderId":731,"dispatched":true}`

- **Framing.** Both readers consume one document through end of stream.
  Short reads are fine. A zero-length read signals EOF. Frame persistent
  connections yourself. The caller owns, flushes and closes the stream.
- **Lifetimes.** The reader refills its buffer. Stream results cannot
  borrow spans. Use a `readChars` callback to inspect a string within
  one call and return an independent result.
- **Failures.** Both writers return the number of bytes sent. A transport
  failure raises `ioFailure`. Earlier callbacks may already have run
  and a failed write can leave partial output.

## Decode limits

Apply limits to the entire message, including unknown fields. Here
`note` is too long even though the model only reads `orderId`.

```nim
import sersir, sersir_json
import std/syncio

type Order {.deserialize.} = object
  orderId: int

let input = """{"orderId":731,"note":"Leave at reception"}"""
let limits = DecodeLimits(
  maxDepth: 8, maxItems: 64, maxTotalItems: 256,
  maxStringBytes: 16, maxInputBytes: 4096)

try:
  discard fromJson(input, Order, limits = limits)
  echo "Accepted"
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.kind, " at ", e.path
```

Output: `outOfRange at /note`

All readers accept `limits`. Bounds are inclusive. Exceeding one gives
`outOfRange`, even when a closing quote is missing later. A negative
limit gives `invalidValue`.

| Limit | What it counts |
|---|---|
| `maxDepth` | Open arrays and objects, up to 128. This is the only finite default. |
| `maxItems` | Elements in one array or members of one object. |
| `maxTotalItems` | All elements and members across the document. |
| `maxStringBytes` | Decoded UTF-8 bytes per key or value, including [escaped text](../examples/diagnostics.nim). |
| `maxInputBytes` | The entire input, including whitespace, raw escapes and long numbers. A stream may probe one extra byte for EOF. |

JSON uses integer arrays for byte sequences, so item limits apply.
`maxBinaryBytes` has no effect here. Limit the transport before buffering
and budget separately for decoded values and any retained input.
