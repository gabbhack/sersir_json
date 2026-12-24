## Call this optional hook directly: a broken expansion otherwise selects writeField.
import checkcalls, std/assertions
import sersir, sersir_json/writer

var output = writer("")
must(output.beginRecord(2))
must(output.writeStaticField(RecordPosition(0), "id"))
must(output.writeInt(7))
must(output.writeStaticField(RecordPosition(1), "a\"b"))
must(output.writeBool(false))
must(output.endRecord())
assert output.finishWrite() == """{"id":7,"a\"b":false}"""
