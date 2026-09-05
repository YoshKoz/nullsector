class_name HearingSensor
extends Node3D
## Guard ears. Listens on the global NoiseBus rather than polling the player,
## so any future noise source works without touching guard code.

signal noise_heard(noise_position: Vector3)

## Scales every incoming noise radius. Above 1.0 makes this guard sharp-eared.
@export var sensitivity: float = 1.0
## Ignore noises for this long after reacting, so one footstep trail does not
## re-trigger the guard every single step.
@export var refractory_time: float = 0.6

var _cooldown: float = 0.0


func _ready() -> void:
	NoiseBus.noise_emitted.connect(_on_noise_emitted)


func _process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)


func reset() -> void:
	_cooldown = 0.0


func _on_noise_emitted(noise_position: Vector3, radius: float) -> void:
	if _cooldown > 0.0:
		return
	if global_position.distance_to(noise_position) > radius * sensitivity:
		return
	_cooldown = refractory_time
	noise_heard.emit(noise_position)
