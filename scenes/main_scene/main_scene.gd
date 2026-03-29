extends Node2D

@onready var z80: Z80Node = $Z80
@onready var spin_a: SpinBox = $UI/Center/Panel/Margin/VBox/HBoxA/SpinBoxA
@onready var spin_b: SpinBox = $UI/Center/Panel/Margin/VBox/HBoxB/SpinBoxB
@onready var label_result: Label = $UI/Center/Panel/Margin/VBox/LabelResult

const ROM_PATH    := "res://msx/test.bin"
const LOAD_ADDR   := 0x8000
const ADDR_A      := 0x9000
const ADDR_B      := 0x9001
const ADDR_RESULT := 0x9002
const CYCLES_RUN  := 200   # el programa necesita ~47 T-states; 200 es más que suficiente

var _rom: PackedByteArray

func _ready() -> void:
	var f := FileAccess.open(ROM_PATH, FileAccess.READ)
	if f == null:
		push_error("No se pudo abrir %s" % ROM_PATH)
		return
	_rom = f.get_buffer(f.get_length())
	f.close()

	$UI/Center/Panel/Margin/VBox/ButtonRun.pressed.connect(_on_run)

func _on_run() -> void:
	var val_a := int(spin_a.value)
	var val_b := int(spin_b.value)

	# Estado limpio en cada ejecución
	z80.reset()
	z80.load_binary(_rom, LOAD_ADDR)
	z80.mem_write(ADDR_A, val_a)
	z80.mem_write(ADDR_B, val_b)
	z80.set_pc(LOAD_ADDR)

	z80.execute_cycles(CYCLES_RUN)

	var result := z80.mem_read(ADDR_RESULT)
	label_result.text = "%d + %d = %d" % [val_a, val_b, result]
