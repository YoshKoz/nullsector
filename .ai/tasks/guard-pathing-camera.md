# Guard pathfinding and cover camera

ownership: codex
branch: agent/codex/guard-pathing-camera

Implement the user's request for guards to route around cover, stable wall-end
camera selection, and wall rendering fixes. Preserve existing patrol routes.
Validate physical pursuit and return, corner stability with changing player height,
and rendered visibility near the shell walls.

Additional requests: add five guards (six total), and clip radar/3D sight cones
to the first wall or cover hit using the vision sensor collision mask.
