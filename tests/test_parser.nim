# json-serialization
# Copyright (c) 2023-2026 Status Research & Development GmbH
# Licensed under either of
#  * Apache License, version 2.0, ([LICENSE-APACHE](LICENSE-APACHE))
#  * MIT license ([LICENSE-MIT](LICENSE-MIT))
# at your option.
# This file may not be copied, modified, or distributed except according to
# those terms.

{.push gcsafe.}

import
  std/json,
  faststreams,
  unittest2,
  ../json_serialization/parser,
  ../json_serialization/value_ops,
  ./utils

from std/os import splitPath, walkDirRec
from std/strutils import repeat, startsWith
from stew/ptrops import baseAddr

createJsonFlavor NullFields,
  skipNullFields = true

func toReader(input: string): JsonReader[Json] =
  var stream = unsafeMemoryInput(input)
  JsonReader[Json].init(stream)

func toReaderNullFields(input: string): JsonReader[NullFields] =
  var stream = unsafeMemoryInput(input)
  JsonReader[NullFields].init(stream)

suite "Custom iterators":
  test "customIntValueIt":
    var value: int
    var r = toReader"77663399"
    r.customIntValueIt:
      value = value * 10 + it
    check value == 77663399

  test "customNumberValueIt":
    var value: int
    var frac: int
    var exponent: int
    var r = toReader"123.456e789"
    r.customNumberValueIt:
      if part == IntegerPart:
        value = value * 10 + it
      elif part == FractionPart:
        frac = frac * 10 + it
      elif part == ExponentPart:
        exponent = exponent * 10 + it
    check:
      value == 123
      frac == 456
      exponent == 789

  test "customStringValueIt":
    proc customTest() =
      var text: string
      var r = toReader "\"hello \\t world\""
      r.customStringValueIt:
        text.add it

      expect JsonReaderError:
        r.customStringValueIt(10):
          text.add it

      check text == "hello \t world"

      text.reset()
      r = toReader "\"abc\""
      r.customStringValueIt(int.high):
        text.add it
      check text == "abc"
    customTest()

  runtimeTest "customStringValueIt reentrancy":
    var r = toReader "\"abc\" \"def\""
    expect AssertionDefect:
      r.customStringValueIt:
        try:
          discard r.parseString()
        except CatchableError:
          discard

suite "Public parser":
  test "parseArray":
    proc parse(r: var JsonReader, list: var seq[bool])
      {.gcsafe, raises: [IOError, JsonReaderError].} =
      r.parseArray:
        list.add r.parseBool()

    var r = toReader"[true, true, false]"
    var list: seq[bool]
    r.parse(list)
    check list.len == 3
    check list == @[true, true, false]

  test "parseArray with idx":
    proc parse(r: var JsonReader, list: var seq[bool])
      {.gcsafe, raises: [IOError, JsonReaderError].} =
      r.parseArray(i):
        list.add (i mod 2) == 0
        list.add r.parseBool()

    var r = toReader"[true, true, false]"
    var list: seq[bool]
    r.parse(list)
    check list.len == 6
    check list == @[true, true, false, true, true, false]

  test "parseObject":
    type
      Duck = object
        id: string
        ok: bool

    proc parse(r: var JsonReader, list: var seq[Duck]) =
      r.parseObject(key):
        list.add Duck(
          id: key,
          ok: r.parseBool()
        )

    var r = toReader "{\"a\": true, \"b\": false}"
    var list: seq[Duck]
    r.parse(list)

    check list.len == 2
    check list == @[Duck(id:"a", ok:true), Duck(id:"b", ok:false)]

  test "parseNumber uint64":
    var r = toReader "-1234.0007e+88"
    let val = r.parseNumber(uint64)
    check:
      val.sign == JsonSign.Neg
      val.integer == 1234
      val.fraction == "0007"
      val.expSign == JsonSign.Pos
      val.exponent == 88

  test "parseNumber string":
    var r = toReader "-1234.0007e+88"
    let val = r.parseNumber(string)
    check:
      val.sign == JsonSign.Neg
      val.integer == "1234"
      val.fraction == "0007"
      val.expSign == JsonSign.Pos
      val.exponent == "88"

  func highPlus(T: type): string =
    result = $(T.high)
    result[^1] = char(result[^1].int + 1)

  func lowMin(T: type): string =
    result = $(T.low)
    result[^1] = char(result[^1].int + 1)

  template testParseIntI(T: type) =
    var r = toReader $(T.high)
    var val = r.parseInt(T)
    check val == T.high

    expect JsonReaderError:
      var r = toReader highPlus(T)
      let val = r.parseInt(T)
      discard val

    r = toReader $(T.low)
    val = r.parseInt(T)
    check val == T.low

    expect JsonReaderError:
      var r = toReader lowMin(T)
      let val = r.parseInt(T)
      discard val

  template testParseIntU(T: type) =
    var r = toReader $(T.high)
    let val = r.parseInt(T)
    check val == T.high

    expect JsonReaderError:
      var r = toReader highPlus(T)
      let val = r.parseInt(T)
      discard val

  test "parseInt uint8":
    testParseIntU(uint8)

  test "parseInt int8":
    testParseIntI(int8)

  test "parseInt uint16":
    testParseIntU(uint16)

  test "parseInt int16":
    testParseIntI(int16)

  test "parseInt uint32":
    testParseIntU(uint32)

  test "parseInt int32":
    testParseIntI(int32)

  test "parseInt uint64":
    testParseIntU(uint64)

  test "parseInt int64":
    testParseIntI(int64)

  test "parseInt portable overflow":
    expect JsonReaderError:
      var r = toReader $(minPortableInt - 1)
      let val = r.parseInt(int64, true)
      discard val

    expect JsonReaderError:
      var r = toReader $(maxPortableInt + 1)
      let val = r.parseInt(int64, true)
      discard val

    when sizeof(int) == 8:
      expect JsonReaderError:
        var r = toReader $(minPortableInt - 1)
        let val = r.parseInt(int, true)
        discard val

      expect JsonReaderError:
        var r = toReader $(maxPortableInt + 1)
        let val = r.parseInt(int, true)
        discard val

  test "parseFloat":
    var
      r = toReader "56.009"
      val = r.parseFloat(float64)
    check val == 56.009

    r = toReader "-56.009e6"
    val = r.parseFloat(float64)
    check val == -56009000.0

  test "parseStringView":
    proc parse(r: var JsonReader): seq[string] =
      r.parseArray:
        result.add r.parseStringView().substr()

    var r = toReader "[\"0x0123\", \"\", \"0x\\u0061b\", \"a\\\\b\"]"
    check r.parse() == @["0x0123", "", "0xab", "a\\b"]

    r = toReader "\"a\" \"b\""
    check:
      r.parseStringView().substr() == "a"
      r.parseStringView().substr() == "b"

    for limit in [3, int.high]:
      r = toReader "\"abc\""
      check r.parseStringView(limit).substr() == "abc"

    var conf = defaultJsonReaderConf
    conf.stringLengthLimit = 3
    r = JsonReader[Json].init(
      unsafeMemoryInput("\"abcd\""), defaultJsonReaderFlags, conf)
    expect JsonReaderError:
      discard r.parseStringView().len

    for input in ["1", "null", "\"ab", "\"a\tb\"", "\"a\nb\""]:
      r = toReader input
      expect JsonReaderError:
        discard r.parseStringView().len

    when nimvm:
      discard
    else:
      # Without escape sequences, the view points into the input
      let input = "\"abc\""
      r = toReader input
      check pointer(baseAddr(r.parseStringView())) ==
        pointer(baseAddr(input.toOpenArray(1, 3)))

      # Strings that are split between buffers are copied
      for pageSize in [1, 3, 8]:
        let buffers = PageBuffers.init(pageSize)
        for c in "[\"0x0123\", \"\", \"0x\\u0061b\"]":
          buffers.write(byte(c))
        r = JsonReader[Json].init(memoryInput(buffers))
        check r.parse() == @["0x0123", "", "0xab"]

  proc inputFile(fileName: string): InputStream =
    when nimvm:
      let data = staticRead(pathRelativeTo(fileName, "tests"))
      unsafeMemoryInput(data)
    else:
      memFileInput(fileName)

  template testParseAsString(fileName: string) =
    try:
      var stream = inputFile(fileName)
      var r = JsonReader[Json].init(stream)
      let val = r.parseAsString()
      var xr = toReader val.string
      let xval = xr.parseAsString()
      check val == xval
    except JsonReaderError as ex:
      when nimvm:
        debugEcho fileName, ex.msg
      else:
        debugEcho ex.formatMsg(fileName)
      check false

  test "parseAsString":
    for fileName in walkDirRec(transformPath):
      let (_, name) = fileName.splitPath()
      if name notin allowedToFail:
        testParseAsString(fileName)

    for fileName in walkDirRec(parsingPath):
      let (_, name) = fileName.splitPath()
      if name.startsWith("y_"):
        testParseAsString(fileName)
      # test cases starts with i_ are allowed to
      # fail or success depending on the implementation details
      elif name.startsWith("i_"):
        if name notin allowedToFail:
          testParseAsString(fileName)

  test "parseAsString of null fields":
    var r = toReaderNullFields("""{"something":null, "bool":null, "string":null}""")
    let res = r.parseAsString()
    check res.string == """{"something":null,"bool":null,"string":null}"""

    var y = toReader("""{"something":null, "bool":null, "string":null}""")
    let yy = y.parseAsString()
    check yy.string == """{"something":null,"bool":null,"string":null}"""

  test "parseAsString nested":
    let
      depth = defaultJsonReaderConf.nestedDepthLimit
      nested = "[".repeat(depth) & "]".repeat(depth)
    var r = toReader nested
    check r.parseAsString().string == nested

  const
    escapesInput = """{"k\u0065\"y": ["\u0041\n\\\/", "plain"]}"""
    escapesOutput = """{"ke\"y":["A\n\\/","plain"]}"""

  test "parseAsString escapes":
    var r = toReader escapesInput
    check r.parseAsString().string == escapesOutput

  runtimeTest "parseAsString escapes across pages":
    for pageSize in [1, 3, 8]:
      let buffers = PageBuffers.init(pageSize)
      for c in escapesInput:
        buffers.write(byte(c))
      var r = JsonReader[Json].init(memoryInput(buffers))
      check r.parseAsString().string == escapesOutput

  proc execParseObject(r: var JsonReader): int =
    r.parseObject(key):
      discard key
      let val = r.parseAsString()
      discard val
      inc result

  test "parseObject of null fields":
    var r = toReaderNullFields("""{"something":null, "bool":true, "string":null}""")
    check execParseObject(r) == 1

    var y = toReader("""{"something":null,"bool":true,"string":"moon"}""")
    check execParseObject(y) == 3

    var z = toReaderNullFields("""{"something":null,"bool":true,"string":"moon"}""")
    check execParseObject(z) == 2

  test "parseJsonNode of null fields":
    var r = toReaderNullFields("""{"something":null, "bool":true, "string":null}""")
    let n = r.parseJsonNode()
    check:
      n["something"].kind == JNull
      n["bool"].kind == JBool
      n["string"].kind == JNull

    var y = toReader("""{"something":null,"bool":true,"string":"moon"}""")
    let z = y.parseJsonNode()
    check:
      z["something"].kind == JNull
      z["bool"].kind == JBool
      z["string"].kind == JString

  test "parseValue of null fields":
    var r = toReaderNullFields("""{"something":null, "bool":true, "string":null}""")
    let n = r.parseValue(uint64)
    check:
      n["something"].kind == JsonValueKind.Null
      n["bool"].kind == JsonValueKind.Bool
      n["string"].kind == JsonValueKind.Null

    var y = toReader("""{"something":null,"bool":true,"string":"moon"}""")
    let z = y.parseValue(uint64)
    check:
      z["something"].kind == JsonValueKind.Null
      z["bool"].kind == JsonValueKind.Bool
      z["string"].kind == JsonValueKind.String

  test "JsonValueRef comparison":
    var x = JsonValueRef[uint64](kind: JsonValueKind.Null)
    var n = JsonValueRef[uint64](nil)
    check x != n
    check n != x
    check x == x
    check n == n

const
  jsonText = """

{
  "string" : "hello world",
  "number" : -123.456,
  "int":    789,
  "bool"  : true    ,
  "null"  : null  ,
  "array"  : [  true, 567.89  ,   "string in array"  , null, [ 123 ] ],
  "object" : {
    "abc"   : 444.008 ,
    "def": false
  }
}

"""

  jsonBigNum = """
{
  "bignum": 9999999999999999999999999999999999999999999,
  "float": 124.123,
  "int": -12345
}
"""

suite "Parse to runtime dynamic structure":
  test "parse to json node":
    var r = toReader(jsonText)
    let n = r.parseJsonNode()
    check:
      n["string"].str == "hello world"
      n["number"].fnum == -123.456
      n["int"].num == 789
      n["bool"].bval == true
      n["array"].len == 5
      n["array"][0].bval == true
      n["array"][1].fnum == 567.89
      n["array"][2].str == "string in array"
      $n["array"][2] == "\"string in array\"" # quoted string
      n["array"][3].kind == JNull
      n["array"][4].kind == JArray
      n["array"][4].len == 1
      n["array"][4][0].num == 123
      n["object"]["abc"].fnum == 444.008
      n["object"]["def"].bval == false

  test "parseValue":
    var r = toReader(jsonText)
    let n = r.parseValue(uint64)
    check:
      n["string"].strVal == "hello world"
      n["bool"].boolVal == true
      n["int"].numVal.integer == 789
      n["array"].len == 5
      n["array"][0].boolVal == true
      n["array"][2].strVal == "string in array"
      n["array"][3].kind == JsonValueKind.Null
      n["array"][4].kind == JsonValueKind.Array
      n["array"][4].len == 1
      n["object"]["def"].boolVal == false

  test "parse to json node bignum":
    var r = toReader(jsonBigNum)
    let n = r.parseJsonNode()
    check:
      n["bignum"].kind == JString
      n["bignum"].str == "9999999999999999999999999999999999999999999"
      $n["bignum"] == "9999999999999999999999999999999999999999999" # unquoted raw string
      n["float"].kind == JFloat
      n["float"].fnum == 124.123
      n["int"].kind == JInt
      n["int"].num == -12345

  test "parseValue bignum":
    var r = toReader(jsonBigNum)
    let n = r.parseValue(string)
    check:
      n["bignum"].kind == JsonValueKind.Number
      n["bignum"].numVal.integer == "9999999999999999999999999999999999999999999"

  test "parseValue bignum overflow":
    var r = toReader(jsonBigNum)
    expect JsonReaderError:
      discard r.parseValue(uint64)

  test "nim v2 regression #23233":
    # Nim compiler bug #23233 will prevent
    # compilation if both JsonValueRef[uint64] and JsonValueRef[string]
    # are instantiated at together.
    var r1 = toReader(jsonText)
    let n1 = r1.parseValue(uint64)
    check n1["int"].numVal.integer == 789

    var r2 = toReader(jsonText)
    let n2 = r2.parseValue(string)
    check n2["int"].numVal.integer == "789"
