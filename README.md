# NULLSECTOR

A thermal-sensor infiltration simulator, built in Godot 4.7. Original IP,
inspired by the structure of *Metal Gear Solid: VR Missions* (1999).

Two curated missions, switchable at runtime: the **Training Chamber**, a
compact two-guard puzzle around one patrol's timing and one dedicated gate
sentry, and **Signal Interlock**, a smaller single-corridor mission built
around recovering from a glimpse rather than avoiding one. See
`docs/missions.md` for the design note on both, including a solution for each.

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
| `1` / `2` | Switch to the Training Chamber / Signal Interlock mission |

Reach the green goal marker. Raising the alarm fails the mission; in a sneaking
mission there is no fighting your way out.

## The look

The facility is rendered as a **thermal sensor image**. Structure is cold and
sits a hair above black; the only bright things in frame are the ones giving off
heat. That is not decoration, it is the readability model:

- **Threat is temperature.** A guard runs hotter the more alert it is, from a
  merely warm patrol through to near white-hot while hunting. There is no HUD
  element for guard state because the guard *is* the readout.
- **You are the hottest thing in the room**, so you can always find yourself.
- **Cold means solid.** Cover reads as a cold mass with a lit top face; powered
  machinery reads warm and also has solid collision bounds.
- **The extraction gate is cold and bright** — open air on the far side of it —
  so it can never be mistaken for a body or a machine.

Colour comes from the standard ironbow thermographic ramp, weighted so the
violet end stays narrow. Two shaders carry the whole look and neither needs a
texture or a UV: `thermal_surface` for cold geometry, `thermal_heat` for
anything that radiates.

## Areas

The facility is a list of areas. Area 0 is the hand-tuned training chamber the
stealth loop was built against; everything after it is generated from a fixed
seed, so the same index yields the same layout on every machine and in every
test run.

```gdscript
LevelLibrary.area(3)                                     # a specific area
LevelGenerator.generate(seed, LevelGenerator.Archetype.CHAMBERS)
```

Three archetypes lay out shapes known to work, and the seed only moves pieces
within them: `OFFSET_ROWS` (staggered rows you weave through), `CORRIDOR_GRID`
(a lattice of short sightlines and many routes) and `CHAMBERS` (sub-rooms joined
by doorways). Generation is deliberately not free-form — unconstrained random
boxes reliably produce layouts with no readable routes and no sightline breaks.

Nothing is trusted on faith. `LevelGenerator.validate()` re-derives the
guarantees from the finished data and `generate()` re-rolls until they hold:

| Guarantee | How it is checked |
|---|---|
| The goal is reachable | Flood fill across the free floor from the spawn |
| Every patrol leg is walkable | Straight-line sampling against grown cover |
| Nothing spawns inside cover | Point-in-rect against every block |
| There is somewhere to hide | Cover density between 12% and 42% of the floor |
| Crossing is a real traverse | Spawn-to-goal at least 55% of the room diagonal |

Set `area_index` on the `Room` node to pick an area, or assign a
`LevelDefinition` to `level` directly to build one by hand.

## The mechanic that matters

Being seen is not an instant loss. A guard who spots you stops and makes a
**1.5-second radio call**, and only when that call completes does the facility
go on alert. Break line of sight before it lands and the alert is cancelled —
the guard drops into a search instead.

That single rule is what separates this from generic stealth, and it is the main
thing Milestone 1 is testing. The call is audible: repeating radio blips run for
as long as a guard holds it, and a distinct cue fires the moment it is broken,
so the escape window can be played by ear instead of by watching the guard's
colour.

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
  systems/       AlertManager and NoiseBus autoloads, level framework, room builder, mission rules
ui/              radar, debug overlay
shaders/         thermal surface and heat ramp, prop rim light
assets/          CC0 models and audio (see assets/THIRD_PARTY.md)
tests/           headless verification and screenshot harnesses
```

Geometry is built in code from a `LevelDefinition` rather than hand-placed,
because every surface is an untextured box and the layout is data. `Room` is the
only thing that turns a definition into geometry, which is what lets a level be
generated and validated in a headless test with no scene tree.

## Assets

Everything shipped is CC0: sci-fi hardware from Quaternius' Modular Sci-Fi
MegaKit, sound from rubberduck's CC0 packs on OpenGameArt. `THIRD_PARTY.md`
lists every file and where it came from.

Imported models are stripped of their own textures and materials and re-lit by
`shaders/vr_prop.gdshader`, a rim-light pass with no scene lights involved. That
keeps detailed geometry inside the untextured VR aesthetic rather than beside
it, and it does the same job for the props that the grid shader does for the
room. Set dressing reads warmer than structural cover. Props have collision,
and guards route around floor-level equipment.

## Tests

```bash
godot --headless --path . res://tests/test_stealth.tscn
```

Checks covering the radio-interrupt escape, cover blocking sight, wall-press
corner cameras, prone
defeating detection at range, stance dimensions and speeds, room-scale visual
landmarks, solid set dressing without overlaps or clipping through walls, the corner camera holding one end of its cover and staying out of solid
geometry, movement-driven hearing thresholds, the full alert decay chain,
mission win/lose, and the level framework: every area validating, the same seed
reproducing the same layout, 60 generated seeds all being playable, and the
validator actually rejecting sealed goals, unreachable exits, bare floors and
trivial spawns. Exits non-zero on failure.

For a visual check, which also proves the shader compiles (headless never
builds shaders):

```bash
godot --path . res://tests/screenshot.tscn -- ~/tmp/nullsector-shots
```

## Deliberately not here yet

Weapons, mission select, briefings, unlock progression, ranking and timers,
rigged character models and animation, CQC, first-person view, multi-room camera
handoff, and navmesh pathfinding.

The thermal shaders now use opaque depth rendering, fixing disappearing actors
near shell walls. See `docs/known-issues.md` for the diagnosis and regression views.

Guards use a shared A* visibility graph around the cover footprints. Patrol,
pursuit, investigation, search and return all follow collision-safe legs with
clearance for the guard capsule. Moving targets refresh the route periodically;
search points must be reachable, and knocks inside cover resolve to nearby floor.
