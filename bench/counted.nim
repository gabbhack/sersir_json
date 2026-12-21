## Benchmark only. Keep the default ARC strategy, expose its per-thread counter.
include std/system/atomicarc
proc allocations*(): int = getMemCounters(allocator)[0]
