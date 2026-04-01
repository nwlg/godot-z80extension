# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

A GDExtension plugin for Godot 4.2+ that exposes a cycle-accurate Z80 CPU emulator (based on [floooh/chips](https://github.com/floooh/chips)) to GDScript via the `Z80Node` class. The core emulator is C++17; demos and tooling are GDScript/Python.

## Build

```bash
# First-time: ensure submodules are initialized
git submodule update --init --recursive

# Build the shared library
cmake -B build
cmake --build build
# Output: bin/libz80_plugin.so
```

The `.gdextension` file at the project root registers the plugin automatically when the project is opened in Godot. No install step needed — just rebuild and reload the Godot editor.

## Architecture

### C++ layer (`src/`)
- `z80_node.hpp` / `z80_node.cpp` — `Z80Node` class: wraps `thirdparty/chips/z80.h`, owns 64 KB RAM and 256-port arrays, exposes tick-based execution, register access, interrupt control, and I/O callbacks to GDScript.
- `register_types.cpp` — GDExtension module initialization; registers `Z80Node` with Godot's ClassDB.
- `doc_data.cpp` — Auto-generated documentation strings (don't edit by hand; regenerate via Godot's `--doctool`).

### GDScript layer
- `scripts/z80_dasm.gd` — Standalone `Z80Dasm` class. Pure GDScript Z80 disassembler covering all prefix groups (CB, ED, DD/FD, DDCB/FDCB). Use as:
  ```gdscript
  var r = Z80Dasm.disasm(func(a): return cpu.mem_read(a), pc)
  # r["text"] → mnemonic string, r["length"] → byte count
  ```
- `scenes/scene_test_io/scene_test_io.gd` — Full MSX1 step debugger. Implements TMS9918A VDP state machine in GDScript (ports 0x98/0x99), breakpoints, register panel, VRAM viewer, and disassembly display. This is the reference for how to wire up `Z80Node` in a real emulator.
- `scenes/main_scene/main_scene.gd` — Minimal demo: loads a binary, writes operands, reads result.

### Key dependency
`thirdparty/chips/z80.h` is the vendored single-header Z80 emulator core (not a git submodule). `thirdparty/godot-cpp/` is a git submodule providing Godot's C++ binding API.

## Z80Node API Quick Reference

**Execution:** `execute_cycles(n)`, `execute_instruction()`, `execute_until_pc(target, max)`, `execute_cycles_with_breakpoints(n, bps)` — returns `-1` on breakpoint hit.

**Registers:** `get_registers() -> Dictionary` with keys `{PC, SP, AF, BC, DE, HL, IX, IY, AF2, BC2, DE2, HL2, I, R, IFF1, IFF2, IM}`; `set_registers(dict)`, `get_instr_pc()` (M1/T2 bus address, needed for accurate disassembly).

**Memory:** `load_binary(data, base_addr)`, `mem_read(addr)`, `mem_write(addr, val)`, `get_memory()`, `set_memory(data)`.

**I/O:** `set_port_in_callback(callable)`, `set_port_out_callback(callable)` — callbacks fire on every `IN`/`OUT` instruction; fallback to static `set_port_in(port, val)` / `get_port_out(port)`.

**Interrupts:** `trigger_int(bus_data)` (`bus_data=0xFF` for MSX IM1), `trigger_nmi()`, `clear_int()`.

## MSX Timing Reference

One PAL MSX frame ≈ **71591 T-states** at 50 Hz. The scene_test_io demo uses `_physics_process` (50 Hz) to drive `trigger_int(0xFF)` + `execute_cycles_with_breakpoints(71591, breakpoints)` each frame, which is the standard MSX emulation loop.

## Tools

`tools/msx_vram_extractor.py` — extracts tileset and sprite PNGs from a raw 16 KB TMS9918A VRAM dump. Requires PIL; use the bundled `tools/myenv/` venv.
