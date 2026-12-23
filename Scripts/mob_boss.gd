extends CharacterBody3D

## Mob boss: tommy gun + a jump slam that sends out a ground shockwave.
## The shockwave only hurts the player if they're on the ground when the
## ring passes them, so jumping over it is the counter.
##
## He starts hidden and inactive. Hook up two signals in the Node tab:
##   BombDisarmZone.disarmed  -> MobBoss.activate()
##   MobBoss.defeated         -> GameManager._win()
##
## Scene setup:
##   MobBoss (CharacterBody3D, this script)
##     CollisionShape3D
##     Model (your Mixamo boss)      <- drag into "Visual"
##     RightMuzzle (Marker3D)        <- drag into "Right Muzzle"

signal defeated

enum State { CHASE, WINDUP, AIRBORNE, RECOVER }

@export var max_health: int = 600
@export var max_damage_per_hit: int = 60  # stops anything (like the special) from one-shotting him
@export var move_speed: float = 3.5
@export var min_distance: float = 7.0
@export var max_distance: float = 14.0
@export var gravity: float = 20.0
@export var facing_offset: float = PI / 2.0  # same offset as your other enemies; try 0 or PI if he faces wrong
@export var death_delay: float = 1.5         # time to see him fall before the win screen
@export var health_bar: ProgressBar          # optional boss health bar on the HUD
@export var visual: Node3D                   # optional: his model, used for the slam windup squash

@export_group("Animations (optional)")
@export var anim_player: AnimationPlayer
@export var anim_move: String = ""
@export var anim_jump: String = ""
@export var anim_death: String = ""

@export_group("Tommy Gun")
@export var bullet_scene: PackedScene
@export var right_muzzle: Marker3D
@export var shots_per_burst: int = 10
@export var shot_interval: float = 0.08
@export var burst_cooldown: float = 1.4
@export var spread_degrees: float = 6.0
@export var gun_sfx: AudioStreamPlayer3D

@export_group("Jump Slam")
@export var slam_cooldown: float = 7.0
@export var slam_windup: float = 0.6
@export var jump_velocity: float = 14.0  # 14 with gravity 20 = about 5m high, 1.4s in the air
@export var recover_time: float = 1.2    # standing still after landing: the player's sword window
@export var shockwave_damage: int = 25
@export var shockwave_speed: float = 14.0
@export var shockwave_max_radius: float = 14.0
@export var shockwave_thickness: float = 1.0
@export var shockwave_color: Color = Color(1.0, 0.55, 0.15, 1.0)

@export_group("Models (one Mixamo model per animation)")
@export var idle_model: Node3D
@export var run_model: Node3D
@export var death_model: Node3D
var current_model: Node3D

@export_group("Phase 2")
@export_range(0.0, 1.0) var phase_two_health: float = 0.5  # gets faster below this fraction of health
@export var phase_two_speed_mult: float = 1.4

var cur_health: int
var player: CharacterBody3D
var is_dying: bool = false
var active: bool = false
var phase_two: bool = false

var state: State = State.CHASE
var state_timer: float = 0.0
var slam_timer: float = 0.0
var burst_timer: float = 0.0
var shots_left: int = 0
var shot_timer: float = 0.0
var use_left: bool = true
var left_ground: bool = false
var saved_layer: int = 0
var visual_rest_scale: Vector3 = Vector3.ONE

var wave_active: bool = false
var wave_radius: float = 0.0
var wave_origin: Vector3 = Vector3.ZERO
var wave_hit: bool = false
var wave_mesh: MeshInstance3D

func _ready() -> void:
	player = get_tree().get_first_node_in_group("player")
	cur_health = max_health
	slam_timer = slam_cooldown
	burst_timer = burst_cooldown
	if visual:
		visual_rest_scale = visual.scale
	# Hidden and harmless until the bomb is disarmed.
	saved_layer = collision_layer
	collision_layer = 0
	visible = false
	set_physics_process(false)
	if health_bar:
		health_bar.visible = false

## Connect the bomb zone's "disarmed" signal to this.
func activate() -> void:
	if active:
		return
	active = true
	add_to_group("enemy")  # only joins now, so the enemy counter stays hidden in the boss room
	collision_layer = saved_layer
	visible = true
	set_physics_process(true)
	if health_bar:
		health_bar.max_value = max_health
		health_bar.value = cur_health
		health_bar.visible = true
	show_model(idle_model)

func take_dmg(amount: int, _knockback: Vector3 = Vector3.ZERO) -> void:
	if not active or is_dying:
		return
	cur_health -= mini(amount, max_damage_per_hit)
	if health_bar:
		health_bar.value = cur_health
	if not phase_two and cur_health <= int(max_health * phase_two_health):
		_enter_phase_two()
	if cur_health <= 0:
		die()

func die() -> void:
	if is_dying:
		return
	is_dying = true
	shots_left = 0
	velocity = Vector3.ZERO
	collision_layer = 0
	if health_bar:
		health_bar.visible = false
	show_model(death_model)
	await get_tree().create_timer(death_delay).timeout
	defeated.emit()

func _enter_phase_two() -> void:
	phase_two = true
	move_speed *= phase_two_speed_mult
	burst_cooldown /= phase_two_speed_mult
	slam_cooldown /= phase_two_speed_mult

func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= gravity * delta

	_update_shockwave(delta)

	if is_dying or not player:
		velocity.x = 0.0
		velocity.z = 0.0
		move_and_slide()
		return

	match state:
		State.CHASE:
			_process_chase(delta)
		State.WINDUP:
			_process_windup(delta)
		State.AIRBORNE:
			_process_airborne()
		State.RECOVER:
			_process_recover(delta)

	move_and_slide()

# --- Movement + shooting -----------------------------------------------------

func _process_chase(delta: float) -> void:
	var to_player: Vector3 = player.global_position - global_position
	to_player.y = 0.0
	var dist: float = to_player.length()
	var dir: Vector3 = to_player.normalized()

	if dist < min_distance:
		velocity.x = -dir.x * move_speed
		velocity.z = -dir.z * move_speed
	elif dist > max_distance:
		velocity.x = dir.x * move_speed
		velocity.z = dir.z * move_speed
	else:
		# in range: circle-strafe so he's not a sitting target
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x)
		velocity.x = side.x * move_speed * 0.6
		velocity.z = side.z * move_speed * 0.6

	_face(dir)
	show_model(run_model)
	_update_guns(delta)

	slam_timer -= delta
	if slam_timer <= 0.0 and is_on_floor():
		_start_windup()

func _update_guns(delta: float) -> void:
	if shots_left > 0:
		shot_timer -= delta
		if shot_timer <= 0.0:
			_fire_one()
			shots_left -= 1
			shot_timer = shot_interval
		return
	burst_timer -= delta
	if burst_timer <= 0.0:
		shots_left = shots_per_burst
		shot_timer = 0.0
		burst_timer = burst_cooldown

func _fire_one() -> void:
	if not bullet_scene:
		return
	# alternate left and right tommy gun
	var muzzle: Marker3D = right_muzzle
	use_left = not use_left
	var from: Vector3 = muzzle.global_position if muzzle else global_position + Vector3.UP * 1.2

	var dir: Vector3 = player.global_position - from
	dir.y = 0.0
	dir = dir.normalized().rotated(Vector3.UP, deg_to_rad(randf_range(-spread_degrees, spread_degrees)))

	var bullet: Node3D = bullet_scene.instantiate()
	bullet.position = from  # set before adding, same as your other spawners
	get_tree().current_scene.add_child.call_deferred(bullet)
	if bullet.has_method("launch"):
		bullet.call_deferred("launch", dir, self)
	if gun_sfx:
		gun_sfx.play()

func _face(dir: Vector3) -> void:
	if dir.length() < 0.01:
		return
	var target_rot: float = atan2(-dir.x, -dir.z) + facing_offset
	rotation.y = lerp_angle(rotation.y, target_rot, 0.15)

# --- Jump slam ---------------------------------------------------------------

func _start_windup() -> void:
	state = State.WINDUP
	state_timer = slam_windup
	velocity.x = 0.0
	velocity.z = 0.0
	shots_left = 0
	if visual:
		# telegraph: crouch down like he's about to launch
		var tween: Tween = create_tween()
		tween.tween_property(visual, "scale", visual_rest_scale * Vector3(1.15, 0.8, 1.15), slam_windup)

func _process_windup(delta: float) -> void:
	state_timer -= delta
	if state_timer <= 0.0:
		_jump()

func _jump() -> void:
	if visual:
		visual.scale = visual_rest_scale
	# aim the jump so he lands where the player is standing right now
	var flight_time: float = 2.0 * jump_velocity / gravity
	var offset: Vector3 = player.global_position - global_position
	offset.y = 0.0
	velocity.x = offset.x / flight_time
	velocity.z = offset.z / flight_time
	velocity.y = jump_velocity
	left_ground = false
	state = State.AIRBORNE
	show_model(idle_model)

func _process_airborne() -> void:
	if not is_on_floor():
		left_ground = true
	elif left_ground:
		_land()

func _land() -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	_start_shockwave()
	state = State.RECOVER
	state_timer = recover_time

func _process_recover(delta: float) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	state_timer -= delta
	if state_timer <= 0.0:
		state = State.CHASE
		slam_timer = slam_cooldown

# --- Shockwave ---------------------------------------------------------------

func _start_shockwave() -> void:
	wave_active = true
	wave_radius = 0.0
	wave_hit = false
	wave_origin = global_position

	if wave_mesh and is_instance_valid(wave_mesh):
		wave_mesh.queue_free()
	wave_mesh = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 0.85
	torus.outer_radius = 1.0
	wave_mesh.mesh = torus
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = shockwave_color
	wave_mesh.material_override = mat
	wave_mesh.position = wave_origin + Vector3.UP * 0.1
	wave_mesh.scale = Vector3(0.01, 1.0, 0.01)
	get_tree().current_scene.add_child.call_deferred(wave_mesh)

func _update_shockwave(delta: float) -> void:
	if not wave_active:
		return
	wave_radius += shockwave_speed * delta

	if wave_mesh and is_instance_valid(wave_mesh):
		var r: float = maxf(wave_radius, 0.01)
		wave_mesh.scale = Vector3(r, 1.0, r)
		var mat: StandardMaterial3D = wave_mesh.material_override as StandardMaterial3D
		mat.albedo_color.a = clampf(1.0 - wave_radius / shockwave_max_radius, 0.0, 1.0)

	# hits once, only if the player is on the ground as the ring passes them
	if not wave_hit and player and player.is_on_floor():
		var flat: Vector3 = player.global_position - wave_origin
		flat.y = 0.0
		if absf(flat.length() - wave_radius) <= shockwave_thickness:
			wave_hit = true
			if player.has_method("take_damage"):
				player.call("take_damage", shockwave_damage)

	if wave_radius >= shockwave_max_radius:
		wave_active = false
		if wave_mesh and is_instance_valid(wave_mesh):
			wave_mesh.queue_free()
		wave_mesh = null

func show_model(model: Node3D) -> void:
	if not model or model == current_model:
		return
	current_model = model
	for m in [idle_model, run_model, death_model]:
		if m:
			m.visible = (m == model)
	var ap := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if ap:
		for anim_name in ap.get_animation_list():
			if anim_name != "RESET":
				ap.play(anim_name)
				ap.seek(0.0, true)
				break
