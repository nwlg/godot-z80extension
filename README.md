# Z80Node — GDExtension for Godot 4.2+

A GDExtension plugin that exposes a complete, cycle-accurate Z80 CPU emulator (based on [floooh/chips](https://github.com/floooh/chips)) to GDScript via the `Z80Node` class.

## Prerequisites
This plugin is developed and tested on Linux (Ubuntu/Debian-based distributions).

### Essential Tools
You need a C++17 compiler (GCC/Clang), CMake 3.22+, and Python 3.

**Ubuntu / Debian / Mint:**
```bash
sudo apt update
sudo apt install build-essential cmake python3
```

**Fedora:**
```bash
sudo dnf groupinstall "Development Tools"
sudo dnf install cmake python3
```

**Arch Linux:**
```bash
sudo pacman -S base-devel cmake python
```

### Cloning the Repository
Since this project uses submodules (for `godot-cpp` and `chips`), you must clone it recursively:

**HTTPS:**
```bash
git clone --recursive https://gitlab.com/dihalt/godot-z80extension.git
```

**SSH:**
```bash
git clone --recursive git@gitlab.com:dihalt/godot-z80extension.git
```

*If you already cloned it without submodules, run:*
```bash
git submodule update --init --recursive
```

## Building
```bash
cmake -B build
cmake --build build
# → bin/libz80_plugin.so
```

## Adding to a Scene

1. Make sure `bin/libz80_plugin.so` exists (build above).
2. The `z80_plugin.gdextension` file at the project root registers it automatically in Godot.
3. In your scene, add a node of type **Z80Node**.

---

## API — Z80Node

### Memory

| Method | Description |
|--------|-------------|
| `load_binary(data, base_addr)` | Copies a `PackedByteArray` into RAM starting at `base_addr` |
| `get_memory() -> PackedByteArray` | Returns a full 64 KB copy of current RAM |
| `set_memory(data)` | Replaces the entire 64 KB RAM |
| `mem_read(addr) -> int` | Reads one byte (0–255) |
| `mem_write(addr, val)` | Writes one byte |

### Execution

| Method | Description |
|--------|-------------|
| `execute_cycles(n) -> int` | Runs ~n T-states. Returns the actual number of T-states executed. |
| `execute_cycles_with_breakpoints(n, bps) -> int` | Runs ~n T-states but stops immediately if PC hits a breakpoint. Returns -1 on hit. |
| `execute_instruction() -> int` | Executes exactly one complete instruction; returns T-states consumed |
| `execute_until_pc(target_pc, max_instrs) -> int` | Runs until PC reaches `target_pc` — use for step-over |
| `reset()` | Hardware reset of the CPU (RAM is preserved) |

### Interrupts

| Method | Description |
|--------|-------------|
| `trigger_int(bus_data)` | Asserts /INT; `bus_data` is placed on the bus during the ACK cycle (MSX: `0xFF`) |
| `trigger_nmi()` | Asserts /NMI — jumps to `0x0066` regardless of IFF1 |
| `clear_int()` | De-asserts /INT; call this when the peripheral releases the line (e.g. after VDP status read) |

### Registers

| Method | Description |
|--------|-------------|
| `get_registers() -> Dictionary` | Returns `{PC, SP, AF, BC, DE, HL, IX, IY, AF2, BC2, DE2, HL2, I, R, IFF1, IFF2, IM}` |
| `set_registers(regs)` | Sets any subset of registers from a Dictionary |
| `set_pc(addr)` | Equivalent to `set_registers({"PC": addr})` |
| `get_instr_pc() -> int` | Real address of the current instruction (M1/T2 bus); use in debuggers and disassemblers |

### I/O Ports

| Method | Description |
|--------|-------------|
| `set_port_in_callback(cb)` | Callable `func(port)->int` called on every `IN` instruction |
| `set_port_out_callback(cb)` | Callable `func(port, value)` called on every `OUT` instruction |
| `set_port_in(port, value)` | Static input value for `port` (used when no callback is set) |
| `get_port_out(port) -> int` | Last value written by the CPU to `port` via `OUT` |
| `get_ports_in() -> PackedByteArray` | All 256 input port values |
| `get_ports_out() -> PackedByteArray` | All 256 output port values |

---

## Project Scenes

The project includes three main scenes to demonstrate different aspects of the Z80 node and MSX emulation:

### 1. Basic Demo — `main_scene`
- **Path**: `res://scenes/main_scene/main_scene.tscn`
- **Purpose**: Minimal Z80 integration test.
- **Logic**: Loads `msx/test.bin`, performs a simple addition using memory addresses `0x9000-0x9002`, and updates the UI with the result.

### 2. MSX Debugger — `scene_test_io`
- **Path**: `res://scenes/scene_test_io/scene_test_io.tscn`
- **Purpose**: Low-level debugging and VDP introspection.
- **Features**: 
  - Live Z80 disassembly and register state.
  - Interactive VRAM hex viewer and VDP register status.
  - Control flow: Run, Pause, Step, Step Over, and Breakpoints.

### 3. MSX Engine — `msx_godot_engine`
- **Path**: `res://scenes/msx_godot_engine/msx_godot_engine.tscn`
- **Purpose**: Real-time game emulation (Step Up).
- **Features**:
  - **VDP Rendering**: Full implementation of tilemaps and sprites.
  - **Sprite System**: Handles up to 32 hardware sprites (16x16) with priority (Plane 0 is top-most). Includes support for the VRAM color attribute (bits 3-0 of the SAT entry) and customs tints (e.g., Sprite 12 red tint on specific color codes).
  - **Phase-Based Tinting**: Optimized polling of RAM `0xE600` to apply purple tints to specific tiles (248/249) during game phase transitions.
  - **VRAM Cleaning**: Automatic clearing of Name Table rows 19 and 20 to black on phase changes for visual feedback.
  - **Keyboard Matrix**: Emulates PPI ports `0xA9` and `0xAA`. Supports MSX Row 8 (cursors and space bar) mapped to Godot keyboard inputs.
  - **Audio Engine**: Integrated `AudioStreamPlayer` system for game sounds.
	- **Dynamic Triggers**: Polling system for RAM/VRAM conditions to trigger sound effects:
	  - **RAM Traps**: `ay` (0xE41C), `burp` (0xE41D), `jump` (0xE4F0).
	  - **Complex VRAM Events**: `startgame`, `gameover` (0x1974), `ufo` (sprite pattern 0x54).
	  - **State-Based Audio**: `step`, `count`, `nhe` (RAM 0xE01E transitions), `nextstage` (VRAM 0x1aaa).
  - **Dynamic Scaling**: Automatically fits the 256x192 MSX resolution to the Godot window.

### TMS9918A VDP Implementation
The VDP logic is implemented in GDScript (see `msx_godot_engine.gd` and `scene_test_io.gd`):
- Two-byte state machine on port `0x99` writes (latch stage 0/1).
- Memory-mapped access to 16 KB VRAM via port `0x98`.
- Support for Sprite Attribute Table (SAT) and Name Table rendering.

### Z80 Disassembler (`scripts/z80_dasm.gd`)
Pure GDScript class `Z80Dasm`, no external dependencies. Covers the complete Z80 instruction set:
- Base opcodes (00–FF), CB prefix, ED prefix.
- DD/FD prefix for IX/IY instructions.
- DDCB/FDCB prefix for bit operations with index.

```gdscript
var rd := func(a): return cpu.mem_read(a)
var r: Dictionary = Z80Dasm.disasm(rd, pc)
# r["text"]   → "LD A,(9000h)"
# r["length"] → 3
```

---

## Step Up — Complete Z80Node Example

**Step Up** (Toshiba-EMI, 1983) is a full working example of Z80Node in action. It runs the original unmodified MSX ROM inside the Godot engine using a technique called **Hybrid HLE port** (High-Level Emulation port): the Z80 CPU executes the real game code cycle-accurately, while the VDP (TMS9918A), audio, and keyboard are reimplemented in GDScript and rendered through Godot's modern pipeline.

<p align="center">
  <img src="msx/intro.png" alt="Step Up — cover" width="480"/>
</p>

| Original MSX | Godot Engine |
|:---:|:---:|
| <img src="msx/oldgame.png" width="400"/> | <img src="msx/newgame.png" width="400"/> |

### What it demonstrates

- **Full VDP emulation** — two-byte latch, VRAM read/write, Name Table and Sprite Attribute Table rendering.
- **32 hardware sprites** (16×16, 4× scaled) with per-plane priority and color attribute tinting.
- **Keyboard matrix** via PPI ports `0xA9`/`0xAA` — MSX Row 8 mapped to Godot inputs.
- **Audio triggers** — RAM/VRAM polling drives `AudioStreamPlayer` events (jump, step, UFO, game over…).
- **VRAM injection** — credits and overlay data written into VRAM each frame without touching the ROM.
- **Sprite animation** — fire sprites animated by substituting atlas regions at render time.
- **Logo overlay** — `Sprite2D` shown/hidden and animated based on live VRAM conditions.

The scene is at `res://scenes/msx_godot_engine/msx_godot_engine.tscn` and its script is the recommended starting point for building your own MSX-style game runner on top of Z80Node.

---

## Full MSX Example (GDScript)

```gdscript
extends Node2D

@onready var cpu = $Z80
var breakpoints: PackedInt32Array = []

func _ready():
	# Load MSX ROM at 0x4000
	var f := FileAccess.open("res://rom.bin", FileAccess.READ)
	cpu.load_binary(f.get_buffer(f.get_length()), 0x4000)

	# Initial state captured from OpenMSX
	cpu.set_registers({
		"AF": 0x0124, "BC": 0x0001, "DE": 0x4122, "HL": 0x4004,
		"IX": 0x4122, "IY": 0x0124, "SP": 0xF08E,
		"IFF1": 0, "IFF2": 0, "IM": 1, "PC": 0x4122,
	})

	cpu.set_port_in_callback(_on_port_in)
	cpu.set_port_out_callback(_on_port_out)

func _physics_process(_delta):    # 50 Hz
	vdp_status |= 0x80            # set vsync flag
	cpu.trigger_int(0xFF)
	
	# Execute frame cycles with breakpoint awareness
	var n = cpu.execute_cycles_with_breakpoints(71591, breakpoints)
	if n == -1:
		print("Breakpoint hit at: %04X" % cpu.get_instr_pc())

func _on_port_in(port: int) -> int:
	if port == 0x99:
		cpu.clear_int()           # VDP releases /INT on status read
		return 0x80               # bit 7 = vsync flag active
	return 0xFF

func _on_port_out(port: int, value: int) -> void:
	pass  # handle VDP, PSG, etc. writes here
```
