extends Area3D

signal disarmed

@export var disarm_label: Label  # optional: a Label to show "BOMB DISARMED"
@export var label_time: float = 2.5

var triggered: bool = false

func _ready() -> void:
	body_entered.connect(_on_body_entered)
	if disarm_label:
		disarm_label.visible = false

func _on_body_entered(body: Node3D) -> void:
	if triggered or not body.is_in_group("player"):
		return
	triggered = true
	GlobalTimer.running = false
	disarmed.emit()
	if disarm_label:
		disarm_label.visible = true
		await get_tree().create_timer(label_time).timeout
		if is_instance_valid(disarm_label):
			disarm_label.visible = false
