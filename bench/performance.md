# JSON benchmarks

Run the offline suite from the adapter root with a local Sersir checkout.

```sh
SERSIR=/path/to/sersir bench/run.sh
```

The suite measures string handling, record lookup, number parsing and
buffer reuse on the C and native backends. See [the benchmark cases](architecture.md#compare-codec-changes)
for guidance on comparing runs.

## twitter.json

Use the [Twitter model](twitter.nim) to compare a full read with a projection
that selects a few fields from each status. The same program measures compact
input and writes to fresh and reused strings.

```sh
SERSIR=/path/to/sersir bench/twitter.sh
```

[The script](twitter.sh) downloads the pinned [simdjson fixture](https://github.com/simdjson/simdjson/blob/db20beb3464565ef4a7382d54e3f1498d14406c4/jsonexamples/twitter.json).
Pass a local copy as the only argument to run offline. The script verifies
the file's SHA-256, compares output from both backends byte for byte and
[checks the decoded values](checktwitter.nim) independently. This preserves
the exact 64-bit status IDs even when object keys change order.
