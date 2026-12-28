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

Each line is a complete JSON document.

```text
{"orderId":731}
{"orderId":732}
```

Consume each result before writing the next one. Use a separate output
string for the model and any borrowed input. If serialization raises
`SerdeFailure`, the destination is empty and ready for reuse.

The buffer can grow, and retaining old results can force a copy.
For inputs too large to keep as a sequence, [process one item at a
time](architecture.md#process-an-array).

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

Check `product.sku.sharesInput` to see whether a view retains the source.
`$product.sku` makes a standalone string. Keeping one small shared view
may keep the entire input alive. For long-lived records, consider owned
strings. See [strings.nim](../examples/strings.nim) for a comparison
with borrowed spans.
