####################################################
# !ctc is a grate game originally written by TALES 
# the original script didnt work with the latest version of eggdrop
# hence the recode.
# 
# equipped with debug for dev purposes.
# Commands:
#   !ctc          - start game (no args)
#   !code <code>  - guess 6 digits (0-6)
#   !hint         - request a hint (after enough Q/A)
#   !score        - show your score
#   !top          - show top 3
#
####################################################

# -------------------------
# CONFIG
# -------------------------
set tls_chan "#ubec"
set tls_sf(scorefile) "/home/user/eggdrop/scripts/ctcscores.txt"
set tls_ctc(expire) 77760000   ;# score expiry window (seconds)
set tls_stop 25                ;# max questions before reveal + reset

# Debug (off by default)
set tls_debug 0
set tls_debug_notice 0
set tls_debug_show_secret 0

# -------------------------
# STATE
# -------------------------
set tls_game "on"        ;# "on" = ready/idle, "off" = active game running
set tls_hint 0           ;# increments per Q/A; hint allowed at >= 10
set tls_stop_game 0
set tls_even 0
set tls_oneven 0
set tls_done 0
set tls_number ""        ;# secret 6 digits
set tls_answer_timer ""  ;# utimer id
set tls_ctc(nicks) ""    ;# nick list for scoreboard
# tls_ctcs(nick) = "score hints wrong lastused"

# -------------------------
# ENGLISH PHRASES
# -------------------------
set tls_frase1  "The game is already started!!"
set tls_frase2  "Ok the game begins. I have a 6 digit number in my system. ******"
set tls_frase3  "The 6 digit number uses digits 0 to 6. Good luck!!"
set tls_frase4  "You can now ask for a hint with: !hint"
set tls_frase5_1 "There is"
set tls_frase5_2 "in the combination."
set tls_frase6_1 "There are"
set tls_frase6_2 "EVEN numbers in the combination."
set tls_frase6_3 "ODD numbers in the combination."
set tls_frase7_1 "Nobody cracked the code in"
set tls_frase7_2 "questions. The code was:"
set tls_frase8_1 "Number"
set tls_frase8_2 "and number"
set tls_frase8_3 "the addition of these numbers is"
set tls_frase8_4 "the multiply of these numbers is"
set tls_frase9  "is a:"
set tls_frase10 "No hint yet, or a hint was already given."
set tls_frase11_1 "Congratulations"
set tls_frase11_2 "has cracked the code. The code was:"
set tls_frase12_1 "Wrong"
set tls_frase12_2 "that is not the code."
set tls_frase13 "Score"
set tls_frase15 "Wrong"
set tls_frase16 "The top 3"

# -------------------------
# BINDS
# -------------------------
bind pub - !ctc   tls:ctc
bind pub - !code  tls:code
bind pub - !hint  tls:hint
bind pub - !score tls:score
bind pub - !top   tls:top

# Optional debug toggle command (kept, but off by default)
bind pub - !ctcdebug tls:ctcdebug


# -------------------------
# HELPERS
# -------------------------
proc tls:dbg {nick msg {show_secret 0}} {
  global tls_debug tls_debug_notice tls_debug_show_secret tls_number
  if {!$tls_debug} { return }

  putlog "CTC DEBUG: $msg"

  if {$tls_debug_notice && $nick ne ""} {
    if {$show_secret && $tls_debug_show_secret} {
      putserv "NOTICE $nick :CTC DEBUG: $msg | secret=$tls_number"
    } else {
      putserv "NOTICE $nick :CTC DEBUG: $msg"
    }
  }
}

proc tls:cancel_answer_timer {} {
  global tls_answer_timer
  if {[info exists tls_answer_timer] && $tls_answer_timer ne ""} {
    catch { killutimer $tls_answer_timer }
    set tls_answer_timer ""
  }
}

proc tls:schedule_answer {delay} {
  global tls_answer_timer
  tls:cancel_answer_timer
  set tls_answer_timer [utimer $delay [list tls:answer]]
  return $tls_answer_timer
}

# read variable by name safely: tls_dig1..tls_dig6
proc tls:getvar {varName {default 0}} {
  if {[info exists ::$varName]} {
    return [set ::$varName]
  }
  return $default
}

proc tls:ensure_player {nick} {
  global tls_ctc tls_ctcs
  if {[info exists tls_ctcs($nick)]} { return }
  tls:update $nick 0 0 0
  lappend tls_ctc(nicks) $nick
}

proc tls:update {nick score hints wrong} {
  global tls_ctcs
  set tls_ctcs($nick) "$score $hints $wrong [unixtime]"
}

proc tls:save {} {
  global tls_ctc tls_ctcs tls_sf
  set tot [llength $tls_ctc(nicks)]
  set out [open $tls_sf(scorefile) w]
  puts $out $tot
  for {set l 0} {$l < $tot} {incr l} {
    set n [lindex $tls_ctc(nicks) $l]
    puts $out "$n $tls_ctcs($n)"
  }
  close $out
}

proc tls:load {} {
  global tls_ctc tls_ctcs tls_sf tls_ctc

  set tls_ctc(nicks) ""
  if {[info exists tls_ctcs]} { unset tls_ctcs }

  if {![file exists $tls_sf(scorefile)]} { return }

  set in [open $tls_sf(scorefile) r]
  set tot [gets $in]
  if {![string is integer -strict $tot]} {
    close $in
    return
  }

  for {set l 0} {$l < $tot} {incr l} {
    set line [gets $in]
    if {$line eq ""} { continue }

    set nick     [lindex $line 0]
    set score    [lindex $line 1]
    set hints    [lindex $line 2]
    set wrong    [lindex $line 3]
    set lastused [lindex $line 4]
    if {$lastused eq ""} { set lastused [unixtime] }

    if {[expr {[unixtime] - $lastused}] < $tls_ctc(expire)} {
      lappend tls_ctc(nicks) $nick
      tls:update $nick $score $hints $wrong
    }
  }
  close $in
}

proc tls:sort {} {
  global tls_ctc tls_ctcs
  set sortby 0 ;# score
  set tot [llength $tls_ctc(nicks)]
  if {$tot < 2} { return }

  # simple bubble sort (kept close to original)
  for {set i 0} {$i < $tot} {incr i} {
    for {set j [expr {$i+1}]} {$j < $tot} {incr j} {
      set ni [lindex $tls_ctc(nicks) $i]
      set nj [lindex $tls_ctc(nicks) $j]
      set si [lindex $tls_ctcs($ni) $sortby]
      set sj [lindex $tls_ctcs($nj) $sortby]
      if {$si < $sj} {
        set tmp [lindex $tls_ctc(nicks) $i]
        set tls_ctc(nicks) [lreplace $tls_ctc(nicks) $i $i $nj]
        set tls_ctc(nicks) [lreplace $tls_ctc(nicks) $j $j $tmp]
      }
    }
  }
}

# -------------------------
# GAME COMMANDS
# -------------------------
proc tls:ctc {nick uhost hand chan text} {
  global tls_chan tls_game tls_frase1 tls_frase2 tls_frase3
  global tls_dig1 tls_dig2 tls_dig3 tls_dig4 tls_dig5 tls_dig6 tls_number
  global tls_even tls_oneven tls_done tls_hint tls_stop_game

  tls:dbg $nick "tls:ctc nick=$nick uhost=$uhost hand=$hand chan=$chan text='$text'"

  if {![string equal -nocase $tls_chan $chan]} { return }

  if {[string trim $text] ne ""} {
    putserv "NOTICE $nick :Use !ctc (no args) to start. Use !code <xxxxxx> to guess."
    return 1
  }

  if {$tls_game eq "off"} {
    putserv "NOTICE $nick :$tls_frase1 $nick."
    return 1
  }

  # generate secret: 6 digits 0-6
  set tls_dig1 [rand 7]
  set tls_dig2 [rand 7]
  set tls_dig3 [rand 7]
  set tls_dig4 [rand 7]
  set tls_dig5 [rand 7]
  set tls_dig6 [rand 7]
  set tls_number "$tls_dig1$tls_dig2$tls_dig3$tls_dig4$tls_dig5$tls_dig6"

  putserv "PRIVMSG $chan :$tls_frase2"
  putserv "PRIVMSG $chan :$tls_frase3"
  putlog "rand number: $tls_number"

  # reset state
  set tls_even 0
  set tls_oneven 0
  set tls_done 0
  set tls_hint 0
  set tls_stop_game 0

  set tls_game "off"
  tls:schedule_answer 5
  return 1
}

proc tls:answer {} {
  global tls_game tls_chan tls_hint tls_stop tls_stop_game tls_number
  global tls_even tls_oneven tls_done
  global tls_dig1 tls_dig2 tls_dig3 tls_dig4 tls_dig5 tls_dig6
  global tls_frase4 tls_frase5_1 tls_frase5_2 tls_frase6_1 tls_frase6_2 tls_frase6_3
  global tls_frase7_1 tls_frase7_2
  global tls_frase8_1 tls_frase8_2 tls_frase8_3 tls_frase8_4

  if {$tls_game ne "off"} {
    tls:cancel_answer_timer
    return
  }

  # stop condition: reveal code + reset
  if {$tls_stop_game >= $tls_stop} {
    set tls_game "on"
    set tls_hint 0
    set tls_stop_game 0
    putserv "PRIVMSG $tls_chan :$tls_frase7_1 $tls_stop $tls_frase7_2 \00304$tls_number\003."
    tls:cancel_answer_timer
    return 1
  }

  incr tls_stop_game

  # schedule next cycle
  tls:schedule_answer 20

  if {$tls_hint == 10} {
    putserv "PRIVMSG $tls_chan :$tls_frase4"
    incr tls_hint
    return 1
  }

  # choose question type (0..7)
  set tls_answers [rand 8]
  set tls_rand [rand 7]

  # avoid repeating certain question types too much (original logic)
  if {$tls_even == 1   && $tls_answers == 1} { set tls_answers 3 }
  if {$tls_oneven == 1 && $tls_answers == 2} { set tls_answers 4 }
  if {$tls_done == 1   && $tls_answers == 7} { set tls_answers 5 }

  # Q0: does digit X exist in code?
  if {$tls_answers == 0} {
    if {$tls_dig1 == $tls_rand || $tls_dig2 == $tls_rand || $tls_dig3 == $tls_rand || $tls_dig4 == $tls_rand || $tls_dig5 == $tls_rand || $tls_dig6 == $tls_rand} {
      set tls_quest "a"
    } else {
      set tls_quest "no"
    }
    putserv "PRIVMSG $tls_chan :$tls_frase5_1 $tls_quest \00304$tls_rand\003 $tls_frase5_2"
    incr tls_hint
    return 1
  }

  # Q1: count even digits
  if {$tls_answers == 1} {
    set c 0
    foreach d [list $tls_dig1 $tls_dig2 $tls_dig3 $tls_dig4 $tls_dig5 $tls_dig6] {
      if {$d == 2 || $d == 4 || $d == 6} { incr c }
    }
    putserv "PRIVMSG $tls_chan :$tls_frase6_1 \00304$c\003 $tls_frase6_2"
    set tls_even 1
    incr tls_hint
    return 1
  }

  # Q2: count odd digits
  if {$tls_answers == 2} {
    set c 0
    foreach d [list $tls_dig1 $tls_dig2 $tls_dig3 $tls_dig4 $tls_dig5 $tls_dig6] {
      if {$d == 1 || $d == 3 || $d == 5} { incr c }
    }
    putserv "PRIVMSG $tls_chan :$tls_frase6_1 \00304$c\003 $tls_frase6_3"
    set tls_oneven 1
    incr tls_hint
    return 1
  }

  # helper to pick two distinct positions 1..6
  proc tls:pick2 {} {
    set a [expr {[rand 6] + 1}]
    set b [expr {[rand 6] + 1}]
    if {$a == $b} {
      if {$a == 6} { set b [expr {$a - 1}] } else { incr b }
    }
    return [list $a $b]
  }

  # Q3: sum of two positions
  if {$tls_answers == 3} {
    lassign [tls:pick2] p1 p2
    set v1 [tls:getvar "tls_dig$p1" 0]
    set v2 [tls:getvar "tls_dig$p2" 0]
    set ans [expr {$v1 + $v2}]
    putserv "PRIVMSG $tls_chan :$tls_frase8_1 \00304$p1\003 $tls_frase8_2 \00304$p2\003 $tls_frase8_3 \00304$ans\003."
    incr tls_hint
    return 1
  }

  # Q4: multiply of two positions
  if {$tls_answers == 4} {
    lassign [tls:pick2] p1 p2
    set v1 [tls:getvar "tls_dig$p1" 0]
    set v2 [tls:getvar "tls_dig$p2" 0]
    set ans [expr {$v1 * $v2}]
    putserv "PRIVMSG $tls_chan :$tls_frase8_1 \00304$p1\003 $tls_frase8_2 \00304$p2\003 $tls_frase8_4 \00304$ans\003."
    incr tls_hint
    return 1
  }

  # Q5: pos1 + pos2 + posX (X not 1 or 2)
  if {$tls_answers == 5} {
    set p [expr {[rand 6] + 1}]
    if {$p == 1 || $p == 2} { set p 3 }
    set v [tls:getvar "tls_dig$p" 0]
    set ans [expr {$tls_dig1 + $tls_dig2 + $v}]
    putserv "PRIVMSG $tls_chan :$tls_frase8_1 \003041\003 $tls_frase8_2 \003042\003 $tls_frase8_2 \00304$p\003 $tls_frase8_3 \00304$ans\003."
    incr tls_hint
    return 1
  }

  # Q6: pos2 + pos3 + posX (X not 1..3)
  if {$tls_answers == 6} {
    set p [expr {[rand 6] + 1}]
    if {$p == 1 || $p == 2 || $p == 3} { set p 4 }
    set v [tls:getvar "tls_dig$p" 0]
    set ans [expr {$tls_dig2 + $tls_dig3 + $v}]
    putserv "PRIVMSG $tls_chan :$tls_frase8_1 \003042\003 $tls_frase8_2 \003043\003 $tls_frase8_2 \00304$p\003 $tls_frase8_3 \00304$ans\003."
    incr tls_hint
    return 1
  }

  # Q7: sum of pos4+pos5+pos6
  if {$tls_answers == 7} {
    set ans [expr {$tls_dig4 + $tls_dig5 + $tls_dig6}]
    putserv "PRIVMSG $tls_chan :$tls_frase8_1 \003044\003 $tls_frase8_2 \003045\003 $tls_frase8_2 \003046\003 $tls_frase8_3 \00304$ans\003."
    set tls_done 1
    incr tls_hint
    return 1
  }
}

proc tls:code {nick uhost hand chan text} {
  global tls_chan tls_game tls_number
  global tls_frase11_1 tls_frase11_2 tls_frase12_1 tls_frase12_2
  global tls_ctcs

  tls:dbg $nick "tls:code nick=$nick uhost=$uhost hand=$hand chan=$chan text='$text'"

  if {![string equal -nocase $tls_chan $chan]} { return }

  if {$tls_game eq "on"} { return } ;# no active game

  tls:ensure_player $nick

  set guess [lindex $text 0]
  if {![regexp {^[0-6]{6}$} $guess]} {
    putserv "NOTICE $nick :Usage: !code <6 digits from 0-6> (example: !code 012345)"
    return 1
  }

  set score [lindex $tls_ctcs($nick) 0]
  set hints [lindex $tls_ctcs($nick) 1]
  set wrong [lindex $tls_ctcs($nick) 2]

  if {$guess eq $tls_number} {
    incr score
    tls:update $nick $score $hints $wrong
    putserv "PRIVMSG $tls_chan :$tls_frase11_1 $nick $tls_frase11_2 \00304$tls_number\003."
    set tls_game "on"
    set ::tls_hint 0
    set ::tls_stop_game 0
    tls:cancel_answer_timer
    tls:save
    return 1
  } else {
    incr wrong
    tls:update $nick $score $hints $wrong
    putserv "PRIVMSG $tls_chan :$tls_frase12_1 $nick $tls_frase12_2"
    tls:save
    return 1
  }
}

proc tls:hint {nick uhost hand chan text} {
  global tls_chan tls_game tls_hint
  global tls_frase8_1 tls_frase9 tls_frase10
  global tls_ctcs

  tls:dbg $nick "tls:hint nick=$nick uhost=$uhost hand=$hand chan=$chan text='$text'"

  if {![string equal -nocase $tls_chan $chan]} { return }

  if {$tls_game eq "on"} { return } ;# no active game

  tls:ensure_player $nick

  if {$tls_hint < 10} {
    putserv "PRIVMSG $tls_chan :$nick $tls_frase10"
    return 1
  }

  set score [lindex $tls_ctcs($nick) 0]
  set hints [lindex $tls_ctcs($nick) 1]
  set wrong [lindex $tls_ctcs($nick) 2]

  # choose random position 1..6 and reveal its value
  set p [expr {[rand 6] + 1}]
  set v [tls:getvar "tls_dig$p" 0]

  incr hints
  tls:update $nick $score $hints $wrong
  set tls_hint 0

  putserv "PRIVMSG $tls_chan :$tls_frase8_1 \00304$p\003 $tls_frase9 \00304$v\003."
  tls:save
  return 1
}

proc tls:score {nick uhost hand chan rest} {
  global tls_chan tls_ctcs tls_frase13 tls_frase15

  tls:dbg $nick "tls:score nick=$nick uhost=$uhost hand=$hand chan=$chan rest='$rest'"

  if {![string equal -nocase $tls_chan $chan]} { return }


  if {![info exists tls_ctcs($nick)]} {
    putserv "PRIVMSG $tls_chan :$nick $tls_frase13: 0 $tls_frase15: 0"
    return 1
  }

  set score [lindex $tls_ctcs($nick) 0]
  set wrong [lindex $tls_ctcs($nick) 2]
  putserv "PRIVMSG $tls_chan :$nick $tls_frase13: $score $tls_frase15: $wrong"
  return 1
}

proc tls:top {nick uhost hand chan rest} {
  global tls_chan tls_ctc tls_ctcs tls_frase16

  tls:dbg $nick "tls:top nick=$nick uhost=$uhost hand=$hand chan=$chan rest='$rest'"

  if {![string equal -nocase $tls_chan $chan]} { return }


  tls:sort
  putserv "PRIVMSG $tls_chan :\002    -=$tls_frase16=-\002"
  for {set i 0} {$i < 3} {incr i} {
    if {$i >= [llength $tls_ctc(nicks)]} { break }
    set place [expr {$i + 1}]
    set n [lindex $tls_ctc(nicks) $i]
    if {![info exists tls_ctcs($n)]} { continue }
    set score [lindex $tls_ctcs($n) 0]
    putserv "PRIVMSG $tls_chan :\002$place.\002 $n $score"
  }
  return 1
}

proc tls:ctcdebug {nick uhost hand chan text} {
  global tls_debug tls_debug_notice tls_debug_show_secret tls_chan
  if {![string equal -nocase $tls_chan $chan]} { return }

  set arg [string tolower [lindex $text 0]]
  if {$arg eq "on"}  { set tls_debug 1 }
  if {$arg eq "off"} { set tls_debug 0 }
  if {$arg eq "noticeon"}  { set tls_debug_notice 1 }
  if {$arg eq "noticeoff"} { set tls_debug_notice 0 }
  if {$arg eq "secreton"}  { set tls_debug_show_secret 1 }
  if {$arg eq "secretoff"} { set tls_debug_show_secret 0 }
  putserv "NOTICE $nick :CTC debug=$tls_debug notice=$tls_debug_notice secret_in_notice=$tls_debug_show_secret"
  return 1
}

# Load scoreboard
tls:load

putlog "CTC loaded (rewritten for debugging)"
