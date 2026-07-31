#!/usr/bin/env python3
"""Summarize one XR study session directory.

Usage:
    python tools/summarize_session.py /path/to/session_directory
"""

from __future__ import annotations

import argparse
import csv
import json
from collections import Counter
from pathlib import Path
from typing import Any


def load_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def load_events(path: Path) -> list[dict[str, Any]]:
    events: list[dict[str, Any]] = []
    with path.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, start=1):
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
            except json.JSONDecodeError as exc:
                raise ValueError(f"Invalid JSON on line {line_number}: {exc}") from exc
            events.append(event)
    return events


def flatten(prefix: str, value: Any, output: dict[str, Any]) -> None:
    """Flatten nested task metrics into one analysis-friendly CSV row."""
    if isinstance(value, dict):
        for key, child in value.items():
            child_prefix = f"{prefix}.{key}" if prefix else str(key)
            flatten(child_prefix, child, output)
        return
    if isinstance(value, list):
        output[prefix] = json.dumps(value, separators=(",", ":"))
        return
    output[prefix] = value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("session", type=Path)
    args = parser.parse_args()

    session: Path = args.session
    metadata = load_json(session / "metadata.json")
    summary = load_json(session / "summary.json")
    events = load_events(session / "events.jsonl")
    counts = Counter(str(event.get("event_type", "unknown")) for event in events)

    completed = [event for event in events if event.get("event_type") == "task_completed"]
    task_result = completed[-1].get("payload", {}) if completed else {}

    print(f"Participant: {metadata.get('participant_id')}")
    print(f"Condition:   {metadata.get('condition_id')}")
    print(f"Trial:       {metadata.get('trial_id')}")
    print(f"Task:        {metadata.get('task_id')}")
    print(f"Duration:    {summary.get('duration_seconds', 0):.3f} s")
    print(f"Samples:     {summary.get('sample_count', 0)}")
    print("Events:")
    for name, count in sorted(counts.items()):
        print(f"  {name}: {count}")
    if task_result:
        print("Task result:")
        print(json.dumps(task_result, indent=2))

    csv_path = session / "events_flat.csv"
    with csv_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=[
                "t_us",
                "physics_tick",
                "participant_id",
                "condition_id",
                "trial_id",
                "task_id",
                "event_type",
                "payload_json",
            ],
        )
        writer.writeheader()
        for event in events:
            writer.writerow(
                {
                    "t_us": event.get("t_us"),
                    "physics_tick": event.get("physics_tick"),
                    "participant_id": event.get("participant_id"),
                    "condition_id": event.get("condition_id"),
                    "trial_id": event.get("trial_id"),
                    "task_id": event.get("task_id"),
                    "event_type": event.get("event_type"),
                    "payload_json": json.dumps(event.get("payload", {}), separators=(",", ":")),
                }
            )
    print(f"Wrote: {csv_path}")

    metrics_path = session / "trial_metrics.csv"
    metrics_row: dict[str, Any] = {
        "participant_id": metadata.get("participant_id"),
        "condition_id": metadata.get("condition_id"),
        "trial_id": metadata.get("trial_id"),
        "task_id": metadata.get("task_id"),
        "duration_seconds": summary.get("duration_seconds"),
    }
    if task_result:
        flatten("result", task_result, metrics_row)
    with metrics_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(metrics_row.keys()))
        writer.writeheader()
        writer.writerow(metrics_row)
    print(f"Wrote: {metrics_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
