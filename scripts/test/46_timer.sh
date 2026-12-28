# The timer (shell/Countdown.qml) over IPC, and the launcher's "timer 10".
tm() { qs -p "$ROOT/shell" ipc call timer "$@" 2>/dev/null; }

scenario_timer() {
	have qs || skip "qs missing"
	tm stop
	assert_eq "$(tm status)" off "no timer at first"
	assert_eq "$(tm start 0)" "error: 0 to 1440 minutes" "zero minutes is refused"
	assert_eq "$(tm start 90)" ok "start 90 minutes"
	case "$(tm status)" in "running 1:30:00"|"running 1:29:5"?) ;; *) fail "90 minutes show as [$(tm status)]" ;; esac
	assert_eq "$(tm pause)" paused "pause"
	local a; a=$(tm status); sleep 2
	assert_eq "$(tm status)" "$a" "a paused timer stands still"
	assert_eq "$(tm add 10)" ok "add 10 minutes while paused"
	case "$(tm status)" in "paused 1:40:00"|"paused 1:39:5"?) ;; *) fail "after +10 it shows [$(tm status)]" ;; esac
	assert_eq "$(tm pause)" running "resume"
	assert_eq "$(tm start 0.03)" ok "a new one replaces it"
	sleep 4
	assert_eq "$(tm status)" ringing "rings when it runs out"
	snap ringing
	tm stop
	assert_eq "$(tm status)" off "stopped"
}

scenario_timer_launcher() {
	have qs || skip "qs missing"
	have wtype || skip "wtype missing"
	tm stop
	qs -p "$ROOT/shell" ipc call launcher open >/dev/null 2>&1; sleep 1.5
	keys "timer 1h 5m"; sleep 1
	snap typed
	wtype -k Return; sleep 1
	case "$(tm status)" in "running 1:0"[45]:??) ;; *) fail "launcher timer: [$(tm status)]" ;; esac
	tm stop
	qs -p "$ROOT/shell" ipc call launcher close >/dev/null 2>&1
}
