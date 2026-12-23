## Test assertions: evaluate once and never substitute a default on failure.
from sersir import SerdeFailure, SerdeError, diagnostic

template must*(call: untyped): untyped =
  try: call
  except SerdeFailure as e: panic diagnostic(e).message

template rejected*(call: untyped): SerdeError =
  try:
    discard call
    panic "expected SerdeFailure"
  except SerdeFailure as e: diagnostic(e)
