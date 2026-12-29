# Reuse output buffers

## Write one document per line

Send each order as a separate JSON document. Allocate one destination
before the loop. `toJsonInto` replaces its contents on every call.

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
time](architecture.md#process-an-array). See the [buffer contract](https://github.com/gabbhack/sersir/blob/64c126ab8d16b4ae1adf5ace8e842cd4d8725036/docs/ownership.md#reuse-a-writer-buffer)
for ownership and behavior after a failed write.

## Write long strings with Simdfony

If you often write several KiB of plain ASCII in a single field, try
Simdfony with the C backend on amd64. The default build needs no extra
dependency.

Add this line to your application's `.nimble` file alongside `sersir_json`.

```nimble
requires "https://github.com/gabbhack/simdfony#4a28b1b6c0929b3953936d06d9653a7df3c1fbfb"
```

Fetch the dependency and build your application with both flags.

```sh
pnak fetch
nimony c -d:release -d:sersirJsonFastScan -d:sersirJsonSimdfony app.nim
```

For each string or dynamic key of at least 2048 bytes before escaping,
the writer uses Simdfony to find the first byte that needs escaping.
Shorter strings, scans after an escape, reads and native builds keep
FastScan. UTF-8 validation stays enabled.

Compare both builds on your own documents. Frequent escapes can slow
down writes. To try FastScan alone, remove `-d:sersirJsonSimdfony` and
rebuild. The Simdfony flag conflicts with `-d:sersirJsonNoSimd`.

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
