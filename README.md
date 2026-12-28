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

[Pnak](https://nimony.org/tools.html#pnak) installs the matching [Sersir core](https://github.com/gabbhack/sersir) with the adapter.
Use [Nimony 0.6.5](https://github.com/nim-lang/nimony/commit/e5cbbd7794d574cfa4be22057ba1f9c851d80b74) on Linux x86-64. In a new directory, run

```sh
echo 'requires "https://github.com/gabbhack/sersir_json"' >> app.nimble
pnak fetch
```

To try the 1.0 candidate before it reaches `main`, append `#release/1.0-work`
to the URL inside the quotes. If the project has a `pnak.nif` lockfile,
refresh it with `pnak pin` before `pnak fetch`.

## Try JSON

Accept an old field name with `aliases`. The writer emits the current one.
Save this as `example.nim` and run `nimony c -r example.nim`.

```nim
import std/syncio
import sersir, sersir_json

type Reading {.serde.} = object
  channel {.aliases("sensor").}: uint16
  delta: int16
  label: string

let input = """{"sensor":7,"delta":-2,"label":"OK"}"""
try:
  let row = fromJson(input, Reading)
  echo toJson(row)
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.path, ": ", e.message
```

Output: `{"channel":7,"delta":-2,"label":"OK"}`

This record accepts keys in any order. For a stream, add `import sersir_json/io`.

## Go further

- [Streaming](examples/streams.nim) · [Strings and views](examples/strings.nim) · [Limits and errors](examples/diagnostics.nim)
- [Nested models](docs/models.md) · [Recipes](docs/recipes.md) · [Scanner and transport](docs/architecture.md) · [Benchmarks](docs/performance.md)
- [Write a codec](https://github.com/gabbhack/sersir/blob/c86a3e1484e7de5bc527db56f146e50eb70879ed/docs/codecs.md) · [Contributing](CONTRIBUTING.md)

[1.0.0-rc.1](CHANGELOG.md) · [Protocol 4](sersir_json.nimble) · [MIT](LICENSE)
