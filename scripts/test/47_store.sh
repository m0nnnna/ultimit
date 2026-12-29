# STORE's progress in the bottom bar's pill (shell/StoreJobs.qml, components/Pill.qml): the real STORE
# process and the real pill, with shell/apps/store/fixtures/feed-flatpak in flatpak's place. The test
# writes each line "flatpak" prints, so nothing depends on timing, nothing is installed and nothing is
# downloaded. The app ids do not exist on Flathub either. store_pill needs ULTIMIT_BAR=dock.

st_shell() { qs -p "$ROOT/shell" ipc call "$@" 2>/dev/null; }
st_store() { qs -p "$ROOT/shell/store-shell.qml" ipc call store "$@" 2>/dev/null; }
# True only when qs itself says that no STORE runs. It says so on stdout, maybe with a list of dead instances
# after it. Anything else (open, closed, an error, nothing at all) is not proof, so the scenarios skip.
st_absent() { case "$(st_store state)" in "No running instances for "*) return 0 ;; *) return 1 ;; esac; }
st_feed() { printf '%s\n' "$1" >&9; }

# st_get CMD... -- PYEXPR: evaluate PYEXPR on the JSON that CMD prints, as d
st_get() {
	local cmd=()
	while [ "$1" != -- ]; do cmd+=("$1"); shift; done
	"${cmd[@]}" | python3 -c 'import json,sys
try: d = json.load(sys.stdin); print(eval(sys.argv[1]))
except Exception as e: print("error:", e)' "$2"
}
st_job() { st_get st_shell storejobs status -- "$1"; }
st_pill() { st_get st_shell bar state -- "$1"; }
st_soon() { # GETTER PYEXPR MSG [TIMEOUT_S]
	local i
	for i in $(seq $((${4:-6} * 5))); do [ "$($1 "$2")" = True ] && return 0; sleep 0.2; done
	fail "$3 [$(st_shell storejobs status) $(st_pill "d['pill']")]"; return 1
}

st_start() { # start STORE on the fake flatpak; sets STORE_PID
	STORE_DIR="$RUNDIR/store"
	rm -rf "$STORE_DIR"; mkdir -p "$STORE_DIR/bin" "$STORE_DIR/cache"
	install -m755 "$ROOT/shell/apps/store/fixtures/feed-flatpak" "$STORE_DIR/bin/flatpak"
	[ "$(PATH="$STORE_DIR/bin:$PATH"; command -v flatpak)" = "$STORE_DIR/bin/flatpak" ] || { fail "the fake flatpak is not first in PATH"; return 1; }
	mkfifo "$STORE_DIR/feed"
	exec 9<>"$STORE_DIR/feed"
	spawn_app wl env PATH="$STORE_DIR/bin:$PATH" QT_QPA_PLATFORM=wayland STORE_FAKE_DIR="$STORE_DIR" STORE_CACHE="$STORE_DIR/cache" \
		STORE_APPSTREAM="$ROOT/shell/apps/store/fixtures/appstream.xml" STORE_ICONS="$ROOT/shell/apps/store/fixtures/icons" \
		qs -p "$ROOT/shell/store-shell.qml" 9>&-
	STORE_PID=$(tail -n1 "$RUNDIR/pids")
	local i
	for i in $(seq 50); do [ "$(st_store state)" = closed ] && return 0; sleep 0.2; done
	fail "STORE did not start"; return 1
}
st_stop() { exec 9>&-; kill -TERM -- "-$STORE_PID" 2>/dev/null; }

scenario_store_pill() {
	have qs || skip "qs missing"
	[ "${ULTIMIT_BAR:-}" = dock ] || skip "not the one-bar layout (ULTIMIT_BAR=dock)"
	st_absent || skip "a STORE from this checkout may already be running [$(st_store state | head -n1)]"
	local media timer
	st_shell timer stop
	assert_eq "$(st_job "d['busy']")" False "no job at first"
	assert_eq "$(st_pill "'store' in d['pill']['views']")" False "the pill has no store view while idle"
	snap before
	st_start || { st_stop; return; }

	# no percentage yet
	st_store install org.ultimit.test.One
	st_soon st_pill "d['pill']['mode'] == 'store' and d['pill']['store'] == '···'" "a new job shows, without a percentage"
	assert_eq "$(st_job "(d['name'], d['pct'])")" "('org.ultimit.test.One', -1)" "job as reported"
	assert_eq "$(grep -c '^install .*org.ultimit.test.One$' "$STORE_DIR/calls")" 1 "the fake flatpak runs the install"
	sleep 0.6; snap indeterminate

	# percentages, with \r and no newline, as flatpak does it; a new step starts over
	st_feed '\rInstalling 1/2… 45%'
	st_soon st_pill "d['pill']['store'] == '45%'" "45% in the pill"
	assert_eq "$(st_job "d['msg']")" "Installing 1 of 2…" "step 1"
	sleep 0.6; snap percent
	st_feed '\nInstalling 2/2…'
	st_soon st_job "d['msg'] == 'Installing 2 of 2…' and d['pct'] == -1" "step 2 starts without a percentage"
	st_feed ' 1'; st_feed '00%'
	st_soon st_pill "d['pill']['store'] == '100%'" "a number cut in two is read whole"

	# the window is closed: STORE goes on, and so does the pill
	st_store closeWindow; sleep 1.2
	assert_eq "$(st_job "d['busy']")" True "still installing with the window closed"

	# the timer runs beside it, and covers it only when it rings
	assert_eq "$(st_shell timer start 5)" ok "timer starts"
	media=$(st_pill "'media' in d['pill']['views']")
	if [ "$media" = True ]; then note "something is playing: it keeps the pill after the first seconds"
	else
		sleep 0.6; snap timer
		assert_eq "$(st_pill "d['pill']['mode']")" store "the store view stays beside a running timer"
		timer=$(st_shell timer status)
		case $timer in running*) ;; *) fail "timer: [$timer]" ;; esac
		st_shell timer start 0.02
		st_soon st_pill "d['pill']['mode'] == 'ring'" "the ringing timer covers it" 8
		st_shell timer stop
		st_soon st_pill "d['pill']['mode'] == 'store'" "and gives it back" 12   # (its notification may show first)
		# the volume (only reads it)
		st_shell osd volume
		if have wpctl && wpctl get-volume @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; then
			st_soon st_pill "d['pill']['mode'] == 'osd'" "the volume covers it" 1
			st_soon st_pill "d['pill']['mode'] == 'store'" "and gives it back"
		else note "no audio sink: volume not checked"; fi
		# a notification
		if [ "$(st_pill "'news' in d['pill']['views']")" = True ]; then
			st_shell notifs dnd false >/dev/null
			st_shell notifs inject Mailer "Build finished" "All checks passed" >/dev/null
			st_soon st_pill "d['pill']['mode'] == 'news'" "a notification shows for a moment" 3
			st_soon st_pill "d['pill']['mode'] == 'store'" "then the store again" 12
			st_shell notifs clear >/dev/null
		else note "ticker is off: notifications not checked"; fi
	fi
	st_shell timer stop
	st_shell flyout open pill; sleep 0.8; snap panel; st_shell flyout close

	# a second job waits, then follows; the end clears it and STORE exits by itself
	st_store install org.ultimit.test.Two   # (opens the window)
	st_soon st_job "d['waiting'] == 1" "one waiting"
	st_store closeWindow
	st_feed 'exit 0'
	st_soon st_job "d['busy'] and d['name'] == 'org.ultimit.test.Two' and d['pct'] == -1 and d['waiting'] == 0" "the next job follows"
	st_feed 'exit 1'   # a failure clears it like a success
	st_soon st_job "not d['busy']" "cleared at the end"
	st_soon st_pill "'store' not in d['pill']['views'] and d['pill']['mode'] != 'store'" "the pill is back to what it was"
	for _ in $(seq 25); do kill -0 "$STORE_PID" 2>/dev/null || break; sleep 0.2; done
	kill -0 "$STORE_PID" 2>/dev/null && fail "STORE is still running with no window and no job"
	st_stop
	snap after
}

# STORE dies in the middle of a job: nothing may stay behind. In both layouts (only the pill is the dock's).
scenario_store_crash() {
	have qs || skip "qs missing"
	st_absent || skip "a STORE from this checkout may already be running [$(st_store state | head -n1)]"
	local round
	for round in 1 2; do   # the second one: the socket still takes a new STORE
		st_start || { st_stop; return; }
		st_store install org.ultimit.test.Crash
		st_feed '\rInstalling 1/1… 30%'
		st_soon st_job "d['pct'] == 30" "round $round: 30%"
		[ "$(bar_layout)" = split ] && assert_json "$(up ultimit-rail) and $(up ultimit-topbar) and not layer('ultimit-dock')" "the split layout is as it was"
		kill -KILL "$STORE_PID"
		st_soon st_job "not d['busy'] and d['name'] == ''" "round $round: cleared when STORE is killed" 3
		if [ "$(bar_layout)" = dock ]; then st_soon st_pill "'store' not in d['pill']['views']" "round $round: gone from the pill" 3; fi
		st_stop
		sleep 0.5
	done
	snap
}
