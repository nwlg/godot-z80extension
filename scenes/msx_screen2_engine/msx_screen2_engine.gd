extends Node2D

@onready var cpu: Z80Node = $Z80Node
@onready var screen: Sprite2D = $Screen

const MSX_W := 256
const MSX_H := 192
const VRAM_SIZE := 16384

const NAME_TABLE_BASE := 0x3800
const COLOR_TABLE_BASE := 0x0000
const PATTERN_TABLE_BASE := 0x2000
const SPRITE_ATTR_BASE := 0x3B00
const SPRITE_PATTERN_BASE := 0x1800

const SCREEN_COLS := 32
const SCREEN_ROWS := 24
const TILES_PER_SECTION := 8

const SPRITE_COUNT := 32
const SPRITE_SIZE := 16

const SNAPSHOT_PC := 0x0797
const FALLBACK_ROM_BASE := 0x4000
const FRAME_CYCLES := 71591

var palette: Array[Color] = [
	Color8(0x00, 0x00, 0x00), Color8(0x00, 0x00, 0x00),
	Color8(0x21, 0xC8, 0x42), Color8(0x57, 0xFF, 0x63),
	Color8(0x21, 0x21, 0xFF), Color8(0x4C, 0x4C, 0xFF),
	Color8(0xD0, 0x00, 0x00), Color8(0x00, 0xFF, 0xFF),
	Color8(0xFF, 0x21, 0x21), Color8(0xFF, 0x4C, 0x4C),
	Color8(0xD0, 0xD0, 0x00), Color8(0xFF, 0xFF, 0x4C),
	Color8(0x00, 0x90, 0x00), Color8(0xD0, 0x00, 0xD0),
	Color8(0x80, 0x80, 0x80), Color8(0xFF, 0xFF, 0xFF),
]

var keyboard_matrix: PackedByteArray = PackedByteArray()
var selected_row := 0

var vram := PackedByteArray()
var vdp_addr := 0
var vdp_latch_stage := 0
var vdp_latch_first := 0
var vdp_read_buffer := 0
var vdp_regs := PackedByteArray()
var vdp_status := 0

var frame_image: Image
var frame_texture: ImageTexture

func _ready() -> void:
	Engine.physics_ticks_per_second = 50
	Engine.max_physics_steps_per_frame = 1

	_vdp_init()
	_init_framebuffer()

	cpu.set_port_in_callback(Callable(self, "_on_port_in"))
	cpu.set_port_out_callback(Callable(self, "_on_port_out"))

	get_viewport().size_changed.connect(_fit_screen)
	_fit_screen()

	_load_program_memory()
	_load_vram_snapshot()
	_apply_initial_registers()
	_apply_initial_vdp_regs()
	_render_screen2()

func _physics_process(_delta: float) -> void:
	vdp_status |= 0x80
	cpu.trigger_int(0xFF)
	_update_keyboard_matrix()
	cpu.execute_cycles(FRAME_CYCLES)
	_render_screen2()

func _fit_screen() -> void:
	var vp := get_viewport().get_visible_rect().size
	screen.scale = Vector2(vp.x / float(MSX_W), vp.y / float(MSX_H))

func _init_framebuffer() -> void:
	frame_image = Image.create(MSX_W, MSX_H, false, Image.FORMAT_RGBA8)
	frame_image.fill(palette[0])
	frame_texture = ImageTexture.create_from_image(frame_image)
	screen.centered = false
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	screen.texture = frame_texture

func _vdp_init() -> void:
	vram.resize(VRAM_SIZE)
	vram.fill(0)
	vdp_regs.resize(8)
	vdp_regs.fill(0)
	vdp_addr = 0
	vdp_latch_stage = 0
	vdp_latch_first = 0
	vdp_read_buffer = 0
	vdp_status = 0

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

func _on_port_in(port: int) -> int:
	match port:
		0x98:
			return _vdp_data_read()
		0x99:
			return _vdp_status_read()
		0xA9:
			return keyboard_matrix[selected_row] if selected_row < keyboard_matrix.size() else 0xFF
	return 0xFF

func _on_port_out(port: int, value: int) -> void:
	match port:
		0x98:
			_vdp_data_write(value)
		0x99:
			_vdp_ctrl_write(value)
		0xAA:
			selected_row = value & 0x0F

func _update_keyboard_matrix() -> void:
	var row8 := 0xFF

	if Input.is_key_pressed(KEY_SPACE):
		row8 &= ~(1 << 0)
	if Input.is_key_pressed(KEY_LEFT):
		row8 &= ~(1 << 4)
	if Input.is_key_pressed(KEY_UP):
		row8 &= ~(1 << 5)
	if Input.is_key_pressed(KEY_DOWN):
		row8 &= ~(1 << 6)
	if Input.is_key_pressed(KEY_RIGHT):
		row8 &= ~(1 << 7)

	keyboard_matrix[8] = row8

func _load_program_memory() -> void:
	var full_mem_path := "res://msx/screen2_game/full_64k.bin"
	var dump_path := "res://msx/screen2_game/game.bin"
	var rom_path := "res://msx/screen2_game/game.rom"

	if FileAccess.file_exists(full_mem_path):
		var mem_file := FileAccess.open(full_mem_path, FileAccess.READ)
		var mem_data := mem_file.get_buffer(mem_file.get_length())
		if mem_data.size() == 0x10000:
			cpu.set_memory(mem_data)
			return

	if FileAccess.file_exists(rom_path):
		var rom_file := FileAccess.open(rom_path, FileAccess.READ)
		var rom_data := rom_file.get_buffer(rom_file.get_length())
		cpu.load_binary(rom_data, FALLBACK_ROM_BASE)

	if FileAccess.file_exists(dump_path):
		var dump_file := FileAccess.open(dump_path, FileAccess.READ)
		var dump_data := dump_file.get_buffer(dump_file.get_length())
		if dump_data.size() == (0x10000 - SNAPSHOT_PC):
			cpu.load_binary(dump_data, SNAPSHOT_PC)
			return

	if not FileAccess.file_exists(rom_path):
		push_error("No program file found in res://msx/screen2_game/")

func _load_vram_snapshot() -> void:
	var candidates := [
		"res://msx/screen2_game/game_vram_sync.bin",
		"res://msx/screen2_game/game_vram.bin",
	]
	for path in candidates:
		if not FileAccess.file_exists(path):
			continue

		var f := FileAccess.open(path, FileAccess.READ)
		var data := f.get_buffer(f.get_length())
		if data.size() == VRAM_SIZE:
			vram = data
			return

func _apply_initial_registers() -> void:
	cpu.set_registers({
		"AF":  0xE000, "AF2": 0x0444,
		"BC":  0x0003, "BC2": 0x0407,
		"DE":  0xE0B9, "DE2": 0x0000,
		"HL":  0x3B70, "HL2": 0x006A,
		"IX":  0xE03A, "IY":  0x012C,
		"SP":  0xE5E2,
		"PC":  0x0797,
		"I":   0x00,   "R":   0x73,
		"IFF1": 1,     "IFF2": 1,
		"IM":  1,
	})

func _apply_initial_vdp_regs() -> void:
	var values := [0x02, 0x62, 0x0E, 0x7F, 0x07, 0x76, 0x03, 0xE0]
	for i in range(values.size()):
		vdp_regs[i] = values[i]

func _render_screen2() -> void:
	for tile_row in range(SCREEN_ROWS):
		var section := tile_row / TILES_PER_SECTION
		var section_pattern_base := PATTERN_TABLE_BASE + section * 0x800
		var section_color_base := COLOR_TABLE_BASE + section * 0x800

		for tile_col in range(SCREEN_COLS):
			var name_addr := NAME_TABLE_BASE + tile_row * SCREEN_COLS + tile_col
			var tile_id := vram[name_addr & 0x3FFF]
			var pattern_addr := section_pattern_base + tile_id * 8
			var color_addr := section_color_base + tile_id * 8
			var px := tile_col * 8
			var py := tile_row * 8

			for line in range(8):
				var pattern_byte := vram[(pattern_addr + line) & 0x3FFF]
				var color_byte := vram[(color_addr + line) & 0x3FFF]
				var fg := (color_byte >> 4) & 0x0F
				var bg := color_byte & 0x0F

				for bit in range(8):
					var on := (pattern_byte & (0x80 >> bit)) != 0
					frame_image.set_pixel(px + bit, py + line, palette[fg] if on else palette[bg])

	_render_sprites_to_frame()

	frame_texture.update(frame_image)

func _render_sprites_to_frame() -> void:
	for plane in range(SPRITE_COUNT - 1, -1, -1):
		var attr_addr := SPRITE_ATTR_BASE + plane * 4
		var y_raw := vram[(attr_addr + 0) & 0x3FFF]
		var x_pos := vram[(attr_addr + 1) & 0x3FFF]
		var pat := vram[(attr_addr + 2) & 0x3FFF]
		var attr := vram[(attr_addr + 3) & 0x3FFF]

		if y_raw == 0xD0:
			break

		var color_idx := attr & 0x0F
		if color_idx == 0:
			continue

		var sprite_y := (y_raw + 1) & 0xFF
		var sprite_x := x_pos - 32 if (attr & 0x80) != 0 else x_pos
		var sprite_idx := pat / 4
		var pattern_base := SPRITE_PATTERN_BASE + sprite_idx * 32

		_draw_sprite_quadrant(pattern_base + 0, sprite_x + 0, sprite_y + 0, color_idx)
		_draw_sprite_quadrant(pattern_base + 8, sprite_x + 0, sprite_y + 8, color_idx)
		_draw_sprite_quadrant(pattern_base + 16, sprite_x + 8, sprite_y + 0, color_idx)
		_draw_sprite_quadrant(pattern_base + 24, sprite_x + 8, sprite_y + 8, color_idx)

func _draw_sprite_quadrant(pattern_addr: int, dst_x: int, dst_y: int, color_idx: int) -> void:
	for y in range(8):
		var byte := vram[(pattern_addr + y) & 0x3FFF]
		for x in range(8):
			if (byte & (0x80 >> x)) == 0:
				continue

			var px := dst_x + x
			var py := dst_y + y
			if px < 0 or px >= MSX_W or py < 0 or py >= MSX_H:
				continue
			frame_image.set_pixel(px, py, palette[color_idx])
