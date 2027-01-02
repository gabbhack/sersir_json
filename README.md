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

Start a JSON project in an empty directory with [Nimony and Pnak](https://github.com/gabbhack/sersir/blob/3df11abb53214a7825e2b059308e8761a2c6d20c/docs/compiler.md).

```sh
echo 'requires "https://github.com/gabbhack/sersir_json"' >> app.nimble
pnak fetch
```

## Read a weather report

The weather service sends more fields than a sensor display needs.
Save this as `example.nim` and run `nimony c -r example.nim`.

```nim
import std/syncio
import sersir, sersir_json

type
  Conditions {.serde.} = object
    temperature {.renamed("temperature_2m").}: float64
  Forecast {.deserialize.} = object
    current: Conditions

let report = """{
  "latitude": 52.52,
  "current": {"temperature_2m": 18.5, "wind_speed_10m": 7}
}"""
try:
  let forecast = fromJson(report, Forecast)
  echo toJson(forecast.current)
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `{"temperature_2m":18.5}`

## Go further

- [Read nested records](docs/models.md) · [Read dynamic keys](docs/recipes.md) · [Choose a string lifetime](docs/guide.md#choose-a-string-lifetime)
- [Process a stream](docs/architecture.md) · [Set decode limits](docs/architecture.md#limit-a-json-stream) · [Reuse output buffers](docs/performance.md)
- [Read and write long strings with Simdfony](docs/performance.md#use-simdfony-for-long-strings) (optional, amd64 C)
- [Write a codec](https://github.com/gabbhack/sersir/blob/3df11abb53214a7825e2b059308e8761a2c6d20c/docs/codecs.md) · [Contributing](CONTRIBUTING.md)

[1.0.0-rc.3](CHANGELOG.md) · [Protocol 4](sersir_json.nimble) · [MIT](LICENSE)
