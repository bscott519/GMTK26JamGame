extends Label

var total: int = 0
var remaining: int = 0
var counting_started: bool = false

@export var counter_font: Font

func _ready() -> void:
	add_to_group("enemy_counter")
	if counter_font:
		add_theme_font_override("font", counter_font)
	add_theme_font_size_override("font_size", 28)
	add_theme_color_override("font_outline_color", Color.BLACK)
	add_theme_constant_override("outline_size", 8)
	text = ""
	# Enemy zones spawn with call_deferred, so wait two frames for every
	# enemy to enter the tree and join the "enemy" group before counting.
	await get_tree().process_frame
	await get_tree().process_frame
	total = _count_alive()
	counting_started = true
	if total == 0:
		visible = false
		set_process(false)

func _process(_delta: float) -> void:
	if not counting_started:
		return
	remaining = _count_alive()
	if remaining > total:
		total = remaining  # covers anything that spawns later
	if remaining > 0:
		text = "ENEMIES LEFT: %d / %d" % [remaining, total]
	else:
		text = "AREA CLEAR\nHEAD TO THE EXIT"

func _count_alive() -> int:
	var count := 0
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if "is_dying" in enemy and enemy.is_dying:
			continue
		count += 1
	return count

func is_cleared() -> bool:
	return counting_started and remaining == 0

## Called by a finish zone when the player tries to leave too early.
func flash_warning() -> void:
	modulate = Color(1.0, 0.25, 0.25)
	var tween := create_tween()
	tween.tween_property(self, "modulate", Color.WHITE, 0.6)
