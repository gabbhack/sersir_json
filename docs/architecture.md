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
  failure raises `ioFailure`. A failed stream buffer allocation or token
  spill raises `outOfRange`. Earlier callbacks may already have run
  and a failed write can leave partial output.

## Limit a JSON stream

A stream reader has to distinguish a document that fits exactly from
one with more data. Even a single space after `true` counts toward
`maxInputBytes`.

```nim
import std/[streams, syncio]
import sersir, sersir_json/io

let limits = DecodeLimits(maxInputBytes: 4)
try:
  discard readJson(newStringStream("true "), bool, limits = limits)
except SerdeFailure as failure:
  echo diagnostic(failure).kind
```

Output: `outOfRange`

The reader may probe one extra byte for EOF. Remove the space and
the read succeeds. A limit can fail before the parser discovers
a later syntax error.

Use [item limits](https://github.com/gabbhack/sersir/blob/3df11abb53214a7825e2b059308e8761a2c6d20c/docs/limits.md#bound-a-decode)
for byte arrays. JSON has no native binary payload. For strings, compare
the raw input with the [length after decoding escapes](../examples/diagnostics.nim).
