class_name StudyTrialCatalog
extends RefCounted

enum RunMode {
	SMOKE,
	PILOT,
	FULL,
}

const CONDITION_ORDERS := [
	["controller_only_v1", "hand_tracking_only_v1", "hand_tracking_finger_joystick_v1"],
	["hand_tracking_only_v1", "hand_tracking_finger_joystick_v1", "controller_only_v1"],
	["hand_tracking_finger_joystick_v1", "controller_only_v1", "hand_tracking_only_v1"],
]

const TASK_ORDERS := [
	["pointing", "slider", "grab_place"],
	["pointing", "grab_place", "slider"],
	["slider", "pointing", "grab_place"],
	["slider", "grab_place", "pointing"],
	["grab_place", "pointing", "slider"],
	["grab_place", "slider", "pointing"],
]

const VARIANTS := {
	"pointing": [
		{"variant_id": "P_A400_W128", "amplitude_px": 400.0, "target_width_px": 128.0, "measured_selection_count": 12},
		{"variant_id": "P_A520_W96", "amplitude_px": 520.0, "target_width_px": 96.0, "measured_selection_count": 12},
		{"variant_id": "P_A620_W64", "amplitude_px": 620.0, "target_width_px": 64.0, "measured_selection_count": 12},
	],
	"slider": [
		{"variant_id": "S_20_73_T2", "start_value": 20.0, "target_value": 73.0, "tolerance": 2.0},
		{"variant_id": "S_80_27_T2", "start_value": 80.0, "target_value": 27.0, "tolerance": 2.0},
		{"variant_id": "S_45_55_T1", "start_value": 45.0, "target_value": 55.0, "tolerance": 1.0},
	],
	"grab_place": [
		{"variant_id": "G_T045_R0", "translation_m": 0.45, "target_yaw_deg": 0.0, "position_tolerance_m": 0.12, "require_rotation_match": false, "rotation_tolerance_deg": 180.0},
		{"variant_id": "G_T060_R45", "translation_m": 0.60, "target_yaw_deg": 45.0, "position_tolerance_m": 0.10, "require_rotation_match": true, "rotation_tolerance_deg": 15.0},
		{"variant_id": "G_T075_R90", "translation_m": 0.75, "target_yaw_deg": 90.0, "position_tolerance_m": 0.10, "require_rotation_match": true, "rotation_tolerance_deg": 15.0},
	],
}

const PRACTICE := {
	"pointing": {"variant_id": "practice_P_A300_W144", "amplitude_px": 300.0, "target_width_px": 144.0, "measured_selection_count": 6},
	"slider": {"variant_id": "practice_S_20_60_T4", "start_value": 20.0, "target_value": 60.0, "tolerance": 4.0},
	"grab_place": {"variant_id": "practice_G_T035_R0", "translation_m": 0.35, "target_yaw_deg": 0.0, "position_tolerance_m": 0.16, "require_rotation_match": false, "rotation_tolerance_deg": 180.0},
}


static func mode_name(mode: int) -> String:
	match mode:
		RunMode.PILOT:
			return "Pilot (36 trials)"
		RunMode.FULL:
			return "Full protocol (63 trials)"
	return "Smoke test (9 trials)"


static func build_plan(participant_number: int, mode: int) -> Array[Dictionary]:
	var plan: Array[Dictionary] = []
	var condition_order: Array = CONDITION_ORDERS[posmod(participant_number - 1, CONDITION_ORDERS.size())]
	var task_order: Array = TASK_ORDERS[posmod(participant_number - 1, TASK_ORDERS.size())]
	var repetitions := 2 if mode == RunMode.FULL else 1

	for condition_index: int in condition_order.size():
		var condition_id := String(condition_order[condition_index])
		for task_index: int in task_order.size():
			var task_id := String(task_order[task_index])
			if mode != RunMode.SMOKE:
				plan.append(_make_entry(condition_id, task_id, PRACTICE[task_id], 0, true, condition_index))
			var variants: Array = VARIANTS[task_id].duplicate(true)
			if mode == RunMode.SMOKE:
				variants = [variants[0]]
			else:
				_rotate_left(variants, posmod(participant_number + condition_index + task_index, variants.size()))
			for repetition: int in range(1, repetitions + 1):
				for variant: Dictionary in variants:
					plan.append(_make_entry(condition_id, task_id, variant, repetition, false, condition_index))
	return plan


static func _make_entry(
	condition_id: String,
	task_id: String,
	configuration: Dictionary,
	repetition: int,
	practice: bool,
	condition_index: int
) -> Dictionary:
	var variant_id := String(configuration.get("variant_id", "variant"))
	var trial_id := "%s_R%02d" % [variant_id, repetition]
	return {
		"condition_id": condition_id,
		"condition_index": condition_index,
		"task_id": task_id,
		"variant_id": variant_id,
		"trial_id": trial_id,
		"repetition": repetition,
		"practice": practice,
		"configuration": configuration.duplicate(true),
	}


static func _rotate_left(values: Array, amount: int) -> void:
	for _index: int in amount:
		values.push_back(values.pop_front())
