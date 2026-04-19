extends Node2D

@onready var cpu: Z80Node         = $Z80Node
@onready var tilemap: TileMapLayer = $TileMapLayer

# ── VDP TMS9918A ──────────────────────────────────────────────────────────────
const VRAM_SIZE   := 16384
const SCREEN_COLS := 32
const SCREEN_ROWS := 24

# ── Sprites ───────────────────────────────────────────────────────────────────
const SAT_BASE     := 0x1B00   # Sprite Attribute Table en VRAM
const SPRITE_COUNT := 32       # Máximo 32 planos MSX
const SPRITE_SIZE  := 64       # 64x64 píxeles (x4)
const SPRITE_COLS  := 16       # columnas en stepup_sprites.png

var sprite_nodes: Array = []
var sprite_container: Node2D
var logo_sprite: Sprite2D
var logo_static_tex: Texture2D
var logo_frames: Array = []
var logo_state: int = 0   # 0=IDLE 1=ANIM_FWD 2=WAIT_REV 3=ANIM_REV
var logo_counter: int = 0

const LOGO_WAIT_TICKS  := 60  # 1 segundo a 60 Hz
const LOGO_FRAME_TICKS := 6   # 10 fps (6 ticks por frame)
var anim_tick: int = 0        # contador global de animación (60 Hz)
var intro_active: bool = true
var intro_ticks:  int  = 0
var intro_sprite: Sprite2D
var intro_bg: ColorRect
const INTRO_DURATION := 240  # 4 segundos a 60 Hz
var last_phase_val: int = -1
var audio_players: Dictionary = {}
var last_ay: int = 0
var last_burp: int = 0
var last_jump: int = 0
var last_step: int = 0
var last_count: int = 0
var last_nextstage: int = 0
var last_startgame_state: bool = false
var last_gameover_state: bool = false
var ufo_cooldown: int = 0

# ── Keyboard Matrix (PPI) ─────────────────────────────────────────────────────
var keyboard_matrix: PackedByteArray = PackedByteArray()
var selected_row: int = 0

var vram            := PackedByteArray()
var vdp_addr        := 0
var vdp_latch_stage := 0
var vdp_latch_first := 0
var vdp_read_buffer := 0
var vdp_regs        := PackedByteArray()
var vdp_status      := 0

func _vdp_init() -> void:
	vram.resize(VRAM_SIZE)
	vram.fill(0)
	vdp_regs.resize(8)
	vdp_regs.fill(0)
	vdp_addr        = 0
	vdp_latch_stage = 0
	vdp_latch_first = 0
	vdp_read_buffer = 0
	vdp_status      = 0
	
	keyboard_matrix.resize(12)
	keyboard_matrix.fill(0xFF)
	selected_row = 0

func _vdp_reset_latch() -> void:
	vdp_latch_stage = 0
	vdp_latch_first = 0

func _vdp_prefetch() -> void:
	vdp_read_buffer = vram[vdp_addr & 0x3FFF]
	vdp_addr = (vdp_addr + 1) & 0x3FFF

func _vdp_data_write(value: int) -> void:
	vram[vdp_addr & 0x3FFF] = value & 0xFF
	vdp_addr = (vdp_addr + 1) & 0x3FFF
	vdp_read_buffer = value & 0xFF
	_vdp_reset_latch()

func _vdp_data_read() -> int:
	var data := vdp_read_buffer
	_vdp_prefetch()
	_vdp_reset_latch()
	return data

func _vdp_ctrl_write(value: int) -> void:
	value &= 0xFF
	if vdp_latch_stage == 0:
		vdp_latch_first = value
		vdp_latch_stage = 1
	else:
		vdp_latch_stage = 0
		if value & 0x80:
			vdp_regs[value & 0x07] = vdp_latch_first
		elif value & 0x40:
			vdp_addr = vdp_latch_first | ((value & 0x3F) << 8)
		else:
			vdp_addr = vdp_latch_first | ((value & 0x3F) << 8)
			_vdp_prefetch()
		vdp_latch_first = 0

func _vdp_status_read() -> int:
	var st := vdp_status
	vdp_status = 0
	_vdp_reset_latch()
	cpu.clear_int()
	return st

# ── Godot ─────────────────────────────────────────────────────────────────────

const MSX_W := SCREEN_COLS * 32  # 1024
const MSX_H := SCREEN_ROWS * 32  # 768

func _ready() -> void:
	Engine.physics_ticks_per_second = 60
	Engine.max_physics_steps_per_frame = 1

	_vdp_init()
	_init_intro()
	_init_sprites()
	_init_tile_shader()
	_init_sounds()
	_init_logo()

	cpu.set_port_in_callback(Callable(self, "_on_port_in"))
	cpu.set_port_out_callback(Callable(self, "_on_port_out"))

	var path := "res://msx/stepup_memdump_start_0x4122.bin"
	if FileAccess.file_exists(path):
		var f    := FileAccess.open(path, FileAccess.READ)
		var data := f.get_buffer(f.get_length())
		cpu.load_binary(data, 0)
	else:
		push_error("ROM not found: %s" % path)

	cpu.set_registers({
		"AF":  0x0124, "AF2": 0x3420,
		"BC":  0x0001, "BC2": 0x04F3,
		"DE":  0x4122, "DE2": 0x550C,
		"HL":  0x4004, "HL2": 0x4122,
		"IX":  0x4122, "IY":  0x0124,
		"SP":  0xF08E,
		"I":   0x00,   "R":   0x04,
		"IFF1": 0,     "IFF2": 0,
		"IM":  1,
		"PC":  0x4122,
	})

func _physics_process(_delta: float) -> void:
	if intro_active:
		intro_ticks += 1
		if intro_ticks >= INTRO_DURATION or Input.is_key_pressed(KEY_SPACE):
			intro_active = false
			intro_sprite.queue_free()
			intro_bg.queue_free()
			tilemap.visible = true
		return

	anim_tick += 1
	if anim_tick == 60:
		sprite_container.visible = true
	vdp_status |= 0x9F
	cpu.trigger_int(0xFF)
	_update_keyboard_matrix()
	cpu.execute_cycles(71591)
	_poll_phase_change()
	_poll_sounds()
	_inject_credits()
	_render_tilemap()
	_render_sprites()
	_update_logo_visibility()

func _on_port_in(port: int) -> int:
	match port:
		0x98: return _vdp_data_read()
		0x99: return _vdp_status_read()
		0xA9: return keyboard_matrix[selected_row] if selected_row < 12 else 0xFF
	return 0xFF

func _on_port_out(port: int, value: int) -> void:
	match port:
		0x98: _vdp_data_write(value)
		0x99: _vdp_ctrl_write(value)
		0xAA: selected_row = value & 0x0F

# ── Render ────────────────────────────────────────────────────────────────────

func _init_intro() -> void:
	intro_bg = ColorRect.new()
	intro_bg.color = Color(0, 0, 0, 1)
	intro_bg.size = Vector2(1024, 768)
	intro_bg.z_index = 99
	add_child(intro_bg)

	intro_sprite = Sprite2D.new()
	intro_sprite.texture = load("res://msx/intro.png")
	intro_sprite.centered = true
	intro_sprite.position = Vector2(512, 384)
	intro_sprite.z_index = 100
	add_child(intro_sprite)

	# Ocultar juego durante intro
	tilemap.visible = false

func _init_sprites() -> void:
	sprite_container = Node2D.new()
	sprite_container.z_index = 1
	sprite_container.visible = false
	add_child(sprite_container)
	var tex: Texture2D = load("res://msx/stepup_sprites.png")
	for i in range(SPRITE_COUNT):
		var sp := Sprite2D.new()
		sp.texture = tex
		sp.region_enabled = true
		sp.region_rect = Rect2(0, 0, SPRITE_SIZE, SPRITE_SIZE)
		sp.centered = false
		sp.z_index = SPRITE_COUNT - i  # plano 0 encima de todos
		sprite_container.add_child(sp)
		sprite_nodes.append(sp)

func _init_logo() -> void:
	logo_static_tex = load("res://msx/stepup_logo.png")
	for i in range(10):
		logo_frames.append(load("res://msx/stepup_logo_frames/frame_%02d.png" % i))

	logo_sprite = Sprite2D.new()
	logo_sprite.texture = logo_static_tex
	logo_sprite.centered = false
	logo_sprite.position = Vector2(288, 192)
	logo_sprite.z_index = SPRITE_COUNT + 1
	logo_sprite.visible = false
	add_child(logo_sprite)

func _update_logo_visibility() -> void:
	var cond := (vram[0x18c9] == 172 and vram[0x18e9] == 173)
	if not cond:
		if logo_sprite.visible:
			logo_sprite.visible = false
			logo_state   = 0
			logo_counter = 0
		return

	logo_sprite.visible = true
	logo_counter += 1

	match logo_state:
		0:  # IDLE — muestra estático, espera 1s
			logo_sprite.texture = logo_static_tex
			if logo_counter >= LOGO_WAIT_TICKS:
				logo_state   = 1
				logo_counter = 0
		1:  # ANIM_FWD
			var fi := logo_counter / LOGO_FRAME_TICKS
			if fi >= logo_frames.size():
				logo_state   = 2
				logo_counter = 0
			else:
				logo_sprite.texture = logo_frames[fi]
		2:  # WAIT_REV — mantiene último frame, espera 1s
			logo_sprite.texture = logo_frames[logo_frames.size() - 1]
			if logo_counter >= LOGO_WAIT_TICKS:
				logo_state   = 3
				logo_counter = 0
		3:  # ANIM_REV
			var fi := (logo_frames.size() - 1) - (logo_counter / LOGO_FRAME_TICKS)
			if fi < 0:
				logo_state   = 0
				logo_counter = 0
				logo_sprite.texture = logo_static_tex
			else:
				logo_sprite.texture = logo_frames[fi]

func _render_sprites() -> void:
	for plane in range(SPRITE_COUNT):
		var base  := SAT_BASE + plane * 4
		var y_raw := vram[base + 0]
		var x_pos := vram[base + 1]
		var pat   := vram[base + 2]
		var attr  := vram[base + 3]
		var sp: Sprite2D = sprite_nodes[plane]

		# 0xD0 = fin de lista de sprites activos
		if y_raw == 0xD0:
			sp.visible = false
			continue

		# Lógica de tinte para el plano 12 (especificado por el usuario)
		if plane == 12:
			var color_bits := attr & 0x0F
			if color_bits != 0x0E:
				sp.modulate = Color(1.8, 0.6, 0.6)
			else:
				sp.modulate = Color(1, 1, 1)

		# TMS9918A: el sprite aparece en Y+1
		var screen_y := (y_raw + 1) & 0xFF

		var sprite_idx := pat / 4
		# Animación de fuego: sprites 23↔39 y 24↔40, alternando cada 30 ticks (0.5s)
		if sprite_idx == 23 and (anim_tick / 30) % 2 == 1:
			sprite_idx = 39
		elif sprite_idx == 24 and (anim_tick / 30) % 2 == 1:
			sprite_idx = 40
		var atlas_col  := sprite_idx % SPRITE_COLS
		var atlas_row  := sprite_idx / SPRITE_COLS

		sp.region_rect = Rect2(
			atlas_col * SPRITE_SIZE,
			atlas_row * SPRITE_SIZE,
			SPRITE_SIZE,
			SPRITE_SIZE
		)
		sp.position = Vector2(x_pos * 4, screen_y * 4)
		sp.visible  = true

const CREDITS_TEXT := "Hybrid HLE by DiHalt"
const CREDITS_ADDR := 0x1a69

func _inject_credits() -> void:
	if vram[0x1a34] != 0x62 or vram[0x1a35] != 0x79:
		return
	for i in range(CREDITS_TEXT.length()):
		vram[CREDITS_ADDR + i] = CREDITS_TEXT.unicode_at(i)

func _render_tilemap() -> void:
	# TMS9918A name table fija en 0x1800 (32x24 tiles)
	# Cada byte es un tile ID: ID 0 → atlas (0,0), ID 1 → (1,0), ID 16 → (0,1) …
	for row in range(SCREEN_ROWS):
		for col in range(SCREEN_COLS):
			var tile_id: int = vram[0x1800 + row * SCREEN_COLS + col]
			tilemap.set_cell(
				Vector2i(col, row),
				0,
				Vector2i(tile_id & 0x0F, tile_id >> 4)
			)

func _update_keyboard_matrix() -> void:
	# MSX Keyboard Matrix Row 8 (Cursors & Space)
	# Logic: 0 = pressed, 1 = released
	var row8: int = 0xFF
	
	if Input.is_key_pressed(KEY_SPACE): row8 &= ~(1 << 0)
	if Input.is_key_pressed(KEY_LEFT):  row8 &= ~(1 << 4)
	if Input.is_key_pressed(KEY_UP):    row8 &= ~(1 << 5)
	if Input.is_key_pressed(KEY_DOWN):  row8 &= ~(1 << 6)
	if Input.is_key_pressed(KEY_RIGHT): row8 &= ~(1 << 7)
	
	keyboard_matrix[8] = row8

func _init_tile_shader() -> void:
	var shader := load("res://scenes/msx_godot_engine/tile_tint.gdshader")
	var mat    := ShaderMaterial.new()
	mat.shader = shader
	tilemap.material = mat

func _poll_phase_change() -> void:
	# Consultar RAM 0xE600 (fase - 1)
	var current_phase := cpu.mem_read(0xE600)
	if current_phase != last_phase_val:
		last_phase_val = current_phase
		
		# Limpiar líneas 19 y 20 en VRAM (32 * 2 = 64 bytes)
		# Tabla de nombres fija en 0x1800. Fila 19 empieza en 19 * 32 = 608 (0x260)
		var vram_row_start := 0x1800 + 19 * 32
		for i in range(64):
			vram[vram_row_start + i] = 0
			
		# Condición: fases 2, 3, 6, 7, 10, 11... (fase % 4 >= 2)
		var purple_enabled := (current_phase % 4) >= 2
		if tilemap.material is ShaderMaterial:
			tilemap.material.set_shader_parameter("purple_enabled", purple_enabled)

func _are_phase_lines_blank() -> bool:
	var vram_row_start := 0x1800 + 19 * 32
	for i in range(64):
		if vram[vram_row_start + i] != 0:
			return false
	return true

func _init_sounds() -> void:
	for sname in ["ay", "burp", "jump", "startgame", "gameover", "ufo", "step", "count", "nhe", "nextstage"]:
		var asp := AudioStreamPlayer.new()
		var stream = load("res://sound/%s.wav" % sname)
		if stream:
			asp.stream = stream
			add_child(asp)
			audio_players[sname] = asp
		else:
			push_error("Could not load sound: res://sound/%s.wav" % sname)

func _play_sound(sname: String) -> void:
	if audio_players.has(sname):
		audio_players[sname].play()

func _poll_sounds() -> void:
	# ay -> 0xE41C
	var v_ay = cpu.mem_read(0xE41C)
	if v_ay != 0 and last_ay == 0:
		_play_sound("ay")
	last_ay = v_ay
		
	# burp -> 0xE41D
	var v_burp = cpu.mem_read(0xE41D)
	if v_burp != 0 and last_burp == 0:
		_play_sound("burp")
	last_burp = v_burp
		
	# jump -> 0xE4F0
	var v_jump = cpu.mem_read(0xE4F0)
	if v_jump != 0 and last_jump == 0:
		_play_sound("jump")
	last_jump = v_jump

	# startgame -> vram 0x1972==0x21, 0x1aa9==0x30, 0x1aaa==0x31
	# Added: 0x1826==0x00, 0x1827==0x30, 0x1828==0x30, 0x1abc==0xd0
	var cond_start = (vram[0x1972] == 0x21 and vram[0x1aa9] == 0x30 and vram[0x1aaa] == 0x31 and
					  vram[0x1826] == 0x00 and vram[0x1827] == 0x30 and vram[0x1828] == 0x30 and
					  vram[0x1abc] == 0xd0)
	if cond_start and not last_startgame_state:
		_play_sound("startgame")
	last_startgame_state = cond_start

	# gameover -> vram 0x1974==0x21
	var cond_gameover = (vram[0x1974] == 0x21)
	if cond_gameover and not last_gameover_state:
		_play_sound("gameover")
	last_gameover_state = cond_gameover

	# step + count comparten la misma dirección 0xE01E
	var v_e01e = cpu.mem_read(0xE01E)
	if v_e01e == 0x07 and last_step == 0x06:   # step: 0x06 -> 0x07
		_play_sound("step")
	if v_e01e == 0x00 and last_count == 0x05:  # count/nhe: 0x05 -> 0x00
		if _are_phase_lines_blank():
			_play_sound("count")
		else:
			_play_sound("nhe")
	last_step  = v_e01e
	last_count = v_e01e

	# TODO: This one doesn't work !!!!!!!!!!!!! ********************************
	# nextstage -> vram 0x1aaa cambia entre valores 0x30-0x39
	var v_nextstage := vram[0x1aaa]
	if v_nextstage != last_nextstage and v_nextstage >= 0x30 and v_nextstage <= 0x39 and last_nextstage >= 0x30 and last_nextstage <= 0x39:
		_play_sound("nextstage")
	last_nextstage = v_nextstage

	# ufo -> any sprite pattern == 0x54, cooldown 60 frames
	if ufo_cooldown > 0:
		ufo_cooldown -= 1
	
	if ufo_cooldown <= 0:
		var ufo_found := false
		for i in range(SPRITE_COUNT):
			var base := SAT_BASE + i * 4
			# Condition: pattern 0x54 and Y coordinate != 0xD1 (hidden)
			if vram[base + 2] == 0x54 and vram[base + 0] != 0xD1:
				ufo_found = true
				break
		if ufo_found:
			_play_sound("ufo")
			ufo_cooldown = 60
