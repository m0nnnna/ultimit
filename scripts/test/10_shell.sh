# Shell: layer-shell surfaces and the area they leave for windows, in either bar layout.

scenario_shell_up() {
	assert_json "layer('ultimit-wallpaper') and layer('ultimit-wallpaper')['mapped']" "wallpaper layer mapped"
	assert_json "not layer('ultimit-boot')" "boot splash gone"
	assert_json "not layer('ultimit-ticker') and not layer('ultimit-status')" "no bottom strip, no desktop clock layer"
	assert_eq "$(sj "len(s['outputs'])")" 1 "one output"
	if [ "$(bar_layout)" = dock ]; then shell_up_dock; else shell_up_split; fi
}

shell_up_split() {
	assert_json "layer('ultimit-rail') and layer('ultimit-rail')['exclusive_zone']==84" "rail exclusive zone is 84"
	assert_json "layer('ultimit-topbar') and layer('ultimit-topbar')['exclusive_zone']==32" "top bar exclusive zone is 32"
	assert_json "layer('ultimit-rail')['box']['x']==0 and layer('ultimit-rail')['box']['width']==84" "rail docked left, 84 wide"
	assert_json "layer('ultimit-topbar')['box']['y']==0 and layer('ultimit-topbar')['box']['width']==full['width']" "top bar docked at the top, full width"
	# usable area = output minus the bar (top, 32) and the rail (left, 84)
	assert_json "box(usable)==(84, 32, full['width']-84, full['height']-32)" "usable area excludes rail and top bar"
}

# The bar itself reserves nothing: an empty surface (ultidock-space) keeps the 72 px clear, which is
# the islands (56) with a gap (8) below and above them (Config.dockHeight, dockGap).
shell_up_dock() {
	assert_json "$(up ultimit-dock)" "bottom bar mapped"
	assert_json "layer('ultimit-dock')['exclusive_zone']<=0" "the bar's own surface reserves nothing"
	assert_json "layer('ultidock-space') and layer('ultidock-space')['exclusive_zone']==72" "bottom inset is 72"
	assert_json "layer('ultimit-dock')['box']['x']==0 and layer('ultimit-dock')['box']['width']==full['width']" "bar surface is full width"
	assert_json "layer('ultimit-dock')['box']['y']+layer('ultimit-dock')['box']['height']==full['height']" "bar sits on the bottom edge"
	assert_json "not $(up ultimit-rail) and not $(up ultimit-topbar)" "no rail or top bar"
	assert_json "box(usable)==(0, 0, full['width'], full['height']-72)" "usable area excludes the bottom bar"
}
