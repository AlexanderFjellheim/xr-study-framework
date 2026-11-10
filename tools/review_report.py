"""Build the read-only comparison report used by the desktop reviewer."""
from __future__ import annotations

import json
import sys
import math
from collections import defaultdict
from pathlib import Path
from typing import Any, Iterable


KNOWN_CONDITIONS = {
    "controller_only_v1",
    "hand_tracking_only_v1",
    "hand_tracking_finger_joystick_v1",
}


REQUIRED_TASK_METRICS = {
    "pointing": [
        "error_rate", "mean_movement_time_ms", "measured_selections", "total_misses",
    ],
    "slider": ["completion_time_ms", "endpoint_error", "final_value", "target_value"],
    "grab_place": [
        "completion_time_ms", "failed_releases", "regrabs", "position_error_m",
    ],
}


PLACEHOLDER_REVISIONS = {
    "", "development", "unknown", "unset", "none", "n/a", "na",
    "record-the-commit-hash", "record_the_commit_hash",
    "record-the-project-commit", "record-the-gxdk-commit", "todo",
}


def load_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValueError(f"Expected a JSON object in {path}")
    return value


def load_events(path: Path) -> list[dict[str, Any]]:
    events: list[dict[str, Any]] = []
    with path.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, start=1):
            if not line.strip():
                continue
            try:
                value = json.loads(line)
            except json.JSONDecodeError as exc:
                raise ValueError(f"{path}:{line_number}: {exc}") from exc
            if not isinstance(value, dict):
                raise ValueError(f"{path}:{line_number}: event must be an object")
            events.append(value)
    return events


def flatten(prefix: str, value: Any, output: dict[str, Any]) -> None:
    if isinstance(value, dict):
        for key, child in value.items():
            flatten(f"{prefix}.{key}" if prefix else str(key), child, output)
    elif isinstance(value, list):
        output[prefix] = json.dumps(value, separators=(",", ":"))
    else:
        output[prefix] = value


def event_payload(events: Iterable[dict[str, Any]], event_type: str) -> list[dict[str, Any]]:
    return [
        event.get("payload", {})
        for event in events
        if event.get("event_type") == event_type and isinstance(event.get("payload", {}), dict)
    ]


def numeric(value: Any) -> float | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)) and math.isfinite(float(value)):
        return float(value)
    return None


def read_session(session: Path) -> dict[str, Any]:
    problems: list[str] = []
    metadata: dict[str, Any] = {}
    summary: dict[str, Any] = {}
    events: list[dict[str, Any]] = []

    for filename in ("metadata.json", "events.jsonl", "summary.json", "samples.bin"):
        if not (session / filename).exists():
            problems.append(f"missing_{filename.replace('.', '_')}")

    try:
        metadata = load_json(session / "metadata.json")
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        problems.append(f"invalid_metadata:{exc}")
    try:
        summary = load_json(session / "summary.json")
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        problems.append(f"invalid_summary:{exc}")
    try:
        events = load_events(session / "events.jsonl")
    except (OSError, ValueError) as exc:
        problems.append(f"invalid_events:{exc}")

    return {
        "path": session,
        "metadata": metadata,
        "summary": summary,
        "events": events,
        "problems": problems,
    }


def comparison_group(session: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    """Same matched stratum for desktop comparisons and exported summaries.

    Conditions are deliberately outside this key; summaries add condition_id.
    Unknown geometry is isolated rather than pooled with other unknown tasks.
    """
    m = session["metadata"]
    ext = m.get('trial_preflight', {}).get('extensions', {})
    suite = ext.get('StudySuiteStage', {})
    condition = ext.get('StudyConditionController', {}).get('definition', {})
    # Match participant, task geometry, version/protocol and input policy, not condition.
    # Missing task geometry is isolated; metadata warnings remain visible.
    group = {k: m.get(k) for k in ('participant_id', 'task_id', 'experiment_version', 'framework_version', 'project_revision', 'gxdk_revision')}
    group.update({k: suite.get(k) for k in ('catalog_version', 'run_mode', 'task_configuration', 'ui_interaction_version', 'introduction_version', 'xr_origin_policy')})
    group['input_mapping_version'] = condition.get('input_mapping_version')
    group['source'] = 'Quest' if '/quest/' in str(session['path']) else 'Desktop / other'
    if not suite.get('task_configuration') or not m.get('participant_id'):
        group['unmatched_attempt'] = str(session['path'])
    return json.dumps(group, sort_keys=True, separators=(",", ":")), group


def build_trial_row(session: dict[str, Any]) -> dict[str, Any]:
    metadata = session["metadata"]
    summary = session["summary"]
    events = session["events"]
    completions = event_payload(events, "task_completed")
    completion = completions[-1] if completions else {}
    metrics = completion.get("metrics", {}) if isinstance(completion.get("metrics", {}), dict) else {}
    row: dict[str, Any] = {
        "session_path": str(session["path"]),
        "participant_id": metadata.get("participant_id", summary.get("participant_id", "")),
        "condition_id": metadata.get("condition_id", summary.get("condition_id", "")),
        "trial_id": metadata.get("trial_id", summary.get("trial_id", "")),
        "task_id": metadata.get("task_id", summary.get("task_id", "")),
        "success": completion.get("success", ""),
        "duration_seconds": summary.get("duration_seconds", ""),
        "event_count": summary.get("event_count", len(events)),
        "sample_count": summary.get("sample_count", ""),
        "project_revision": metadata.get("project_revision", ""),
        "gxdk_revision": metadata.get("gxdk_revision", ""),
    }
    group_id, group = comparison_group(session)
    row["comparison_group"] = group_id
    row["comparison_fields"] = json.dumps(group, sort_keys=True)
    flatten("metric", metrics, row)
    configured = [
        event for event in events if str(event.get("event_type", "")).endswith("_task_configured")
    ]
    if configured:
        flatten("config", configured[-1].get("payload", {}), row)
    return row


def build_quality_rows(sessions: list[dict[str, Any]]) -> list[dict[str, Any]]:
    keys: defaultdict[tuple[str, str, str], int] = defaultdict(int)
    for session in sessions:
        metadata = session["metadata"]
        keys[(
            str(metadata.get("participant_id", "")),
            str(metadata.get("condition_id", "")),
            str(metadata.get("trial_id", "")),
        )] += 1

    rows: list[dict[str, Any]] = []
    for session in sessions:
        metadata = session["metadata"]
        summary = session["summary"]
        events = session["events"]
        participant = str(metadata.get("participant_id", ""))
        condition = str(metadata.get("condition_id", ""))
        trial = str(metadata.get("trial_id", ""))
        task = str(metadata.get("task_id", ""))
        flags = list(session["problems"])
        warnings: list[str] = []
        completions = event_payload(events, "task_completed")
        stops = event_payload(events, "recording_stopped")
        suite = metadata.get("trial_preflight", {}).get("extensions", {}).get("StudySuiteStage", {})
        is_practice = bool(suite.get("practice", "practice" in trial.lower()))

        if not participant or not condition or not trial or not task:
            flags.append("missing_identifier")
        if condition not in KNOWN_CONDITIONS:
            flags.append("unknown_condition")
        for invalidation in event_payload(events, "trial_invalidated"):
            flags.append(f"trial_invalidated_{invalidation.get('reason', 'unknown')}")
        if not completions:
            flags.append("incomplete_trial")
        elif len(completions) > 1:
            flags.append("multiple_task_completed_events")
        elif completions[-1].get("success") is not True:
            flags.append("unsuccessful_task")
        else:
            metrics = completions[-1].get("metrics", {})
            if not isinstance(metrics, dict):
                flags.append("invalid_task_metrics")
            else:
                for metric in REQUIRED_TASK_METRICS.get(task, []):
                    if numeric(metrics.get(metric)) is None:
                        flags.append(f"missing_primary_metric_{metric}")
        if stops and stops[-1].get("reason") != "task_completed":
            flags.append(f"stop_reason_{stops[-1].get('reason', 'unknown')}")
        if keys[(participant, condition, trial)] > 1:
            flags.append("duplicate_participant_condition_trial")
        if not numeric(summary.get("sample_count")) or float(summary.get("sample_count", 0)) <= 0:
            flags.append("no_samples")
        if is_practice:
            flags.append("practice_trial")

        summary_event_count = numeric(summary.get("event_count"))
        if summary_event_count is not None and int(summary_event_count) != len(events):
            flags.append(f"event_count_{len(events)}_summary_{int(summary_event_count)}")

        identifier_fields = ("participant_id", "condition_id", "trial_id", "task_id")
        for field in identifier_fields:
            expected = str(metadata.get(field, ""))
            summary_value = str(summary.get(field, ""))
            if expected and summary_value and expected != summary_value:
                flags.append(f"summary_{field}_mismatch")
            event_values = {
                str(event.get(field, "")) for event in events if str(event.get(field, ""))
            }
            if expected and any(value != expected for value in event_values):
                flags.append(f"event_{field}_mismatch")

        timestamps = [numeric(event.get("t_us")) for event in events]
        present_timestamps = [value for value in timestamps if value is not None]
        if any(value < 0 for value in present_timestamps):
            flags.append("negative_event_timestamp")
        if any(
            later < earlier
            for earlier, later in zip(present_timestamps, present_timestamps[1:])
        ):
            flags.append("nonmonotonic_event_timestamps")

        for field in ("project_revision", "gxdk_revision"):
            revision = str(metadata.get(field, "")).strip().lower()
            if revision in PLACEHOLDER_REVISIONS:
                warnings.append(f"placeholder_{field}")

        preflight = metadata.get("trial_preflight")
        if not isinstance(preflight, dict):
            warnings.append("missing_trial_preflight")

        # Version-labelled recordings include inspection metadata.
        if metadata.get("framework_version"):
            extensions = preflight.get("extensions", {}) if isinstance(preflight, dict) else {}
            suite_data = extensions.get("StudySuiteStage", {}) if isinstance(extensions, dict) else {}
            if not isinstance(suite_data, dict) or not suite_data.get("task_world_transform"):
                warnings.append("missing_replay_task_placement")

        skeleton_recording = metadata.get("hand_skeleton_recording")
        if isinstance(skeleton_recording, dict) and skeleton_recording.get("enabled") is True:
            if skeleton_recording.get("left_found") is not True:
                warnings.append("left_hand_skeleton_not_found")
            if skeleton_recording.get("right_found") is not True:
                warnings.append("right_hand_skeleton_not_found")

        duration_seconds = numeric(summary.get("duration_seconds"))
        sample_count = numeric(summary.get("sample_count"))
        physics_rate = numeric(metadata.get("physics_ticks_per_second"))
        sample_stride = numeric(metadata.get("sample_every_n_physics_ticks"))
        observed_sample_rate = (
            sample_count / duration_seconds
            if sample_count is not None and duration_seconds and duration_seconds > 0
            else None
        )
        expected_sample_rate = (
            physics_rate / sample_stride
            if physics_rate and physics_rate > 0 and sample_stride and sample_stride > 0
            else None
        )
        sample_coverage = (
            observed_sample_rate / expected_sample_rate
            if observed_sample_rate is not None and expected_sample_rate
            else None
        )
        if sample_coverage is not None:
            if sample_coverage < 0.90:
                flags.append("low_sample_coverage")
            elif sample_coverage < 0.98:
                warnings.append("reduced_sample_coverage")

        if task == "pointing":
            configured = event_payload(events, "pointing_task_configured")
            expected = int(configured[-1].get("measured_selection_count", 0)) if configured else 0
            actual = len(event_payload(events, "pointing_selection_succeeded"))
            if expected and actual != expected:
                flags.append(f"pointing_count_{actual}_expected_{expected}")

        if task == "grab_place" and completions:
            metrics = completions[-1].get("metrics", {})
            if isinstance(metrics, dict) and metrics.get("course_type") == "open_navigation_manipulation":
                for metric in (
                    "item_count", "corrective_actions", "physical_contact_only_items",
                    "bimanual_items", "unheld_object_path_m", "head_path_m",
                    "player_body_path_m",
                ):
                    if numeric(metrics.get(metric)) is None:
                        flags.append(f"missing_course_metric_{metric}")
                expected_items = int(numeric(metrics.get("item_count")) or 0)
                actual_items = len(event_payload(events, "placement_item_succeeded"))
                if expected_items and actual_items != expected_items:
                    flags.append(f"manipulation_item_count_{actual_items}_expected_{expected_items}")

        exclusion_flags = list(dict.fromkeys(flags))
        warning_flags = list(dict.fromkeys(warnings))
        all_flags = exclusion_flags + [
            warning for warning in warning_flags if warning not in exclusion_flags
        ]
        rows.append({
            "session_path": str(session["path"]),
            "participant_id": participant,
            "condition_id": condition,
            "trial_id": trial,
            "task_id": task,
            "valid_for_primary_analysis": not exclusion_flags,
            "is_practice": is_practice,
            "exclusion_flags": ";".join(exclusion_flags),
            "warning_flags": ";".join(warning_flags),
            "quality_flags": ";".join(all_flags),
            "observed_sample_rate_hz": observed_sample_rate,
            "expected_sample_rate_hz": expected_sample_rate,
            "sample_coverage_ratio": sample_coverage,
        })
    return rows


def read_ease_rating(session: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    """Shared SEQ validation for CSV analysis and desktop review."""
    metadata = session["metadata"]
    suite = metadata.get("trial_preflight", {}).get("extensions", {}).get("StudySuiteStage", {})
    if suite.get("post_attempt_rating") != "SEQ" or suite.get("practice", False):
        return "not asked", {}
    path = session["path"] / "seq_rating.json"
    if not path.exists():
        return "missing", {}
    try:
        response = load_json(path)
    except (OSError, ValueError):
        return "invalid response", {}
    value = response.get("seq_rating")
    valid = (type(value) is int and 1 <= value <= 7
             and response.get("instrument") == "SEQ"
             and all(response.get(key) == metadata.get(key)
                     for key in ("participant_id", "condition_id", "task_id", "trial_id")))
    return ("valid", response) if valid else ("invalid response", {})


AXES = {
    'pointing': ('mean_movement_time_ms', 'Mean movement time (ms)', 'error_rate', 'Error rate (fraction)'),
    'slider': ('completion_time_ms', 'Completion time (ms)', 'endpoint_error', 'Endpoint error (slider units)'),
    'grab_place': ('completion_time_ms', 'Completion time (ms)', 'corrective_actions', 'Corrective actions'),
}


def report(paths):
    sessions = [read_session(Path(p)) for p in paths]
    quality = build_quality_rows(sessions)
    rows = []
    for session, q in zip(sessions, quality):
        m = session['metadata']
        row = build_trial_row(session)
        ext = m.get('trial_preflight', {}).get('extensions', {})
        suite = ext.get('StudySuiteStage', {})
        condition = ext.get('StudyConditionController', {}).get('definition', {})
        group_id, group = comparison_group(session)
        axes = AXES.get(m.get('task_id'))
        x = numeric(row.get('metric.' + axes[0])) if axes else None
        y = numeric(row.get('metric.' + axes[2])) if axes else None
        practice = bool(suite.get('practice', False)) or q['is_practice']
        ease_status, response = read_ease_rating(session)
        ease_label = f"{response['seq_rating']}/7" if ease_status == 'valid' else ease_status
        event_types = {event.get('event_type') for event in session['events']}
        outcome = ('invalidated' if 'trial_invalidated' in event_types else
                   'complete' if 'task_completed' in event_types else 'partial')
        rows.append(dict(ease_status=ease_status, ease_label=ease_label, outcome=outcome,
                         path=str(session['path']), participant=m.get('participant_id', '?'),
                         condition=m.get('condition_id', '?'), task=m.get('task_id', '?'),
                         group=group_id,
                         group_details=group, x=x, y=y,
                         x_label=axes[1] if axes else '', y_label=axes[3] if axes else '',
                         eligible=q['valid_for_primary_analysis'] and not practice,
                         practice=practice, flags=q['quality_flags'],
                         coverage=q['sample_coverage_ratio']))
    return rows


if __name__ == '__main__':
    print(json.dumps(report(sys.argv[1:]), allow_nan=False))
