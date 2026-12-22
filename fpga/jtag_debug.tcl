# Test the JTAG debug port on the board through BSCANE2 (USER4), run the RAM
# BIST, then load and start programs over JTAG. Protocol: rtl/debug/README.md.
#   vivado -mode batch -source fpga/jtag_debug.tcl -tclargs <soc.bit | -> [<prog.hex> <seconds>] ...
# "-" keeps the bitstream that is already loaded. <seconds> is how long to leave
# a program running before the next one is loaded. Exits 1 on the first failure.
proc die {msg} { puts "JTAG FAIL: $msg"; exit 1 }
proc check {what got want} {
  if {$got != $want} { die [format "%s: got 0x%08x, expected 0x%08x" $what $got $want] }
}
# One 66-bit scan {addr, data, op}; returns {status data addr}
proc scan {op addr data} {
  set w [expr {(wide(0) + $addr) << 34 | $data << 2 | $op}]
  set r [scan_dr_hw_jtag 66 -tdi [format %017llx $w]]
  scan_fields "0x$r"
}
proc scan_fields {r} {
  return [list [expr {$r & 3}] [expr {($r >> 2) & 0xffffffff}] [expr {($r >> 34) & 0xffffffff}]]
}
proc finish {addr} {
  for {set i 0} {$i < 1000} {incr i} {
    runtest_hw_jtag -tck 8
    lassign [scan 0 0 0] st d a
    if {$st != 3} {
      if {$st != 0 || $a != $addr} { die [format "access 0x%08x: status %d, address 0x%08x" $addr $st $a] }
      return $d
    }
  }
  die [format "access 0x%08x: still busy" $addr]
}
proc rd {addr} { scan 1 $addr 0; finish $addr }
proc wr {addr data} { scan 2 $addr $data; finish $addr }

set CTRL 0x10003000; set STATUS 0x10003004; set BCTRL 0x10003008; set BSTAT 0x1000300C
proc hold {} {
  wr $::CTRL 3
  for {set i 0} {$i < 100} {incr i} { if {[rd $::STATUS] & 1} return }
  die "core not held"
}
proc bist {} {
  wr $::BCTRL 1
  for {set i 0} {$i < 1000} {incr i} {
    set s [rd $::BSTAT]
    if {!($s & 1)} { return $s }
    after 1
  }
  die "BIST did not finish"
}

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a100t*] 0]
if {$dev eq ""} { die "no XC7A100T on the cable" }
current_hw_device $dev
if {[lindex $argv 0] ne "-"} {
  set_property PROGRAM.FILE [lindex $argv 0] $dev
  program_hw_devices $dev
}
after 3000
close_hw_target
open_hw_target -jtag_mode 1
run_state_hw_jtag RESET
run_state_hw_jtag IDLE
scan_ir_hw_jtag 6 -tdi 23

# Core running: every kind of slave on the bus
check "accelerator ID" [rd 0x2000001C] 0x4154544E
check "SYSCTL ID" [rd 0x1000301C] 0x53595343
check "SYSCTL status" [rd $STATUS] 2
set t0 [rd 0x10002000]; set t1 [rd 0x10002000]
if {$t0 == $t1} { die "timer does not count" }
foreach v {0x5A5A 0xA5A5 0x0000} { wr 0x10001000 $v; check "GPIO out" [rd 0x10001000] $v }
expr {srand(7)}
set n 512
for {set i 0} {$i < $n} {incr i} { set m($i) [expr {wide(rand() * 4294967296.0)}]; wr [expr {0xC000 + 4 * $i}] $m($i) }
for {set i 0} {$i < $n} {incr i} { check "RAM word $i" [rd [expr {0xC000 + 4 * $i}]] $m($i) }
puts "JTAG PASS: IDs, timer, GPIO, $n random RAM words written and read back with the core running"

# BIST: ignored while the core runs, passes with the core held, clears the RAM
set s0 [rd $BSTAT]
wr $BCTRL 1
check "BIST status after an ignored start" [rd $BSTAT] $s0
for {set i 0} {$i < $n} {incr i 37} { check "RAM word $i after an ignored start" [rd [expr {0xC000 + 4 * $i}]] $m($i) }
hold
check "BIST status" [bist] 2
for {set a 0} {$a < 0x10000} {incr a 508} { check "RAM after BIST" [rd $a] 0 }
puts "BIST PASS: March C- over 64 KB, RAM left at zero"

# Load programs. BIST clears the RAM first, so only nonzero words are sent.
foreach {hex secs} [lrange $argv 1 end] {
  hold
  check "BIST status" [bist] 2
  set f [open $hex]; set words [split [string trim [read $f]] "\n"]; close $f
  set t [clock milliseconds]; set a 0; set sent {}
  foreach w $words {
    if {"0x$w" != 0} { wr $a 0x$w; lappend sent $a 0x$w }
    incr a 4
  }
  foreach {a w} $sent { check [format "verify 0x%04x" $a] [rd $a] $w }
  puts "LOAD PASS: [file tail $hex], [expr {[llength $sent] / 2}] words written and verified in [expr {[clock milliseconds] - $t}] ms"
  wr $CTRL 2
  after [expr {$secs * 1000}]
}
close_hw_target
exit 0
