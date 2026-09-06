# Guard pathfinding and cover camera

- agent: codex
- branch: agent/codex/guard-pathing-camera
- commit: uncommitted changes on base 954eddb
- done: Shared A* cover navigation for all guard movement; reachable search targets; stable collider/face camera latch; collision check on interpolated camera position; opaque thermal depth rendering.
- validation: Godot 4.7.2 headless suite passed 114/114 checks. Forward+ screenshot run completed without errors; inspected west/north wall visibility and corner views before/after the midpoint.
- remaining: User playtest for camera feel.
- next: review
- notes: Existing workspace-wide mode/line-ending differences and untracked thermal_occlusion shader were preserved. Screenshots are in C:/Users/yoshi/AppData/Local/Temp/nullsector-review. Updated game relaunched.

## Additional guards

Added five training-chamber patrols (six guards total), covering the north, west,
centre, east and southern approaches. All patrol legs and paths pass the existing
114-check suite. Single-guard scenarios now disable the extra patrols for isolation.
Relaunched the game with the full roster.

## Occluded sight cones

Radar and 3D cones share a cached vision-sensor outline. Eye-height rays use the
sensor world mask and stop at their first hit; additional rays around box corners
preserve sharp occlusion edges. Radar polygons also clip to the radar boundary.
117/117 checks pass; the final verbose run exits cleanly. Rendered six-guard
screenshots verified at C:/Users/yoshi/AppData/Local/Temp/nullsector-cones.

## Object clipping

Characters now collide with each other; guard body width and capsule clearance
are aligned, and the player direction marker fits its collider. Props receive
solid bounds, invalid placements move to free block-top positions, and ground
props participate in guard navigation. The camera also checks guard bodies.
Disabled the through-wall player silhouette and depth-disabled debug lines.
Validated prop overlap in every library area, physical actor blocking, existing
stealth and navigation tests, and rendered screenshots.
