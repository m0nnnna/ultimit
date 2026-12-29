# The one-bar layout (shell/components/Dock.qml). Run with ULTIMIT_BAR=dock; skipped in the rail layout.

# The bar's window must outlive a fullscreen window: Quickshell crashed when it was mapped again as one closed.
scenario_dock_fullscreen() {
	have foot || skip "foot missing"
	have qs || skip "qs missing"
	[ "${ULTIMIT_BAR:-}" = dock ] || skip "not the one-bar layout (ULTIMIT_BAR=dock)"
	local bar="(layer('ultimit-dock') or {}).get('mapped')" i
	assert_soon "$bar" "bar shown" 15 || return
	for i in 1 2; do
		open_app wl dockfs foot -a dockfs || return
		sleep 0.6   # its icon position is sent 250 ms after it appears
		ctl fullscreen "$WID" >/dev/null
		assert_soon "W($WID)['fullscreen']" "fullscreen" 6 || return
		sleep 0.6
		snap "covered$i"
		if [ $i = 2 ]; then   # the launcher brings the bar over the window
			qs -p "$ROOT/shell" ipc call launcher open >/dev/null 2>&1; sleep 1.2
			snap launcher
			qs -p "$ROOT/shell" ipc call launcher close >/dev/null 2>&1; sleep 0.8
		fi
		close_win "$WID"
		sleep 1
		assert_json "$bar" "bar still there after the window closed"
	done
	assert_eq "$(qs -p "$ROOT/shell" ipc call launcher close >/dev/null 2>&1; echo $?)" 0 "shell answers"
	snap
}

# ---- windows that do not fit, their list, and pin order (docklayout.js, DockPeek.qml) ----
dock_ipc() { qs -p "$ROOT/shell" ipc call dock "$@" 2>/dev/null; }
# dk EXPR: python on `dock state`: d = the main bar, S = all of it, titles = every window it offers
dk() {
	dock_ipc state | python3 -c '
import json, sys
S = json.load(sys.stdin); d = next((v for v in S["screens"].values() if len(v["islands"]) > 1), None) or next(iter(S["screens"].values()))
peek = S["peek"]
titles = sorted([t for c in d["cells"] for t in c["titles"]] + d["over"])
def apart(a):   # sorted by x, none reaches into the next
    a = sorted(a, key=lambda b: b["x"]); return all(p["x"] + p["w"] <= q["x"] for p, q in zip(a, a[1:]))
v = eval(sys.argv[1]); print(json.dumps(v) if isinstance(v, (dict, list)) else v)' "$1" 2>&1 | tail -1
}
dk_soon() { # EXPR MSG
	local i
	for i in $(seq 1 25); do [ "$(dk "bool($1)")" = True ] && return 0; sleep 0.2; done
	fail "$2 [$1; bar: $(dk '{k: d[k] for k in ("width", "slot", "good", "most", "cells", "over", "islands")}'); list: $(dk peek)]"; return 1
}
need_dock() {
	have foot || skip "foot missing"
	have qs || skip "qs missing"
	[ "${ULTIMIT_BAR:-}" = dock ] || skip "not the one-bar layout (ULTIMIT_BAR=dock)"
}
dock_open() { # APP TITLE: a small window; does not wait
	spawn_app wl foot -a "$1" -T "$2" -o locked-title=yes -o initial-window-size-chars=60x12 sleep 600
}
dock_wins() { assert_soon "len([w for w in wins if w['mapped'] and not w['animating']]) == $1" "$1 windows" 20; }
dock_click() { # python expression for a box of the bar [button]
	local c; c=$(dk "'%d' % ($1['x'] + $1['w'] / 2)")
	click "$c" "$(sj "full['height'] - 36")" "${2:-left}"
}
FITS="apart(d['islands']) and apart(d['pins'] + d['cells'] + ([d['more']] if d['more'] else [])) and d['islands'][0]['x'] >= 0 and d['islands'][-1]['x'] + d['islands'][-1]['w'] <= d['width']"

dock_count_check() { # N: everything right with N windows open
	dk_soon "d['windows'] == $1 and len(titles) == $1 and len(set(titles)) == $1" "$1 windows: each has a place"
	dk_soon "$FITS" "$1 windows: nothing overlaps"
	dk_soon "any(c['focused'] for c in d['cells'])" "$1 windows: the focused one is in sight"
}

scenario_dock_overflow() {
	need_dock
	local n i first=
	for n in 5 10 15; do   # each its own application
		for i in $(seq $((n - 4)) "$n"); do dock_open "dock$i" "app $i"; done
		dock_wins "$n" || return
		dock_count_check "$n"
		snap "apps$n"
		note "$n apps: $(dk "'%d+%d slot %d' % (len(d['cells']), len(d['over']), d['slot'])")"
	done
	# one from behind the button comes out when it gets the focus, and stays when the focus moves on
	if [ "$(dk "len(d['over']) > 0")" = True ]; then
		first=$(dk "d['over'][-1]")
		ctl focus "$(sj "next(w['id'] for w in wins if w['title'] == '$first')")" >/dev/null
		dk_soon "any(c['focused'] and c['titles'] == ['$first'] for c in d['cells'])" "the focused window came out of the overflow"
		ctl focus "$(sj "next(w['id'] for w in wins if w['title'] == 'app 1')")" >/dev/null
		dk_soon "any(c['focused'] and c['titles'] == ['app 1'] for c in d['cells']) and any(c['titles'] == ['$first'] for c in d['cells'])" "it stays while another visible one has the focus"
	else fail "15 apps at $(dk "d['width']") px did not overflow"; fi
	# through a fullscreen window
	WID=$(sj "next(w['id'] for w in wins if w['title'] == 'app 1')")
	ctl fullscreen "$WID" >/dev/null; assert_soon "W($WID)['fullscreen']" "fullscreen"; sleep 0.5
	ctl fullscreen "$WID" >/dev/null; assert_soon "not W($WID)['fullscreen']" "fullscreen left"
	assert_json "(layer('ultimit-dock') or {}).get('mapped')" "bar still there"
	dock_count_check 15
	for n in 10 5 0; do
		for i in $(seq $((n + 1)) $((n + 5))); do ctl close "$(sj "next(w['id'] for w in wins if w['title'] == 'app $i')")" >/dev/null; done
		dock_wins "$n" || return
		dk_soon "len(titles) == $n and ($FITS)" "back to $n windows: each has a place, nothing overlaps"
	done
	dk_soon "not d['more'] and not d['cells']" "no icons left over"
}

scenario_dock_groups() {   # many windows of few applications: one icon each, a list to pick from
	need_dock
	local i id
	for i in $(seq 1 12); do dock_open "dock$((i % 2))" "win $i"; done
	dock_open lone "win 13"; dock_open lone2 "win 14"; dock_open lone3 "win 15"
	dock_wins 15 || return
	dock_count_check 15
	dk_soon "d['grouped'] and len(d['cells']) == 5 and not d['over'] and sorted(c['n'] for c in d['cells']) == [1, 1, 1, 6, 6]" "grouped by application"
	local g="next(c for c in d['cells'] if c['n'] == 6)"
	# pointer
	dock_click "$g"
	dk_soon "peek and len(peek['wins']) == 6 and peek['wins'] == $g['titles']" "a click lists the group"
	dk_soon "peek['picture']" "the highlighted window has a picture"
	sleep 0.4; snap list
	# wheel over the same button moves, and wraps
	local cur; cur=$(dk "peek['cur']")
	wlrctl pointer scroll 15 0; sleep 0.3
	assert_ne "$(dk "peek['cur']")" "$cur" "the wheel moves the highlight"
	# keyboard: Home, Down, Enter -> the second window
	keys -k Home; sleep 0.2; keys -k Down; sleep 0.2
	assert_eq "$(dk "peek['cur']")" 1 "Home, Down"
	id=$(sj "next(w['id'] for w in wins if w['title'] == '$(dk "peek['wins'][1]")')")
	keys -k Return
	assert_soon "W($id)['focused']" "Enter focuses the picked window"
	dk_soon "peek is None" "and closes the list"
	assert_soon "not s['focused_layer']" "the window has the keyboard"
	# Delete closes the highlighted one, the list goes on
	dock_click "$g"; dk_soon "peek" "list again"
	keys -k End; sleep 0.2; keys -k Delete
	dk_soon "peek and len(peek['wins']) == 5 and peek['cur'] == 4" "Delete closes a window and keeps the list"
	# the same button closes it
	dock_click "next(c for c in d['cells'] if c['titles'] == peek['wins'])"
	dk_soon "peek is None" "the same button closes the list"
	# a click outside, then Escape: the window has the keyboard again
	dock_click "$g"; dk_soon "peek" "list once more"
	click 640 100; dk_soon "peek is None" "a click outside closes it"
	dock_click "$g"; dk_soon "peek" "and again"
	keys -k Escape; dk_soon "peek is None" "Escape closes it"
	assert_soon "not s['focused_layer'] and any(w['focused'] for w in wins)" "the focus is back on the window"
	# minimized windows are listed and come back
	id=$(sj "next(w['id'] for w in wins if w['title'] == '$(dk "$g['titles'][0]")')")
	ctl minimize "$id" >/dev/null; assert_soon "W($id)['minimized']" "minimized"
	dock_click "$g"; dk_soon "peek" "list with a minimized window"
	keys -k Home; dk_soon "peek['cur'] == 0 and peek['picture']" "a minimized window has a picture too"
	sleep 0.4; snap minimized
	keys -k Return
	assert_soon "not W($id)['minimized'] and W($id)['focused']" "picked: restored and focused"
}

scenario_dock_keyboard() {   # the bar without a pointer
	need_dock
	local i want
	for i in $(seq 1 15); do dock_open "dock$i" "app $i"; done
	dock_wins 15 || return
	dk_soon "d['over']" "overflow"
	assert_eq "$(dock_ipc focus)" ok "the bar takes the keyboard"
	assert_soon "s['focused_layer']" "it has it"; sleep 0.4
	dk_soon "d['keyboard'] == 'Launcher'" "on the launcher"
	for i in $(seq 1 30); do   # along the bar to the overflow button
		case "$(dk "d['keyboard']")" in *"more window"*) break ;; esac
		keys -k Right; sleep 0.05
	done
	dk_soon "'more window' in d['keyboard']" "the arrows reach the overflow button"
	snap button
	keys -k Return
	dk_soon "peek and peek['id'] == 'over' and peek['wins'] == d['over']" "Enter lists the windows behind it"
	sleep 0.4; snap list
	keys -k Escape
	dk_soon "peek is None and 'more window' in d['keyboard']" "Escape goes back to the button"
	assert_soon "s['focused_layer']" "and the bar still has the keyboard"
	keys -k Return; dk_soon "peek" "the list again"
	want=$(dk "peek['wins'][-1]")
	keys -k End; sleep 0.2; keys -k Return
	assert_soon "next(w for w in wins if w['title'] == '$want')['focused']" "Enter goes to the last one"
	dk_soon "any(c['focused'] and c['titles'] == ['$want'] for c in d['cells'])" "which now has an icon"
}

scenario_dock_pins() {
	need_dock
	have python3 || skip "python3 missing"
	local order a b y i
	order="[p['id'] for p in d['pins']]"
	local was; was=$(dk "$order")
	y=$(sj "full['height'] - 36")
	a=$(dk "d['pins'][0]['x'] + d['pins'][0]['w'] // 2"); b=$(dk "d['pins'][3]['x'] - d['pins'][0]['x']")
	HOLD=0.5 python3 "$ROOT/scripts/test/drag.py" "$a" "$y" "$b" 0 & sleep 1.0; snap dragging; wait $!
	dk_soon "$order == (lambda w: w[1:4] + w[:1] + w[4:])($was)" "dragged three places to the right"
	assert_eq "$(sj "len(wins)")" 0 "a drag is no click"
	python3 "$ROOT/scripts/test/drag.py" "$((a + b))" "$y" -900 0
	dk_soon "$order == $was" "dragged past the left end: back to the first place"
	python3 "$ROOT/scripts/test/drag.py" "$a" "$y" 6 0; sleep 0.5
	assert_eq "$(dk "$order")" "$was" "a shaky click moves nothing"
	reset_world
	# Ctrl+arrows on the focused pin; it keeps the keyboard
	dock_ipc focus >/dev/null; sleep 0.4
	local name
	keys -k Right; sleep 0.2; name=$(dk "d['keyboard']")
	keys -M ctrl -k Right -m ctrl
	dk_soon "$order == (lambda w: w[1:2] + w[:1] + w[2:])($was)" "Ctrl+Right moves the pin"
	dk_soon "d['keyboard'] == '$name'" "the moved pin keeps the keyboard"
	keys -M ctrl -k Left -m ctrl
	dk_soon "$order == $was" "Ctrl+Left moves it back"
	# a pin with several windows: a click still goes round them, the wheel and Up list them
	dock_open foot "pin 1"; dock_open foot "pin 2"; dock_wins 2 || return
	dk_soon "not d['cells']" "the pin owns its windows"
	ptr_to "$(dk "next(p['x'] + p['w'] // 2 for p in d['pins'] if p['id'] == 'term')")" "$y"; sleep 0.2
	wlrctl pointer scroll 15 0
	dk_soon "peek and peek['id'] == 'pin:term' and sorted(peek['wins']) == ['pin 1', 'pin 2']" "the wheel lists a pin's windows"
	keys -k Escape; dk_soon "peek is None" "closed"
	dock_ipc focus >/dev/null; sleep 0.4
	for i in $(seq 1 15); do [ "$(dk "d['keyboard']")" = CONSOLE ] && break; keys -k Right; sleep 0.05; done
	keys -k Up; dk_soon "peek and peek['id'] == 'pin:term'" "so does Up"
	keys -k Escape; dk_soon "peek is None and d['keyboard'] == 'CONSOLE'" "Escape goes back to the pin"
}

# The worst case of docs/design/roadmap.md: a long app name, music, a timer and 14 tray icons, in every
# size the bar has to work in, and the bar on a second monitor.
scenario_dock_busy() {
	need_dock
	have wlr-randr || skip "wlr-randr missing"
	local n i m out sec r
	python3 "$ROOT/scripts/test/busy.py" 14 >"$RUNDIR/busy" 2>&1 &
	local busy=$!; echo "$busy" >>"$RUNDIR/pids"
	for i in $(seq 1 20); do grep -q ready "$RUNDIR/busy" && break; kill -0 $busy 2>/dev/null || skip "no private session bus for a fake tray (run under dbus-run-session): $(tail -1 "$RUNDIR/busy")"; sleep 0.2; done
	qs -p "$ROOT/shell" ipc call timer start 90 >/dev/null
	for n in 5 10 15; do
		for i in $(seq $((n - 4)) "$n"); do dock_open "dock$i" "Application number $i with a rather long name"; done
		dock_wins "$n" || return
		dock_count_check "$n"
		snap "1280_$n"
		note "1280, $n: $(dk "'%d+%d slot %d' % (len(d['cells']), len(d['over']), d['slot'])")"
	done
	out=$(sj "out['name']")
	for m in "1920x1080 1" "1920x1080 1.25" "1280x720 1.25" "1280x720 1"; do
		# shellcheck disable=SC2086
		set -- $m
		wlr-randr --output "$out" --custom-mode "$1" --scale "$2" || { fail "could not set $m"; continue; }
		dk_soon "d['width'] == int(${1%x*} / $2)" "the bar follows $m"; sleep 0.6
		dock_count_check 15
		snap "$1_$2"
		note "$1 at $2: $(dk "'%d+%d slot %d' % (len(d['cells']), len(d['over']), d['slot'])")"
	done
	r=$(ctl test-output add 1280 720); sec=$(echo "$r" | python3 -c "import json,sys; print(json.load(sys.stdin).get('name',''))")
	[ -n "$sec" ] || { fail "could not add a second output: $r"; return; }
	local two="S['screens']['$sec']"
	dk_soon "'$sec' in S['screens'] and sum(c['n'] for c in $two['cells']) + len($two['over']) == 15" "the second bar has every window"
	dk_soon "apart($two['pins'] + $two['cells'] + ([$two['more']] if $two['more'] else [])) and $two['islands'][0]['x'] >= 0 and $two['islands'][0]['x'] + $two['islands'][0]['w'] <= $two['width']" "nothing overlaps there"
	sleep 0.6; snap second
	note "second: $(dk "'%d+%d slot %d' % (len($two['cells']), len($two['over']), $two['slot'])")"
	ctl test-output remove "$sec" >/dev/null; assert_soon "len(s['outputs']) == 1" "second output gone"
	qs -p "$ROOT/shell" ipc call timer stop >/dev/null
}
