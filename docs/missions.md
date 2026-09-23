# Missions

Two curated missions, switchable at runtime with `1` and `2`. Both are hand
authored (`scripts/systems/level_library.gd`), both pass
`LevelGenerator.validate()`, and both are exercised by
`tests/test_stealth.gd::_test_missions`.

## Mission 1 — Training Chamber

**Objective and starting state.** Reach the extraction gate at `(12, 0, -9.7)`
from the spawn at `(-9, 0, 9.5)` without the facility ever reaching `ALERT`.
Two guards patrol: the main S-route (crosses the central junction and the
final approach) and a dedicated goal sentry pacing `(13.8, 0, 2.2)` to
`(13.8, 0, -8.0)`, right beside the gate. This chamber used to field six
patrols; four were cut so the two that matter can actually be read.

**Tools and rules.** Full toolkit: stance (stand/crouch/prone trades speed and
noise for a smaller vision-range multiplier and a smaller footstep radius),
wall-press/peek, and knock (E) — a ranged tap on cover within 1.35 m that
emits a 12 m noise at the impact point. Vision is 14 m, 90° cone, raycast
line-of-sight, a suspicion meter that takes about 0.4 s to fill at point-blank
range dead centre. Being seen starts a 1.5 s radio call; breaking sight before
it lands cancels it with no alert raised.

**Insight and a solution.** The goal sentry's cone only reaches the gate
doorway while it is within about 2–3 m of the middle of its own beat — outside
that window its cone points away up or down its own lane, not at the gate.
One clean solution: cross the main patrol's junction while it is at either end
of its loop, approach the gate along the east wall, and time the final
approach for a moment when the sentry is near either end of its beat rather
than its middle. A second, equally valid solution for a mistimed approach:
knock on the terminal mounted at the sentry's north end (`AccessTerminal`,
near `(2, top, 5.5)`, well within the 12 m knock radius) to pull it away from
the doorway, then walk in prone.

**Failure and feedback.** Getting fully spotted (suspicion reaches 1.0 with an
unbroken line of sight) starts a radio call — the guard's heat colour jumps to
its `RADIOING` shade and a repeating radio-blip cue plays. Breaking the sightline
before 1.5 s elapses cancels it (a distinct "cancelled" cue plays, guard drops
into `SEARCH`). Letting it land raises `ALERT`, which is this mission's failure
state outright — "MISSION FAILED / ALERT RAISED" — because in a sneaking
mission there is no fighting your way out. `R` restarts instantly, and restart
clears `AlertManager` fully (gauge, last-known-position, per-guard sight
claims), not just actor positions.

## Mission 2 — Signal Interlock

**Objective and starting state.** A small single-room facility (18×14 m, well
under the training chamber's 30×24). Spawn at `(-6.5, 0, 5.0)`, goal at
`(7.0, 0, -4.5)`. One guard paces `(-6, 0, -2.6)` to `(6, 0, -2.6)`, patrolling
just past a 2 m doorway formed by two cover walls at `x = ±4.5` — the only way
from the spawn half of the room to the goal half.

**Tools and rules.** Same toolkit as Mission 1. No second guard, no knock
target is required — this mission is not about distraction.

**The different question.** Mission 1 rewards staying unseen for the whole
run. Mission 2 is built so a glimpse through the doorway is likely, and the
test is whether the player reacts to it rather than whether they avoided it.
The guard's cone only reaches the doorway while its own x-position is within
roughly 2.5 m of the doorway's centre (cone half-angle is 45°, and the
doorway sits about 2.6 m off the patrol line — outside that window the
geometry alone makes it unable to see the door). A "duck bay" cover block
sits 2 m past the doorway on the goal side, close enough that ducking behind
it after a glimpse breaks the sightline well inside the 1.5 s radio window
even at a walk. A second, quieter cover block on the spawn side gives a place
to learn wall-press before the crossing matters.

**A solution.** Wait for the guard to be near either end of its 12 m beat
(the honest, unhurried answer — this mission does not require ever being
seen), cross the doorway, and continue to the goal. **The intended answer for a
mistimed crossing**: if the guard's cone does clip the doorway as you cross,
keep moving straight to the duck bay instead of freezing or retreating — the
suspicion meter needs about 0.4 s to fill even dead-centre at range, and the
radio call itself is another 1.5 s on top of that, which is comfortably enough
time to cover the 2 m to cover at a walk.

**Failure and feedback.** Identical rules to Mission 1: a landed radio call is
an immediate, one-time `ALERT` and mission failure; a broken one is not.
Restart (`R`) and mission switch (`1`/`2`) both go through
`Mission._start()`, which resets `AlertManager` and repositions every actor
regardless of which mission is loaded.
