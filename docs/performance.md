# Schema plans and string scanning

## Setup

Before: `sersir_json` `2a58556` (including both review fixes from PR #9),
`sersir` `5e7a3ec`. After: this adapter with `sersir` `52c9428`. These
are **incremental** changes, not a comparison with an unoptimized codec.
Linux amd64, Ryzen 7 8845H, Nimony `e5cbbd77`, release, counted atomic ARC.
For each pair put the same `bench/` from this revision in both checkouts.
Run `SERSIR=/path/to/core bench/run.sh` for the standard checks. To isolate
measurements, build before timing, for example from the adapter root:

```sh
nimony --silentMake c -d:release -d:nimTypeNames --mm:./bench/counted.nim \
  --path:src --path:"$SERSIR/src" --nimcache:"$cache" -o:"$bin" bench/records.nim
taskset -c 5 "$bin"
```

Use a separate cache and binary per checkout/backend. Repeat with `n`,
`hotpaths.nim` and `strings.nim`. Each process warms up, then reports the
median of seven batches. Below: median ns/op over nine processes, alternating
which binary runs first on the same logical CPU, without concurrent builds.
Checksums matched for all cases. Short timings and differences of a few
percent are sensitive to CPU state and code layout. No timing gates in CI.

## Results

| Fixture | C before → after | Native before → after |
|---|---:|---:|
| Two fields, read | 72 → 39 | 123 → 99 |
| Two fields, write | 47 → 38 | 75 → 67 |
| Reordered, whitespace and escaped key, read | 88 → 79 | 163 → 169 |
| Eight long unknown keys, read | 507 → 301 | 1153 → 870 |
| Same, `StringStream` read | 894 → 674 | 2286 → 2093 |
| Profile, read | 459 → 275 | 694 → 505 |
| Profile, write | 258 → 182 | 343 → 232 |
| Profile with input alias, read | 444 → 274 | 691 → 507 |
| 64 integer fields, read | 3320 → 911 | 5307 → 2543 |
| Same in reverse order, read | 3341 → 1779 | 5259 → 3739 |
| 64 integer fields, write | 1636 → 1085 | 2120 → 1313 |
| 1024 profiles, read | 474920 → 270430 | 767440 → 539082 |
| 1024 profiles, write | 272619 → 188519 | 353626 → 227459 |
| 32 records, stream read | 6262 → 3835 | 14121 → 10537 |
| 32 records, stream write | 2104 → 1585 | 3582 → 2542 |
| 8192 ASCII bytes, read | 952 → 663 | 2099 → 1914 |
| 8192 ASCII bytes, write | 900 → 642 | 2312 → 2134 |
| 4352 UTF-8 bytes, read | 2418 → 2281 | 6444 → 6717 |
| 4352 UTF-8 bytes, write | 2397 → 2259 | 6527 → 6812 |
| 128 float64 values, write | 2417 → 2398 | 8180 → 8336 |

`records` writes reuse the output string. Profile combines `flatten`,
`skipSerializeIf`, a default, `aliases`, an escaped `renamed` key and
`skipDeserializing`. The 123,393-byte array alternates between omitting and
emitting the first field. The `hotpaths` stream fixtures include creating
the stream; its ASCII and UTF-8 writes allocate a fresh output string.
The eight-miss case drops from 8 to 0 allocations per document in memory
and 10 to 2 with `StringStream`. This does not imply zero allocations for
escaped keys, errors, hooks, strict mode or tokens crossing a refill.

## Where time went

A separate C release sampling run (Linux timer, 90 µs period, seven runs,
PCs grouped by symbol) attributed 25.4% of record samples to `nextKnownField`
and 13.7% to `matchField`. Afterwards `nextPlannedField` took 10.9% and
`plannedIndex` 5.7%. In the mixed `hotpaths` suite `scanRun` went from 19.6%
to 12.8%. These are sample shares of different totals, not speedup ratios.

Independent comparisons (seven alternating processes per variant):

- Disable prediction by emitting only -1 hints. Ordered 64-field reads go
  from 911 to 1648 ns on C, 2478 to 3590 on native. On reverse order the
  extra check costs time on C (1778 vs 1648 ns); the generic path matters.
- Force `makePlan` to return its fallback for every schema. Reversed reads
  cost 2642 vs 1778 ns on C, 5476 vs 3600 on native. Ordered reads rarely
  reach the hash. Not all sets admit a perfect projection.
- Compare `-d:sersirJsonNoSimd` with default C on amd64. ASCII reads go
  from 923 to 652 ns and writes from 896 to 632 ns. Dense escape writes
  barely change (2862 vs 2890 ns). Native uses SWAR, not SSE intrinsics.

The native UTF-8 fixture was about 4% slower; `validateUtf8` remains in use.
There was no material improvement for numeric arrays. These results should
not be extrapolated to arbitrary input distributions or processors.

## Float formatting experiment

Compared Nimony `addFloat` with Rust `zmij` 1.0.23 `format_finite` (rustc
1.100.1, Cargo release), outside the JSON codec. Generate 65,536 values of
each width: xorshift64 from 13579, XOR shifts left 13, right 7 and left 17;
reinterpret all bits as float64 and the low 32 as float32. At zero-based
indices divisible by four or for a nonfinite value, substitute `(i-32768)/8`.
Append each spelling plus newline to a reused 2 MiB string; eight passes per
sample, discard the first sample, median of seven. Output comparison and
I/O are outside the timed section.

| ns/value | Nimony C | Nimony native | Rust Zmij | Different spellings |
|---|---:|---:|---:|---:|
| float64 | 36 | 85 | 19 | 245 / 65536 |
| float32 | 30 | 77 | 17 | 3195 / 65536 |

For example, `0.0000003610714060966421` vs `3.610714060966421e-7`.
The compared decimal strings parsed to equal numeric values. This measures
separate implementations **and** different compilers, not the speed of a
Nimony port. Keep `addFloat`: no new dependency, no changed output. A future
port should separate digit generation from exponent policy and benchmark
full JSON writes with the existing spelling rules.
