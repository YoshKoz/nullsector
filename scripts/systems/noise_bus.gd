extends Node
## Global noise event bus (autoload: NoiseBus).
##
## Anything that makes a sound calls emit_noise(). Anything that can hear
## subscribes to noise_emitted. Guards never poll the player directly, so
## future noise sources (gunshots, knocking on walls, a destroyed target)
## work with zero changes to guard code.

signal noise_emitted(position: Vector3, radius: float)

## Last noise emitted, for the debug overlay.
var last_position: Vector3 = Vector3.ZERO
var last_radius: float = 0.0
var last_time_msec: int = 0


func emit_noise(position: Vector3, radius: float) -> void:
	if radius <= 0.0:
		return
	last_position = position
	last_radius = radius
	last_time_msec = Time.get_ticks_msec()
	noise_emitted.emit(position, radius)


## Seconds since the last noise, for debug fade-out. Large if none yet.
func seconds_since_last_noise() -> float:
	if last_time_msec == 0:
		return 999.0
	return (Time.get_ticks_msec() - last_time_msec) / 1000.0
