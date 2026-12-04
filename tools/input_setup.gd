class_name InputSetup
extends RefCounted
## Default key bindings, registered at runtime so they live in one readable
## place. The user's own bindings (settings screen) are applied over these
## by App.apply_bindings and saved in user://settings.cfg.

const BINDINGS := {
	# Manual flight (MANUAL mode)
	"pitch_down": [KEY_W],
	"pitch_up": [KEY_S],
	"roll_left": [KEY_A],
	"roll_right": [KEY_D],
	"yaw_left": [KEY_Q],
	"yaw_right": [KEY_E],
	"throttle_up": [KEY_SHIFT],
	"throttle_down": [KEY_CTRL],
	# Autopilot targets
	"ap_alt_up": [KEY_UP],
	"ap_alt_down": [KEY_DOWN],
	"ap_crs_left": [KEY_LEFT],
	"ap_crs_right": [KEY_RIGHT],
	"ap_spd_up": [KEY_PAGEUP, KEY_EQUAL],
	"ap_spd_down": [KEY_PAGEDOWN, KEY_MINUS],
	# Modes
	"mode_manual": [KEY_1],
	"mode_hold": [KEY_2],
	"mode_orbit": [KEY_3],
	"mode_route": [KEY_4],
	# Sim and tools
	"cycle_camera": [KEY_C],
	# Ground control station
	"toggle_gcs": [KEY_F2],
	"sensor_zoom_in": [KEY_Z],
	"sensor_zoom_out": [KEY_X],
	"sensor_laser": [KEY_L],
	"sensor_mode": [KEY_G],
	"sensor_channel": [KEY_I],     # cycle DTV / LLTV / IR / FUSE
	"sensor_polarity": [KEY_B],    # IR white-hot / black-hot
	"sensor_lase": [KEY_K],        # laser designator on / off
	"sensor_track": [KEY_V],       # video tracker: track what is under the crosshair / drop
	"wpn_arm": [KEY_M],            # master arm / safe
	"wpn_next": [KEY_N],           # next weapon station
	"wpn_release": [KEY_F],        # release (when IN ZONE)
	"toggle_help": [KEY_F1],       # dev view only (shares F1 with key_reference)
	"toggle_graphs": [KEY_F3],
	"time_scale": [KEY_T],
	"pause": [KEY_P],
	"reset": [KEY_R],
	"console": [KEY_QUOTELEFT],
	# Menu and tools (part 1 of the menu work)
	"menu": [KEY_ESCAPE],          # pause menu
	"key_reference": [KEY_F1],     # key overlay (GCS view; F1 in the dev view toggles its help)
	"screenshot": [KEY_F12],
}


static func register() -> void:
	for action: String in BINDINGS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for key: int in BINDINGS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
