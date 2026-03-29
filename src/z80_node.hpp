#pragma once
#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

// z80.h from floooh/chips — tick-based, single-header C
// CHIPS_IMPL must be defined in exactly ONE .cpp file before including this header.
extern "C" {
#include "../thirdparty/chips/z80.h"
}

namespace godot {

// Z80Node — exposes a complete Z80 CPU emulator to GDScript.
//
// Memory model: 64 KB internal uint8_t array, accessible from GDScript
//               as PackedByteArray.
// Execution: tick-based loop (z80_tick per clock cycle).
// Interrupts: trigger_int / trigger_nmi inject pins on the next tick.
// I/O ports : 256-byte in/out arrays updated each tick.

class Z80Node : public Node {
  GDCLASS(Z80Node, Node)

public:
  static const int RAM_SIZE = 65536;
  static const int PORT_SIZE = 256;

  Z80Node();
  ~Z80Node();

  // ── Memoria ─────────────────────────────────────────────────────────────
  PackedByteArray get_memory() const;
  void set_memory(const PackedByteArray &data);
  int mem_read(int addr) const;
  void mem_write(int addr, int val);
  /// Carga data en _ram a partir de base_addr
  void load_binary(const PackedByteArray &data, int base_addr);

  // ── Ejecución ───────────────────────────────────────────────────────────
  /// Ejecuta n ciclos T. Devuelve sobra (aprox — el loop para en instrucción
  /// completa).
  int execute_cycles(int n);
  void reset();

  // ── Interrupciones ──────────────────────────────────────────────────────
  void trigger_int(int bus_data); // MSX VBI: bus_data = 0xFF
  void trigger_nmi();

  // ── Registros (debug) ───────────────────────────────────────────────────
  Dictionary get_registers() const;
  void set_pc(int addr);

  // ── Puertos I/O ─────────────────────────────────────────────────────────
  void set_port_in(int port, int value);
  int get_port_out(int port) const;
  PackedByteArray get_ports_out() const;
  PackedByteArray get_ports_in() const;

protected:
  static void _bind_methods();

private:
  z80_t _cpu;
  uint64_t _pins; // current pin state (returned by z80_tick / z80_init)

  uint8_t _ram[RAM_SIZE];
  uint8_t _ports_in[PORT_SIZE];
  uint8_t _ports_out[PORT_SIZE];

  bool _int_pending;
  uint8_t _int_data;
  bool _nmi_pending;

  // Process one tick of the bus (called inside execute_cycles loop)
  void _handle_bus();
};

} // namespace godot
