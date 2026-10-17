# Adding recording and replay to a scene

## Scene setup

Use `GXDKStageBase` for the scene root and instance `study/player_prefab.tscn`.
Point a copy of `study/study_bootstrap.tscn` at your scene through **Main Scene**.

Instance `addons/xr_study_framework/scenes/study_runtime.tscn` under the root:

- Set **Local Player Path** to the player instance; retain its supplied head/hand paths.
- Set **Participant ID**, **Trial ID**, **Task ID** and **Condition ID** for the recording.
- Leave **Auto Start** off when controlling recording yourself.
- Enable **Reset Trackables On Start** to restore authored initial state, or disable
  it to capture the current arrangement.

Condition ID labels the recording. Add the suite's condition controller and trial
guard separately if the scene needs input enforcement or validity checks.

## Recorded objects and properties

Add a Node with `addons/xr_study_framework/instrumentation/study_trackable.gd`
under each object to capture. Give it a unique, stable **Study ID** and leave
**Target Path** as `..` to target its parent.

| Target | Trackable settings |
|---|---|
| Movable rigid body | Record Transform and Record Velocity enabled. |
| Static object with changing state | Disable velocity; list relevant properties in Recorded Properties. |
| Label3D counter | Disable transform and velocity; add `text` to Recorded Properties. |

Recorded properties must exist on the target and contain serializable values.
Keep their setters free of scoring, event logging and other gameplay side effects,
since replay also applies these values.

## Recording controls

Call methods on the StudyRuntime instance from your scene's UI or lifecycle:

| Action | Method |
|---|---|
| Start | `start_trial()` — check its boolean result. |
| Stop | `stop_trial()` |
| Complete a task | `complete_task(success, metrics)` — normally also stops recording. |
| Record an event | `record_event(&"event_name", payload)` |
| Replay a recording | `replay_session(session_dir)` |
| Replay latest | `replay_latest()` |
| Pause / resume | `toggle_replay_pause()` |
| Exit replay | `stop_replay()` |

Use `trial_started(session_dir)` and `trial_stopped(session_dir)` for UI updates.
Gate gameplay callbacks with `runtime.is_replaying()` so playback cannot generate
new outcomes. The existing pickup observer records GXDK pickup/drop events.

For desktop testing, Ctrl+Shift+R/S starts/stops capture, Ctrl+Shift+P replays the
latest recording, and Ctrl+Shift+Space pauses/resumes. These shortcuts are disabled
when a `study_trial_extension` owns the lifecycle.

## Storage and playback

Recorder and Replay default to `user://study_data`. Each recording folder contains
`metadata.json`, `events.jsonl`, `samples.bin` and a summary. If changing **Output
Root**, set it on both children of StudyRuntime. “Latest” searches that root across
tasks. Quest sync currently includes `study_data` and `arcade_data`.

Replay matches objects by Study ID and applies their captured transforms and
properties. Trackable targets have processing and collisions disabled during
playback; exiting restores their pre-replay state. Gate any remaining scene logic
separately. Dynamically spawned objects need to exist before their samples can be
applied. Retain the matching scene/assets when preserving recordings for later use.

To verify integration, record an interaction that changes both an object's position
and a visible property, stop, move it elsewhere, then replay. Check both states
and the corresponding events.

## Desktop reviewer integration

For a new task, add reconstruction in `study/study_suite_runner.gd` and camera
framing in `study/desktop_review.gd`. Plots and summaries require task-specific
metric definitions. Add participant-plan entries only when the task is ready for
the study protocol.
