## JSON format adapter. Import sersir_json/io separately for streams.
from sersir_json/writer import toJson, toJsonInto
from sersir_json/views import fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`
from sersir import serialize, deserialize, diagnostic, SerdeError, SerdeFailure, TextSpan, Borrowed, `[]`,
  DecodeLimits, DefaultDecodeLimits
export serialize, deserialize, toJson, toJsonInto, fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`, diagnostic, SerdeError,
  SerdeFailure, TextSpan, Borrowed, `[]`, DecodeLimits, DefaultDecodeLimits
