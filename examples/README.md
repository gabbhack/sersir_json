# JSON examples

Run from the `sersir_json` repository root with Nimony 0.6.5 and the
Sersir core checked out at `../sersir`.

```sh
nimony c -r --path:src --path:../sersir/src examples/reading.nim
```

Each file runs independently. Replace `reading.nim` with any file below.
Use `n` in place of `c` for the native backend.

| Example | What it shows |
| --- | --- |
| [reading.nim](reading.nim) | Accept the legacy key `sensor` and emit `channel`. |
| [strings.nim](strings.nim) | Read an escaped label alongside a plain device ID using views or spans. |
| [streams.nim](streams.nim) | Produce an array and sum its elements with blocking stream callbacks. |
| [diagnostics.nim](diagnostics.nim) | Find `/1/label` when decoded UTF-8 exceeds the string limit. |

[JSON guide](../docs/guide.md) · [Package overview](../README.md)
