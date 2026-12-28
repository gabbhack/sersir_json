<h1 align="center">
  <img src="assets/logo.svg" width="112" height="112" alt=""><br>
  Sersir JSON
</h1>

<p align="center">Read and write UTF-8 JSON with Nimony models, in memory or over blocking streams.</p>
<p align="center">
  <a href="docs/guide.md">Get started</a> ·
  <a href="examples/README.md">Examples</a> ·
  <a href="https://gabbhack.github.io/sersir/json/">Documentation</a> ·
  <a href="https://gabbhack.github.io/sersir/api/sersir_json.html">API</a> ·
  <a href="llms.txt">llms.txt</a>
</p>

## Install

Use [Nimony 0.6.5](https://github.com/nim-lang/nimony/commit/e5cbbd7794d574cfa4be22057ba1f9c851d80b74)
on Linux x86-64. In an empty directory, install the 1.0 release candidate
with [Pnak](https://nimony.org/tools.html#pnak).

```sh
echo 'requires "https://github.com/gabbhack/sersir_json#release/1.0-work"' >> app.nimble
pnak fetch
```

After 1.0 reaches `main`, use this alternative in a fresh directory.

```sh
echo 'requires "https://github.com/gabbhack/sersir_json"' >> app.nimble
pnak fetch
```

Both install the matching [Sersir core](https://github.com/gabbhack/sersir).
When changing a dependency in an existing project with a `pnak.nif` lockfile,
run `pnak pin` before `pnak fetch`.

## Try JSON

Read an order from an older checkout service and send it with the current
field name. Save this as `example.nim` and run `nimony c -r example.nim`.

```nim
import sersir, sersir_json
import std/syncio

type Order {.serde.} = object
  orderId {.aliases("id").}: int
  status: string

let input = """{"id":731,"status":"paid"}"""
try:
  echo toJson(fromJson(input, Order))
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.path, " ", e.message
```

Output: `{"orderId":731,"status":"paid"}`

## Go further

- [Read nested records](docs/models.md) · [Handle missing fields](docs/recipes.md) · [Choose a string lifetime](docs/guide.md#choose-a-string-lifetime)
- [Process a stream](docs/architecture.md) · [Set decode limits](docs/architecture.md#decode-limits) · [Reuse output buffers](docs/performance.md)
- [Write a codec](https://github.com/gabbhack/sersir/blob/66d8889b1f894bfc6b1b4cf3a4d27782850db401/docs/codecs.md) · [Contributing](CONTRIBUTING.md)

[1.0.0-rc.1](CHANGELOG.md) · [Protocol 4](sersir_json.nimble) · [MIT](LICENSE)
