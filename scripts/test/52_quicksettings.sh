# Quick settings (shell/components/QuickSettings.qml): the Quick, Activity and Tray views, scrolling, the
# keyboard, and a tray icon's menu, attention mark and disappearance (scripts/test/busy.py).
#   qs_views, qs_tab, qs_keys, qs_tray: ULTIMIT_BAR=dock    qs_split: ULTIMIT_BAR=split    qs_switch: ULTIMIT_BAR unset
qs_ipc() { qs -p "$ROOT/shell" ipc call quicksettings "$@" 2>/dev/null; }
ql() { # EXPR over q = `quicksettings look`
	qs_ipc look | python3 -c '
import json, sys
q = json.load(sys.stdin); f = q.get("focus")
def end(b): return b["y"] + b["h"]
def inside(a, b): return a["x"] >= b["x"] - 1 and a["y"] >= b["y"] - 1 and a["x"] + a["w"] <= b["x"] + b["w"] + 1 and end(a) <= end(b) + 1
def tidy():   # the parts do not overlap and stay in the panel
    parts = sorted([q["tabs"], q["body"], q["power"]], key=lambda b: b["y"])
    return all(end(a) <= b["y"] for a, b in zip(parts, parts[1:])) and all(inside(p, q["panel"]) for p in parts)
def seen(): return f is not None and inside(f, q["panel"]) and (not f["inBody"] or inside(f, q["body"]))
v = eval(sys.argv[1]); print(json.dumps(v) if isinstance(v, (dict, list)) else v)' "$1" 2>&1 | tail -1
}
ql_soon() { # EXPR MSG
	local i
	for i in $(seq 1 20); do [ "$(ql "bool($1)")" = True ] && return 0; sleep 0.15; done
	fail "$2 [$1; $(ql '{k: q[k] for k in ("open", "view", "views", "content", "scroll", "more", "body", "focus")}')]"; return 1
}
qs_busy() { # N: tray icons and a player; BUSY = its pid
	local i
	python3 "$ROOT/scripts/test/busy.py" "$1" >"$RUNDIR/busy" 2>&1 & BUSY=$!; echo $BUSY >>"$RUNDIR/pids"
	trap 'kill $BUSY 2>/dev/null' EXIT   # (a scenario runs in a subshell)
	for i in $(seq 1 25); do grep -q ready "$RUNDIR/busy" && return; kill -0 $BUSY 2>/dev/null || break; sleep 0.2; done
	skip "no private session bus for a fake tray (run under dbus-run-session): $(tail -1 "$RUNDIR/busy")"
}
# The virtual keyboard is new to the shell each time: wait until it listens.
qs_key() { wtype -k Shift_L -s 120 "$@"; }
qs_more() { # click "+N"
	click "$(dk "d['trayMore']['x'] + d['trayMore']['w'] // 2")" "$(sj "full['height'] - 36")"
	sleep 0.2; qs_key   # an item only has the active focus once there is a keyboard
}

scenario_qs_views() {
	need_dock; qs_busy 14
	local w h; w=$(sj "full['width']"); h=$(sj "full['height']")
	dk_soon "d['trayMore']" "the tray overflows" || return
	click $((w - 50)) $((h - 36))
	ql_soon "q['open'] and q['view'] == 'quick' and tidy()" "a click on the time opens Quick" || return
	sleep 0.4; snap quick
	ql_soon "q['content'] <= q['body']['h'] and not q['more']" "Quick needs no scrolling at ${w}x$h" || return
	ql_soon "q['views'] == ['quick', 'activity', 'tray']" "there is a Tray view" || return
	qs_more
	ql_soon "q['open'] and q['view'] == 'tray' and len(q['icons']) == int('$(dk "d['trayMore']['w'] and 14")') and f and f['name'] == 'Tray 0' and tidy()" "+N shows the tray, on its first icon"
	ql_soon "all(inside(i, q['body']) for i in q['icons']) and all(a['y'] != b['y'] or a['x'] + a['w'] <= b['x'] for a, b in zip(q['icons'], q['icons'][1:]))" "every icon is in view, none overlap" || return
	sleep 0.4; snap tray
	qs_more; ql_soon "not q['open']" "+N again closes it" || return
	qs -p "$ROOT/shell" ipc call timer start 25 >/dev/null
	assert_eq "$(qs_ipc view activity)" ok "view activity"
	ql_soon "q['open'] and q['view'] == 'activity' and tidy() and q['content'] > 300" "Activity shows" || return
	sleep 0.4; snap activity
	qs -p "$ROOT/shell" ipc call timer stop >/dev/null
	qs_key -k Escape; ql_soon "not q['open']" "Escape closes it" || return
	click $((w - 50)) $((h - 36)); ql_soon "q['open'] and q['view'] == 'quick'" "the time opens Quick again, not the last view" || return
	click $((w - 50)) $((h - 36)); ql_soon "not q['open']" "a second click closes it" || return
}

scenario_qs_tab() {
	need_dock; qs_busy 14
	local i v names n first
	for v in quick activity tray; do
		qs_ipc view $v >/dev/null; ql_soon "q['open'] and q['view'] == '$v'" "$v is open" || return
		names= first=
		for i in $(seq 1 26); do
			qs_key -k Tab; sleep 0.2
			[ "$(ql "seen()")" = True ] || { fail "$v: after $i Tab the focus is out of sight: $(ql "[f, q['body'], q['scroll']]")"; return; }
			n=$(ql "f['name']"); [ "$n" = "$first" ] && break; first=${first:-$n}
			names="$names$n, "
		done
		note "$v: $names"
		case $v in quick) assert_eq "$(grep -c 'Shut down' <<<"$names")$(grep -c 'Do not disturb' <<<"$names")" 11 "Tab reaches the tiles and the power row"; esac
		qs_ipc close; sleep 0.4
	done
}

scenario_qs_keys() {
	need_dock; qs_busy 14
	local i
	# a list in a tile: scrolls, says so, and the keyboard keeps up
	qs_ipc open; ql_soon "q['open']" "open again" || return
	for i in 1 2 3 4 5 6; do [ "$(ql "f and f['name'] == 'Bluetooth'")" = True ] && break; qs_key -k Tab; sleep 0.2; done
	qs_key -k Right; ql_soon "q['bt'] and q['content'] > q['body']['h'] and q['more'] and not q['less']" "Right opens the list; there is more below, and a cue for it" || return
	sleep 0.3; snap list
	qs_key -k Next; ql_soon "q['scroll'] > 0 and q['less']" "Page Down scrolls" || return; qs_key -k Next; sleep 0.4
	ql_soon "not q['more']" "no cue at the end" || return
	qs_key -k Prior; qs_key -k Prior; ql_soon "q['scroll'] == 0" "Page Up goes back" || return
	qs_key -k Left; ql_soon "not q['bt'] and not q['more']" "Left closes the list" || return
	# the password field of a new network (needs ULTIMIT_FAKE_STATUS with "nets"; nothing is joined)
	if [[ ${ULTIMIT_FAKE_STATUS:-} == *'"cafe"'* ]]; then
		for i in $(seq 1 24); do [ "$(ql "f and f['name'] == 'Wi-Fi'")" = True ] && break; qs_key -M shift -k Tab -m shift; done
		qs_key -k Right; ql_soon "q['wifi']" "Right opens the networks" || return
		for i in $(seq 1 8); do [ "$(ql "f and f['name'] == 'cafe'")" = True ] && break; qs_key -k Tab; sleep 0.1; done
		qs_key -k Return; ql_soon "f and f['name'] == '?' and seen()" "Enter on a new network asks for its password" || return
		snap password
		qs_key -k Escape; ql_soon "q['open'] and f and f['name'] == 'cafe'" "Escape goes back to the network" || return
	fi
	qs_key -M ctrl -k Tab -m ctrl; ql_soon "q['view'] == 'activity' and f['name'] == 'views'" "Ctrl+Tab goes to the next view" || return
	qs_key -k Right; ql_soon "q['view'] == 'tray'" "Right does so on the switch" || return
	qs_key -k Left -k Left; ql_soon "q['view'] == 'quick'" "Left goes back" || return
	# Enter arms Shut down, it does not shut down (and the run is dry)
	for i in $(seq 1 24); do [ "$(ql "f and f['name'] == 'Shut down'")" = True ] && break; qs_key -k Tab; sleep 0.15; done
	qs_key -k Return; ql_soon "q['open'] and q['armed'] and f['name'] == 'Shut down'" "Enter on Shut down asks once more" || return
	sleep 3.2; ql_soon "q['open'] and not q['armed']" "and lets go after a while" || return
	qs_key -k Escape; ql_soon "not q['open']" "Escape closes it from a button" || return
}

scenario_qs_tray() {
	need_dock; qs_busy 14
	dk_soon "d['trayMore']" "the tray overflows" || return
	qs_more; ql_soon "f and f['name'] == 'Tray 0'" "on the first icon" || return
	qs_key -k Menu
	assert_soon "$(up ultimit-traymenu)" "the Menu key opens the icon's menu" 4
	ql_soon "not q['open']" "the panel makes way" || return; sleep 0.4; snap menu
	qs_key -k Escape
	assert_soon "not $(up ultimit-traymenu)" "Escape closes the menu" 4
	ql_soon "q['open'] and q['view'] == 'tray' and f and f['name'] == 'Tray 0'" "and goes back to the icon" || return
	sleep 0.4
	click "$(ql "q['icons'][0]['x'] + 60")" "$(ql "q['icons'][0]['y'] + 15")" right
	assert_soon "$(up ultimit-traymenu)" "a right click opens the menu too" 4
	click 200 300; assert_soon "not $(up ultimit-traymenu)" "a click elsewhere closes it" 4
	sleep 0.4; ql_soon "not q['open']" "and the panel stays closed" || return
	qs_more; ql_soon "f and f['name'] == 'Tray 0'" "open again" || return; sleep 0.3
	qs_key -k Down -k Down -k Down -k Down -k Right; ql_soon "f['name'] == 'Tray 5'" "arrows walk the two columns" || return
	kill -USR1 $BUSY; sleep 0.6; snap attention
	# the focused icon goes, then all of them
	for i in 1 2 3 4 5; do kill -USR2 $BUSY; sleep 0.25; done
	ql_soon "len(q['icons']) == 9 and f and f['name'] == 'Tray 5' and seen()" "others go away, the focus stays" || return
	kill -USR2 $BUSY; ql_soon "len(q['icons']) == 8 and f and f['name'].startswith('Tray ') and seen()" "the focused icon goes away: another one has the focus" || return
	qs_key -k Return; sleep 0.4; grep -q "^Activate" "$RUNDIR/busy" || fail "Enter activates the icon"
	ql_soon "not q['open']" "and closes the panel" || return
	qs_more; ql_soon "q['view'] == 'tray' and q['open']" "once more" || return
	kill $BUSY; ql_soon "q['open'] and q['view'] == 'quick' and q['views'] == ['quick', 'activity'] and f and f['name'] == 'views'" "no icons left: back to Quick, still with the keyboard" || return
	qs_key -k Escape; ql_soon "not q['open']" "and Escape is heard" || return
}

scenario_qs_split() {
	have qs || skip "qs missing"
	[ "${ULTIMIT_BAR:-}" = split ] || skip "not the rail layout (ULTIMIT_BAR=split)"
	qs_busy 14
	local v
	for v in quick activity; do
		assert_eq "$(qs_ipc view $v)" ok "view $v"
		ql_soon "q['view'] == '$v' and tidy() and q['tabs']['y'] < q['body']['y'] and q['views'] == ['quick', 'activity']" "$v under the top bar" || return
		sleep 0.4; snap $v
	done
	[ "$(qs_ipc view tray)" != ok ] || fail "no Tray view while every icon is in the bar"
	qs_key -k Escape; ql_soon "not q['open']" "Escape closes it" || return
}

# The layout changes while the shell runs (Settings > Rail), from the rail to the one bar and back.
scenario_qs_switch() {
	have qs || skip "qs missing"
	[ -z "${ULTIMIT_BAR:-}" ] || skip "needs the layout from the settings (ULTIMIT_BAR unset)"
	qs_busy 14
	local w; w=$(sj "full['width']")
	local win="next(w for w in wins if w['title'] == 'SETTINGS')['content']"
	chip() { click $(($(sj "$win['x']") + $1)) $(($(sj "$win['y']") + 146)); }   # of "Bar layout"
	qs -p "$ROOT/shell" ipc call settings open rail >/dev/null
	assert_soon "[w for w in wins if w['mapped'] and not w['animating'] and w['title'] == 'SETTINGS']" "settings open" 6
	sleep 0.6; chip 433
	dk_soon "d['trayMore']" "one bar at the bottom, and its tray overflows" || return
	qs_more; ql_soon "q['view'] == 'tray' and f and f['name'] == 'Tray 0' and tidy() and q['tabs']['y'] > q['body']['y']" "+N works in the new bar" || return
	snap dock
	qs_key -k Escape; ql_soon "not q['open']" "Escape closes it" || return
	sleep 0.4; chip 277
	assert_soon "$(up ultimit-topbar)" "the top bar is back" 6
	ql_soon "q['views'] == ['quick', 'activity'] and q['view'] == 'quick'" "no Tray view there" || return
	sleep 0.6; click $((w - 40)) 16
	ql_soon "q['open'] and q['view'] == 'quick' and tidy() and q['tabs']['y'] < q['body']['y'] and q['panel']['y'] >= 32" "the time opens Quick under the top bar" || return
	qs_key -k Tab; ql_soon "seen()" "and takes the keyboard" || return
	snap rail
	qs_key -k Escape; ql_soon "not q['open']" "Escape closes it there too"
}
