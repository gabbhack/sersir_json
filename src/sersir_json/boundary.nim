# Include privately. Resolve the specialized message or series helper before
# passing model or state arguments. Codecs and protocol events stay open.
when SersirProtocolVersion != 2:
  {.error: "sersir_json requires Sersir Protocol 2".}

template closed(operation: untyped): untyped {.untyped.} = operation
