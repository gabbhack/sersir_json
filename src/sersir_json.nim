## JSON format adapter. No streams or NIF plugin in the default import.
from sersir_json/writer import toJson
from sersir_json/views import fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`
from sersir import serialize, deserialize, Result, Ok, Err, SerdeError, SerdeFailure, TextSpan, Borrowed, `[]`
export serialize, deserialize, toJson, fromJson, fromJsonBorrowed, fromJsonView, borrowJsonString,
  TextView, textView, chars, len, sharesInput, `$`, Result, Ok, Err, SerdeError,
  SerdeFailure, TextSpan, Borrowed, `[]`
