# Known issues

## Bodies near the west and north shell walls are not drawn

**Status:** fixed. `thermal_surface` and `thermal_heat` wrote `ALPHA = 1.0`,
which puts even fully opaque objects into Godot's transparent sorting pipeline.
Removing those writes restores opaque depth testing. Rendered regression images
now show the operative at both `(-12, 0.01, 9)` and `(-4.5, 0.01, -11.1)`.
The screenshot harness captures these positions on every run.

The investigation below records the original symptom and attempted workarounds.

**Symptom.** An actor standing roughly three metres or less from the west wall
is not rendered at all. The radar still shows it in the right place and the
telemetry still reports its state, so only the 3D view is affected.

**Reproduction.** Build the training chamber and place the player at
`(-12, 0.1, 9)`. The operative does not appear. Move it to `(-4, 0.1, 9)` and it
renders normally as a white-hot figure. The floor vent prop that sits at
`(-12, 0.07, 9)` is invisible in the same way, so this is a property of the
location and not of the player scene.

The same thing was hit earlier with the pipe columns: at `z = -11.1`, half a
metre off the north wall, the two columns at `x = -4.5` and `x = -8` did not
draw, while the same prop at `x = -3` and `x = 6.5` did. Moving that row to
`z = -9.5` made all of them appear.

**Ruled out.** Each of these was tested directly rather than reasoned about:

- Not the material. Reproduced with the plain world shader as well as the
  thermal one, and with an unshaded `StandardMaterial3D`.
- Not falling through the floor. The player reports `is_on_floor() == true` at
  `y = 0.001`, the same as the guard.
- Not occlusion. A ray from the camera to the point, masked to world geometry,
  returns clear for every x from `-14` to `12`.
- Not frustum culling. `Camera3D.is_position_in_frustum()` returns true for all
  of them, and `unproject_position()` puts every one well inside the viewport.
- Not fog. Disabling fog entirely changes nothing, and the falloff is a cliff
  between two adjacent positions rather than a curve.

**Not a simple distance rule.** The extraction gate stands 2.3 m from the north
wall and is plainly visible, so "within N metres of a wall" does not describe
it. Object height may matter, or the direction relative to the camera's offset
position, or both. This is why the clearance in `LevelGenerator` is a placement
preference and not a validation rule: turning an unverified guess into a hard
constraint would reject good layouts for the wrong reason.

**Workaround.** The training chamber's player spawn moved from `(-12, 0, 9)` to
`(-9, 0, 9.5)`, and `LevelGenerator.SHELL_CLEARANCE` keeps generated spawns,
goals and patrol points off the shell. The spawn clearance is retained as a layout preference.

**A warning about investigating this.** Sampling pixels out of
`get_viewport().get_texture().get_image()` is not reliable here. The render
target size and `get_visible_rect()` disagree, and both change between runs as
the window manager resizes the window, so a screen position computed with
`unproject_position()` scaled by their ratio can land far from the object. Two
separate wrong conclusions came from this. Save the frame to a PNG and look at
it, or compare crops from a single run.
