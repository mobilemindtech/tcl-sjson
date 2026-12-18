package provide sjson 1.0

package require json
package require json::write

namespace eval ::sjson {

  namespace export encode encode-dict encode-list encode-value encode-record decode

  # JSON number syntax (no leading zeros, hex, spaces or Inf/NaN)
  variable NumberRe {^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$}

  # Namespace of the caller of the current command, where the names of
  # records in templates are looked up (as command names are)
  variable Ns ::

  # Templates derived from records: fq name -> {schema fields}, fields a
  # list of {name type subtpl hasDefault}
  variable Records {}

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
        Encode $value [Record $tpl] {}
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
        return [EncodeRecord $value [Record $type]]
      }
    }
  }

  # A record as a JSON object: its fields in the order declared, each with
  # its type. The value may be a record or a dict of exactly its fields.
  proc EncodeRecord {value fq} {
    set fields [RecordFields $fq]
    CheckRecordKeys $value $fq $fields
    set pairs {}
    foreach f $fields {
      lassign $f name type subtpl
      if {![dict exists $value $name]} {
        return -code error -errorcode {SJSON VALUE} "record $fq: missing field \"$name\""
      }
      lappend pairs $name [Encode [dict get $value $name] $type $subtpl]
    }
    return [json::write object {*}$pairs]
  }

  # Error unless value is a dict whose keys are all fields of record fq
  proc CheckRecordKeys {value fq fields} {
    if {[llength $value] % 2 != 0} {
      return -code error -level 2 -errorcode {SJSON VALUE} \
        "expected a record $fq (a dict of its fields), got \"$value\""
    }
    set names [lmap f $fields {lindex $f 0}]
    foreach k [dict keys $value] {
      if {$k ni $names} {
        return -code error -level 2 -errorcode {SJSON VALUE} "record $fq has no field \"$k\""
      }
    }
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
      "" - auto - int - integer - long - double - float - number - numeric -
      bool - boolean - str - string - booleanString - null - json - raw {
        return $value
      }
      default {
        return [DecodeRecord $value [Record $type]]
      }
    }
  }

  # A JSON object as a record of fq. A field that is missing, or null when
  # its type can't hold the string "null" (int, double, bool, a record),
  # takes its default.
  proc DecodeRecord {value fq} {
    set fields [RecordFields $fq]
    CheckRecordKeys $value $fq $fields
    set pairs {}
    foreach f $fields {
      lassign $f name type subtpl has
      if {[dict exists $value $name]} {
        set v [dict get $value $name]
        if {!($v eq "null" && $type ni {str list dict auto})} {
          lappend pairs $name [Decode $v $type $subtpl]
          continue
        }
      }
      if {!$has} {
        return -code error -errorcode {SJSON VALUE} "record $fq: missing field \"$name\""
      }
    }
    try {
      return [$fq new {*}$pairs]
    } on error {msg} {
      return -code error -errorcode {SJSON VALUE} "record $fq: $msg"
    }
  }

  # The record a type name means, as a fully qualified name; an error if
  # it is none
  proc Record {name} {
    set fq [Resolve $name]
    if {![string match ::* $fq]} {
      return -code error -errorcode {SJSON TYPE} "unknown type \"$name\""
    }
    return $fq
  }

  # A type name: the record it means (fully qualified), or the name as it
  # is. Built-in types come first; records are looked up as command names
  # are, in the namespace of the caller and then the global one.
  proc Resolve {name} {
    variable Ns
    if {$name in {
      "" auto dict list int integer long double float number numeric
      bool boolean str string booleanString null json raw
    } || ![llength [info commands ::tjit::rec::Resolve]]} {
      return $name
    }
    set fq [::tjit::rec::Resolve $name $Ns]
    if {$fq eq ""} {
      return $name
    }
    return $fq
  }

  # Is fq (fully qualified) the name of a record?
  proc IsRecord {fq} {
    expr {[llength [info commands ::tjit::rec::Resolve]] && [::tjit::rec::Resolve $fq ::] eq $fq}
  }

  # The fields of record fq for encode/decode: {name type subtpl hasDefault}
  # from its schema, kept until the record is defined again
  proc RecordFields {fq} {
    variable Records
    if {![IsRecord $fq]} {
      return -code error -errorcode {SJSON TYPE} "unknown type \"$fq\""
    }
    set schema [$fq schema]
    if {[dict exists $Records $fq] && [lindex [dict get $Records $fq] 0] eq $schema} {
      return [lindex [dict get $Records $fq] 1]
    }
    # a field of a record type has the record's fq name as its type
    set fields {}
    foreach f $schema {
      lassign $f name rtype
      switch -- $rtype {
        int     { set t int;    set sub {} }
        double  { set t double; set sub {} }
        bool    { set t bool;   set sub {} }
        string  { set t str;    set sub {} }
        list    { set t list;   set sub {} }
        dict    { set t dict;   set sub {} }
        obj     { set t auto;   set sub {} }
        default { set t $rtype; set sub {} }
      }
      lappend fields [list $name $t $sub [expr {[llength $f] == 3}]]
    }
    dict set Records $fq [list $schema $fields]
    return $fields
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
    if {$n % 2 == 0} {
      # a dict template: {key type key type ...}
      return [list dict $spec]
    }
    return -code error -errorcode {SJSON TYPE} "invalid template \"$spec\""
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
