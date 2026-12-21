import std/[monotimes, syncio, algorithm]

proc measure*(label: string; iterations: int; run: proc (): int; noAlloc = false) =
  ## Warm up and use the result. Print outside the measured interval.
  let expected = run()
  var times = default(array[7, int64])
  var count = 0
  var sum = 0
  for sample in 0 ..< times.len:
    let before = allocations()
    let start = getMonoTime().ticks
    for i in 0 ..< iterations: sum += run()
    times[sample] = (getMonoTime().ticks - start) div int64(iterations)
    count += allocations() - before
  if sum != expected * iterations * times.len: panic "unstable benchmark"
  times.sort()
  echo label, "\t", times[3], " ns/op\t", count, " allocations / ", iterations * times.len, " ops\tchecksum=", sum
  if noAlloc and count != 0: panic "unexpected allocations: " & label
