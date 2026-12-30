# JSON benchmarks

Run the offline suite from the adapter root with a local Sersir checkout.

```sh
SERSIR=/path/to/sersir bench/run.sh
```

The suite measures string handling, record lookup, number parsing and
buffer reuse on the C and native backends. See [the benchmark cases](architecture.md#compare-codec-changes)
for guidance on comparing runs.

## Compare FastScan and Simdfony

From the adapter root, use local checkouts of Sersir and the
[pinned Simdfony revision](../docs/performance.md#use-simdfony-for-long-strings)
in sibling directories. Build both variants on the target amd64 machine.

```sh
for suite in shortstrings hotpaths; do
  for mode in fast simdfony; do
    set -- -d:sersirJsonFastScan
    if [ "$mode" = simdfony ]; then
      set -- "$@" --path:../simdfony/src -d:sersirJsonSimdfony
    fi
    echo "$suite $mode"
    nimony c --nimcache:"nimcache/$mode" -d:release -d:nimTypeNames \
      --mm:./bench/counted.nim --path:src --path:../sersir/src "$@" -r "bench/$suite.nim"
  done
done
```

Repeat in reverse order. Compare checksums and allocation counts before
comparing times. Check `utf8/read`, `utf8/write` and `utf8/stream-read` for
Unicode validation. Compare `ascii/read`, `ascii/write`, `escape/stream-read`
and `rows/write` to see the effect on long runs, escapes and short fields.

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
