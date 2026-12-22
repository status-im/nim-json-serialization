# json-serialization
# Copyright (c) 2019-2025 Status Research & Development GmbH
# Licensed under either of
#  * Apache License, version 2.0, ([LICENSE-APACHE](LICENSE-APACHE))
#  * MIT license ([LICENSE-MIT](LICENSE-MIT))
# at your option.
# This file may not be copied, modified, or distributed except according to
# those terms.

{.push raises: [], gcsafe.}

import std/strutils, stew/shims/tables, ../../json_serialization/[reader, writer, lexer]

export tables

type TableType = OrderedTable | Table

proc writeValue*(w: var JsonWriter, value: TableType) {.raises: [IOError].} =
  w.writeObject:
    for key, val in value:
      w.writeField $key, val

## Parses the JSON object key string `a` into the key type `b`.
##
## The leading `R: type JsonReader` parameter ties the conversion to the
## specific JSON reader type in use, so `parseKey` is bound to (and can be
## specialized for) that reader.
##
## `parseKey` raises `ValueError` when `a` is not a valid representation of
## `b` (e.g. a malformed integer or float). The calling `readValue` catches
## it and re-raises it as a `SerializationError`.
template parseKey*(R: type JsonReader, a: string, b: type int): int =
  parseInt(a)

## As above, for floating point keys. Raises `ValueError` on malformed input.
template parseKey*(R: type JsonReader, a: string, b: type float): float =
  parseFloat(a)

## As above, for string keys (identity conversion, never raises).
template parseKey*(R: type JsonReader, a: string, b: type string): string =
  a

## Fallback for unsupported key types: emits a compile-time error.
template parseKey*(R: type JsonReader, a: string, b: typed): untyped =
  {.error: "doesnt support keys with type " & $type(b).}

template to*(a: string, b: type int): int {.deprecated: "use parseKey".} =
  parseKey(JsonReader, a, b)

template to*(a: string, b: type float): float {.deprecated: "use parseKey".} =
  parseKey(JsonReader, a, b)

template to*(a: string, b: type string): string {.deprecated: "use parseKey".} =
  parseKey(JsonReader, a, b)

template to*(a: string, b: typed): untyped {.deprecated: "use parseKey".} =
  parseKey(JsonReader, a, b)

proc readValue*(
    r: var JsonReader, value: var TableType
) {.raises: [IOError, SerializationError].} =
  try:
    type KeyType = type(value.keys)
    type ValueType = type(value.values)
    value = init TableType
    for key, val in r.readObject(string, ValueType):
      value[parseKey(typeof(r), key, KeyType)] = val
  except ValueError as ex:
    r.raiseUnexpectedValue("TableType: " & ex.msg)
