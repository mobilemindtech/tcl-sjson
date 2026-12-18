# common.tcl -- setup of the tests that use tjit (record.test, vec.test):
# sjson, tjit, the tjit constraint and helpers. tjit comes from auto_path,
# or from the directory of the environment variable TJIT_LIB
# (make test TJIT_LIB=../tjit/lib); without it, or without `NAME schema`
# and `tjit::data::recordname`,
# the tests are skipped.
package require tcltest

namespace import ::tcltest::*

source [file join [file dirname [file dirname [file normalize [info script]]]] sjson.tcl]

if {[info exists env(TJIT_LIB)] && $env(TJIT_LIB) ne ""} {
    # the packages on auto_path are known already (package require json):
    # this index replaces the one of an installed tjit
    set dir [file normalize $env(TJIT_LIB)]
    source [file join $dir pkgIndex.tcl]
    unset dir
}
testConstraint tjit [expr {
    ![catch {package require tjit}] &&
    [llength [info commands ::tjit::data::vec]] &&
    [llength [info commands ::tjit::data::recordname]] &&
    ![catch {::tjit::data::record ::SchemaProbe {x:int}; ::SchemaProbe schema}]
}]

testConstraint noVec [expr {![llength [info commands ::tjit::data::vec]]}]

proc compact {script} {
    set old [json::write indented]
    json::write indented false
    try {
        uplevel 1 $script
    } finally {
        json::write indented $old
    }
}

# the error code and message of a script
proc err {script} {
    catch {uplevel 1 $script} msg opts
    list [dict get $opts -errorcode] $msg
}
