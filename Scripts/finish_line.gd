extends Area3D

@export_file("*.tscn") var next_scene_path: String
@export var require_clear: bool = true

var used: bool = false

func _ready() -> void:
	body_entered.connect(_on_body_entered)

func _on_body_entered(body: Node3D) -> void:
	if used or not body.is_in_group("player"):
		return
	if not _can_leave():
		var counter := get_tree().get_first_node_in_group("enemy_counter")
		if counter:
			counter.flash_warning()

func _physics_process(_delta: float) -> void:
	# Checked every frame so a player already standing in the zone
	# still goes through the moment the last enemy dies.
	if used or not _can_leave():
		return
	for body in get_overlapping_bodies():
		if body.is_in_group("player"):
			used = true
			get_tree().change_scene_to_file.call_deferred(next_scene_path)
			return

func _can_leave() -> bool:
	if not require_clear:
		return true
	var counter := get_tree().get_first_node_in_group("enemy_counter")
	if not counter:
		return true  # no counter in this scene, so nothing to clear
	return counter.is_cleared()
