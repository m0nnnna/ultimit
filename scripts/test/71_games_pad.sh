# Games: controller input acts only while the window is open, focused and enabled (GamesWindow.qml padKey).
# Runs GamesWindow alone, from a copy of the shell in $RUNDIR, with the Games fixtures, a throwaway HOME
# and ULTIMIT_DRY_RUN=1: the user's library and settings are never read or written, nothing is launched.

gp() { qs -p "$RUNDIR/games-shell/pad-test.qml" ipc call games "$@" 2>/dev/null; }
gp_field() { gp dump | python3 -c "import json,sys; v=json.load(sys.stdin)['$1']; print(str(v).lower() if isinstance(v,bool) else v)" 2>/dev/null; }
gp_wait() { # FIELD VALUE [TIMEOUT_S]
	local end=$((SECONDS + ${3:-8}))
	while [ $SECONDS -lt $end ]; do
		[ "$(gp_field "$1")" = "$2" ] && return 0
		sleep 0.2
	done
	fail "$1 is '$(gp_field "$1")', expected '$2'"; return 1
}
gp_helper() { # yes|no MSG: is pad.py (this copy's) running?
	local end=$((SECONDS + 5)) now
	while :; do
		if pgrep -f "$RUNDIR/games-shell/apps/games/pad.py" >/dev/null; then now=yes; else now=no; fi
		[ "$now" = "$1" ] && return 0
		[ $SECONDS -lt $end ] || break
		sleep 0.2
	done
	fail "$2: helper running: $now"
}
gp_ignored() { # WHY: no key moves, launches or opens anything
	local was k; was=$(gp_field selected)
	for k in right down left a; do gp pad $k; done
	sleep 0.3
	assert_eq "$(gp_field selected)" "$was" "selection while $1"
	gp pad start; gp pad rb; sleep 0.2
	assert_eq "$(gp_field tab)" overview "tab while $1"
	gp_helper no "$1"
}

scenario_games_pad() {
	have qs || skip "qs missing"
	have pgrep || skip "pgrep missing"
	local copy="$RUNDIR/games-shell" home="$RUNDIR/games-home" games
	cp -r "$ROOT/shell" "$copy" && sh "$copy/apps/games/fixtures/make-home.sh" "$home" || { fail "fixture setup"; return; }
	cat >"$copy/pad-test.qml" <<'QML'
import QtQuick
import Quickshell
import "apps/games"
ShellRoot {
    settings.watchFiles: false
    GamesWindow {}
    Component.onCompleted: Games.show()
}
QML
	open_app gtk quickshell env -u XDG_STATE_HOME HOME="$home" XDG_CONFIG_HOME="$home/.config" \
		XDG_DATA_HOME="$home/.local/share" XDG_CACHE_HOME="$home/.cache" XDG_DATA_DIRS="$home/none" \
		ULTIMIT_STATE_DIR="$home/state" ULTIMIT_FAKE_PPD="$home/ppd" ULTIMIT_DEVBOX=1 \
		ULTIMIT_STEAM_ROOT="$copy/apps/games/fixtures" ULTIMIT_STEAM_BIN= \
		ULTIMIT_DRY_RUN=1 ULTIMIT_DRY_RUN_LOG="$home/dry.log" PYTHONDONTWRITEBYTECODE=1 \
		QT_QPA_PLATFORM=wayland qs -p "$copy/pad-test.qml" || return
	games=$WID

	gp_wait dryRun true || return   # before any key is sent
	gp_wait selected 427520 || return
	gp_wait padActive true || return
	gp_helper yes "focused"
	gp pad b   # does nothing in the library, but puts the focus there
	gp pad right; gp_wait selected 525480 3 || return
	gp pad left; gp_wait selected 427520 3 || return
	snap active

	# Another window has the focus.
	open_ssd_app || skip "no second window to take the focus"
	gp_wait padActive false || return
	gp_ignored "unfocused"
	close_win "$WID"
	assert_soon "W($games)['focused']" "Games focused again" || return
	gp_wait padActive true || return
	gp_helper yes "focused again"
	gp pad right; gp_wait selected 525480 3 || return

	# Switched off in Prefs (the fixture's games.json).
	echo '{"gamepad": false}' >"$home/.config/ultimit/games.json"; gp rescan
	gp_wait padActive false || return
	gp_ignored "switched off"
	echo '{}' >"$home/.config/ultimit/games.json"; gp rescan
	gp_wait padActive true || return

	# Closed.
	gp close
	gp_wait padActive false || return
	gp_ignored "closed"
	[ ! -e "$home/dry.log" ] || fail "a launch was attempted: $(cat "$home/dry.log")"
}
