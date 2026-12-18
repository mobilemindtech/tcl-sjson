package provide sjson 1.0

package require json
package require json::write

namespace eval ::sjson {

  namespace export encode encode-dict encode-list encode-value encode-record decode deftype

  # JSON number syntax (no leading zeros, hex, spaces or Inf/NaN)
  variable NumberRe {^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$}

  # Namespace of the caller of the current command, where the names of
  # records in templates are looked up (as command names are)
  variable Ns ::

  # Named types of deftype: fq name -> dict (see deftype)
  variable Types {}

  # How to encode and decode records: fq name -> {from spec} (RecordSpec)
  variable Records {}

  # Built-in types, never names of records or of deftype
  variable Builtin {
    "" auto dict list vec int integer long double float number numeric
    bool boolean str string booleanString null json raw
  }

  # Element types of ::tjit::data::vec, and the checked vec templates
  variable VecTypes {int8 uint8 byte int16 uint16 int32 uint32 int uint int64 float double}
  variable VecSpecs {}

  # Encode a Tcl value as JSON
  #
  # <code>
  # ::sjson::encode dict {id 1 name ana} -tpl {id int name str}
  # ::sjson::encode list {1 2 3} -tpl int
  # ::sjson::encode value 10 -type str
  # ::sjson::encode record $p Point
  # </code>
  #
  # @param cmd   dict, list, value or record
  # @param value the value
  # @param args  -tpl template, -type type, -indent bool (record: the
  #              record name first)
  # @return JSON text
  proc encode {cmd value args} {
    Caller
    switch -- $cmd {
      dict   { encode-dict $value {*}$args }
      list   { encode-list $value {*}$args }
      value  { encode-value $value {*}$args }
      record { encode-record $value {*}$args }
      default {
        return -code error -errorcode {SJSON ARGS} \
          "invalid command \"$cmd\", use <dict|list|value|record>"
      }
    }
  }

  # Encode a value. Without -type the type is inferred from the value.
  proc encode-value {value args} {
    Caller
    WithIndent $args {
      lassign [Opts $args] type tpl
      Encode $value {*}[Spec $type $tpl]
    }
  }

  # Encode a dict as a JSON object. -tpl is a dict template, or the name
  # of a record.
  proc encode-dict {value args} {
    Caller
    WithIndent $args {
      lassign [Opts $args] type tpl
      if {[llength $tpl] == 1} {
        Encode $value [Named $tpl] {}
      } else {
        Encode $value dict $tpl
      }
    }
  }

  # Encode a list as a JSON array. -tpl is the type of the elements.
  proc encode-list {value args} {
    Caller
    WithIndent $args {
      lassign [Opts $args] type tpl
      Encode $value list $tpl
    }
  }

  # Encode a record of tjit (::tjit::data::record) as a JSON object, with
  # the types of its definition
  proc encode-record {value name args} {
    Caller
    WithIndent $args {
      Opts $args
      Encode $value $name {}
    }
  }

  # Decode JSON text: objects become dicts, arrays become lists. JSON null,
  # true and false become the strings null, true and false.
  #
  # With -tpl, the values the template gives a record are records (see
  # README, Records); the others are as without it.
  proc decode {value args} {
    Caller
    lassign [Opts $args] type tpl
    set data [json2dict $value]
    if {$type eq "" && $tpl eq ""} {
      return $data
    }
    Decode $data {*}[Spec $type $tpl]
  }

  # Define a named type: a template, or a record with options
  #
  # <code>
  # ::sjson::deftype Vec2 {x double y double}
  # ::sjson::deftype User {record User -readonly id password - tags {list str}}
  # </code>
  #
  # The name is a type in any template, looked up as a command name is
  # (the namespace of the caller, then the global one), before records.
  # {record NAME ?option value ...? ?field type ...?} is the record NAME of
  # tjit, its fields with:
  #
  #   field type          another type than the one of the record
  #   field -             not in JSON (decode: its default)
  #   -readonly fields    only encoded (decode: ignored, its default)
  #   -writeonly fields   only decoded
  #   -omitempty fields   not encoded when empty; * for every field
  #   -keys {field key}   the key of a field in JSON
  #   -extra error|ignore a key of no field in decode (default: error)
  #
  # A field left out of decode needs a default in the record.
  #
  # @param name the type name
  # @param tpl  the template
  # @return the fully qualified name
  proc deftype {name tpl} {
    variable Ns
    variable Types
    variable Records
    variable Builtin
    Caller
    if {$name in $Builtin} {
      return -code error -errorcode {SJSON TYPE} "\"$name\" is a built-in type"
    }
    set fq [Qualify $name]
    if {[lindex $tpl 0] eq "record" && [llength $tpl] >= 2} {
      set rec [Resolve [lindex $tpl 1] 1]
      if {![string match ::* $rec]} {
        return -code error -errorcode {SJSON TYPE} "unknown record \"[lindex $tpl 1]\""
      }
      set rest [lrange $tpl 2 end]
      if {[llength $rest] % 2 != 0} {
        return -code error -errorcode {SJSON TYPE} "invalid template \"$tpl\": expected option/field and value pairs"
      }
      set opts {-readonly {} -writeonly {} -omitempty {} -keys {} -extra error}
      set over {}
      foreach {k v} $rest {
        if {[string match -* $k]} {
          if {![dict exists $opts $k]} {
            return -code error -errorcode {SJSON TYPE} \
              "unknown option \"$k\", expected -readonly, -writeonly, -omitempty, -keys or -extra"
          }
          dict set opts $k $v
        } else {
          dict set over $k $v
        }
      }
      if {[dict get $opts -extra] ni {error ignore}} {
        return -code error -errorcode {SJSON TYPE} "invalid -extra \"[dict get $opts -extra]\", expected error or ignore"
      }
      set def [dict create kind record rec $rec opts $opts over $over]
    } else {
      SpecOf $tpl
      set def [dict create kind tpl tpl $tpl]
    }
    dict set def ns $Ns
    set old [expr {[dict exists $Types $fq] ? [dict get $Types $fq] : ""}]
    dict set Types $fq $def
    dict unset Records $fq
    if {[dict get $def kind] eq "record"} {
      # check the options against the record now
      try {
        RecordSpec $fq
      } on error {msg opts} {
        if {$old eq ""} { dict unset Types $fq } else { dict set Types $fq $old }
        dict unset Records $fq
        return -options $opts $msg
      }
    }
    return $fq
  }

  proc json2dict {text} {
    return [json::json2dict $text]
  }

  # Low-level encoder: a value with -type and -tpl
  #
  # Types:
  #   ""/auto              inferred: null, true/false, JSON numbers, otherwise string
  #   str/string           string
  #   int/integer/long     integer (empty is null)
  #   double/float/number  number (empty is null)
  #   bool/boolean         true/false (empty is null)
  #   null                 null
  #   json/raw             value is already JSON
  #   dict                 object; -tpl is a dict key -> type
  #   list                 array; -tpl is the type of the elements
  #   vec                  a vector of tjit; -tpl is {TYPE ?options?}
  #   NAME                 a record of tjit: an object with its fields
  #
  # A type in a template is a type name, or {dict tpl} / {list elemtype}
  # for nested values. A template that is a dict (key type ...) also means
  # a dict.
  proc tcl2json {value args} {
    Caller
    lassign [Opts $args] type tpl
    Encode $value {*}[Spec $type $tpl]
  }

  # Remember the namespace of the caller of a public command; the commands
  # of sjson calling each other keep the one of the first
  proc Caller {} {
    variable Ns
    set ns [uplevel 2 {namespace current}]
    if {$ns ne [namespace current]} {
      set Ns $ns
    }
  }

  # Parse -type, -tpl and -indent
  proc Opts {arglist} {
    if {[llength $arglist] % 2 != 0} {
      return -code error -errorcode {SJSON ARGS} "expected option/value pairs, got \"$arglist\""
    }
    set type {}
    set tpl {}
    foreach {k v} $arglist {
      switch -- $k {
        -type   { set type $v }
        -tpl    { set tpl $v }
        -indent {}
        default {
          return -code error -errorcode {SJSON ARGS} \
            "unknown option \"$k\", expected -type, -tpl or -indent"
        }
      }
    }
    list $type $tpl
  }

  # Run script with json::write indentation set by -indent (if given)
  proc WithIndent {arglist script} {
    set i [lsearch -exact $arglist -indent]
    if {$i < 0 || $i % 2 != 0} {
      return [uplevel 1 $script]
    }
    set old [json::write indented]
    json::write indented [string is true -strict [lindex $arglist $i+1]]
    try {
      return [uplevel 1 $script]
    } finally {
      json::write indented $old
    }
  }

  # Encode a value of a type, tpl the template of a dict or list
  proc Encode {value type tpl} {
    switch -- $type {
      dict {
        if {[llength $value] % 2 != 0} {
          return -code error -errorcode {SJSON VALUE} "expected a dict, got \"$value\""
        }
        set pairs {}
        dict for {k v} $value {
          set spec {}
          if {[dict exists $tpl $k]} {
            set spec [dict get $tpl $k]
          }
          lappend pairs $k [Encode $v {*}[SpecOf $spec]]
        }
        return [json::write object {*}$pairs]
      }
      list {
        lassign [SpecOf $tpl] t subtpl
        set t [Resolve $t]
        return [json::write array {*}[lmap v $value {Encode $v $t $subtpl}]]
      }
      int - integer - long {
        if {$value eq ""} { return null }
        return [Integer $value]
      }
      double - float - number - numeric {
        if {$value eq ""} { return null }
        return [Number $value]
      }
      bool - boolean {
        if {$value eq ""} { return null }
        if {![string is boolean -strict $value]} {
          return -code error -errorcode {SJSON VALUE} "expected a boolean, got \"$value\""
        }
        return [expr {[string is true -strict $value] ? "true" : "false"}]
      }
      str - string - booleanString {
        return [json::write string $value]
      }
      vec {
        return [EncodeVec $value $tpl]
      }
      null {
        return null
      }
      json - raw {
        return $value
      }
      "" - auto {
        return [Infer $value]
      }
      default {
        return [EncodeNamed $value [Named $type]]
      }
    }
  }

  # A named type (deftype or record): the JSON of value
  proc EncodeNamed {value fq} {
    variable Types
    if {[dict exists $Types $fq] && [dict get $Types $fq kind] eq "tpl"} {
      return [InNs [dict get $Types $fq ns] {Encode $value {*}[SpecOf [dict get $Types $fq tpl]]}]
    }
    set spec [RecordSpec $fq]
    set rec [dict get $spec rec]
    CheckRecordKeys $value $rec [dict get $spec names]
    InNs [dict get $spec ns] {
      set pairs {}
      foreach f [dict get $spec fields] {
        lassign $f name key type subtpl has mode omit
        if {$mode in {skip wo}} {
          continue
        }
        if {![dict exists $value $name]} {
          throw {SJSON VALUE} "record $rec: missing field \"$name\""
        }
        set v [dict get $value $name]
        if {$omit && $v eq ""} {
          continue
        }
        lappend pairs $key [Encode $v $type $subtpl]
      }
    }
    return [json::write object {*}$pairs]
  }

  # A named type (deftype or record): decode value, a JSON object as a
  # record. A field that is missing, or null when its type can't hold the
  # string "null" (int, double, bool, a record), takes its default.
  proc DecodeNamed {value fq} {
    variable Types
    if {[dict exists $Types $fq] && [dict get $Types $fq kind] eq "tpl"} {
      return [InNs [dict get $Types $fq ns] {Decode $value {*}[SpecOf [dict get $Types $fq tpl]]}]
    }
    set spec [RecordSpec $fq]
    set rec [dict get $spec rec]
    if {[llength $value] % 2 != 0} {
      return -code error -errorcode {SJSON VALUE} "expected a record $rec (a dict of its fields), got \"$value\""
    }
    # keys: the JSON keys read; ignored: those of readonly fields
    set keys [dict get $spec keys]
    if {[dict get $spec extra] eq "error"} {
      foreach k [dict keys $value] {
        if {![dict exists $keys $k] && $k ni [dict get $spec ignored]} {
          return -code error -errorcode {SJSON VALUE} "record $rec has no field \"$k\""
        }
      }
    }
    set pairs {}
    InNs [dict get $spec ns] {
      foreach f [dict get $spec fields] {
        lassign $f name key type subtpl has mode
        if {$mode in {both wo} && [dict exists $value $key]} {
          set v [dict get $value $key]
          if {!($v eq "null" && $type ni {str list dict auto})} {
            lappend pairs $name [Decode $v $type $subtpl]
            continue
          }
        }
        if {!$has} {
          throw {SJSON VALUE} "record $rec: missing field \"$name\""
        }
      }
    }
    try {
      return [$rec new {*}$pairs]
    } on error {msg} {
      return -code error -errorcode {SJSON VALUE} "record $rec: $msg"
    }
  }

  # Error unless value is a dict whose keys are all fields of record rec
  proc CheckRecordKeys {value rec names} {
    if {[llength $value] % 2 != 0} {
      return -code error -level 2 -errorcode {SJSON VALUE} \
        "expected a record $rec (a dict of its fields), got \"$value\""
    }
    foreach k [dict keys $value] {
      if {$k ni $names} {
        return -code error -level 2 -errorcode {SJSON VALUE} "record $rec has no field \"$k\""
      }
    }
  }

  # Run script in the caller with the names of types looked up from ns
  proc InNs {ns script} {
    variable Ns
    set old $Ns
    set Ns $ns
    try {
      return [uplevel 1 $script]
    } finally {
      set Ns $old
    }
  }

  # A name qualified in the current namespace of lookup
  proc Qualify {name} {
    variable Ns
    if {[string match ::* $name]} {
      return $name
    }
    expr {$Ns eq "::" ? "::$name" : "${Ns}::$name"}
  }

  # The named type (deftype or record) a type name means, fully qualified;
  # an error if it is none
  proc Named {name} {
    set fq [Resolve $name]
    if {![string match ::* $fq]} {
      return -code error -errorcode {SJSON TYPE} "unknown type \"$name\""
    }
    return $fq
  }

  # A type name: the named type it means (fully qualified), or the name as
  # it is. Built-in types come first, then types of deftype, then records
  # (only records with onlyRecords), looked up as command names are: in the
  # namespace of the caller, then the global one.
  proc Resolve {name {onlyRecords 0}} {
    variable Ns
    variable Types
    variable Builtin
    if {$name in $Builtin} {
      return $name
    }
    if {!$onlyRecords} {
      if {[string match ::* $name]} {
        set cands [list $name]
      } else {
        set cands [list [Qualify $name] ::$name]
      }
      foreach c $cands {
        if {[dict exists $Types $c]} {
          return $c
        }
      }
    }
    if {[llength [info commands ::tjit::data::recordname]]} {
      set fq [::tjit::data::recordname $name $Ns]
      if {$fq ne ""} {
        return $fq
      }
    }
    return $name
  }

  # Is fq (fully qualified) the name of a record?
  proc IsRecord {fq} {
    expr {[llength [info commands ::tjit::data::recordname]] && [::tjit::data::recordname $fq] eq $fq}
  }

  # How to encode and decode the named type fq, a record or a deftype of a
  # record, from the record's schema; kept until either is defined again.
  # A dict:
  #   rec     the record
  #   ns      where the names of its field types are looked up
  #   fields  {name key type subtpl hasDefault mode omitempty} per field,
  #           mode: both, ro (readonly), wo (writeonly) or skip (-)
  #   names   the field names
  #   keys    JSON key -> field, of the fields decoded
  #   ignored the JSON keys of readonly fields
  #   extra   error or ignore
  proc RecordSpec {fq} {
    variable Records
    variable Types
    if {[dict exists $Types $fq]} {
      set def [dict get $Types $fq]
    } else {
      set def [dict create rec $fq ns :: \
        opts {-readonly {} -writeonly {} -omitempty {} -keys {} -extra error} over {}]
    }
    set rec [dict get $def rec]
    if {![IsRecord $rec]} {
      return -code error -errorcode {SJSON TYPE} "unknown type \"$rec\""
    }
    # the spec is kept with what it was made from
    set from [list [$rec schema] $def]
    if {[dict exists $Records $fq] && [lindex [dict get $Records $fq] 0] eq $from} {
      return [lindex [dict get $Records $fq] 1]
    }
    set schema [lindex $from 0]

    set opts [dict get $def opts]
    set over [dict get $def over]
    set names [lmap f $schema {lindex $f 0}]
    set ro [dict get $opts -readonly]
    set wo [dict get $opts -writeonly]
    set omit [dict get $opts -omitempty]
    set keymap [dict get $opts -keys]
    if {[llength $keymap] % 2 != 0} {
      return -code error -errorcode {SJSON TYPE} "invalid -keys \"$keymap\", expected field key pairs"
    }
    foreach {what list} [list "" [dict keys $over] -readonly $ro -writeonly $wo \
                             -omitempty [expr {$omit eq "*" ? {} : $omit}] -keys [dict keys $keymap]] {
      foreach n $list {
        if {$n ni $names} {
          return -code error -errorcode {SJSON TYPE} \
            "record $rec has no field \"$n\"[expr {$what eq "" ? "" : " (in $what)"}]"
        }
      }
    }

    set fields {}
    set keys {}
    set ignored {}
    set out {}
    foreach f $schema {
      lassign $f name rtype
      set has [expr {[llength $f] == 3}]
      # a field of a record type has the record's fq name as its type
      switch -- $rtype {
        int     { set type int;    set subtpl {} }
        double  { set type double; set subtpl {} }
        bool    { set type bool;   set subtpl {} }
        string  { set type str;    set subtpl {} }
        list    { set type list;   set subtpl {} }
        dict    { set type dict;   set subtpl {} }
        obj     { set type auto;   set subtpl {} }
        default { set type $rtype; set subtpl {} }
      }
      set mode both
      if {[dict exists $over $name]} {
        if {[dict get $over $name] eq "-"} {
          set mode skip
        } else {
          lassign [SpecOf [dict get $over $name]] type subtpl
        }
      }
      if {$name in $ro} {
        if {$mode ne "both"} {
          return -code error -errorcode {SJSON TYPE} "field \"$name\" of record $rec is ignored and -readonly"
        }
        set mode ro
      }
      if {$name in $wo} {
        if {$mode ne "both"} {
          return -code error -errorcode {SJSON TYPE} \
            "field \"$name\" of record $rec is [expr {$mode eq "ro" ? "-readonly" : "ignored"}] and -writeonly"
        }
        set mode wo
      }
      if {$mode in {ro skip} && !$has} {
        return -code error -errorcode {SJSON TYPE} \
          "field \"$name\" of record $rec is not decoded and has no default"
      }
      set key [expr {[dict exists $keymap $name] ? [dict get $keymap $name] : $name}]
      if {$mode ne "skip"} {
        if {$key in $out} {
          return -code error -errorcode {SJSON TYPE} "key \"$key\" of record $rec is used twice"
        }
        lappend out $key
      }
      if {$mode in {both wo}} {
        dict set keys $key $name
      } elseif {$mode eq "ro"} {
        lappend ignored $key
      }
      lappend fields [list $name $key $type $subtpl $has $mode [expr {$omit eq "*" || $name in $omit}]]
    }
    set spec [dict create rec $rec ns [dict get $def ns] fields $fields names $names \
      keys $keys ignored $ignored extra [dict get $opts -extra]]
    dict set Records $fq [list $from $spec]
    return $spec
  }

  # Decode: turn the values the template gives a record into records
  proc Decode {value type tpl} {
    switch -- $type {
      dict {
        if {$tpl eq "" || [llength $value] % 2 != 0} {
          return $value
        }
        set r {}
        dict for {k v} $value {
          if {[dict exists $tpl $k]} {
            set v [Decode $v {*}[SpecOf [dict get $tpl $k]]]
          }
          dict set r $k $v
        }
        return $r
      }
      list {
        lassign [SpecOf $tpl] t subtpl
        if {$t in {"" auto}} {
          return $value
        }
        set t [Resolve $t]
        return [lmap v $value {Decode $v $t $subtpl}]
      }
      vec {
        return [DecodeVec $value $tpl]
      }
      "" - auto - int - integer - long - double - float - number - numeric -
      bool - boolean - str - string - booleanString - null - json - raw {
        return $value
      }
      default {
        return [DecodeNamed $value [Named $type]]
      }
    }
  }

  # ---- vectors of tjit (::tjit::data::vec)
  #
  # {vec TYPE ?option value ...?}, TYPE an element type of vec:
  #   (none)              an array of numbers
  #   -fields {f ...}     one object, field f of each element; - leaves an
  #                       element out (decode: -fill)
  #   -stride N           an array of N-element arrays, or with -fields
  #                       (N of them) an array of objects
  #   -as base64          a string, the elements' bytes (int8/uint8 only)
  #   -fill value         decode: the elements of - fields (default 0)

  # The options of a vec template, checked: a dict type fields stride as fill
  proc VecSpec {tpl} {
    variable VecSpecs
    variable VecTypes
    if {[dict exists $VecSpecs $tpl]} {
      return [dict get $VecSpecs $tpl]
    }
    set rest [lassign $tpl type]
    if {$type ni $VecTypes} {
      return -code error -errorcode {SJSON TYPE} \
        "unknown vector element type \"$type\", expected one of: [join $VecTypes {, }]"
    }
    if {[llength $rest] % 2 != 0} {
      return -code error -errorcode {SJSON TYPE} "invalid template \"vec $tpl\""
    }
    set s [dict create type $type fields {} stride 0 as array fill 0]
    foreach {k v} $rest {
      switch -- $k {
        -fields {
          set seen {}
          foreach f $v {
            if {$f ne "-" && $f in $seen} {
              return -code error -errorcode {SJSON TYPE} "field \"$f\" twice in -fields"
            }
            lappend seen $f
          }
          if {![llength $v]} {
            return -code error -errorcode {SJSON TYPE} "-fields needs at least one field"
          }
          dict set s fields $v
        }
        -stride {
          if {![string is integer -strict $v] || $v < 1} {
            return -code error -errorcode {SJSON TYPE} "invalid -stride \"$v\", expected a positive integer"
          }
          dict set s stride $v
        }
        -as {
          if {$v ni {array base64}} {
            return -code error -errorcode {SJSON TYPE} "invalid -as \"$v\", expected array or base64"
          }
          dict set s as $v
        }
        -fill {
          if {![string is double -strict $v]} {
            return -code error -errorcode {SJSON TYPE} "invalid -fill \"$v\", expected a number"
          }
          dict set s fill $v
        }
        default {
          return -code error -errorcode {SJSON TYPE} \
            "unknown option \"$k\", expected -fields, -stride, -as or -fill"
        }
      }
    }
    set nf [llength [dict get $s fields]]
    if {$nf && [dict get $s stride] && $nf != [dict get $s stride]} {
      return -code error -errorcode {SJSON TYPE} "-stride [dict get $s stride] with $nf -fields"
    }
    if {[dict get $s as] eq "base64" && ($type ni {int8 uint8 byte} || $nf || [dict get $s stride])} {
      return -code error -errorcode {SJSON TYPE} \
        "-as base64 is for int8 or uint8 vectors, without -fields or -stride"
    }
    dict set VecSpecs $tpl $s
    return $s
  }

  # Error unless the vec command of tjit is there
  proc NeedVec {} {
    if {![llength [info commands ::tjit::data::vec]]} {
      return -code error -level 2 -errorcode {SJSON TYPE} "the vec type needs tjit (::tjit::data::vec)"
    }
  }

  # value as a vector of type (vec from: a list of numbers or a vector)
  proc VecFrom {type value} {
    try {
      return [::tjit::data::vec from $type $value]
    } on error {msg} {
      return -code error -errorcode {SJSON VALUE} $msg
    }
  }

  # The elements of a vector as JSON numbers, separated by commas
  proc VecJson {v} {
    set s [join $v ,]
    # numbers have no i or n, Inf and NaN do
    if {[regexp {[iInN]} $s]} {
      return -code error -level 2 -errorcode {SJSON VALUE} "a vector element (Inf) cannot be represented in JSON"
    }
    return $s
  }

  proc EncodeVec {value tpl} {
    NeedVec
    set s [VecSpec $tpl]
    set v [VecFrom [dict get $s type] $value]
    if {[dict get $s as] eq "base64"} {
      return [json::write string [binary encode base64 [::tjit::data::vec bytes $v]]]
    }
    set fields [dict get $s fields]
    set stride [dict get $s stride]
    set n [llength $v]
    if {!$stride} {
      if {![llength $fields]} {
        return "\[[VecJson $v]\]"
      }
      if {$n != [llength $fields]} {
        return -code error -errorcode {SJSON VALUE} \
          "expected a vector of [llength $fields] elements, got $n"
      }
      return [VecObject $v 0 $fields]
    }
    if {$n % $stride != 0} {
      return -code error -errorcode {SJSON VALUE} \
        "expected a vector of a multiple of $stride elements, got $n"
    }
    set items {}
    for {set i 0} {$i < $n} {incr i $stride} {
      if {[llength $fields]} {
        lappend items [VecObject $v $i $fields]
      } else {
        lappend items "\[[VecJson [lrange $v $i [expr {$i + $stride - 1}]]]\]"
      }
    }
    return [json::write array {*}$items]
  }

  # The object of the elements of v from off, one per field
  proc VecObject {v off fields} {
    set pairs {}
    set i $off
    foreach f $fields {
      if {$f ne "-"} {
        lappend pairs $f [VecJson [list [lindex $v $i]]]
      }
      incr i
    }
    return [json::write object {*}$pairs]
  }

  proc DecodeVec {value tpl} {
    NeedVec
    set s [VecSpec $tpl]
    set type [dict get $s type]
    if {[dict get $s as] eq "base64"} {
      if {[catch {binary decode base64 -strict $value} bytes]} {
        return -code error -errorcode {SJSON VALUE} "expected base64, got \"$value\""
      }
      return [::tjit::data::vec frombytes $type $bytes]
    }
    set fields [dict get $s fields]
    set stride [dict get $s stride]
    if {!$stride} {
      if {![llength $fields]} {
        return [VecFrom $type $value]
      }
      return [VecFrom $type [VecRow $value $fields [dict get $s fill]]]
    }
    set flat {}
    foreach item $value {
      if {[llength $fields]} {
        lappend flat {*}[VecRow $item $fields [dict get $s fill]]
      } elseif {[llength $item] != $stride} {
        return -code error -errorcode {SJSON VALUE} "expected arrays of $stride elements, got \"$item\""
      } else {
        lappend flat {*}$item
      }
    }
    return [VecFrom $type $flat]
  }

  # The elements of an object of the fields; fill for those that are -
  proc VecRow {obj fields fill} {
    if {[llength $obj] % 2 != 0} {
      return -code error -level 2 -errorcode {SJSON VALUE} "expected an object of fields [list $fields], got \"$obj\""
    }
    foreach k [dict keys $obj] {
      if {$k eq "-" || $k ni $fields} {
        return -code error -level 2 -errorcode {SJSON VALUE} "vector has no field \"$k\""
      }
    }
    set row {}
    foreach f $fields {
      if {$f eq "-"} {
        lappend row $fill
      } elseif {![dict exists $obj $f] || [dict get $obj $f] eq "null"} {
        return -code error -level 2 -errorcode {SJSON VALUE} "vector: missing field \"$f\""
      } else {
        lappend row [dict get $obj $f]
      }
    }
    return $row
  }

  # Normalize -type/-tpl: a template like {dict {...}} or {list ...} given
  # as -tpl of a value without -type
  proc Spec {type tpl} {
    if {$type eq "" && $tpl ne ""} {
      return [SpecOf $tpl]
    }
    list $type $tpl
  }

  # Type spec of a template entry -> {type subtpl}
  proc SpecOf {spec} {
    set n [llength $spec]
    if {$n == 0} {
      return {auto {}}
    }
    if {$n == 1} {
      return [list [lindex $spec 0] {}]
    }
    if {$n == 2 && [lindex $spec 0] in {dict list}} {
      return $spec
    }
    if {[IsVecTpl $spec]} {
      set tpl [lrange $spec 1 end]
      VecSpec $tpl
      return [list vec $tpl]
    }
    if {$n % 2 == 0} {
      # a dict template: {key type key type ...}
      return [list dict $spec]
    }
    return -code error -errorcode {SJSON TYPE} "invalid template \"$spec\""
  }

  # Is a template entry {vec TYPE ?-option value ...?}? (else a dict
  # template with a key vec)
  proc IsVecTpl {spec} {
    variable VecTypes
    if {[lindex $spec 0] ne "vec" || [lindex $spec 1] ni $VecTypes || [llength $spec] % 2 != 0} {
      return 0
    }
    foreach {k -} [lrange $spec 2 end] {
      if {![string match -* $k]} {
        return 0
      }
    }
    return 1
  }

  # Deterministic inference from the string value
  proc Infer {value} {
    variable NumberRe
    if {$value eq "null"} {
      return null
    }
    if {$value eq "true" || $value eq "false"} {
      return $value
    }
    if {$value eq {[]}} {
      return [json::write array]
    }
    if {[regexp $NumberRe $value]} {
      return $value
    }
    return [json::write string $value]
  }

  proc Integer {value} {
    if {[regexp {^\s*([-+]?)0*([0-9]+)\s*$} $value -> sign digits]} {
      # decimal, also with leading zeros (never octal)
      return [expr {$sign eq "-" && $digits ne "0" ? "-$digits" : $digits}]
    }
    if {[string is entier -strict $value]} {
      return [expr {entier($value)}]
    }
    return -code error -errorcode {SJSON VALUE} "expected an integer, got \"$value\""
  }

  proc Number {value} {
    variable NumberRe
    if {[regexp $NumberRe $value]} {
      return $value
    }
    if {[regexp {^\s*[-+]?0*[0-9]+\s*$} $value]} {
      return [Integer $value]
    }
    if {[string is double -strict $value]} {
      if {[catch {expr {double($value)}} d] || $d != $d || [string match -nocase *inf* $d]} {
        return -code error -errorcode {SJSON VALUE} "number \"$value\" cannot be represented in JSON"
      }
      return $d
    }
    return -code error -errorcode {SJSON VALUE} "expected a number, got \"$value\""
  }
}
