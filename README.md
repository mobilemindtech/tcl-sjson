# sjson — Simple JSON for Tcl

[![tests](https://github.com/mobilemindtech/tcl-sjson/actions/workflows/tests.yml/badge.svg)](https://github.com/mobilemindtech/tcl-sjson/actions/workflows/tests.yml)

`sjson` converts Tcl values (dicts, lists and scalars) to JSON and back.

Tcl values are strings, so a converter can't always tell whether `"1"` should
be the number `1` or the string `"1"`. `sjson` handles this in two ways:

- **Templates** give the type of each field (`-tpl {id int name str}`).
- Without a template, the type is **inferred** by fixed, predictable rules.

Encoding uses `json::write` and decoding uses `json::json2dict`, both from
[tcllib](https://core.tcl-lang.org/tcllib).

- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [API](#api)
- [Types](#types)
- [Templates](#templates)
- [Named types](#named-types)
- [Records (tjit)](#records-tjit)
- [Vectors (tjit)](#vectors-tjit)
- [Inference rules](#inference-rules)
- [Indentation](#indentation)
- [Decoding](#decoding)
- [Errors](#errors)
- [Tests](#tests)

## Requirements

- Tcl 8.6 or 9.0
- tcllib (`json` and `json::write`)
- optional: [tjit](https://github.com/mobilemindtech/tjit) (Tcl 9), for
  [records](#records-tjit) and [vectors](#vectors-tjit)

## Installation

With make, into the Tcl library directory of `tclsh` (`[info library]`):

```sh
make check-deps         # check the required packages
make test               # run the tests
sudo make install       # install into $(LIBDIR)/sjson
make install LIBDIR=~/.local/lib/tcl   # or into another directory on auto_path
make uninstall
```

`TCLSH` selects the Tcl shell (`make install TCLSH=tclsh8.6`), and `DESTDIR`
sets a staging root for packaging.

Or copy the repository directory (`sjson.tcl` and `pkgIndex.tcl`) into a
directory on `auto_path`, or extend `auto_path` yourself:

```tcl
lappend auto_path /path/to/sjson
package require sjson
```

## Quick start

```tcl
package require sjson

set user {id 1 name {Ana Souza} zip 01234 active true}

::sjson::encode dict $user -tpl {id int name str zip str active bool}
```

```json
{
    "id"     : 1,
    "name"   : "Ana Souza",
    "zip"    : "01234",
    "active" : true
}
```

```tcl
::sjson::decode {{"id": 1, "tags": ["a", "b"]}}
# => id 1 tags {a b}
```

## API

All commands live in the `::sjson` namespace. `encode`, `encode-dict`,
`encode-list`, `encode-value`, `encode-record`, `decode` and `deftype` are exported, so
you can import them with `namespace import ::sjson::*`.

| Command | Description |
|---|---|
| `encode dict value ?options?` | Encode a dict as a JSON object |
| `encode list value ?options?` | Encode a list as a JSON array |
| `encode value value ?options?` | Encode a single value |
| `encode record value name ?-indent bool?` | Encode a [record](#records-tjit) |
| `encode-dict value ?options?` | Same as `encode dict` |
| `encode-list value ?options?` | Same as `encode list` |
| `encode-value value ?options?` | Same as `encode value` |
| `encode-record value name ?-indent bool?` | Same as `encode record` |
| `decode json ?-tpl template?` | Decode JSON text into Tcl values; with `-tpl`, [records](#records-tjit) and [vectors](#vectors-tjit) |
| `json2dict json` | Same as `decode` without `-tpl` |
| `deftype name template` | Define a [named type](#named-types) |
| `tcl2json value ?-type t? ?-tpl t?` | Low-level encoder used by all the commands above |

Options:

| Option | Description |
|---|---|
| `-tpl template` | Template. For `dict`, the type of each key, or the name of a record. For `list`, the type of the elements. |
| `-type type` | Type of the value (see [Types](#types)). Mostly useful with `encode value`. |
| `-indent bool` | Pretty-printed (`true`) or compact (`false`) output. See [Indentation](#indentation). |

Options must come in pairs. An unknown option is an error.

## Types

| Type | Aliases | JSON output | Empty string |
|---|---|---|---|
| `str` | `string`, `booleanString` | string | `""` |
| `int` | `integer`, `long` | integer; leading zeros are dropped (`010` → `10`, never octal) | `null` |
| `double` | `float`, `number`, `numeric` | number; `Inf` and `NaN` are errors | `null` |
| `bool` | `boolean` | `true`/`false`; accepts any Tcl boolean (`1`, `yes`, `on`, ...) | `null` |
| `null` | | always `null` | `null` |
| `json` | `raw` | the value unchanged, because it is already JSON | |
| `dict` | | object (see [Templates](#templates)) | `{}` |
| `list` | | array (see [Templates](#templates)) | `[]` |
| `vec` | | numbers of a vector of tjit (see [Vectors](#vectors-tjit)) | `[]` |
| `auto` | none, or `""` | inferred (see [Inference rules](#inference-rules)) | `""` |
| *name of deftype* | | as its template (see [Named types](#named-types)) | |
| *record name* | | object with the record's fields (see [Records](#records-tjit)) | |

```tcl
::sjson::encode value 10                    ;# 10
::sjson::encode value 10 -type str          ;# "10"
::sjson::encode value 010 -type int         ;# 10
::sjson::encode value {} -type int          ;# null
::sjson::encode value 1.50 -type double     ;# 1.50
::sjson::encode value yes -type bool        ;# true
::sjson::encode value yes                   ;# "yes"
::sjson::encode value {{"a":1}} -type json  ;# {"a":1}
```

## Templates

A template entry is one of:

- a **type name**, such as `int` or `str`, the name of a
  [named type](#named-types) or of a [record](#records-tjit);
- `{dict template}`: a nested object with its own template;
- `{list element-type}`: an array whose elements all have that type, which can
  itself be a type name, a `dict` or a `list`;
- `{vec TYPE ?options?}`: a [vector](#vectors-tjit) of tjit;
- a **dict template** `{key type key type ...}`, which is shorthand for
  `{dict {key type ...}}`.

Keys that are missing from the template are inferred. Template keys that are
missing from the value are ignored.

### Dict

```tcl
set data {
    id 1
    name {Ricardo Bocchi}
    age 37
    enabled true
    group {id 1 description Developer}
    friends {
        {id 1 name john}
        {id 2 name jully}
    }
}

set tpl {
    id      int
    name    str
    age     str
    enabled bool
    group   {dict {id int description str}}
    friends {list {id int name str}}
}

::sjson::encode dict $data -tpl $tpl
```

```json
{
    "id"      : 1,
    "name"    : "Ricardo Bocchi",
    "age"     : "37",
    "enabled" : true,
    "group"   : {
        "id"          : 1,
        "description" : "Developer"
    },
    "friends" : [{
        "id"   : 1,
        "name" : "john"
    },{
        "id"   : 2,
        "name" : "jully"
    }]
}
```

Without a template, nested dicts and lists are **not** detected: a Tcl value
like `{x y}` could be a string, a list or a dict. To encode nested data, give
a template:

```tcl
::sjson::encode dict {a 1 b {x y}}                     ;# {"a": 1, "b": "x y"}
::sjson::encode dict {a 1 b {x y}} -tpl {b {list str}} ;# {"a": 1, "b": ["x","y"]}
```

### List

For lists, `-tpl` is the type of every element:

```tcl
::sjson::encode list {1 2 3}                      ;# [1,2,3]
::sjson::encode list {1 2 3} -tpl str             ;# ["1","2","3"]
::sjson::encode list {{1 2} {3}} -tpl {list int}  ;# [[1,2],[3]]
```

A list of records takes a dict template:

```tcl
set users {
    {id 1 name ana admin 1}
    {id 2 name bob admin 0}
}
::sjson::encode list $users -tpl {id int name str admin bool} -indent false
# [{"id":1,"name":"ana","admin":true},{"id":2,"name":"bob","admin":false}]
```

## Named types

`deftype` gives a template a name, which is then a type in any template:

```tcl
::sjson::deftype Vec2 {x double y double}

::sjson::encode dict $shape -tpl {name str from Vec2 to Vec2}
::sjson::encode list $points -tpl Vec2
```

A name is looked up as a command name is: in the namespace of the caller,
then in the global one (`::geo::Vec2` from anywhere). The names inside the
template are looked up from the namespace where `deftype` was called.
Built-in type names can't be defined; defining a name again replaces it.

## Records (tjit)

A record of [tjit](https://github.com/mobilemindtech/tjit)
(`::tjit::data::record`) already says the type of each field, so its name
is a template: no other template is needed to encode or decode it.

```tcl
package require tjit
package require sjson
namespace import ::tjit::data::record

record Point {x:double y:double}
record Body  {name:string pos:Point {mass:double 1} {tags:list {}}}

set b [Body new name earth pos {x 0 y 1.5} tags {rocky inner}]

::sjson::encode record $b Body -indent false
# {"name":"earth","pos":{"x":0,"y":1.5},"mass":1.0,"tags":["rocky","inner"]}

::sjson::encode dict $b -tpl Body             ;# the same
::sjson::encode list $bodies -tpl Body        ;# an array of records
::sjson::encode dict $world -tpl {name str bodies {list Body}}

set b [::sjson::decode $json -tpl Body]       ;# a record (Body is $b)
set bs [::sjson::decode $json -tpl {list Body}]
```

A record name can be used wherever a type can. It is looked up as a command
name is: in the namespace of the caller, then in the global one. Built-in
type names (`int`, `list`, ...) always come first.

The fields' types come from the record (`NAME schema`), and record names
are looked up with `tjit::data::recordname`; both need a tjit from
December 2026 or later:

| Field | JSON |
|---|---|
| `int`, `double`, `bool` | number, `true`/`false` |
| `string` | string |
| `list` | array, elements inferred |
| `dict` | object, values inferred |
| `obj` | inferred |
| another record | object, by the same rules |

**Encode**: the fields come out in the order they were declared. The value
may be a record or a dict of exactly its fields: a missing field or a key
the record does not have is an error (`SJSON VALUE`).

**Decode**: the object becomes a record with `NAME new`, so the fields are
converted and checked by tjit. A missing field takes its default; so does a
`null` one, when its type can't hold the string `null` (`int`, `double`,
`bool`, a record). A missing field without a default, a key the record
does not have, or a value of the wrong type is an error (`SJSON VALUE`).

A record defined again with other fields gives another template.

### Records with options

`deftype NAME {record REC ?option value ...? ?field type ...?}` gives a
record other types for some fields, and leaves fields out:

```tcl
record User {{id:int 0} name:string {nickname:string ""} {password:string ""}
             {tags:list {}} {cache:obj {}}}

::sjson::deftype User {record User
    -readonly  id               ;# encoded only
    -writeonly password         ;# decoded only
    -omitempty {nickname tags}  ;# not encoded when empty
    -keys      {name full_name} ;# the key in JSON
    -extra     ignore           ;# unknown keys in decode
    cache      -                ;# never in JSON
    tags       {list str}       ;# another type
}

::sjson::encode record [User new id 7 name ana password x] User -indent false
# {"id":7,"full_name":"ana"}

::sjson::decode {{"id": 99, "full_name": "bob", "password": "s3", "x": 1}} -tpl User
# id 0 name bob nickname {} password s3 tags {} cache {}
```

| Option / field | Encode | Decode |
|---|---|---|
| `field type` | with `type` | with `type` |
| `field -` | left out | its default; the key is unknown |
| `-readonly fields` | encoded | ignored if present: its default |
| `-writeonly fields` | left out | decoded |
| `-omitempty fields` | left out when `""` (an empty string, list or dict); `*` for every field | |
| `-keys {field key ...}` | key `key` | read from `key` |
| `-extra error\|ignore` | | a key of no field: an error (default), or ignored |

A field that decode never reads (`-` or `-readonly`) needs a default in
the record. `deftype` checks the options against the record (unknown
fields, a field both `-readonly` and `-writeonly`, two fields with the same
key) and gives `SJSON TYPE` errors; they are checked again if the record is
defined again.

A `deftype` with the name of a record is also used for the fields of that
record in other records: after `deftype Point {record Point -keys {x X y Y}}`,
the `pos` of a `Body` is encoded as `{"X":..,"Y":..}`.

## Vectors (tjit)

`{vec TYPE ?option value ...?}` is a vector of tjit
(`::tjit::data::vec`): a C array of numbers of one element type, `TYPE`
one of `int8`, `uint8` (`byte`), `int16`, `uint16`, `int32` (`int`),
`uint32` (`uint`), `int64`, `float` and `double`. The value is a vector, or
any list of numbers, converted as `vec from TYPE` does (`300` in a `uint8`
is `44`).

| Template | Vector | JSON |
|---|---|---|
| `{vec double}` | `1.0 2.0 3.0` | `[1.0,2.0,3.0]` |
| `{vec double -fields {x y z}}` | `1.0 2.0 3.0` | `{"x":1.0,"y":2.0,"z":3.0}` |
| `{vec int32 -fields {id - qty}}` | `7 0 3` | `{"id":7,"qty":3}` (`-` leaves it out) |
| `{vec int -stride 3}` | `1 2 3 4 5 6` | `[[1,2,3],[4,5,6]]` |
| `{vec double -stride 2 -fields {x y}}` | `1 2 3 4` | `[{"x":1.0,"y":2.0},{"x":3.0,"y":4.0}]` |
| `{vec uint8 -as base64}` | `1 2 3` | `"AQID"` |

- `-fields` alone is one object: the vector has one element per field.
- `-stride N` is an array of `N` elements at a time; with `-fields`, there
  are `N` fields.
- `-as base64` is for `int8`/`uint8` vectors: their bytes as a string.
- `-fill value`: in decode, the elements of `-` fields (default `0`).

`decode -tpl` gives a vector of `TYPE` (`vec type` is `TYPE`). An object
for `-fields` must have every named field and no other key; `null` is not a
number.

```tcl
::sjson::deftype Vec3 {vec double -fields {x y z}}
::sjson::encode dict $body -tpl {pos Vec3 vel Vec3}
set body [::sjson::decode $json -tpl {pos Vec3 vel Vec3}]

record Signal {name:string {samples:obj {}}}
::sjson::deftype Signal {record Signal samples {vec float}}
```

`{vec ...}` is a vector only when its second word is an element type and
the rest are options: as `{dict ...}` and `{list ...}`, it takes the place
of a dict template with the single key `vec` (write `{dict {vec int}}` for
that). Without tjit, a `vec` type is an error (`SJSON TYPE`).

## Inference rules

Without a type, or with `auto`, a value is encoded as follows:

| Value | JSON |
|---|---|
| `null` | `null` |
| `true`, `false` | `true`, `false` |
| `[]` | `[]` |
| a valid JSON number (`1`, `-2`, `1.5`, `1e10`) | the number |
| anything else | a string |

The rules only look at the text of the value, so the result doesn't depend on
how the value was created.

Strings that look like numbers but aren't valid JSON numbers stay strings:
`01234`, `0x10`, ` 1`, `1.`, `Inf`, `NaN`.

Other Tcl booleans (`yes`, `no`, `on`, `off`) stay strings, and `0` and `1`
are numbers. To get `true`/`false` from them, use `-type bool`, or `bool` in a
template.

## Indentation

The output follows tcllib's `json::write indented` setting, which is `true` by
default. `-indent` overrides it for a single call:

```tcl
::sjson::encode dict {a 1 b 2} -indent false   ;# {"a":1,"b":2}
```

To change it globally:

```tcl
json::write indented false
json::write aligned false
```

## Decoding

`decode` (and `json2dict`) turns JSON objects into dicts and arrays into lists.
`null`, `true` and `false` become the strings `null`, `true` and `false`.

With `-tpl`, the values the template gives a record are records and those
it gives a `vec` are vectors (see [Records](#records-tjit) and
[Vectors](#vectors-tjit)); the rest is as without it. Scalar types in the
template (`int`, `str`, ...) don't change the decoded values.

```tcl
::sjson::decode {{"a": [1, 2], "b": null, "c": {"d": true}}}
# => a {1 2} b null c {d true}

::sjson::decode {[{"x": 1}, {"y": 2}]}
# => {x 1} {y 2}
```

If you decode JSON and encode the result with a matching template, you get
the same JSON back, apart from whitespace.

## Errors

Errors carry an `-errorcode` that starts with `SJSON`:

| Error code | When |
|---|---|
| `SJSON ARGS` | unknown `encode` subcommand, unknown option, or an option without a value |
| `SJSON TYPE` | unknown type, invalid template or options (`deftype`, `vec`), or `vec` without tjit |
| `SJSON VALUE` | the value doesn't fit the type: `abc` as `int`, an odd-length list as `dict`, `Inf` as `double`, a missing field of a record |

```tcl
try {
    ::sjson::encode value abc -type int
} trap {SJSON VALUE} msg {
    puts $msg   ;# expected an integer, got "abc"
}
```

Errors in the JSON text come from tcllib's `json` package. With `-tpl`, a
value that doesn't fit a record or a vector of the template is an
`SJSON VALUE` error.

## Tests

```sh
tclsh tests/all.tcl
```

The runner works from any directory and exits with status 1 when a test
fails. It passes tcltest options through, for example
`tclsh tests/all.tcl -match 'json_encode_*' -verbose bpe`.

The record and vector tests need tjit and are skipped without it;
`make test TJIT_LIB=../tjit/lib` uses a tjit that is not installed. CI
runs the tests on Tcl 8.6, and on Tcl 9 with tjit
(`.github/workflows/tests.yml`).

## License

See [LICENSE](LICENSE).
