## Buffered blocking streams. Callers own, flush and close their streams.
## See the [stream operations](streamimpl.html) for signatures and limits.
from sersir_json/streamimpl import readJson, readJsonArray, writeJson, writeJsonArray
from sersir import serialize, deserialize, diagnostic, SerdeError, SerdeFailure, DecodeLimits, DefaultDecodeLimits
export readJson, readJsonArray, writeJson, writeJsonArray,
  serialize, deserialize, diagnostic, SerdeError, SerdeFailure, DecodeLimits, DefaultDecodeLimits
