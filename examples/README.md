# JSON examples

[Install Sersir JSON](../README.md#install) in a project and copy any
one program into it. Each file runs independently.

```sh
nimony c -r reading.nim
nimony n -r reading.nim
```

Use `c` for the C backend or `n` for native code. Replace `reading.nim`
with the file you want to run.

| Program | Task |
|---|---|
| [reading.nim](reading.nim) | Accept an order's old `id` key and emit `orderId`. |
| [strings.nim](strings.nim) | Borrow a product code and decode escapes in the product name. |
| [streams.nim](streams.nim) | Produce and receive a batch of shipping labels one at a time. |
| [diagnostics.nim](diagnostics.nim) | Locate a label that exceeds its decoded string limit at `/1/label`. |

[JSON guide](../docs/guide.md) · [Recipes](../docs/recipes.md) · [Streams and limits](../docs/architecture.md)
