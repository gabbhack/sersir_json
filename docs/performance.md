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
time](architecture.md#process-an-array). See the [buffer contract](https://github.com/gabbhack/sersir/blob/9abf147d161c459f8d4909c028f3af64e46a09c5/docs/ownership.md#reuse-a-writer-buffer)
for ownership and behavior after a failed write.

## Keep a view of plain text

Use `fromJsonView` when you need a few strings from a larger document.
A plain `TextView` can share the input. Escapes need decoded storage.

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
