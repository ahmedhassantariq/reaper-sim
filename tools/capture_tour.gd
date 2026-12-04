class_name CaptureTour
extends Node
## Scripted screenshot tour for visual regression checks.
## Run:  godot --path . -- --capture=/absolute/output/dir
## Flies a short sequence, saves PNGs, then quits.

var scene: Node          ## the test_flight controller
var out_dir := ""
var _t := 0.0
var _step := 0

# [time_s, action, arg]
var _script := [
	# --- Ground control station (the in-mission screen)
	[3.0, "shot", "00a_gcs_start"],
	[3.1, "orbit_town", 2800.0],
	[3.2, "gcs_cue_town", null],
	[7.0, "shot", "00b_gcs_town_medm"],
	[7.1, "gcs_fov", 2],
	[10.0, "shot", "00c_gcs_town_naro"],
	[10.1, "gcs_laser", null],
	[10.6, "shot", "00d_gcs_laser"],
	# Max zoom on the minaret: the landmark must read at 0.5 deg.
	[10.7, "gcs_cue_minaret", null],
	[10.8, "gcs_fov", 3],
	[13.5, "shot", "00e_gcs_minaret_ultn"],
	[13.6, "gcs_fov", 1],
	# Input paths: drag-slew the video 200 px right (real mouse events), then
	# click the map 60 px left of the aircraft (cues the sensor there).
	[13.7, "gcs_drag_video", Vector2(200, 0)],
	[14.5, "gcs_click_map", Vector2(-60, 0)],
	[15.6, "shot", "00f_gcs_after_input"],
	[15.62, "page", "sms"],
	[15.66, "shot", "00g_gcs_stores"],
	[15.68, "page", "ap"],
	[15.7, "gcs", false],
	[16.0, "shot", "01_chase"],
	[17.0, "chase_angle", Vector3(deg_to_rad(110.0), deg_to_rad(-8.0), 34.0)],
	[19.0, "shot", "02_chase_side"],
	# Stores close-up from ahead and below: Hellfire launchers (hf4 default).
	[19.05, "chase_angle", Vector3(deg_to_rad(155.0), deg_to_rad(28.0), 15.0)],
	[19.4, "shot", "02b_chase_stores"],
	[19.5, "view", 1],
	[19.6, "sensor_fov", 9.0],
	[23.0, "shot", "03_sensor_wide"],
	[23.5, "sensor_fov", 2.0],
	[26.0, "shot", "04_sensor_zoom"],
	# Max zoom: the ground must still show grain and 10 m-scale variation.
	[26.1, "sensor_fov", 0.5],
	[28.5, "shot", "04b_sensor_max_zoom"],
	# The river 3 km below the springs: water ribbon, damp banks, fields.
	[28.6, "sensor_fov", 2.0],
	[28.7, "sensor_on_river", 3000.0],
	[31.5, "shot", "04c_sensor_river"],
	[31.6, "sensor_auto", null],
	[31.7, "view", 2],
	[34.0, "shot", "05_tower"],
	[34.1, "view", 0],
	[34.2, "chase_angle", Vector3(deg_to_rad(250.0), deg_to_rad(-55.0), 900.0)],
	[37.0, "shot", "06_overhead"],
	# Whole-map view from ~25 km: catches missing terrain regions and the skirt seam.
	[37.1, "chase_angle", Vector3(deg_to_rad(180.0), deg_to_rad(-50.0), 25000.0)],
	[40.0, "shot", "07_map_overview"],
	# Time of day: the same chase view at dusk (sun, sky, fog colour follow the clock).
	[40.1, "cmd", "clock 18:35"],
	[40.2, "chase_angle", Vector3(deg_to_rad(200.0), deg_to_rad(-12.0), 48.0)],
	[43.0, "shot", "08_dusk_chase"],
	# Heavier loadout: 2 GBU-12 + 4 Hellfires (resets the sortie), daylight.
	[43.1, "cmd", "clock 10:30"],
	[43.2, "cmd", "loadout hunter"],
	[43.3, "chase_angle", Vector3(deg_to_rad(155.0), deg_to_rad(28.0), 15.0)],
	[45.5, "shot", "09_stores_hunter"],
	[45.6, "chase_angle", Vector3(deg_to_rad(120.0), deg_to_rad(-15.0), 26.0)],
	[46.5, "shot", "09b_stores_hunter_side"],
	[46.6, "gcs", true],
	[46.7, "page", "sms"],
	[48.0, "shot", "09c_gcs_stores_hunter"],
	# Sensor channels over the town (M4): IR day, polarity, narrow, fusion,
	# IR at 13:00 and at night, DTV vs LLTV at night, colour DTV, designator.
	[48.05, "page", "ap"],
	[48.1, "orbit_town", 2800.0],
	[48.2, "gcs_cue_town", null],
	[48.3, "gcs_fov", 1],
	[48.4, "channel", 2],
	[51.5, "shot", "10a_ir_wht_town_1030"],
	[51.6, "tset", ["ir_white_hot", false]],
	[52.8, "shot", "10b_ir_blk_town_1030"],
	[52.9, "tset", ["ir_white_hot", true]],
	[53.0, "gcs_fov", 2],
	[55.5, "shot", "10c_ir_naro_town_1030"],
	[55.6, "channel", 3],
	[57.5, "shot", "10d_fuse_town_1030"],
	[57.6, "cmd", "clock 13:00"],
	[57.7, "channel", 2],
	[57.8, "gcs_fov", 1],
	[60.5, "shot", "10e_ir_town_1300"],
	[60.6, "cmd", "clock 22:30"],
	[63.5, "shot", "10f_ir_town_2230"],
	[63.6, "channel", 0],
	[65.0, "shot", "10g_dtv_town_2230"],
	[65.1, "channel", 1],
	[68.0, "shot", "10h_lltv_town_2230"],
	[68.1, "cmd", "clock 10:30"],
	[68.2, "channel", 0],
	[68.3, "tset", ["dtv_color", true]],
	[70.0, "shot", "10i_dtv_color_1030"],
	[70.1, "tset", ["dtv_color", false]],
	[70.2, "gcs_fov", 2],
	[70.3, "lase", true],
	[72.5, "shot", "10j_lase_naro"],
	[72.6, "lase", false],
	[72.7, "quit", null],
]


## Short tour for quick sensor-channel checks: `-- --capture=dir --tour=ir`.
## Same town point at ULTN in IR and DTV, at 10:30 and 22:30.
var _script_ir := [
	[2.0, "orbit_town", 2800.0],
	[2.1, "gcs_cue_town", null],
	[2.2, "cmd", "clock 10:30"],
	[2.3, "gcs_fov", 3],
	[2.4, "channel", 2],
	[6.0, "shot", "ir_a_ultn_1030"],
	[6.1, "channel", 0],
	[7.5, "shot", "ir_b_dtv_ultn_1030"],
	[7.6, "gcs_fov", 2],
	[7.7, "channel", 2],
	[10.5, "shot", "ir_c_naro_1030"],
	[10.6, "cmd", "clock 22:30"],
	[13.0, "shot", "ir_d_naro_2230"],
	[13.1, "channel", 1],
	[16.0, "shot", "ir_e_lltv_naro_2230"],
	[16.1, "gcs_fov", 1],
	[18.5, "shot", "ir_f_lltv_medm_2230"],
	[18.6, "quit", null],
]


## Strike tour: `-- --capture=dir --tour=strike`. Hunter loadout, aircraft
## placed in a 2.8 km orbit round the town; Hellfire on one house, then a
## GBU-12 on another. "await_impact" holds the script clock until the
## round lands, so the shots after it are timed from the impact.
var _script_strike := [
	[1.0, "cmd", "clock 10:30"],
	[1.1, "cmd", "loadout hunter"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_house", 0],
	[1.6, "gcs_fov", 2],
	[1.7, "page", "sms"],
	[1.8, "select", 1],
	[1.9, "arm", true],
	[2.0, "lase", true],
	[5.0, "shot", "s0_before_naro"],
	[5.1, "release", null],
	[7.0, "shot", "s1_hellfire_away"],
	[7.1, "await_impact", null],
	[7.4, "shot", "s2_hf_impact_0s3"],
	[7.5, "channel", 2],
	[8.3, "shot", "s2b_hf_ir_1s2"],
	[8.4, "channel", 0],
	[9.0, "shot", "s3_hf_impact_1s9"],
	[12.0, "shot", "s4_hf_impact_5s"],
	[12.1, "lase", false],
	[12.2, "cue_house", 1],
	[12.25, "place_inbound", 2200.0],
	[12.3, "select", 2],
	[12.4, "lase", true],
	[16.0, "shot", "s5_gbu_before"],
	[16.1, "release", null],
	[16.2, "await_impact", null],
	[16.5, "shot", "s6_gbu_impact_0s3"],
	[17.2, "shot", "s7_gbu_impact_1s"],
	[19.2, "shot", "s8_gbu_impact_3s"],
	[19.3, "channel", 2],
	[22.0, "shot", "s9_gbu_ir_6s"],
	[22.1, "channel", 0],
	[30.0, "shot", "s10_gbu_14s"],
	[30.1, "gcs_fov", 1],
	[33.0, "shot", "s11_gbu_medm_17s"],
	[33.1, "lase", false],
	[33.2, "quit", null],
]
## Strike performance: `--tour=strikeperf`. The GBU-12 run-in of the strike
## tour without screenshots (saving a PNG stalls the frame), logging every
## frame from 3 s before release to 40 s after the impact; per-second
## summaries are printed at the end (PERF lines).
var _script_strikeperf := [
	[1.0, "cmd", "clock 10:30"],
	[1.1, "cmd", "loadout hunter"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_house", 1],
	[1.6, "gcs_fov", 2],
	[1.7, "place_inbound", 2200.0],
	[1.8, "select", 2],
	[1.9, "arm", true],
	[2.0, "lase", true],
	[6.0, "perf_start", null],
	[9.0, "release", null],
	[9.1, "perf_mark", "release"],
	[9.2, "await_impact", null],
	[9.3, "perf_mark", "impact"],
	[49.3, "perf_report", null],
	[49.4, "quit", null],
]
## Baseline performance: `--tour=baseperf`. The usual mission picture
## (2.8 km orbit round the town, sensor at NARO on it), then segments of
## 4 s with one subsystem switched off at a time (then back on), so the
## per-segment frame times show what each costs. PERFSEG lines at the end.
var _script_baseperf := [
	[1.0, "cmd", "clock 10:30"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_house", 0],
	[1.6, "gcs_fov", 2],
	[6.0, "perf_start", null],
	[6.0, "seg", "all on"],
	[10.0, "seg", "people off"], [10.0, "toggle", ["people", false]],
	[12.0, "seg", "traffic off"], [12.0, "toggle", ["people", true]], [12.0, "toggle", ["traffic", false]],
	[14.0, "seg", "all on 2"], [14.0, "toggle", ["traffic", true]],
	[18.0, "seg", "gcs panels off"], [18.0, "toggle", ["panels", false]],
	[22.0, "seg", "nose camera off"], [22.0, "toggle", ["panels", true]], [22.0, "toggle", ["nose", false]],
	[26.0, "seg", "vegetation off"], [26.0, "toggle", ["nose", true]], [26.0, "toggle", ["veg", false]],
	[30.0, "seg", "town off"], [30.0, "toggle", ["veg", true]], [30.0, "toggle", ["town", false]],
	[34.0, "seg", "shadows off"], [34.0, "toggle", ["town", true]], [34.0, "toggle", ["shadows", false]],
	[38.0, "seg", "terrain off"], [38.0, "toggle", ["shadows", true]], [38.0, "toggle", ["terrain", false]],
	[42.0, "seg", "sensor video off"], [42.0, "toggle", ["terrain", true]], [42.0, "toggle", ["sensor_vp", false]],
	[46.0, "seg", "IR channel"], [46.0, "toggle", ["sensor_vp", true]], [46.0, "channel", 2],
	[50.0, "seg", "all on 3"], [50.0, "channel", 0],
	[54.0, "perf_report", null],
	[54.1, "quit", null],
]
## Crowd check: `--tour=people`. ULTN on a walker (two shots 0.4 s apart:
## the walk must animate), IR, then a knock-down next to them.
var _script_people := [
	[1.0, "cmd", "clock 10:30"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_walker", 0],
	[1.6, "gcs_fov", 3],
	[4.0, "cue_walker", 0],
	[4.5, "shot", "p0_walker_ultn"],
	[4.9, "shot", "p1_walker_ultn_0s4"],
	[5.0, "channel", 2],
	[7.0, "cue_walker", 0],
	[7.5, "shot", "p2_walker_ir"],
	[7.6, "channel", 0],
	[7.7, "blast_near_walker", 0],
	[8.5, "shot", "p3_knocked"],
	[8.6, "gcs", false],
	[8.7, "closeup", 1],
	[9.5, "shot", "p4_closeup_walker"],
	[9.6, "closeup", 0],
	[10.0, "shot", "p5_closeup_down"],
	[10.1, "quit", null],
]
## Mission framework: `--mission=m01 --tour=mission`. Tour time is game time
## (SKIP compresses it). The start with its radio call, the courier coming out
## (NARO, ULTN), a PID over the radio, then the mission is ended to shoot the
## debrief.
var _script_mission := [
	[0.5, "rec_start", null],
	[3.0, "shot", "q0_mission_start"],
	[3.1, "mission_skip", null],
	[190.0, "shot", "q1_intel_call"],
	[190.1, "mission_skip", null],
	[482.0, "cue_actor", "courier"],
	[482.1, "gcs_fov", 2],
	[486.0, "cue_actor", "courier"],
	[487.0, "shot", "q2_courier_naro"],
	[487.1, "gcs_fov", 3],
	[487.2, "zoom_to", 0.4],
	[489.0, "cue_actor", "courier"],
	[489.5, "track", null],
	[495.0, "shot", "q3_courier_tracked"],
	[495.1, "mission_reply", "PID"],
	[497.0, "shot", "q4_comms_pid"],
	[497.1, "follow", null],
	[497.2, "mission_skip", null],
	[640.0, "gcs_fov", 2],
	[700.0, "shot", "q5_pickup_tracked_naro"],
	[700.05, "rec_stop", "radio_in_game"],
	[700.1, "mission_end", null],
	[712.0, "shot", "q6_debrief"],
	[712.5, "quit", null],
]
## Mission 2: `--mission=m02 --tour=mission2`. "wait_event" holds the tour
## clock until the mission event has fired (times after it are offsets), so
## the shots land on the story whatever the traffic does: JACKAL out of
## CHARLIE (NARO, tracked at ULTN, PID), the switch to the pickup, the window
## on the open road, clearance, a lased Hellfire, the impact, the debrief.
var _script_mission2 := [
	[0.5, "rec_start", null],
	[3.0, "shot", "r0_mission_start"],
	[3.1, "mission_skip", null],
	[3.2, "wait_event", "out"],
	[4.0, "cue_actor", "jackal"],
	[4.1, "gcs_fov", 2],
	[8.0, "cue_actor", "jackal"],
	[9.0, "shot", "r1_jackal_naro"],
	[9.1, "gcs_fov", 3],
	[9.2, "zoom_to", 0.4],
	[11.0, "cue_actor", "jackal"],
	[11.5, "track", null],
	[17.0, "shot", "r2_jackal_tracked"],
	[17.1, "mission_reply", "PID"],
	[19.0, "shot", "r3_comms_pid"],
	[19.1, "follow", null],
	[19.2, "gcs_fov", 2],
	[19.3, "mission_skip", null],
	[19.4, "wait_event", "depart2"],
	[20.0, "cue_actor", "jackal"],
	[20.5, "track_new", null],
	[24.0, "shot", "r4_pickup_naro"],
	[24.1, "mission_reply", "SWITCH"],
	[24.2, "follow", null],
	[24.3, "mission_skip", null],
	[24.4, "wait_event", "window"],
	[26.5, "track_new", null],
	[27.0, "gcs_fov", 3],
	[30.0, "shot", "r5_window_ultn"],
	[30.1, "arm", true],
	[30.2, "lase", true],
	[31.0, "mission_reply", "CLEAR"],
	[33.0, "shot", "r6_cleared"],
	[33.1, "release_cleared", null],
	[33.2, "await_impact", null],
	[33.6, "shot", "r7_impact"],
	[36.0, "channel", 2],
	[36.5, "shot", "r8_impact_ir"],
	[36.6, "channel", 0],
	[45.0, "shot", "r9_after"],
	[45.05, "rec_stop", "radio_m02"],
	[56.0, "shot", "r10_debrief"],
	[56.5, "quit", null],
]
## Mission 3: `--mission=m03 --tour=mission3`. The emplacement team digging
## at NARO / ULTN / IR, the IED report, DUSTY holding short, the disturbed
## earth after they leave, the team followed home, the house reported, EOD.
var _script_mission3 := [
	[0.5, "rec_start", null],
	[3.0, "shot", "t0_mission_start"],
	[3.1, "mission_skip", null],
	[3.2, "wait_event", "dig"],
	[4.0, "cue_actor", "digger"],
	[4.1, "gcs_fov", 2],
	[9.0, "cue_actor", "digger"],
	[10.0, "shot", "t1_dig_naro"],
	[10.1, "gcs_fov", 3],
	[13.0, "shot", "t2_dig_ultn"],
	[13.1, "channel", 2],
	[16.0, "shot", "t3_dig_ir"],
	[16.1, "channel", 0],
	[16.2, "mission_reply", "IED"],
	[18.0, "shot", "t4_reported"],
	[18.1, "mission_skip", null],
	[18.2, "wait_event", "halt"],
	[19.0, "cue_actor", "dusty1"],
	[19.1, "gcs_fov", 2],
	[24.0, "cue_actor", "dusty1"],
	[25.0, "shot", "t5_dusty_holding"],
	[25.1, "mission_skip", null],
	[25.2, "wait_event", "away"],
	[26.0, "cue_place", "ied_site"],
	[26.1, "gcs_fov", 3],
	[30.0, "shot", "t6_disturbed_earth"],
	[30.1, "cue_actor", "teamcar"],
	[30.2, "gcs_fov", 2],
	[31.0, "track_new", null],
	[31.1, "follow", null],
	[31.2, "mission_skip", null],
	[31.3, "wait_event", "home"],
	[40.0, "cue_place", "team_house"],
	[40.1, "gcs_fov", 2],
	[45.0, "shot", "t7_home"],
	[45.1, "mission_reply", "REPORT"],
	[47.0, "shot", "t8_bedown_reported"],
	[47.05, "rec_stop", "radio_m03"],
	[47.1, "mission_skip", null],
	[47.2, "wait_event", "eod"],
	[60.0, "shot", "t9_debrief"],
	[60.5, "quit", null],
]
## Mission 5: `--mission=m05 --tour=mission5`. Compound DELTA before the
## bomb (NARO), the impact (NARO, IR), the damage at NARO / ULTN / IR once the
## dust thins, the BDA form, the truck tracked and struck under clearance, the
## final BDA, the debrief.
var _script_mission5 := [
	[0.5, "rec_start", null],
	[3.0, "shot", "w0_mission_start"],
	[3.1, "mission_skip", null],
	[3.2, "wait_event", "inbound"],
	[4.0, "cue_place", "dz"],
	[4.1, "gcs_fov", 2],
	[9.0, "shot", "w1_delta_naro"],
	[9.1, "wait_event", "impact"],
	[9.4, "shot", "w2_impact"],
	[11.0, "shot", "w3_fireball"],
	[11.1, "channel", 2],
	[12.5, "shot", "w4_fireball_ir"],
	[12.6, "channel", 0],
	[35.0, "shot", "w5_damage_naro"],
	[35.1, "gcs_fov", 3],
	[38.0, "shot", "w6_damage_ultn"],
	[38.1, "channel", 2],
	[40.0, "shot", "w7_damage_ir"],
	[40.1, "channel", 0],
	[40.2, "gcs_fov", 2],
	[41.0, "bda_fill", false],
	[42.0, "shot", "w8_bda_form"],
	[42.1, "bda_send", null],
	[44.0, "shot", "w9_bda_sent"],
	[44.1, "cue_actor", "truck"],
	[44.2, "gcs_fov", 3],
	[45.0, "track_new", null],
	[52.0, "shot", "w10_truck_tracked"],
	[52.1, "arm", true],
	[52.2, "lase", true],
	[53.0, "mission_reply", "CLEAR"],
	[55.0, "shot", "w11_cleared"],
	[55.1, "release_cleared", null],
	[55.2, "await_impact", null],
	[55.6, "shot", "w12_truck_impact"],
	[58.0, "channel", 2],
	[58.5, "shot", "w13_truck_ir"],
	[58.6, "channel", 0],
	[58.7, "gcs_fov", 2],
	[85.0, "shot", "w14_truck_after"],
	[85.1, "bda_fill", true],
	[86.0, "shot", "w15_final_form"],
	[86.1, "bda_send", null],
	[86.2, "rec_stop", "radio_m05"],
	[96.0, "shot", "w16_debrief"],
	[96.5, "quit", null],
]
## Mission 4: `--mission=m04 --tour=mission4`. The patrol ambushed (MEDM),
## the 9-line card, the readback, line 6 cued at NARO / ULTN / IR with the
## fighters' muzzle flashes, CONTACT, the wait for a run-in inside the final
## attack heading, clearance, a lased Hellfire on the gun, the debrief.
var _script_mission4 := [
	[0.5, "rec_start", null],
	[3.0, "shot", "v0_mission_start"],
	[3.1, "mission_skip", null],
	[3.2, "wait_event", "ambush"],
	[4.0, "cue_actor", "viper1"],
	[4.1, "gcs_fov", 1],
	[9.0, "shot", "v1_ambush_medm"],
	[9.1, "wait_event", "dismount"],
	[10.0, "cue_actor", "viper1"],
	[10.1, "gcs_fov", 3],
	[14.0, "shot", "v2_patrol_ultn"],
	[14.1, "wait_event", "nine_line"],
	[16.0, "shot", "v3_nine_line_card"],
	[16.1, "mission_reply", "READBACK"],
	[17.0, "card_cue", null],
	[17.1, "gcs_fov", 2],
	[22.0, "shot", "v4_line6_naro"],
	[22.6, "shot", "v4b_line6_naro"],
	[23.0, "cue_place", "mg_pos"],
	[23.1, "gcs_fov", 3],
	[26.0, "shot", "v5_gun_ultn"],
	[26.1, "flash_hold", null],
	[27.3, "shot", "v5b_gun_flash_ultn"],
	[27.4, "channel", 2],
	[29.0, "shot", "v6_gun_flash_ir"],
	[29.05, "flash_release", null],
	[29.1, "channel", 0],
	[29.2, "cue_actor", "gunner"],
	[29.6, "mission_reply", "CONTACT"],
	[30.0, "shot", "v7_contact"],
	[30.1, "arm", true],
	[30.2, "wait_fah", "gunner"],
	[31.0, "cue_actor", "gunner"],
	[31.5, "lase", true],
	[32.0, "mission_reply", "CLEAR"],
	[33.0, "shot", "v8_cleared"],
	[33.1, "release_cleared", null],
	[33.2, "await_impact", null],
	[33.6, "shot", "v9_impact"],
	[36.0, "channel", 2],
	[36.5, "shot", "v10_impact_ir"],
	[36.6, "channel", 0],
	[44.0, "shot", "v11_after"],
	[44.05, "rec_stop", "radio_m04"],
	[44.1, "mission_skip", null],
	[44.2, "wait_event", "clear"],
	[56.0, "shot", "v12_debrief"],
	[56.5, "quit", null],
]
## Collateral estimate: `--tour=cde` (free flight, default hf4 loadout). A
## walker in town tracked at ULTN, master arm on: the HUD's weapon line shows
## the CDE level and the counts; then the same at the busiest market spot.
var _script_cde := [
	[1.0, "cmd", "clock 10:00"],
	[1.3, "place_near_town", 2800.0],
	[3.0, "cue_walker", 0],
	[3.1, "gcs_fov", 3],
	[5.0, "cue_walker", 0],
	[5.5, "track", null],
	[5.6, "arm", null],
	[9.0, "shot", "c0_track_cde"],
	[9.1, "gcs_fov", 2],
	[11.0, "shot", "c1_track_cde_naro"],
	[11.1, "quit", null],
]
## Ground life: `--tour=life`. Men walking to the town mosque before
## maghrib (MEDM, NARO, IR), a car in town at ULTN (DTV, IR: engine heat),
## the town in IR at night (people and engines warm on cold ground).
var _script_life := [
	[1.0, "cmd", "clock 18:30"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_mosque", null],
	[1.6, "gcs_fov", 1],
	[6.0, "shot", "l0_mosque_medm"],
	[6.1, "gcs_fov", 2],
	[9.0, "shot", "l1_mosque_naro"],
	[9.1, "cue_mosque", "door"],
	[9.2, "gcs_fov", 3],
	[11.5, "shot", "l1b_mosque_door_ultn"],
	[11.6, "channel", 2],
	[13.0, "shot", "l2_mosque_door_ir"],
	[13.1, "channel", 0],
	[13.2, "cue_vehicle", 0],
	[13.3, "gcs_fov", 3],
	[15.5, "cue_vehicle", 0],
	[16.0, "shot", "l3_car_ultn"],
	[16.1, "channel", 2],
	[17.5, "cue_vehicle", 0],
	[18.0, "shot", "l4_car_ir"],
	[18.1, "cmd", "clock 22:30"],
	[18.2, "gcs_fov", 1],
	[18.3, "cue_mosque", null],
	[22.0, "shot", "l5_town_night_ir"],
	[22.1, "gcs_fov", 2],
	[25.0, "shot", "l6_town_night_ir_naro"],
	# After maghrib: the men come out of the mosque and stand around the door
	# for a few minutes (time x10 while they're inside; tour time is game time).
	[25.1, "channel", 0],
	[25.2, "cmd", "clock 18:58"],
	[25.3, "cue_mosque", "door"],
	[25.4, "gcs_fov", 2],
	[25.6, "cmd", "time 10"],
	[325.0, "cmd", "time 1"],
	[325.1, "cue_mosque", "door"],
	[328.0, "shot", "l7_after_prayer_naro"],
	[328.1, "gcs_fov", 3],
	[331.0, "shot", "l8_after_prayer_ultn"],
	[331.1, "channel", 2],
	[333.0, "shot", "l9_after_prayer_ir"],
	[333.1, "quit", null],
]
## Precision check (CLAUDE.md: test jitter at the map edge, max zoom):
## `--tour=edge`. The same geometry twice: an orbit of 3 km round a ground
## point at the play-area corner (19 km E, 19 km S), then round the map
## centre; GEO stare at the point at ULTN (0.5 deg). Per frame, the stare
## point's screen position in the sensor viewport is logged; JIT lines give
## its spread (px) and the largest frame-to-frame jump, which float32 noise
## would show as a jump of a pixel or more. Shots at both places.
var _script_edge := [
	[1.0, "cmd", "clock 10:30"],
	[1.2, "orbit_point", Vector3(19000, 0, 19000)],
	[1.5, "gcs_fov", 3],
	[5.0, "jit_start", "corner 19 km E 19 km S"],
	[9.0, "jit_report", null],
	[9.1, "shot", "e0_corner_ultn"],
	[9.2, "orbit_point", Vector3(300, 0, -300)],
	[13.0, "jit_start", "map centre"],
	[17.0, "jit_report", null],
	[17.1, "shot", "e1_centre_ultn"],
	[17.2, "quit", null],
]
## Datalink: `--tour=datalink --link=sat` (or los). The town at NARO with a
## still picture, the same during a fast and a slow slew (blocks, smear),
## a forced dropout (frozen frame, then corrupt blocks), and the measured
## time from a FOV command to the picture showing it.
var _script_datalink := [
	[1.0, "cmd", "clock 10:30"],
	[1.2, "orbit_point", Vector3(-4100, 0, 1600)],
	[1.5, "gcs_fov", 2],
	[8.0, "link_stats", null],
	[8.1, "shot", "d0_still_naro"],
	[8.2, "slew_for", [3.0, 14.0, 4.0]],
	[10.0, "shot", "d1_fast_slew"],
	[10.1, "link_stats", null],
	[12.5, "slew_for", [3.0, 3.0, 1.0]],
	[14.5, "shot", "d2_slow_slew"],
	[14.6, "link_stats", null],
	[18.0, "shot", "d3_settled"],
	[18.1, "link_drop", 1.0],
	[18.5, "shot", "d4_dropout_frozen"],
	[19.9, "shot", "d5_after_dropout"],
	[22.0, "link_probe", 1],
	[26.0, "link_probe", -1],
	[30.0, "link_stats", null],
	[30.1, "channel", 2],
	[34.0, "slew_for", [2.0, 10.0, 0.0]],
	[35.5, "shot", "d6_ir_slew"],
	[38.0, "quit", null],
]
## Frame times around a fast slew and a forced dropout, no screenshots
## (`--tour=datalinkperf --link=sat`): PERF lines per second.
var _script_datalinkperf := [
	[1.0, "cmd", "clock 10:30"],
	[1.2, "orbit_point", Vector3(-4100, 0, 1600)],
	[1.5, "gcs_fov", 2],
	[6.0, "perf_start", null],
	[8.0, "slew_for", [2.0, 14.0, 4.0]],
	[12.0, "link_drop", 1.0],
	[16.0, "perf_report", null],
	[16.5, "quit", null],
]
## Phase B content: `--tour=world`. The tactical map zoomed out over the
## whole 40 km play area, then each village (data/world/villages.json) at
## NARO from a 3 km orbit, and the river extension 6 km south of V1.
var _script_world := [
	[1.0, "cmd", "clock 10:30"],
	[1.2, "map_view", [Vector2(0, 0), 110.0]],
	[3.0, "shot", "w0_map_play_area"],
	[3.1, "map_view", null],
	[3.2, "orbit_point", Vector3(-6500, 0, 14700)],
	[3.3, "gcs_fov", 2],
	[8.0, "shot", "w1_village_south_naro"],
	[8.1, "orbit_point", Vector3(15500, 0, -3000)],
	[13.0, "shot", "w2_village_east_naro"],
	[13.1, "orbit_point", Vector3(-18200, 0, 1300)],
	[18.0, "shot", "w3_village_west_naro"],
	[18.1, "gcs_fov", 1],
	[21.0, "shot", "w4_village_west_medm"],
	[21.1, "orbit_point", Vector3(-5640, 0, 20510)],
	[26.0, "shot", "w5_river_extension_medm"],
	[26.1, "quit", null],
]
## Effects check: `--tour=fxtest` (EO with fog on/off, IR) of a frozen
## fireball + scorch next to the town centre.
var _script_fxtest := [
	[1.0, "cmd", "clock 10:30"],
	[1.3, "place_near_town", 2800.0],
	[1.5, "cue_house", 0],
	[1.6, "gcs_fov", 2],
	[4.0, "fx_impact", null],
	[4.1, "shot", "fx_0s1"],
	[4.11, "gcs", false],
	[4.12, "closeup_impact", null],
	[4.2, "shot", "fx_close_0s2"],
	[4.21, "gcs", true],
	[4.25, "shot", "fx_0s25"],
	[4.5, "shot", "fx_0s5"],
	[5.0, "shot", "fx_1s0"],
	[7.0, "shot", "fx_3s0"],
	[7.1, "channel", 2],
	[8.0, "shot", "fx_ir_4s"],
	[8.1, "channel", 0],
	[10.0, "shot", "fx_6s"],
	[16.0, "shot", "fx_12s"],
	[16.1, "quit", null],
]
var _hold := false
var _slew: Array = []
var _slew_t := 0.0
var _probe_t0 := 0
var _probe_fov := 0.0
var _wait_ev := ""                ## a mission event the tour waits for
var _wait_fah := ""               ## an actor: hold until the run-in to it is inside the 9-line's attack heading
var _perf_on := false
var _perf: Array = []             ## per frame: {t, ms, proc, phys, draws, prims, bodies, gpu_s, gpu_ir}
var _perf_t0 := 0
var _perf_marks := {}
var _seg := ""                    ## current baseperf segment label
var _seg_t0 := 0.0
var _release_failed := false
var _events_seen := 0
var _houses_cued: Array = []
var _last_cue := Vector3.ZERO


func _ready() -> void:
	if "--tour=ir" in OS.get_cmdline_user_args():
		_script = _script_ir
	if "--tour=fxtest" in OS.get_cmdline_user_args():
		_script = _script_fxtest
	if "--tour=strike" in OS.get_cmdline_user_args():
		_script = _script_strike
	if "--tour=strikeperf" in OS.get_cmdline_user_args():
		_script = _script_strikeperf
	if "--tour=baseperf" in OS.get_cmdline_user_args():
		_script = _script_baseperf
	if "--tour=people" in OS.get_cmdline_user_args():
		_script = _script_people
	if "--tour=cde" in OS.get_cmdline_user_args():
		_script = _script_cde
	if "--tour=mission" in OS.get_cmdline_user_args():
		_script = _script_mission
	if "--tour=mission2" in OS.get_cmdline_user_args():
		_script = _script_mission2
	if "--tour=mission3" in OS.get_cmdline_user_args():
		_script = _script_mission3
	if "--tour=mission4" in OS.get_cmdline_user_args():
		_script = _script_mission4
	if "--tour=mission5" in OS.get_cmdline_user_args():
		_script = _script_mission5
	if "--tour=life" in OS.get_cmdline_user_args():
		_script = _script_life
	if "--tour=edge" in OS.get_cmdline_user_args():
		_script = _script_edge
	if "--tour=datalink" in OS.get_cmdline_user_args():
		_script = _script_datalink
	if "--tour=datalinkperf" in OS.get_cmdline_user_args():
		_script = _script_datalinkperf
	if "--tour=world" in OS.get_cmdline_user_args():
		_script = _script_world
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ticks="):
			Engine.physics_ticks_per_second = int(a.split("=")[1])
			print("TOUR physics ticks ", Engine.physics_ticks_per_second)
	# GPU timing for the shot log (both the main and the sensor viewport).
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	if scene.gcs:
		RenderingServer.viewport_set_measure_render_time(scene.gcs.video.viewport.get_viewport_rid(), true)
		RenderingServer.viewport_set_measure_render_time(scene.gcs.video.ir_viewport.get_viewport_rid(), true)


func _process(delta: float) -> void:
	if _perf_on:
		_perf_sample(delta)
	if _slew_t > 0.0:
		_slew_t -= delta
		scene.gcs.turret.slew(float(_slew[1]), float(_slew[2]), scene.gcs.video.size.y)
		if _slew_t <= 0.0:
			print("TOUR slew done, encoder q %.2f" % scene.gcs.video.link_quality)
	if _probe_t0 > 0:
		var f := float(scene.gcs.video.shown_camera()[1])
		if absf(f - _probe_fov) > 0.01 * _probe_fov:
			print("TOUR link: FOV command to picture %.0f ms" % ((Time.get_ticks_usec() - _probe_t0) / 1000.0))
			_probe_t0 = 0
	if _jit != null:
		_jit_sample()
	if _hold:
		var fx = scene.world.effects if "effects" in scene.world else null
		if fx and fx.events.size() > _events_seen:
			_hold = false
			print("TOUR impact: ", fx.events[fx.events.size() - 1])
			for ch in fx.get_children():
				if ch is MeshInstance3D or ch is GPUParticles3D:
					var gi := ch as GeometryInstance3D
					print("TOUR fx child ", ch.get_class(), " at ", gi.global_position, " visible ", gi.visible, " aabb ", gi.get_aabb(), " mat ", gi.material_override)
		else:
			return
	if _wait_ev != "":
		if scene.mission == null or not scene.mission.result.is_empty():
			_wait_ev = ""                   # mission over: run on to the debrief shot
		elif scene.mission._fired.has(_wait_ev):
			print("TOUR event %s at mission %.1f min" % [_wait_ev, scene.mission.t / 60.0])
			_wait_ev = ""
		else:
			return
	if _wait_fah != "":
		var md: MissionDirector = scene.mission
		if md == null or not md.result.is_empty():
			_wait_fah = ""
		else:
			var ah := md.attack_heading(md.actor_pos(_wait_fah))
			# 8 deg inside the window: time for the clearance and the release.
			if md.in_fah(ah) and md.in_fah(fposmod(ah + 8.0, 360.0)) and md.in_fah(fposmod(ah - 8.0, 360.0)):
				print("TOUR attack heading %03d inside the FAH at mission %.1f min" % [roundi(ah), md.t / 60.0])
				_wait_fah = ""
			else:
				return
	_t += delta
	while _step < _script.size() and _t >= float(_script[_step][0]):
		_run(_script[_step])
		_step += 1


var _perf_last := 0
var _debris_ms: Array = []


var _ticks := 0


func _physics_process(_delta: float) -> void:
	_ticks += 1


var _jit = null                   ## Array of Vector2 screen positions while sampling
var _jit_label := ""
var _jit_point := Vector3.ZERO


func _jit_sample() -> void:
	var cam: Camera3D = scene.gcs.turret.camera
	if cam == null or not cam.is_inside_tree():
		return
	(_jit as Array).append(cam.unproject_position(_jit_point) - cam.get_viewport().get_visible_rect().size * 0.5)


func _jit_report() -> void:
	var a: Array = _jit
	_jit = null
	if a.size() < 3:
		print("JIT %s: no samples" % _jit_label)
		return
	var mean := Vector2.ZERO
	for v: Vector2 in a:
		mean += v
	mean /= a.size()
	var sd := 0.0
	var jump := 0.0
	var jump2 := 0.0
	for i in a.size():
		sd += ((a[i] as Vector2) - mean).length_squared()
		if i > 0:
			jump = maxf(jump, ((a[i] as Vector2) - (a[i - 1] as Vector2)).length())
		if i > 1:
			# Second difference: smooth motion (the turret's own slew) cancels,
			# noise does not.
			jump2 = maxf(jump2, ((a[i] as Vector2) - 2.0 * (a[i - 1] as Vector2) + (a[i - 2] as Vector2)).length())
	var ac: Aircraft = scene.aircraft
	print("JIT %s: %d frames, aircraft at (%.0f, %.0f) km, mean offset (%.2f, %.2f) px, spread %.3f px, max frame-to-frame %.3f px, max 2nd difference %.3f px" % [
		_jit_label, a.size(), ac.fm.position.x / 1000.0, -ac.fm.position.z / 1000.0, mean.x, mean.y, sqrt(sd / a.size()), jump, jump2])


func _perf_sample(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var ticks := _ticks
	_ticks = 0
	var fx = scene.world.effects if "effects" in scene.world else null
	var bodies := 0
	var awake := 0
	if fx:
		bodies = fx.debris_bodies
		awake = fx.debris_awake
		if awake > 0 and ticks > 0:
			_debris_ms.append(fx.debris_script_ms)
	var gs := 0.0
	var gi := 0.0
	var cs := 0.0
	if scene.gcs_mode:
		cs = RenderingServer.viewport_get_measured_render_time_cpu(scene.gcs.video.viewport.get_viewport_rid())
		gs = RenderingServer.viewport_get_measured_render_time_gpu(scene.gcs.video.viewport.get_viewport_rid())
		gi = RenderingServer.viewport_get_measured_render_time_gpu(scene.gcs.video.ir_viewport.get_viewport_rid())
	_perf.append({"t": (now - _perf_t0) / 1e6, "ms": (now - _perf_last) / 1000.0,
		"proc": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"phys": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"draws": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"prims": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"bodies": bodies, "awake": awake, "gpu_s": gs, "gpu_ir": gi, "ticks": ticks, "frame": Engine.get_process_frames(),
		"seg": _seg, "seg_t": (now - _perf_t0) / 1e6 - _seg_t0, "cpu_s": cs})
	_perf_last = now


## Per second of the log: frame time avg / worst, process and physics time,
## draw calls, debris bodies (awake), sensor and IR GPU time.
func _perf_report() -> void:
	_perf_on = false
	if _seg != "":
		_perf_report_segments()
		return
	print("PERF marks ", _perf_marks)
	if not _debris_ms.is_empty():
		var sm := 0.0
		for x: float in _debris_ms:
			sm += x
		print("PERF debris script per tick: mean %.2f ms, max %.2f ms over %d ticks" % [sm / _debris_ms.size(), _debris_ms.max(), _debris_ms.size()])
	var t_imp: float = _perf_marks.get("impact", 0.0)
	var buckets := {}
	for f: Dictionary in _perf:
		var k := int(floor(float(f.t) - t_imp))
		if not buckets.has(k):
			buckets[k] = []
		buckets[k].append(f)
	for f: Dictionary in _perf:
		if (float(f.t) > t_imp - 0.3 and float(f.t) < t_imp + 0.3) or float(f.ms) > 45.0:
			print("PERF frame t%+.3f  #%d  %.1f ms  ticks %d  draws %d  bodies %d  awake %d" % [float(f.t) - t_imp, int(f.frame), float(f.ms), int(f.ticks), int(f.draws), int(f.bodies), int(f.awake)])
	var keys := buckets.keys()
	keys.sort()
	print("PERF  sec  frames  avg_ms  worst_ms  ticks/f  phys_ms  draws  prims_k  bodies  awake  gpu_sensor  gpu_ir")
	for k: int in keys:
		var a: Array = buckets[k]
		var s := {"ms": 0.0, "proc": 0.0, "phys": 0.0, "draws": 0.0, "prims": 0.0, "gpu_s": 0.0, "gpu_ir": 0.0, "ticks": 0.0}
		var worst := 0.0
		var bodies := 0
		var awake := 0
		for f: Dictionary in a:
			for key in s:
				s[key] += float(f[key])
			worst = maxf(worst, float(f.ms))
			bodies = maxi(bodies, int(f.bodies))
			awake = maxi(awake, int(f.awake))
		var n := float(a.size())
		print("PERF %4d  %6d  %6.1f  %8.1f  %7.2f  %7.1f  %5.0f  %7.0f  %6d  %5d  %10.1f  %6.1f" % [k, a.size(), s.ms / n, worst,
			s.ticks / n, s.phys / n, s.draws / n, s.prims / n / 1000.0, bodies, awake, s.gpu_s / n, s.gpu_ir / n])


## Per segment (first second skipped: toggles settle): mean / p50 / p95 /
## worst frame, physics ticks per frame, draw calls, sensor viewport render
## CPU and GPU time.
func _perf_report_segments() -> void:
	if scene.world.get("traffic"):
		print("PERFTRAFFIC  %d vehicles: sim %.2f ms (lanes %.2f) + buffers %.2f ms per physics tick" % [scene.world.traffic.vehicles.size(),
			scene.world.traffic.sim_ms, scene.world.traffic.lanes_ms, scene.world.traffic.write_ms])
	if scene.world.get("people"):
		print("PERFPEOPLE  %d people: %.2f ms per physics tick; %s" % [scene.world.people.persons.size(), scene.world.people.sim_ms,
			str(scene.world.people.census())])
	var secs := (Time.get_ticks_usec() - _perf_t0) / 1e6
	print("PERFUI  %-18s %7s %8s %8s %9s" % ["draw", "calls/s", "mean ms", "worst", "ms per s"])
	for k: String in GcsPanel.prof:
		var e: Array = GcsPanel.prof[k]
		print("PERFUI  %-18s %7.1f %8.2f %8.2f %9.1f" % [k, float(e[0]) / secs, float(e[1]) / maxf(float(e[0]), 1.0), float(e[2]), float(e[1]) / secs])
	var order: Array = []
	var by := {}
	for f: Dictionary in _perf:
		if float(f.seg_t) < 1.0:
			continue
		if not by.has(f.seg):
			by[f.seg] = []
			order.append(f.seg)
		by[f.seg].append(f)
	print("PERFSEG  %-18s %6s %6s %6s %6s %7s %6s %7s %7s %7s" % ["segment", "fps", "mean", "p50", "p95", "worst", "ticks", "draws", "cpu_vp", "gpu_vp"])
	for k: String in order:
		var a: Array = by[k]
		var ms: Array = a.map(func(f: Dictionary) -> float: return float(f.ms))
		ms.sort()
		var n := ms.size()
		var sum := 0.0
		var tk := 0.0
		var dr := 0.0
		var cv := 0.0
		var gv := 0.0
		for f: Dictionary in a:
			sum += float(f.ms)
			tk += float(f.ticks)
			dr += float(f.draws)
			cv += float(f.cpu_s)
			gv += float(f.gpu_s)
		print("PERFSEG  %-18s %6.0f %6.1f %6.1f %6.1f %7.1f %6.2f %7.0f %7.2f %7.2f" % [k, 1000.0 * n / sum, sum / n, ms[n / 2],
			ms[mini(int(n * 0.95), n - 1)], ms[n - 1], tk / n, dr / n, cv / n, gv / n])


func _toggle(what: String, on: bool) -> void:
	var w: Node = scene.world
	var g: Node = scene.gcs
	match what:
		"people":
			if w.people:
				w.people.visible = on
				w.people.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
		"panels":
			for c: Control in [g.flight, g.autopilot, g.stores, g.sensor, g.map, g.log_panel]:
				c.visible = on
				c.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
		"nose":
			for vp in g.flight.find_children("*", "SubViewport", true, false):
				(vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
		"traffic":
			if w.get("traffic"):
				w.traffic.visible = on
				w.traffic.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
		"veg":
			w.vegetation.visible = on
		"town":
			w.town.visible = on
		"shadows":
			w.sun.shadow_enabled = on
		"terrain":
			w.terrain.visible = on
		"sensor_vp":
			(g.video.viewport as SubViewport).render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


func _mouse_button(pos: Vector2, pressed: bool) -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.position = pos
	return mb


func _run(s: Array) -> void:
	var cam: CameraRig = scene.cam
	match s[1]:
		"shot":
			var img := get_viewport().get_texture().get_image()
			var path := out_dir.path_join(str(s[2]) + ".png")
			img.save_png(path)
			var rs_vp := get_viewport().get_viewport_rid()
			var sensor_gpu := 0.0
			var ir_gpu := 0.0
			if scene.gcs_mode:
				sensor_gpu = RenderingServer.viewport_get_measured_render_time_gpu(scene.gcs.video.viewport.get_viewport_rid())
				ir_gpu = RenderingServer.viewport_get_measured_render_time_gpu(scene.gcs.video.ir_viewport.get_viewport_rid())
			print("saved ", path, "  fps %d  process %.1f ms  gpu main %.1f ms  gpu sensor %.1f ms  gpu ir %.1f ms  draw calls %d  primitives %d" % [
				Engine.get_frames_per_second(), Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				RenderingServer.viewport_get_measured_render_time_gpu(rs_vp), sensor_gpu, ir_gpu,
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
		"perf_start":
			_perf_on = true
			GcsPanel.profiling = true
			GcsPanel.prof.clear()
			_perf_t0 = Time.get_ticks_usec()
			_perf_last = _perf_t0
		"perf_mark":
			_perf_marks[str(s[2])] = (Time.get_ticks_usec() - _perf_t0) / 1e6
		"perf_report":
			_perf_report()
		"orbit_point":
			# Aircraft at 15,000 ft on a 3 km orbit round a ground point (x, z),
			# sensor staring at it.
			var q: Vector3 = s[2]
			q.y = float(scene.world.ground_height(q.x, q.z))
			var acq: Aircraft = scene.aircraft
			acq.fm.trim_level(Vector3(q.x + 3000.0, 15000.0 * 0.3048, q.z), acq.spawn_ias, PI)
			acq.reset_physics_interpolation()
			print(scene.execute("orbitat %.0f %.0f 3000" % [q.x, -q.z]))
			scene.gcs.cue_sensor(q)
			_jit_point = q
		"map_view":
			# [centre (x, z), m per px] fixes the tactical map's view; null
			# returns it to following the aircraft at the default zoom.
			var mp2: TacticalMap = scene.gcs.map
			if s[2] == null:
				mp2.follow = true
				mp2.m_per_px = 45.0
			else:
				mp2.follow = false
				mp2.view_center = s[2][0]
				mp2.m_per_px = float(s[2][1])
			mp2.queue_redraw()
		"jit_start":
			_jit = []
			_jit_label = str(s[2])
		"jit_report":
			_jit_report()
		"cue_walker":
			var pp: Dictionary = _tour_person(int(s[2]))
			scene.gcs.cue_sensor((pp.pos as Vector3) + Vector3(0, 1.0, 0))
		"closeup":
			# A ground camera 4 m from person k (the GCS root viewport draws
			# no 3D, so this runs in the dev view).
			var pc: Dictionary = _tour_person(int(s[2]))
			var target: Vector3 = (pc.pos as Vector3) + Vector3(0, 0.9, 0)
			var cam3 := get_node_or_null("TourCloseup") as Camera3D
			if cam3 == null:
				cam3 = Camera3D.new()
				cam3.name = "TourCloseup"
				cam3.fov = 35.0
				add_child(cam3)
			cam3.global_position = target + Vector3(2.0, 9.0, 2.5)     # steeply down: lanes run between compound walls
			cam3.look_at(target)
			cam3.current = true
		"closeup_impact":
			var ev: Dictionary = scene.world.effects.events[-1]
			var ip: Vector3 = ev.pos
			var camc := get_node_or_null("TourCloseup") as Camera3D
			if camc == null:
				camc = Camera3D.new()
				camc.name = "TourCloseup"
				camc.fov = 50.0
				add_child(camc)
			camc.global_position = ip + Vector3(35.0, 28.0, 35.0)
			camc.look_at(ip + Vector3(0, 4, 0))
			camc.current = true
		"cue_actor":
			var md: MissionDirector = scene.mission
			if md:
				scene.gcs.cue_sensor(md.actor_pos(str(s[2])) + Vector3(0, 0.9, 0))
		"track":
			scene.gcs.toggle_track()
		"track_new":
			# Keep a live track (a moving car is gone from under a fresh cue
			# by the time it is tagged); tag afresh only if it was lost.
			if not scene.gcs.tracker.active():
				scene.gcs.toggle_track()
			print("TOUR track: ", scene.gcs.tracker.state, " ", scene.gcs.tracker.kind, " identified ", scene.gcs.tracker.identified)
		"wait_event":
			_wait_ev = str(s[2])
		"wait_fah":
			_wait_fah = str(s[2])
		"flash_hold":
			# Every firing actor's flash on and held for a screenshot (a real
			# flash lasts ~80 ms and the video runs a few frames behind the
			# simulation, so a shot timed on one would miss it).
			if scene.mission:
				for sh: Dictionary in scene.mission._shooters.values():
					sh.off = INF
					sh.next = INF
					if sh.node:
						(sh.node as Node3D).visible = true
		"flash_release":
			if scene.mission:
				for sh: Dictionary in scene.mission._shooters.values():
					sh.off = 0.0
					sh.next = scene.mission.t
		"card_cue":
			if scene.mission and scene.mission.card_point().is_finite():
				scene.gcs.cue_sensor(scene.mission.card_point() + Vector3(0, 0.9, 0))
		"cue_place":
			if scene.mission:
				var pp: Vector3 = scene.mission.places[str(s[2])].pos
				# 6 m off, so the reticle's centre box doesn't hide a small mark.
				scene.gcs.cue_sensor(pp + Vector3(6, 0.5, 0))
		"arm":
			scene.gcs.log_event(scene.gcs.weapons.set_arm(true))
		"follow":
			scene.gcs.autopilot._on_button("loiter_spi")
		"zoom_to":
			scene.gcs.turret.fov_target = float(s[2])
		"rec_start":
			# Record what the game plays (Master bus) to hear the radio as
			# the player does (Radio bus chain included).
			_rec = AudioEffectRecord.new()
			AudioServer.add_bus_effect(0, _rec)
			_rec.set_recording_active(true)
		"rec_stop":
			if _rec:
				_rec.set_recording_active(false)
				var w := _rec.get_recording()
				if w:
					w.save_to_wav(out_dir.path_join(str(s[2]) + ".wav"))
				var rv: RadioVoice = scene.gcs.radio
				print("TOUR radio: %d lines spoken, %d without audio; recording %.1f s" % [rv.spoken if rv else -1, rv.missing if rv else -1,
					w.get_length() if w else 0.0])
		"mission_skip":
			if scene.mission:
				scene.mission.skip()
		"mission_reply":
			if scene.mission:
				scene.mission.reply(str(s[2]))
		"bda_fill":
			# The form set to what really happened (a perfect counter), target
			# state as given: a screenshot of the form before it is sent.
			if scene.mission:
				var tr: Dictionary = scene.mission.bda_truth()
				scene.mission.bda_form = tr.duplicate()
				scene.mission.bda_form.destroyed = bool(s[2])
				print("TOUR BDA truth: %d structures, %d vehicles, %d persons down" % [int(tr.structures), int(tr.vehicles), int(tr.persons)])
				if scene.gcs:
					scene.gcs.comms.queue_redraw()
		"bda_send":
			if scene.mission:
				scene.mission.send_bda()
		"mission_end":
			if scene.mission:
				scene.mission._finish("fail", "Capture tour ended the mission.")
		"cue_mosque":
			var mc: Array = scene.world.town.town.mosque.c
			var mq := Vector3(float(mc[0]), 0, -float(mc[1]))
			if s[2] == "door":
				mq = scene.world.people.mosque_door(0)
			mq.y = float(scene.world.ground_height(mq.x, mq.z)) + 1.0
			scene.gcs.cue_sensor(mq)
			var pm2: PeopleManager = scene.world.people
			var near_m := 0
			var to_m := 0
			for p: Dictionary in pm2.outdoors():
				if (p.pos as Vector3).distance_to(mq) < 150.0:
					near_m += 1
				if String(p.goal) == "mosque" and int(p.state) == PeopleManager.State.WALK:
					to_m += 1
			print("TOUR mosque: %d people out of doors within 150 m, %d walking to a mosque; prayers %s; %s" % [near_m, to_m, str(pm2.prayers), str(pm2.census())])
		"cue_vehicle":
			# The k-th car driving within 1.5 km of the town centre, aimed a
			# little ahead (it moves while the sensor settles).
			var mc2: Array = scene.world.town.town.centre_east_north
			var tc := Vector3(float(mc2[0]), 0, -float(mc2[1]))
			var tr: TrafficManager = scene.world.traffic
			var cars: Array = tr.vehicles.filter(func(v: Dictionary) -> bool:
				return v.state == "drive" and v.has("pos") and Vector2((v.pos as Vector3).x - tc.x, (v.pos as Vector3).z - tc.z).length() < 1500.0)
			if not cars.is_empty():
				var cv: Dictionary = cars[int(s[2]) % cars.size()]
				if _tour_car < 0 or not cars.any(func(v: Dictionary) -> bool: return int(v.id) == _tour_car):
					_tour_car = int(cv.id)
				cv = tr.vehicles[_tour_car]
				scene.gcs.cue_sensor((cv.pos as Vector3) + (cv.fwd as Vector3) * float(cv.v) * 0.4 + Vector3(0, 1.0, 0))
				print("TOUR car %d %s %.1f m/s heat %.2f" % [cv.id, cv.type, cv.v, cv.heat])
		"blast_near_walker":
			var pq: Dictionary = _tour_person(int(s[2]))
			print("TOUR blast ", scene.world.people.blast((pq.pos as Vector3) + Vector3(8, 0, 0), 5.0, []))
		"seg":
			_seg = str(s[2])
			_seg_t0 = (Time.get_ticks_usec() - _perf_t0) / 1e6
		"toggle":
			_toggle(str(s[2][0]), bool(s[2][1]))
		"cmd":
			print(scene.execute(str(s[2])))
		"gcs":
			scene.set_gcs_mode(bool(s[2]))
		"channel":
			scene.gcs.set_channel(int(s[2]))
		"place_near_town":
			# Put the aircraft on a loiter circle east of the town, heading
			# north (tangent, orbiting right), then engage the orbit.
			var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
			var ce := float(site.centre_east_north[0])
			var cn := float(site.centre_east_north[1])
			var ac: Aircraft = scene.aircraft
			ac.fm.trim_level(Vector3(ce + float(s[2]), 15000.0 * 0.3048, -cn), ac.spawn_ias, PI)
			ac.reset_physics_interpolation()
			print(scene.execute("orbitat %.0f %.0f %.0f" % [ce, cn, float(s[2])]))
		"cue_house":
			# The k-th model house nearest the town centre (skipping houses
			# already cued), so each weapon gets its own target.
			var site2: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
			var c := Vector3(float(site2.centre_east_north[0]), 0, -float(site2.centre_east_north[1]))
			var town: TownBuilder = scene.world.town
			var best := -1
			var bd := INF
			for i in town.houses.size():
				var h: Dictionary = town.houses[i]
				if not h.alive or _houses_cued.has(i):
					continue
				var o: Vector3 = (h.xform as Transform3D).origin
				var d := Vector2(o.x - c.x, o.z - c.z).length() + (60.0 if int(s[2]) == 1 else 0.0) * 0.0
				if d < bd and d > 40.0 + 60.0 * int(s[2]):
					bd = d
					best = i
			_houses_cued.append(best)
			var hp: Vector3 = (town.houses[best].xform as Transform3D).origin
			scene.gcs.cue_sensor(Vector3(hp.x, float(scene.world.ground_height(hp.x, hp.z)) + 2.0, hp.z))
			_last_cue = hp
			print("TOUR cued house ", best, " at ", hp)
		"fx_test":
			var fx3: StrikeEffects = scene.world.effects
			var p3 := _last_cue + Vector3(25, 0, 0)
			fx3._fireball(p3, 1.0)
			fx3._scorch(p3 + Vector3(-50, 0, 0), 12.0, 100.0)
			for ch in fx3.get_children():
				if ch is MeshInstance3D and (ch as MeshInstance3D).material_override is ShaderMaterial:
					var mm: ShaderMaterial = (ch as MeshInstance3D).material_override
					if mm.shader.resource_path.ends_with("explosion.gdshader"):
						mm.set_shader_parameter("frame", 12.0)
			fx3.get_tree().create_timer(0.1).timeout.connect(func() -> void:
				for tw in fx3.get_tree().get_processed_tweens():
					tw.kill())
		"fx_impact":
			var p4 := _last_cue + Vector3(30, 0, -20)
			p4.y = float(scene.world.ground_height(p4.x, p4.z))
			print("TOUR fx impact ", scene.world.effects.impact(p4, "GBU12"))
		"fog":
			scene.world.environment.fog_enabled = bool(s[2])
		"place_inbound":
			# Run-in for a glide bomb: s[2] metres east of the cued target,
			# heading west at it, autopilot holding course.
			var ac2: Aircraft = scene.aircraft
			ac2.fm.trim_level(Vector3(_last_cue.x + float(s[2]), 15000.0 * 0.3048, _last_cue.z), ac2.spawn_ias, deg_to_rad(270.0))
			ac2.reset_physics_interpolation()
			ac2.set_mode(Autopilot.Mode.HOLD)
			ac2.ap.target_course = deg_to_rad(270.0)
		"select":
			print("TOUR ", scene.gcs.weapons.select_station(int(s[2])))
		"arm":
			print("TOUR ", scene.gcs.weapons.set_arm(bool(s[2])))
		"release_cleared":
			# Mission tours: release only under a clearance (else the tour
			# would end the mission on an ROE breach it caused itself).
			if scene.mission and scene.mission.cleared_left() <= 0.0:
				print("TOUR no clearance: release skipped")
				_release_failed = true
			else:
				var wc: WeaponsSystem = scene.gcs.weapons
				var mc := wc.release()
				print("TOUR zone ", wc.zone.get("reason", ""), "  ", mc)
				_release_failed = not mc.begins_with("WPN")
		"release":
			var w: WeaponsSystem = scene.gcs.weapons
			var msg := w.release()
			print("TOUR zone ", w.zone, "  ", msg)
			_release_failed = not msg.begins_with("WPN")
		"await_impact":
			var fx2 = scene.world.effects
			_events_seen = fx2.events.size()
			_hold = not _release_failed     # nothing in flight: don't wait forever
		"tset":
			scene.gcs.turret.set(str(s[2][0]), s[2][1])
		"lase":
			print("TOUR ", scene.gcs.turret.set_designate(bool(s[2])))
		"page":
			scene.gcs.show_page(str(s[2]))
			scene.gcs.stores.queue_redraw()
			scene.gcs.autopilot.queue_redraw()
		"gcs_fov":
			scene.gcs.turret.set_fov_step(int(s[2]))
		"slew_for":
			# [seconds, dx, dy]: a steady slew of dx, dy display pixels per
			# frame applied on the aircraft (the downlink is what is shown).
			_slew = s[2]
			_slew_t = float(s[2][0])
		"link_drop":
			scene.gcs.link.dropout_left = float(s[2])
			scene.gcs.link.dropouts += 1
			print("TOUR link dropout %.1f s forced" % float(s[2]))
		"link_probe":
			# A FOV step sent up the link; the time until the picture on
			# screen shows the new FOV is the round trip the crew feels.
			var g2: Node = scene.gcs
			_probe_fov = float(g2.video.shown_camera()[1])
			_probe_t0 = Time.get_ticks_usec()
			var nxt := int(g2.turret.fov_index) + int(s[2])
			g2.uplink(func() -> void: g2.turret.set_fov_step(nxt))
			print("TOUR link %s, one-way %.0f ms: FOV step sent" % [DataLink.MODE_NAMES[g2.link.mode], g2.link.delay() * 1000.0])
		"link_stats":
			print("TOUR link %s q %.2f delay %.0f ms dropouts %d" % [DataLink.MODE_NAMES[scene.gcs.link.mode], scene.gcs.video.link_quality, scene.gcs.link.delay() * 1000.0, scene.gcs.link.dropouts])
		"gcs_laser":
			scene.gcs.fire_laser()
		"gcs_drag_video":
			var v: Control = scene.gcs.video
			var before: Vector3 = scene.gcs.turret.spi
			var c := v.size * 0.5
			var drag: Vector2 = s[2]
			v._gui_input(_mouse_button(c, true))
			for k in 10:
				var mm := InputEventMouseMotion.new()
				mm.position = c + drag * (k + 1) / 10.0
				mm.relative = drag / 10.0
				v._gui_input(mm)
			v._gui_input(_mouse_button(c + drag, false))
			print("TOUR drag-slew moved SPI %.0f m" % before.distance_to(scene.gcs.turret.spi))
		"gcs_click_map":
			var mp: TacticalMap = scene.gcs.map
			var ac: Aircraft = scene.aircraft
			var at: Vector2 = mp.w2s(Vector2(ac.fm.position.x, ac.fm.position.z)) + (s[2] as Vector2)
			mp._gui_input(_mouse_button(at, true))
			mp._gui_input(_mouse_button(at, false))
			var want: Vector2 = mp.s2w(at)
			var spi: Vector3 = scene.gcs.turret.spi
			print("TOUR map click cued SPI %.0f m from the clicked point" % Vector2(spi.x, spi.z).distance_to(want))
		"gcs_cue_minaret":
			var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town.json"))
			var mx := float(t.mosque.minaret[0])
			var mz := -float(t.mosque.minaret[1])
			scene.gcs.cue_sensor(Vector3(mx, scene.world.ground_height(mx, mz) + 10.0, mz))
		"gcs_cue_town":
			var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
			var x := float(site.centre_east_north[0])
			var z := -float(site.centre_east_north[1])
			scene.gcs.cue_sensor(Vector3(x, scene.world.ground_height(x, z), z))
		"orbit_town":
			# Orbit the reserved town site (data/world/town_site.json), so the
			# sensor shots frame the town, oasis and river.
			var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
			print(scene.execute("orbitat %.0f %.0f %.0f" % [site.centre_east_north[0], site.centre_east_north[1], float(s[2])]))
		"view":
			cam.view = int(s[2]) as CameraRig.View
		"sensor_fov":
			cam.sensor_fov = float(s[2])
		"sensor_on_river":
			# Point at the river centreline s[2] metres below the source.
			var river: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/river.json"))
			var idx := clampi(int(float(s[2]) / 20.0), 0, river.points.size() - 1)   # points are ~20 m apart
			var p: Array = river.points[idx]
			var x := float(p[0])
			var z := -float(p[1])
			cam.sensor_target_override = Vector3(x, scene.world.ground_height(x, z), z)
			cam._sensor_initialised = false
		"sensor_auto":
			cam.sensor_target_override = Vector3.INF
			cam._sensor_initialised = false
		"chase_angle":
			var v: Vector3 = s[2]
			cam.chase_yaw = v.x
			cam.chase_pitch = v.y
			cam.chase_distance = v.z
		"quit":
			get_tree().quit()


var _tour_car := -1
var _rec: AudioEffectRecord


## The k-th person walking in the town now (people live on routines, so a
## fixed index may be indoors).
func _tour_person(k: int) -> Dictionary:
	var pm: PeopleManager = scene.world.people
	var walkers: Array = pm.outdoors().filter(func(p: Dictionary) -> bool:
		# Out on the street (past the door and gate legs), not in a courtyard.
		return String(p.group) == "Town" and int(p.state) == PeopleManager.State.WALK 			and int(p.pi) >= 2 and int(p.pi) < (p.path as PackedVector3Array).size() - 3)
	if walkers.is_empty():
		walkers = pm.outdoors()
	return walkers[k % walkers.size()] if not walkers.is_empty() else pm.persons[0]
