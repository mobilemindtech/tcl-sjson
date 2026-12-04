# Runs every *.test file in this directory, each in its own process, and
# exits with status 1 when a test fails or a test file exits with an error.
# Options are passed to tcltest, e.g. tclsh tests/all.tcl -file x.test
package require tcltest 2.5

::tcltest::configure -testdir [file dirname [file normalize [info script]]]

# files created by the tests go to a temporary directory (not the sources)
set fd [file tempfile tmpdir]
close $fd
file delete $tmpdir
file mkdir $tmpdir
::tcltest::configure -tmpdir $tmpdir

::tcltest::configure {*}$::argv

# capture the summary: runAllTests does not expose the files that errored
set fd [file tempfile summary]
close $fd
::tcltest::configure -outfile $summary

::tcltest::runAllTests

::tcltest::configure -outfile stdout
set fd [open $summary r]
set output [read $fd]
close $fd
file delete $summary
file delete -force $tmpdir
puts -nonewline $output

exit [regexp -line {^(Test file error|Files with failing tests)|Failed\t[1-9]} $output]
