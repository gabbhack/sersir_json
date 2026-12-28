# JSON examples

## Find an oversized label

Download [diagnostics.nim](diagnostics.nim) into a [Sersir JSON project](../docs/guide.md).
The second price tag exceeds a five-byte limit once the reader decodes the euro sign.

<!-- example: diagnostics.nim -->

```sh
nimony c -r diagnostics.nim
```

Output: `outOfRange at /1/label`

## Orders, product names and labels

| File | What to try |
| --- | --- |
| [reading.nim](reading.nim) | Check that an order survives a round trip after renaming a key. |
| [strings.nim](strings.nim) | Compare a borrowed product code with retained and decoded text. |
| [streams.nim](streams.nim) | Produce and receive a batch of shipping labels one at a time. |
