# Gameplay QA audit — 2026-09-07

Scope: player movement/stances/cover, guard perception and states, mission restart,
audio timing, collision/pathfinding, generated layouts, radar and telemetry.
Existing midpoint-camera changes were preserved. This is a targeted audit, not
an exhaustive playthrough of every generated layout.

## Data flow

- Player input writes stance, velocity (m/s), cover contact and noise radius (m).
- Vision writes suspicion (0–1) and line of sight; guards consume these to patrol,
  investigate, radio, chase and search. Audio observes radio state.
- AlertManager owns global alert state and timers (seconds); mission rules latch
  success/failure. Restart resets the manager, room actors, camera and audio.
- Room builds collision geometry and shared navigation from level data. Radar and
  telemetry read actor/sensor state; they do not own gameplay state.

## Findings and fixes

| Problem | Cause | Small fix | Verification | Remaining uncertainty |
| --- | --- | --- | --- | --- |
| Restart retained prone stance, old speed/cooldowns, actor facing and guard pause | Room reset only teleported the player; guard reset omitted facing and pause | Added player reset and restored guard facing/pause | Five failing state checks now pass; result/UI reset also passes | Manual: crouch or go prone, knock, turn, then press R; a fresh attempt should start upright |
| Interrupting one guard silenced another guard's radio warning | One global blip counter was cleared by any cancellation | Repeat warnings while any guard remains in RADIOING in NORMAL | Two-guard cancellation reproduction fails before fix and passes after; final cancellation stops repetition | Audio scheduling is tested; manually listen to overlapping calls for perceptual clarity |
| Old alarm beeps played after restart | Awaited alarm burst continued across mission reset | Reset clears effects and invalidates old burst IDs | Delayed-beep reproduction fails before fix and passes after; a new alert still plays | Manual: press R immediately after failure; no old alarm burst should follow |
| Six-guard telemetry overflowed off-screen and covered footer | Label minimum height expanded its PanelContainer beyond allotted bounds | Added a vertical ScrollContainer | Bounds assertion failed before fix; containment and last-guard reachability pass after; rendered image inspected | Manual: mouse-wheel over telemetry to reach the final guard |
| Headless shutdown leaks Ogg playback resources | Unresolved; logs identify ambience stream/playback references | No speculative teardown change | Default headless full suite reports four leaked instances and two resources; same suite with WASAPI exits cleanly; isolated looping-audio reproduction did not leak | Root cause remains open; observed difference suggests audio-driver/timing dependence, not a proven engine diagnosis |

## Verification

- Existing gameplay suite: **120/120** on default headless and on explicit WASAPI.
- Added focused suite: **13/13**; includes restart, concurrent radio, pending alarm
  and telemetry regressions. Each fix was checked against its reproduction.
- Forward+ screenshot harness completed without errors. Inspected normal view,
  post-midpoint cover view, and corrected telemetry containment. Still images do
  not establish motion comfort; slide across cover midpoint both ways manually.
- `git diff --check` found no whitespace errors. Git emits existing LF/CRLF
  conversion notices for the audio and mission files; their encoding/newline
  styles were preserved.

Run from project root (Godot executable must be on PATH):

```text
godot --headless --path . res://tests/test_stealth.tscn
godot --headless --path . res://tests/test_regressions.tscn
godot --headless --audio-driver WASAPI --verbose --path . res://tests/test_stealth.tscn
```

Evidence retained in `%TEMP%`: `nullsector-qa-baseline.log`,
`nullsector-qa-regression.log`, `nullsector-qa-wasapi.log`,
`nullsector-qa-render.log`, `nullsector-qa-shots/`, and the isolated
`nullsector-audio-repro/` project plus `nullsector-audio-minimal.log`.
