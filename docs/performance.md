# Schema plans and string scanning

The timings below describe historical revisions, **not** the Protocol 3
checked default. For current measurements compare the default build to
`-d:sersirJsonFastScan` and to `-d:sersirJsonFastScan -d:sersirJsonNoSimd`.

## Setup

Before: `sersir_json` `2a58556` (including both review fixes from PR #9),
`sersir` `5e7a3ec`. After: `sersir_json` `340476f` with `sersir` `52c9428`. These
are **incremental** changes, not a comparison with an unoptimized codec.
Linux amd64, Ryzen 7 8845H, Nimony `e5cbbd77`, release, counted atomic ARC.
To reproduce the historical comparison, copy `bench/` from `340476f` to
both checkouts. The current `records.nim` requires schema plans and checks
zero allocations on unknown keys; the pre-plan baseline cannot pass it.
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

## twitter.json

Run `SERSIR=/path/to/core bench/twitter.sh` from the adapter root or pass a
local file as the only argument. This is separate from the offline CI suite.
The script checks the SHA-256 of the pinned [simdjson input](https://github.com/simdjson/simdjson/blob/db20beb3464565ef4a7382d54e3f1498d14406c4/jsonexamples/twitter.json),
builds both release backends, compares their bytes and independently checks
UTF-8 and [strict JSON syntax](../bench/strictjson.nim) on both documents before
[comparing values](../bench/checktwitter.nim) with Nimony's `std/json`. Neither
check uses the adapter. The identically named [Serde file](https://github.com/serde-rs/json-benchmark/blob/17b13dd2d7a5e5fdd5594e847077932f955b5e2b/data/twitter.json)
differs in 177 integer values. For example, the first status ID is
`505874924095815681` here, not `505874924095815700`.

- **Full**: 631,515 bytes, 100 statuses and 73 embedded retweets, with owned
  strings, `uint64` IDs and a recursive [model](../bench/twitter.nim). Reject
  unknown fields. Preserve explicit nulls and omit absent optional keys.
- **Compact**: read the 466,906-byte serialization of the same data. The
  writer also normalizes the order of eight media size objects. This is not
  a whitespace-only experiment; compare revisions on the *original* to
  isolate the effect of the new matcher.
- **Partial**: read eight leaves per top-level status from the original,
  following [simdjson's selection](https://github.com/simdjson/simdjson/blob/db20beb3464565ef4a7382d54e3f1498d14406c4/benchmark/partial_tweets/simdjson_ondemand.h).
  Keep owned strings. Sersir validates skipped values, including UTF-8.
- **Write / reuse**: serialize the full model into a fresh or warmed string.
  Throughput uses actual bytes read or emitted (decimal MB/s), not the
  original file size for a compact write.

Same hardware, compiler and flags as above. Build `bench/twitter.nim` once
per revision and backend; run `taskset -c 5 "$bin" /path/to/twitter.json`.
Median of 18 process medians, alternating forward/reverse order. Each
process warms up, then times seven batches of 16 reads or 32 writes.
Reads include a checksum of the selected fields and destruction of the
result. File I/O, model preparation for writes and output verification
are outside timing. No runs were filtered.

Times in **µs/document**. The first two columns use core `5e7a3ec`; the
last two use `52c9428`. `2a58556` is the code merged by #9. `340476f` is
the first version of #10. Only the last step changes indentation handling.

| Operation | `9e299d5` | `2a58556` | `340476f` | Final | vs #9 | Final MB/s |
|---|---:|---:|---:|---:|---:|---:|
| C full | 1560.5 | 1217.3 | 1031.8 | 763.6 | 1.59× | 827 |
| C compact | 1460.4 | 1134.2 | 645.5 | 665.1 | 1.71× | 702 |
| C partial | 1039.5 | 708.0 | 519.9 | 520.3 | 1.36× | 1214 |
| C write | 893.2 | 544.6 | 382.2 | 393.6 | 1.38× | 1186 |
| C reuse | 899.0 | 516.9 | 357.6 | 353.5 | 1.46× | 1321 |
| Native full | 2437.1 | 1941.7 | 1993.6 | 1449.0 | 1.34× | 436 |
| Native compact | 2314.4 | 1773.3 | 1294.5 | 1290.6 | 1.37× | 362 |
| Native partial | 1485.8 | 1214.4 | 1071.5 | 1059.9 | 1.15× | 596 |
| Native write | 1165.7 | 818.6 | 647.4 | 708.6 | 1.16× | 659 |
| Native reuse | 1086.3 | 799.1 | 643.3 | 667.0 | 1.20× | 700 |

Indentation after a comma used to defeat the predicted key comparison.
Looking past just the four JSON whitespace bytes within the current buffer
speeds up full reads by **1.35× C / 1.38× native** vs `340476f`. No change
in fallback grammar or stream refill policy. In separate C sampling runs,
`plannedIndex` fell from 15.8% to 0.7% of full read samples. On partial
reads `scanText` (21.3%), `scanRun` (18.1%) and `validateUtf8` (13.3%)
remain significant. On reused writes `validateUtf8` took 19.0% and
`appendKey` 15.6%.

Compared to #9, partial reads dropped from 2,610 to **235 allocations** per
document. Full and compact reads stayed at 2,967 each, new output strings
at 17 and reused output at zero. All eight builds produced identical bytes.

The machine was not idle. Relative median absolute deviation across the
18 process medians was 5.1% (C) and 4.1% (native) for the final full read.
A separate 14-pair check of `340476f` vs final confirmed the full-read gain.
Do not infer a write speedup from the indentation change: the writer was
unchanged and differences varied across runs. In particular, the native
fresh write was 9% slower in the table but not in the two-version check.

### Same-machine controls

A separate Rust program (rustc 1.100.1, Cargo release, `serde` 1.0.230,
`serde_json` 1.0.154) used the same owned schema with `Box<Status>`, the
same byte inputs, batches, checksum and destruction inside the read timer.
`from_slice` took **1021.1 / 810.7 / 382.0 µs** (full / compact / partial).
`to_vec` took **238.8 µs** and `to_writer` into a cleared, preallocated
`Vec<u8>` **237.1 µs**. Output matched byte for byte. Sersir C was faster
on full reads, slower on the projection and writes. The backends, allocators
and validation rules differ; these are not general library rankings.

The local C++ projection (simdjson 5.4.1 On Demand, `icelake`, GCC 16.2.1
`-O3`) took **72.5 µs** with the same eight fields and checksum. This is
**not** an owned decode: it reuses a padded input, parser and result vector,
looks up keys in order, returns string views and does not fully validate
skipped values. It cannot replace the strict full reader.

### Comparing methodologies

- [Serde's benchmark](https://github.com/serde-rs/json-benchmark/blob/17b13dd2d7a5e5fdd5594e847077932f955b5e2b/src/main.rs)
  separates DOM and typed structs. Its [timer](https://github.com/serde-rs/json-benchmark/blob/17b13dd2d7a5e5fdd5594e847077932f955b5e2b/src/timer.rs)
  takes a minimum, stops before dropping the parsed result and preallocates
  the serialization buffer. Do not compare published numbers to these medians.
- [Boost.JSON](https://github.com/boostorg/json/blob/926b8eda434bf76d0beb7ab2c49a9102cc60faf9/doc/pages/benchmarks.adoc)
  distinguishes pool allocation and default allocation, and reuses parser
  storage. Report output reuse separately from fresh allocation.
- [Go jsonbench](https://github.com/go-json-experiment/jsonbench/tree/6ccc98709aba2650a3f45facf5f5be8ca647ddfd)
  separates concrete models, interfaces and raw JSON. It also checks
  round trips and validation semantics. Twitter exercises strings, nesting
  and large IDs, not every workload: Canada stresses coordinate arrays and
  CITM has many numeric object keys.

## Protocol 3: streaming write allocations

`writeJson` and `writeJsonArray` reserve a 4096-byte string buffer per call,
even for a small document. They check the reservation **before** invoking
the serializer or producer. Checked appends replace raw copies into an
inline array. Draining writes the live bytes synchronously and reuses the
capacity within that call, not across documents. The extra allocation is
per document, not per flush. A later error can still leave a prefix in the
stream.

Allocations per `writeJson` of an ASCII string, including a fresh
`StringStream` on both sides. Wire sizes include the quotes:

| JSON bytes | Protocol 2 | Protocol 3 |
|---|---:|---:|
| 64, 4095, 4096, 4097, 8192 | 2 | 3 |
| 32768 | 4 | 5 |

The [streamwrite fixture](https://github.com/gabbhack/sersir/blob/f9195fbcdc97cd7def890bed72a27363904539be/bench/compile/streamwrite.nim)
checks the output before measuring. Core/JSON `0377f7d`/`43afa65` vs
`7cc0fd7`/`cc1e8fd` and `7cc0fd7`/`ee57074`; Nimony `e5cbbd77`, release,
counted atomic ARC. Counts agreed across two alternating pairs per comparison
on both C and native. This is not a timing comparison.

If the whole document fits in memory, `toJsonInto` can reuse a caller-owned
string. Reusing the destination stream alone does not reuse the writer's
buffer. A reusable streaming buffer would need a reset policy after failed
writes. An inline alternative should use checked `openArray` operations and
retain the boundary and allocation-failure tests, not restore `copyMem`.
