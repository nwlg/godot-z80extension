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
const SPRITE_SIZE  := 16       # 16x16 píxeles
const SPRITE_COLS  := 16       # columnas en stepup_sprites.png

var sprite_nodes: Array = []
var sprite_container: Node2D
var last_phase_val: int = -1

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

const MSX_W := SCREEN_COLS * 8  # 256
const MSX_H := SCREEN_ROWS * 8  # 192

func _ready() -> void:
	Engine.physics_ticks_per_second = 50
	Engine.max_physics_steps_per_frame = 1

	_vdp_init()
	_init_sprites()
	_init_tile_shader()

	cpu.set_port_in_callback(Callable(self, "_on_port_in"))
	cpu.set_port_out_callback(Callable(self, "_on_port_out"))

	get_viewport().size_changed.connect(_fit_tilemap)
	_fit_tilemap()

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

func _fit_tilemap() -> void:
	var vp    := get_viewport().get_visible_rect().size
	var scale := Vector2(vp.x / MSX_W, vp.y / MSX_H)
	tilemap.scale = scale
	if sprite_container:
		sprite_container.scale = scale

func _physics_process(_delta: float) -> void:
	vdp_status |= 0x9F
	cpu.trigger_int(0xFF)
	_update_keyboard_matrix()
	cpu.execute_cycles(71591)
	_poll_phase_change()
	_render_tilemap()
	_render_sprites()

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

func _init_sprites() -> void:
	sprite_container = Node2D.new()
	sprite_container.z_index = 1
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
		var atlas_col  := sprite_idx % SPRITE_COLS
		var atlas_row  := sprite_idx / SPRITE_COLS

		sp.region_rect = Rect2(
			atlas_col * SPRITE_SIZE,
			atlas_row * SPRITE_SIZE,
			SPRITE_SIZE,
			SPRITE_SIZE
		)
		sp.position = Vector2(x_pos, screen_y)
		sp.visible  = true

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
