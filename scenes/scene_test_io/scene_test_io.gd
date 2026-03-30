extends Node2D

# ── Nodos UI ──────────────────────────────────────────────────────────────────
@onready var cpu          = $Z80
@onready var btn_run: Button      = $UI/Root/VMain/HControls/BtnRun
@onready var btn_step: Button     = $UI/Root/VMain/HControls/BtnStep
@onready var btn_step_over: Button = $UI/Root/VMain/HControls/BtnStepOver
@onready var btn_reset: Button    = $UI/Root/VMain/HControls/BtnReset
@onready var chk_pc: CheckBox  = $UI/Root/VMain/HControls/ChkPC
@onready var log_label         = $UI/Root/VMain/HContent/VRight/Log

# Registros
@onready var lbl_af: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblAF
@onready var lbl_bc: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblBC
@onready var lbl_de: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblDE
@onready var lbl_hl: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblHL
@onready var lbl_ix: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIX
@onready var lbl_sp: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblSP
@onready var lbl_ir: Label     = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIR
@onready var lbl_iff: Label    = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblIFF
@onready var lbl_flags: Label  = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblFlags
# VDP
@onready var lbl_vdp_addr: Label   = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPAddr
@onready var lbl_vdp_status: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPStatus
@onready var lbl_vdp_regs: Label   = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblVDPRegs
# Stats
@onready var lbl_frames: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblFrames
@onready var lbl_cycles: Label = $UI/Root/VMain/HContent/PanelRegs/MarginRegs/VRegs/LblCycles
# Instrucciones
@onready var lbl_prev: Label = $UI/Root/VMain/HContent/VRight/LblPrev
@onready var lbl_next: Label = $UI/Root/VMain/HContent/VRight/LblNext

# ── Estado emulación ──────────────────────────────────────────────────────────
enum Mode { STOPPED, RUNNING, PAUSED }
var mode: Mode = Mode.PAUSED

var port_out_states := {}
var port_in_states  := {}
var frame_counter   := 0
var total_cycles    := 0
var _prev_pc        := 0   # PC antes de la última instrucción ejecutada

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
		_log("ROM cargada: %d bytes" % data.size())
	else:
		_log("ADVERTENCIA: no se encontró %s" % path)

	# Estado inicial del MSX en 0x4122 (capturado desde OpenMSX)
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
	_log("Registros inicializados (estado MSX OpenMSX)")

	btn_run.pressed.connect(_on_btn_run)
	btn_step.pressed.connect(_on_btn_step)
	btn_step_over.pressed.connect(_on_btn_step_over)
	btn_reset.pressed.connect(_on_btn_reset)

	# Arranca pausado: Step y StepOver disponibles desde el primer momento
	btn_run.text           = "▶ Continuar"
	btn_step.disabled      = false
	btn_step_over.disabled = false

	_refresh_ui()

func _on_btn_run() -> void:
	match mode:
		Mode.STOPPED, Mode.PAUSED:
			mode = Mode.RUNNING
			btn_run.text           = "⏸ Pausar"
			btn_step.disabled      = true
			btn_step_over.disabled = true
			_log("--- EJECUTANDO ---")
		Mode.RUNNING:
			mode = Mode.PAUSED
			btn_run.text           = "▶ Continuar"
			btn_step.disabled      = false
			btn_step_over.disabled = false
			_log("--- PAUSADO ---")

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
	btn_run.text           = "▶ Continuar"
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

	_prev_pc = cpu.get_registers()["PC"]
	vdp_status |= 0x80
	cpu.trigger_int(0xFF)
	cpu.execute_cycles(71591)

	frame_counter += 1
	total_cycles  += 71591
	_refresh_ui()

func _exec_step() -> void:
	# _prev_pc = PC actual antes de ejecutar (lo que muestra "próxima instrucción")
	_prev_pc = cpu.get_instr_pc()
	var n: int = cpu.execute_instruction()
	total_cycles += n
	_refresh_ui()

func _exec_step_over() -> void:
	# Determina la longitud de la instrucción actual para calcular target_pc.
	# Para CALL, LDIR, DJNZ etc. el target es la instrucción siguiente en memoria.
	var cur_pc: int = cpu.get_instr_pc()
	var rd := func(a): return cpu.mem_read(a)
	var info: Dictionary = Z80Dasm.disasm(rd, cur_pc)
	var target_pc: int = (cur_pc + info["length"]) & 0xFFFF

	_prev_pc = cur_pc
	# Límite de 100000 instrucciones para no colgar Godot en bucles infinitos
	var n: int = cpu.execute_until_pc(target_pc, 100000)
	total_cycles += n
	_refresh_ui()

# ── Callbacks I/O ─────────────────────────────────────────────────────────────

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
	var pc: int          = regs["PC"]
	var f: int           = regs["AF"] & 0xFF

	# Registros principales
	lbl_af.text    = "AF: %04X  AF': %04X" % [regs["AF"],  regs["AF2"]]
	lbl_bc.text    = "BC: %04X  BC': %04X" % [regs["BC"],  regs["BC2"]]
	lbl_de.text    = "DE: %04X  DE': %04X" % [regs["DE"],  regs["DE2"]]
	lbl_hl.text    = "HL: %04X  HL': %04X" % [regs["HL"],  regs["HL2"]]
	lbl_ix.text    = "IX: %04X  IY:  %04X" % [regs["IX"],  regs["IY"]]
	lbl_sp.text    = "SP: %04X  PC:  %04X" % [regs["SP"],  pc]
	lbl_ir.text    = "I: %02X  R: %02X  IM: %d" % [regs["I"], regs["R"], regs["IM"]]
	lbl_iff.text   = "IFF1: %d  IFF2: %d" % [regs["IFF1"], regs["IFF2"]]

	# Flags descompuestos (registro F)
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
	lbl_cycles.text = "Ciclos: %d" % total_cycles

	# PC en vivo (solo si checkbox activo y ejecutando)
	if chk_pc.button_pressed and mode == Mode.RUNNING:
		lbl_sp.text += "  ←"

	# Última instrucción ejecutada
	lbl_prev.text = "PC: %04X  →  %s" % [_prev_pc, _dasm_at(_prev_pc)]

	# Próxima instrucción — usamos get_instr_pc() que lee el bus en M1/T2,
	# evitando el +1 que introduce _cpu.pc internamente.
	var next_pc: int = cpu.get_instr_pc()
	lbl_next.text = "PC: %04X  →  %s" % [next_pc, _dasm_at(next_pc)]

	# Log de puertos
	_update_ports_log()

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
		text = "(sin actividad I/O)"
	log_label.text = text

func _log(text: String) -> void:
	print(text)
	log_label.text += "\n" + text
