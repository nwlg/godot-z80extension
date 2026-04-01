extends Node2D

@onready var cpu: Z80Node         = $Z80Node
@onready var tilemap: TileMapLayer = $TileMapLayer

# ── VDP TMS9918A ──────────────────────────────────────────────────────────────
const VRAM_SIZE   := 16384
const SCREEN_COLS := 32
const SCREEN_ROWS := 24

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
	var vp := get_viewport().get_visible_rect().size
	tilemap.scale = Vector2(vp.x / MSX_W, vp.y / MSX_H)

func _physics_process(_delta: float) -> void:
	vdp_status |= 0x9F
	cpu.trigger_int(0xFF)
	cpu.execute_cycles(71591)
	_render_tilemap()

func _on_port_in(port: int) -> int:
	match port:
		0x98: return _vdp_data_read()
		0x99: return _vdp_status_read()
	return 0xFF

func _on_port_out(port: int, value: int) -> void:
	match port:
		0x98: _vdp_data_write(value)
		0x99: _vdp_ctrl_write(value)

# ── Render ────────────────────────────────────────────────────────────────────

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
