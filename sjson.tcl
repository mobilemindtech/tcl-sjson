package provide sjson 1.0

package require json
package require json::write

namespace eval ::sjson {

  namespace export encode encode-dict encode-list encode-value decode

  # JSON number syntax (no leading zeros, hex, spaces or Inf/NaN)
  variable NumberRe {^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$}

  # Encode a Tcl value as JSON
  #
  # <code>
  # ::sjson::encode dict {id 1 name ana} -tpl {id int name str}
  # ::sjson::encode list {1 2 3} -tpl int
  # ::sjson::encode value 10 -type str
  # </code>
  #
  # @param cmd   dict, list or value
  # @param value the value
  # @param args  -tpl template, -type type, -indent bool
  # @return JSON text
  proc encode {cmd value args} {
    switch -- $cmd {
      dict  { encode-dict $value {*}$args }
      list  { encode-list $value {*}$args }
      value { encode-value $value {*}$args }
      default {
        return -code error -errorcode {SJSON ARGS} \
          "invalid command \"$cmd\", use <dict|list|value>"
      }
    }
  }

  # Encode a value. Without -type the type is inferred from the value.
  proc encode-value {value args} {
    WithIndent $args {
      lassign [Opts $args] type tpl
      tcl2json $value -type $type -tpl $tpl
    }
  }

  # Encode a dict as a JSON object
  proc encode-dict {value args} {
    WithIndent $args {
      lassign [Opts $args] type tpl
      tcl2json $value -type dict -tpl $tpl
    }
  }

  # Encode a list as a JSON array. -tpl is the type of the elements.
  proc encode-list {value args} {
    WithIndent $args {
      lassign [Opts $args] type tpl
      tcl2json $value -type list -tpl $tpl
    }
  }

  # Decode JSON text: objects become dicts, arrays become lists. JSON null,
  # true and false become the strings null, true and false.
  proc decode {value} {
    json2dict $value
  }

  proc json2dict {text} {
    return [json::json2dict $text]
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

  # Encode a value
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
  #
  # A type in a template is a type name, or {dict tpl} / {list elemtype}
  # for nested values. A template that is a dict (key type ...) also means
  # a dict.
  proc tcl2json {value args} {
    lassign [Opts $args] type tpl
    lassign [Spec $type $tpl] type tpl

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
          lassign [SpecOf $spec] t subtpl
          lappend pairs $k [tcl2json $v -type $t -tpl $subtpl]
        }
        return [json::write object {*}$pairs]
      }
      list {
        lassign [SpecOf $tpl] t subtpl
        return [json::write array {*}[lmap v $value {tcl2json $v -type $t -tpl $subtpl}]]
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
        return -code error -errorcode {SJSON TYPE} "unknown type \"$type\""
      }
    }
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
