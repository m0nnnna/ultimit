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
