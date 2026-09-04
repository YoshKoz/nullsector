# NULLSECTOR — Milestone 1: Stealth Tech Demo

## Context

The user wants to rebuild the _Metal Gear Solid: VR Missions_ (1999) experience in Godot — not emulate it, not extract its assets, but recreate the mechanics with original assets and original IP.

Three decisions were locked in before this plan:

1. **Presentation** — 3D with a fixed overhead camera per room. This matters because the VR-simulation aesthetic (Tron-style wireframe grid, untextured geometry, void background) makes primitive box geometry _stylistically correct_ rather than a placeholder. Art cost collapses to near zero, which is the single biggest reason this project is tractable solo.
2. **Scope** — Milestone 1 is a **tech demo only**: one room, one guard, one goal. Vision cone, alert state machine, and radar. No menus, no ranking, no unlocks, no weapons.
3. **IP** — Original IP, MGS-inspired. Game mechanics are not copyrightable, so the stealth systems port over freely. Names, assets, and branding are all original, which keeps the project releasable.

The intended outcome of Milestone 1 is a single answer to a single question: **does the stealth loop feel right?** Everything else (300 missions, 8 weapons, ranking, progression) is content built on top of an engine that must first prove itself. If the detect-and-evade loop is not fun in one room with one guard, no amount of content fixes it.

### Environment facts (already verified)

- **Godot 4.7.2 stable is already installed** via pacman at `/usr/bin/godot`. No install step is needed.
- `godot` in `PATH` resolves to `/usr/local/bin/godot`, which is a **symlink to `/usr/bin/firejail`**. The sandbox profile at `/etc/firejail/godot.profile` sets `dbus-user none`, `dbus-system none`, and includes `disable-xdg.inc`. On KDE Wayland this can break native file dialogs and clipboard integration in the editor.
  - **Workaround if the editor misbehaves:** run `/usr/bin/godot` directly to bypass firejail. Not a blocker, just a known gotcha.
  - The profile's `disable-devel.inc` blocks compilers — irrelevant here because this project is **GDScript only**, no C#, no GDExtension.
- GPU is an RTX 2060 with Vulkan available. **Forward+** renderer is the right choice.
- No existing Godot projects in `~/code` — this is greenfield. No code to reuse.

### Key architectural decision: skip NavigationAgent3D in Milestone 1

`NavigationAgent3D` is still flagged **experimental** in the 4.7 class reference and carries known live bugs:

- It resets stored Y-velocity to `0.0` on navigation-finished, which breaks gravity ([godot#108252](https://github.com/godotengine/godot/issues/108252)).
- A 4.4→4.5 regression makes `is_navigation_finished()` return `true` permanently on complex surfaces ([godot#110831](https://github.com/godotengine/godot/issues/110831)).
- On 4.7 rc1, `look_at()` throws "Node origin and target are in the same position" when `get_next_path_position()` returns the agent's own position.

Milestone 1 is **one flat room with a handful of box obstacles**. Waypoint-to-waypoint movement via `move_toward` is sufficient and sidesteps all four issues. Guard locomotion goes behind a single private method `_move_toward_point(target: Vector3, speed: float)` so swapping in a real navmesh at Milestone 2 is a one-file change.

---

## Project setup

**Location:** `~/code/mine/nullsector` (name is a placeholder — trivially renamed later)

**Project settings:**

- Renderer: Forward+
- `display/window/size/viewport_width = 1280`, `height = 720`
- Physics layer names: `1=world`, `2=player`, `3=guard`, `4=goal`

**Autoloads:**

- `AlertManager` → `scripts/systems/alert_manager.gd`
- `NoiseBus` → `scripts/systems/noise_bus.gd`

**Input map actions:** `move_fwd`/`move_back`/`move_left`/`move_right` (WASD), `run` (Shift), `crouch` (C), `prone` (Z), `action` (E), `debug_toggle` (F3), `restart` (R)

### File layout

```
nullsector/
  project.godot
  scenes/
    main.tscn                 # entry point; holds room + UI
    rooms/room_01.tscn        # geometry, camera, guard + goal placement
    player/player.tscn
    guard/guard.tscn
  scripts/
    player/player.gd
    guard/guard.gd
    guard/vision_sensor.gd
    guard/hearing_sensor.gd
    systems/alert_manager.gd  # autoload
    systems/noise_bus.gd      # autoload
    systems/mission.gd        # win/lose conditions for the demo
  ui/
    radar.tscn / radar.gd
    debug_overlay.tscn / debug_overlay.gd
  shaders/
    vr_grid.gdshader
  materials/
    grid_floor.tres / grid_wall.tres
```

---

## Systems

### 1. Player — `scripts/player/player.gd`

`CharacterBody3D` with a capsule collision shape. Three stances, each swapping capsule height and speed:

| Stance         | Speed (m/s) | Capsule height | Noise radius |
| -------------- | ----------- | -------------- | ------------ |
| `RUN`          | 5.0         | 1.8            | 10.0         |
| `STAND` (walk) | 2.6         | 1.8            | 5.0          |
| `CROUCH`       | 1.6         | 1.2            | 2.5          |
| `PRONE`        | 0.8         | 0.5            | 0.0 (silent) |

Movement is **camera-relative**: since the camera is fixed, input maps against the camera's yaw basis so "W" always means "away from the viewer" regardless of which way the room's camera faces. The body model rotates to face the movement direction via `look_at`, guarded against a zero-length direction vector.

Footstep noise is emitted on a timer whose interval scales inversely with speed, calling `NoiseBus.emit_noise(global_position, radius)`.

**Explicitly deferred to Milestone 2:** wall-press, corner peek, CQC, weapons, first-person view.

### 2. Vision sensor — `scripts/guard/vision_sensor.gd`

Attached to the guard. Runs a four-stage gate every physics frame — cheapest check first:

1. **Range** — `dist <= range_m * stance_mult`, where stance multipliers are `STAND 1.0`, `CROUCH 0.7`, `PRONE 0.45`. This is what makes crawling actually work as a mechanic.
2. **Cone** — angle between guard forward and direction-to-player is within `fov_degrees / 2`. Default `fov_degrees = 90.0`.
3. **Line of sight** — `PhysicsRayQueryParameters3D.create(eye_pos, target_pos, WORLD_LAYER_MASK)` fed to `get_world_3d().direct_space_state.intersect_ray()`. An empty result dictionary means nothing blocked the ray, so the guard can see through to the player. Ray runs from `eye_height = 1.5` to the player's chest, and masks **only layer 1 (world)** so guard and player bodies never self-block.
4. **Suspicion meter** — a `0.0..1.0` float, not a binary flip. Fill rate is weighted by how centered and how close the player is:

   ```
   angle_factor = 1.0 - (angle / half_fov)          # 1.0 dead center, 0.0 at cone edge
   dist_factor  = 1.0 - (dist / effective_range)    # 1.0 adjacent, 0.0 at max range
   rate = base_rate * (0.35 + 0.65 * angle_factor) * (0.3 + 0.7 * dist_factor)
   ```

   Decays at `0.5 * base_rate` when any gate fails. `base_rate` is tuned so a dead-centre close-range sighting takes ~0.4s to reach 1.0. At `1.0` the sensor emits `player_spotted`.

All values are `@export` so they are tunable live in the inspector — this system is tuned by feel, not by theory.

### 3. Hearing sensor — `scripts/guard/hearing_sensor.gd` + `NoiseBus`

`NoiseBus` is a trivial autoload with one signal: `noise_emitted(position: Vector3, radius: float)`. Guards subscribe; on receipt, if `global_position.distance_to(position) <= radius`, the guard emits `noise_heard(position)`.

Decoupling noise through a bus (rather than guards polling the player) means environmental noise sources — a future knock-on-wall, a gunshot, a destroyed target — all work with zero changes to guard code.

### 4. Guard FSM — `scripts/guard/guard.gd`

Per-guard states:

- **`PATROL`** — cycle an exported `waypoints: Array[Node3D]`, pausing at each for a beat.
- **`SUSPICIOUS`** — walk to a heard noise position, look around ~3s, then `RETURN`.
- **`RADIOING`** — **the signature mechanic.** On being spotted, the guard stops and begins a ~1.5s radio call. This window is **interruptible**: if the player breaks line of sight before it completes, the guard transitions to `SEARCH` and **no global alert is raised**. If it completes, it calls `AlertManager.raise_alert()`.
- **`CHASE`** — during global `ALERT`, move toward the player's currently-known position.
- **`SEARCH`** — during `EVASION`, sweep points around the last known position.
- **`RETURN`** — walk back to the nearest patrol waypoint, then `PATROL`.

The interruptible radio window is the whole reason MGS stealth feels different from every other stealth game — being seen is a problem you can still solve, not an instant fail. **It must be in the tech demo**, because it is precisely the thing being tested.

### 5. `AlertManager` — global alert FSM (autoload)

The alert state in MGS is **global, not per-guard**. States:

| State     | Behavior                                                                                                             | Exit                           |
| --------- | -------------------------------------------------------------------------------------------------------------------- | ------------------------------ |
| `NORMAL`  | Guards patrol. Radar shows cones.                                                                                    | Radio call completes → `ALERT` |
| `ALERT`   | **Radar jammed.** Guards chase live player position. A 30s gauge ticks down _only while no guard has line of sight_. | Gauge 0 → `EVASION`            |
| `EVASION` | Guards sweep the last known position. 20s timer.                                                                     | Timer 0 → `CAUTION`            |
| `CAUTION` | Guards patrol with `fov × 1.2` and `range × 1.15`. 40s timer.                                                        | Timer 0 → `NORMAL`             |

Being re-spotted in any non-`NORMAL` state snaps straight back to `ALERT`.

Signals: `state_changed(old, new)`, `gauge_changed(value)`.

### 6. Radar UI — `ui/radar.gd`

A `Control` inside a `CanvasLayer`, top-left, drawn with `_draw()`:

- Room bounds rectangle, player as a centred dot.
- Guards as dots with their vision cones as `draw_colored_polygon` wedges.
- On `ALERT`/`EVASION`: cones and dots are replaced with animated static plus a `JAMMED` label.
- Alert gauge bar underneath.

Jamming the radar exactly when the player most needs it is the design tension the whole original leans on — it is not an afterthought.

### 7. Room, camera, mission — `scenes/rooms/room_01.tscn`, `scripts/systems/mission.gd`

The room is box geometry: a floor plane, four walls, three or four crate obstacles for cover and sightline breaks. A single fixed `Camera3D` at roughly 55° pitch looks down at the play space.

`mission.gd` handles the two demo end conditions:

- **Win** — player enters the goal `Area3D`.
- **Fail** — `AlertManager` reaches `ALERT` (in sneaking missions, an alert _is_ the failure).

Both print a result and allow a restart on `R`.

### 8. Aesthetic — `shaders/vr_grid.gdshader`

A single triplanar spatial shader driving the whole look: `fract()` on world-space coordinates produces emissive grid lines over a near-black base, so **no textures and no UV mapping are needed anywhere**. Exported uniforms for grid scale, line width, and line color, so the per-room palette shifts (the original alternated cyan, gold, and green between missions) are a one-value change.

A `WorldEnvironment` supplies the dark background, mild fog, and **glow** for the Tron bloom.

PS1-style vertex snapping is **not** part of this look and is deliberately skipped — the VR simulation aesthetic is clean and sharp, not jittery. It can be layered on later as an optional filter if wanted.

### 9. Debug overlay — `ui/debug_overlay.gd`

Toggled with `F3`. Displays global alert state and gauge, every guard's current state and suspicion value, the player's stance and current noise radius, and a toggle to draw vision cones and noise radii in the 3D world.

This is not optional polish. The entire milestone is a **feel-tuning exercise**, and tuning a system whose state is invisible is guesswork.

---

## Build order

1. Project skeleton, layers, input map, autoload stubs.
2. Grid shader + room geometry + fixed camera. _Checkpoint: it looks like a VR sim._
3. Player controller with stances. _Checkpoint: movement feels good._
4. Debug overlay (built early, because everything after this is tuned against it).
5. Vision sensor with the suspicion meter.
6. Guard FSM: `PATROL` → `RADIOING` → `CHASE`.
7. `AlertManager` global FSM.
8. `NoiseBus` + hearing sensor + `SUSPICIOUS` state.
9. Radar with jamming.
10. Goal, fail condition, restart.
11. Tuning pass on all exported values.

---

## Verification

Run with `/usr/bin/godot --path ~/code/mine/nullsector` (bypassing the firejail wrapper).

| #   | Test                               | Expected                                                  |
| --- | ---------------------------------- | --------------------------------------------------------- |
| 1   | Open project in editor             | Imports clean, no errors in Output                        |
| 2   | Run main scene (F5)                | Room renders with grid aesthetic, camera fixed            |
| 3   | Move in all stances                | Speed and capsule height change per stance                |
| 4   | Walk into guard's cone             | Suspicion bar fills smoothly, not instantly               |
| 5   | Stay in cone until spotted         | Guard stops, radios, `ALERT` raised, radar jams           |
| 6   | **Break LOS mid-radio**            | **No alert. Guard goes to `SEARCH`.** ← core mechanic     |
| 7   | Hide behind a crate in cone        | Raycast blocked, no detection                             |
| 8   | Lie prone at medium range in cone  | Not detected (stance range multiplier works)              |
| 9   | Run past a guard while behind them | Noise triggers `SUSPICIOUS`, guard investigates           |
| 10  | Crouch-walk past same guard        | No reaction (noise radius too small)                      |
| 11  | Trigger alert, then hide           | `ALERT` → `EVASION` → `CAUTION` → `NORMAL`, gauge visible |
| 12  | Reach goal undetected              | Mission complete                                          |
| 13  | Full session                       | Godot console clean — no errors or warnings               |

Tests 6, 8, and 10 are the ones that matter. They are the difference between a generic stealth prototype and something that feels like _Metal Gear_.

---

## Explicitly out of scope for Milestone 1

Weapons (all 8), ranking and timers, mission select menus, briefings, unlock progression, character models and animation, wall-press and peek, CQC, first-person view, multi-room camera handoff, navmesh pathfinding, and the remaining 299 missions.
