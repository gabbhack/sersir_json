# Reuse output buffers

## Write one document per line

Send each order as a separate JSON document. Allocate one destination
before the loop. `toJsonInto` replaces its contents on every call.
On failure the destination is empty. If a custom codec keeps the buffer
in its error message, the next write may need a new allocation.

```nim
import sersir, sersir_json
import std/syncio

type Order {.serde.} = object
  orderId: int

let input = """[{"orderId":731},{"orderId":732}]"""
var output = newStringOfCap(128)

try:
  let orders = fromJson(input, seq[Order])
  for order in orders:
    toJsonInto(output, order)
    echo output
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

```text
{"orderId":731}
{"orderId":732}
```

For inputs too large to keep as a sequence, [process one item at a
time](architecture.md#process-an-array). See the [buffer contract](https://github.com/gabbhack/sersir/blob/3df11abb53214a7825e2b059308e8761a2c6d20c/docs/ownership.md#reuse-a-writer-buffer)
for ownership and behavior after a failed write.

## Use Simdfony for long strings

Try Simdfony on amd64 C if you read or write long ASCII or Unicode
strings. It can speed up both delimiter searches and UTF-8 validation.
The default build needs no extra dependency.

Add this line to your application's `.nimble` file alongside `sersir_json`.

```nimble
requires "https://github.com/gabbhack/simdfony#6baa5ac66c4eba34757ca6512959f88d827751c9"
```

Fetch the dependency and build your application with both flags.

```sh
pnak fetch
nimony c -d:release -d:sersirJsonFastScan -d:sersirJsonSimdfony app.nim
```

- **Reading.** The reader scans up to 2048 bytes with SSE2. If it finds
  no quote, backslash or control byte and at least 128 bytes remain in
  the current buffer, Simdfony scans the rest of the run. This applies
  to owned and borrowed strings, skipped values and blocking streams.
- **Writing.** The writer already knows the length of each string and
  dynamic key. At 512 bytes or more it can use Simdfony immediately.
  After an escape it uses the same scanner as the reader.
- **UTF-8.** Both paths use `isValidUtf8` for slices that need validation.
  The pinned version uses SSE2 from 64 bytes and the standard validator
  for shorter slices. This works independently of the scan thresholds.

Native builds keep FastScan and the standard UTF-8 validator. The
Simdfony flag conflicts with `-d:sersirJsonNoSimd`.

Compare your documents on the CPUs you deploy to. Short fields leave little
work for Simdfony. Frequent escapes can slow down stream reads and writes.
To try FastScan alone, remove `-d:sersirJsonSimdfony` and rebuild.

## Keep a view of plain text

Use `fromJsonView` when you need a few strings from a larger document.
Compare the plain SKU with the escaped space in the product name.

```nim
import sersir, sersir_json
import std/syncio

type Product {.deserialize.} = object
  sku: TextView
  name: TextView

let input = """{"sku":"L-42","name":"Desk\u0020lamp"}"""
try:
  let product = fromJsonView(input, Product)
  echo $product.sku, " ", $product.name
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `L-42 Desk lamp`

Use `product.sku.chars` to borrow the text. Check `product.sku.sharesInput`
to see whether the view retains the source. Pass `copyEscapes = false`
to `fromJsonView` to reject escapes in `TextView` fields.
`$product.sku` makes a standalone string. Keeping one small shared view
may keep the entire input alive. For long-lived records, consider owned
strings. See [strings.nim](../examples/strings.nim) for a comparison
with borrowed spans.
