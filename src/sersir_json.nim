## JSON format adapter. Import sersir_json/io separately for streams.
from sersir_json/writer import toJson
from sersir_json/views import fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`
from sersir import serialize, deserialize, Result, Ok, Err, SerdeError, SerdeFailure, TextSpan, Borrowed, `[]`
export serialize, deserialize, toJson, fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`, Result, Ok, Err, SerdeError,
  SerdeFailure, TextSpan, Borrowed, `[]`
