# NULLSECTOR

A VR infiltration training simulator, built in Godot 4.7. Original IP, inspired
by the structure of *Metal Gear Solid: VR Missions* (1999).

**Milestone 1 is a tech demo**: one room, one guard, one goal. It exists to
answer a single question — does the stealth loop feel right? — before any
content gets built on top of it.

## Running

Godot 4.7.2 is installed system-wide.

```bash
godot --path .                     # editor
godot --path . scenes/main.tscn    # play
```

Note: `godot` on this machine resolves to `/usr/local/bin/godot`, a symlink to
firejail. Its profile disables D-Bus, which can break native file dialogs in the
editor on KDE Wayland. If the editor misbehaves, run `/usr/bin/godot` directly.

## Controls

| Key | Action |
|---|---|
| `WASD` | Move (relative to the camera) |
| Hold toward cover | Press against it and smoothly look around its nearest corner |
| `Shift` | Run — fast, and audible across the room |
| `C` | Toggle crouch |
| `Z` | Toggle prone — silent, and much harder to see |
| `E` | Knock on nearby cover to distract a guard |
| `F3` | Debug overlay |
| `R` | Restart |

Reach the green goal marker. Raising the alarm fails the mission; in a sneaking
mission there is no fighting your way out.

## The mechanic that matters

Being seen is not an instant loss. A guard who spots you stops and makes a
**1.5-second radio call**, and only when that call completes does the facility
go on alert. Break line of sight before it lands and the alert is cancelled —
the guard drops into a search instead.

That single rule is what separates this from generic stealth, and it is the main
thing Milestone 1 is testing.

## Detection model

Vision runs four gates, cheapest first:

1. **Range** — 14 m, multiplied by stance: standing ×1.0, crouching ×0.7, prone ×0.45.
2. **Cone** — 90° total, widened to 108° while the facility is in CAUTION.
3. **Line of sight** — a raycast masked to world geometry only, so crates block sight but bodies never self-block.
4. **Suspicion** — a 0–1 meter that fills faster the more centred and the closer you are. Roughly 0.4 s at point-blank range, dead centre. It is a meter rather than a flag so detection reads as a moment you can react to.

Hearing is separate: footsteps publish a radius to a global `NoiseBus`
(run 10 m, walk 5 m, crouch 2.5 m, prone silent) and any guard inside it
investigates.

## Alert states

Alert is global, not per-guard.

| State | Behaviour | Exit |
|---|---|---|
| `NORMAL` | Patrol. Radar shows cones. | Radio call completes |
| `ALERT` | **Radar jammed.** Guards chase. 30 s gauge, which only drains while nobody has eyes on you. | Gauge empty |
| `EVASION` | **Radar jammed.** Guards sweep your last known position. 20 s. | Timer |
| `CAUTION` | Radar back. Guards patrol faster and see further. 40 s. | Timer |

Being re-spotted in any non-`NORMAL` state snaps straight back to `ALERT`.

## Layout

```
scenes/          main, player and guard scenes
scripts/
  player/        stance-driven character controller
  guard/         FSM, vision sensor, hearing sensor
  systems/       AlertManager and NoiseBus autoloads, procedural room, mission rules
ui/              radar, debug overlay
shaders/         world-space triplanar grid
tests/           headless verification and screenshot harnesses
```

The room is generated in code rather than hand-placed, because every surface is
an untextured box driven by one world-space grid shader. Three long partitions
with alternating openings form a compact S-route stealth puzzle; editing their
position and size arrays keeps iteration quick and the scene files small.

## Tests

```bash
godot --headless --path . res://tests/test_stealth.tscn
```

77 checks covering the radio-interrupt escape, cover blocking sight, wall-press
corner cameras, prone
defeating detection at range, stance dimensions and speeds, room-scale visual
landmarks, movement-driven hearing thresholds, the full alert decay chain, and
mission win/lose. Exits non-zero on failure.

For a visual check, which also proves the shader compiles (headless never
builds shaders):

```bash
godot --path . res://tests/screenshot.tscn -- ~/tmp/nullsector-shots
```

## Deliberately not here yet

Weapons, mission select, briefings, unlock progression, ranking and timers,
character models and animation, CQC, first-person view,
multi-room camera handoff, and navmesh pathfinding.

`NavigationAgent3D` is skipped on purpose. It is still flagged experimental in
4.7 and carries live bugs around gravity and finished-path detection. One flat
room does not need it, and all guard locomotion routes through
`Guard._move_toward_point()`, so adding a navmesh later is a one-method change.
