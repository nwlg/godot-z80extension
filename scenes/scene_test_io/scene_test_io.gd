extends Node2D

# ── UI Nodes ──────────────────────────────────────────────────────────────────
@onready var cpu          = $Z80
@onready var btn_run: Button      = $UI/Root/VMain/HControls/BtnRun
@onready var btn_step: Button     = $UI/Root/VMain/HControls/BtnStep
@onready var btn_step_over: Button = $UI/Root/VMain/HControls/BtnStepOver
@onready var btn_reset: Button    = $UI/Root/VMain/HControls/BtnReset
@onready var log_label         = $UI/Root/VMain/HContent/VRight/Log

# Registers
@onready var lbl_af: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblAF
@onready var lbl_bc: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblBC
@onready var lbl_de: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblDE
@onready var lbl_hl: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblHL
@onready var lbl_ix: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIX
@onready var lbl_sp: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblSP
@onready var lbl_ir: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIR
@onready var lbl_iff: Label    = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIFF
@onready var lbl_flags: Label  = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblFlags

# Breakpoints UI
@onready var txt_bp: LineEdit    = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/HBPInput/TxtBP
@onready var btn_add_bp: Button  = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/HBPInput/BtnAddBP
@onready var list_bp: ItemList   = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/ListBP

# VDP
@onready var lbl_vdp_addr: Label   = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPAddr
@onready var lbl_vdp_status: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPStatus
@onready var lbl_vdp_regs: Label   = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPRegs
# Stats
@onready var lbl_frames: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblFrames
@onready var lbl_cycles: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblCycles
# Instructions
@onready var lbl_prev: Label = $UI/Root/VMain/HContent/VRight/LblPrev
@onready var lbl_next: Label = $UI/Root/VMain/HContent/VRight/LblNext

# VRAM Viewer
@onready var vram_text: RichTextLabel = $UI/Root/VMain/HContent/VRight/HVRAMScroll/VRAMText
@onready var vram_scrollbar: VScrollBar = $UI/Root/VMain/HContent/VRight/HVRAMScroll/VRAMScrollBar
const VRAM_COLS := 16   # bytes per row
const VRAM_ROWS := 24   # visible rows at once
var _vram_scroll_row := 0

# ── Emulation State ───────────────────────────────────────────────────────────
enum Mode { STOPPED, RUNNING, PAUSED }
var mode: Mode = Mode.PAUSED

var port_out_states := {}
var port_in_states  := {}
var frame_counter   := 0
var total_cycles    := 0
var _prev_pc        := 0   # PC before the last executed instruction
var breakpoints: PackedInt32Array = []  # List of addresses (ints)

# ── VDP TMS9918A ──────────────────────────────────────────────────────────────
const VRAM_SIZE := 16384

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
	vdp_addr = 0
	vdp_latch_stage = 0
	vdp_latch_first = 0
	vdp_read_buffer = 0
	vdp_status = 0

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

func _ready() -> void:
	Engine.physics_ticks_per_second = 50
	Engine.max_physics_steps_per_frame = 1

	_vdp_init()

	cpu.set_port_in_callback(Callable(self, "_on_port_in"))
	cpu.set_port_out_callback(Callable(self, "_on_port_out"))

	var path := "res://msx/stepup_memdump_start_0x4122.bin"
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		var data := f.get_buffer(f.get_length())
		cpu.load_binary(data, 0)
		_log("ROM loaded: %d bytes" % data.size())
	else:
		_log("WARNING: %s not found" % path)

	# Initial MSX state at 0x4122 (captured from OpenMSX)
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
	_log("Registers initialized (MSX OpenMSX state)")

	btn_run.pressed.connect(_on_btn_run)
	btn_step.pressed.connect(_on_btn_step)
	btn_step_over.pressed.connect(_on_btn_step_over)
	btn_reset.pressed.connect(_on_btn_reset)
	
	btn_add_bp.pressed.connect(_on_btn_add_bp)
	list_bp.item_clicked.connect(_on_list_bp_item_clicked)

	# VRAM viewer scrollbar — total rows = 16384 / VRAM_COLS
	vram_scrollbar.max_value = (VRAM_SIZE / VRAM_COLS) - VRAM_ROWS
	vram_scrollbar.page = VRAM_ROWS
	vram_scrollbar.value_changed.connect(func(v): _vram_scroll_row = int(v); _update_vram_viewer())
	
	vram_text.gui_input.connect(_on_vram_text_gui_input)

	# Starts paused: Step and StepOver available from the beginning
	btn_run.text           = "▶ Continue"
	btn_step.disabled      = false
	btn_step_over.disabled = false

	_refresh_ui()

func _on_btn_run() -> void:
	match mode:
		Mode.STOPPED, Mode.PAUSED:
			mode = Mode.RUNNING
			btn_run.text           = "⏸ Pause"
			btn_step.disabled      = true
			btn_step_over.disabled = true
			_log("--- RUNNING ---")
		Mode.RUNNING:
			mode = Mode.PAUSED
			btn_run.text           = "▶ Continue"
			btn_step.disabled      = false
			btn_step_over.disabled = false
			_refresh_ui()
			_log("--- PAUSED ---")

func _on_btn_step() -> void:
	if mode == Mode.RUNNING:
		return
	mode = Mode.PAUSED
	_exec_step()

func _on_btn_step_over() -> void:
	if mode == Mode.RUNNING:
		return
	mode = Mode.PAUSED
	_exec_step_over()

func _on_btn_reset() -> void:
	mode = Mode.PAUSED
	btn_run.text           = "▶ Continue"
	btn_step.disabled      = false
	btn_step_over.disabled = false
	cpu.reset()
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
	_vdp_init()
	frame_counter = 0
	total_cycles  = 0
	_prev_pc      = 0
	port_in_states.clear()
	port_out_states.clear()
	_log("--- RESET ---")
	_refresh_ui()

func _physics_process(_delta) -> void:
	if mode != Mode.RUNNING:
		return

	_prev_pc = cpu.get_instr_pc()
	vdp_status |= 0x9F # 0x80
	cpu.trigger_int(0xFF)
	
	# We call the new C++ function that checks breakpoints instruction-by-instruction
	var n: int = cpu.execute_cycles_with_breakpoints(71591, breakpoints)
	
	if n == -1:
		# A breakpoint was reached exactly before executing the instruction
		_on_breakpoint_hit(cpu.get_instr_pc())
		return
		
	frame_counter += 1
	total_cycles  += n
	_refresh_ui()

func _on_breakpoint_hit(addr: int) -> void:
	mode = Mode.PAUSED
	btn_run.text           = "▶ Continue"
	btn_step.disabled      = false
	btn_step_over.disabled = false
	_log("!!! BREAKPOINT at 0x%04X !!!" % addr)
	_refresh_ui()

func _exec_step() -> void:
	# _prev_pc = current PC before execution (what "next instruction" shows)
	_prev_pc = cpu.get_instr_pc()
	var n: int = cpu.execute_instruction()
	total_cycles += n
	_refresh_ui()

func _exec_step_over() -> void:
	# Determines the length of the current instruction to calculate target_pc.
	# For CALL, LDIR, DJNZ etc. the target is the instruction following in memory.
	var cur_pc: int = cpu.get_instr_pc()
	var rd := func(a): return cpu.mem_read(a)
	var info: Dictionary = Z80Dasm.disasm(rd, cur_pc)
	var target_pc: int = (cur_pc + info["length"]) & 0xFFFF

	_prev_pc = cur_pc
	# 100000 instruction limit to not hang Godot in infinite loops
	var n: int = cpu.execute_until_pc(target_pc, 100000)
	total_cycles += n
	_refresh_ui()

# ── Breakpoints ───────────────────────────────────────────────────────────────

func _on_btn_add_bp() -> void:
	var text := txt_bp.text.strip_edges()
	if text.is_empty(): return
	
	var addr: int = text.hex_to_int()
	if not addr in breakpoints:
		breakpoints.append(addr)
		breakpoints.sort()
		_update_breakpoints_list()
	txt_bp.clear()

func _on_list_bp_item_clicked(index: int, _at_position: Vector2, mouse_button_index: int) -> void:
	if mouse_button_index == MOUSE_BUTTON_LEFT:
		breakpoints.remove_at(index)
		_update_breakpoints_list()

func _update_breakpoints_list() -> void:
	list_bp.clear()
	for bp in breakpoints:
		list_bp.add_item("0x%04X" % bp)

# ── I/O Callbacks ─────────────────────────────────────────────────────────────

func _on_port_in(port: int) -> int:
	var value: int
	match port:
		0x98: value = _vdp_data_read()
		0x99: value = _vdp_status_read()
		_:    value = 0xFF
	port_in_states[port] = value
	return value

func _on_port_out(port: int, value: int) -> void:
	match port:
		0x98: _vdp_data_write(value)
		0x99: _vdp_ctrl_write(value)
	port_out_states[port] = value

# ── UI ────────────────────────────────────────────────────────────────────────

func _refresh_ui() -> void:
	var regs: Dictionary = cpu.get_registers()
	var pc: int          = cpu.get_instr_pc() # Real PC (current instruction on the bus)
	var f: int           = regs["AF"] & 0xFF

	# Main registers
	lbl_af.text    = "AF: %04X  AF': %04X" % [regs["AF"],  regs["AF2"]]
	lbl_bc.text    = "BC: %04X  BC': %04X" % [regs["BC"],  regs["BC2"]]
	lbl_de.text    = "DE: %04X  DE': %04X" % [regs["DE"],  regs["DE2"]]
	lbl_hl.text    = "HL: %04X  HL': %04X" % [regs["HL"],  regs["HL2"]]
	lbl_ix.text    = "IX: %04X  IY:  %04X" % [regs["IX"],  regs["IY"]]
	lbl_sp.text    = "SP: %04X  PC:  %04X" % [regs["SP"],  pc]
	lbl_ir.text    = "I: %02X  R: %02X  IM: %d" % [regs["I"], regs["R"], regs["IM"]]
	lbl_iff.text   = "IFF1: %d  IFF2: %d" % [regs["IFF1"], regs["IFF2"]]

	# Decomposed flags (F register)
	var fs := "F: %s %s - %s - %s %s %s" % [
		"S" if f & 0x80 else "s",
		"Z" if f & 0x40 else "z",
		"H" if f & 0x10 else "h",
		"V" if f & 0x04 else "v",
		"N" if f & 0x02 else "n",
		"C" if f & 0x01 else "c"
	]
	lbl_flags.text = fs

	# VDP
	lbl_vdp_addr.text   = "addr: %04X  latch: %d" % [vdp_addr, vdp_latch_stage]
	lbl_vdp_status.text = "status: %02X  (INT=%d)" % [vdp_status, 1 if vdp_status & 0x80 else 0]
	lbl_vdp_regs.text   = "R0-3: %02X %02X %02X %02X\nR4-7: %02X %02X %02X %02X" % [
		vdp_regs[0], vdp_regs[1], vdp_regs[2], vdp_regs[3],
		vdp_regs[4], vdp_regs[5], vdp_regs[6], vdp_regs[7]
	]

	# Stats
	lbl_frames.text = "Frames: %d" % frame_counter
	lbl_cycles.text = "Cycles: %d" % total_cycles

	# Last executed instruction
	lbl_prev.text = "PC: %04X  →  %s" % [_prev_pc, _dasm_at(_prev_pc)]

	# Next instruction — we use get_instr_pc() which reads the bus during M1/T2,
	# avoiding the +1 internal increment of _cpu.pc.
	var next_pc: int = cpu.get_instr_pc()
	lbl_next.text = "PC: %04X  →  %s" % [next_pc, _dasm_at(next_pc)]

	# Ports log
	_update_ports_log()

	# VRAM viewer — only when paused (step, breakpoint, manual pause)
	if mode == Mode.PAUSED:
		_update_vram_viewer()

func _dasm_at(addr: int) -> String:
	var rd := func(a): return cpu.mem_read(a)
	var r: Dictionary = Z80Dasm.disasm(rd, addr)
	# also show raw bytes
	var raw := ""
	for i in range(r["length"]):
		raw += "%02X " % cpu.mem_read((addr + i) & 0xFFFF)
	return "%s  [%s]" % [r["text"], raw.strip_edges()]

func _update_ports_log() -> void:
	var text := ""
	if not port_out_states.is_empty():
		text += "[OUT]\n"
		var keys := port_out_states.keys()
		keys.sort()
		for k in keys:
			text += "  0x%02X → 0x%02X\n" % [k, port_out_states[k]]
	if not port_in_states.is_empty():
		text += "[IN]\n"
		var keys := port_in_states.keys()
		keys.sort()
		for k in keys:
			text += "  0x%02X ← 0x%02X\n" % [k, port_in_states[k]]
	if text.is_empty():
		text = "(no I/O activity)"
	log_label.text = text

func _update_vram_viewer() -> void:
	var total_rows: int = VRAM_SIZE / VRAM_COLS
	var end_row: int = min(_vram_scroll_row + VRAM_ROWS, total_rows)
	var text := "[font_size=20]"
	for row in range(_vram_scroll_row, end_row):
		var addr: int = row * VRAM_COLS
		text += "[color=#888888]%04X[/color] "  % addr
		for col in range(VRAM_COLS):
			text += "%02X " % vram[addr + col]
		text += "\n"
	text += "[/font_size]"
	vram_text.text = text

func _on_vram_text_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			vram_scrollbar.value -= vram_scrollbar.step * 3
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			vram_scrollbar.value += vram_scrollbar.step * 3
			get_viewport().set_input_as_handled()

func _log(text: String) -> void:
	print(text)
	log_label.text += "\n" + text
