// z80_node.cpp — Z80 GDExtension wrapper
// Fixed version using correct field names from floooh/chips z80.h

// Define CHIPS_IMPL here (and only here) so z80.h compiles its implementation
// in exactly one translation unit.
#define CHIPS_IMPL
#include "z80_node.hpp"
#include <cstring>
#include <godot_cpp/core/class_db.hpp>

using namespace godot;

Z80Node::Z80Node() {
  memset(_ram, 0, sizeof(_ram));
  memset(_ports_in, 0, sizeof(_ports_in));
  memset(_ports_out, 0, sizeof(_ports_out));
  _int_pending = false;
  _nmi_pending = false;
  _int_data = 0xFF;

  z80_init(&_cpu);
  _pins = z80_prefetch(&_cpu, 0x0000); // Start at address 0
}

Z80Node::~Z80Node() {}

// ─── Bus handling (tick loop) ──────────────────────────────────────────────

void Z80Node::_handle_bus() {
  // Memory access
  if (_pins & Z80_MREQ) {
    const uint16_t addr = Z80_GET_ADDR(_pins);
    if (_pins & Z80_RD) {
      Z80_SET_DATA(_pins, _ram[addr]);
    } else if (_pins & Z80_WR) {
      _ram[addr] = Z80_GET_DATA(_pins);
    }
  }
  // I/O access
  else if (_pins & Z80_IORQ) {
    if (_pins & Z80_M1) {
      // Interrupt acknowledge
      Z80_SET_DATA(_pins, _int_data);
    } else {
      const uint16_t port = Z80_GET_ADDR(_pins) & 0xFF;
      if (_pins & Z80_RD) {
        Z80_SET_DATA(_pins, _ports_in[port]);
      } else if (_pins & Z80_WR) {
        _ports_out[port] = Z80_GET_DATA(_pins);
      }
    }
  }

  // Interrupt signals (pins are active while high)
  if (_nmi_pending) {
    _pins |= Z80_NMI;
    _nmi_pending = false;
  }
  if (_int_pending) {
    _pins |= Z80_INT;
    _int_pending = false;
  }
}

// ─── Memoria ─────────────────────────────────────────────────────────────────

PackedByteArray Z80Node::get_memory() const {
  PackedByteArray out;
  out.resize(RAM_SIZE);
  memcpy(out.ptrw(), _ram, RAM_SIZE);
  return out;
}

void Z80Node::set_memory(const PackedByteArray &data) {
  int len = data.size();
  if (len > RAM_SIZE)
    len = RAM_SIZE;
  memcpy(_ram, data.ptr(), len);
}

int Z80Node::mem_read(int addr) const {
  if (addr < 0 || addr >= RAM_SIZE)
    return 0;
  return _ram[addr];
}

void Z80Node::mem_write(int addr, int val) {
  if (addr < 0 || addr >= RAM_SIZE)
    return;
  _ram[addr] = static_cast<uint8_t>(val);
}

void Z80Node::load_binary(const PackedByteArray &data, int base_addr) {
  if (base_addr < 0 || base_addr >= RAM_SIZE)
    return;
  int len = data.size();
  if (base_addr + len > RAM_SIZE)
    len = RAM_SIZE - base_addr;
  memcpy(_ram + base_addr, data.ptr(), len);
}

// ─── Ejecución ───────────────────────────────────────────────────────────────

int Z80Node::execute_cycles(int n) {
  int cycles_done = 0;
  while (cycles_done < n) {
    _pins = z80_tick(&_cpu, _pins);
    _handle_bus();
    cycles_done++;

    // Break early if in a HALT state or similar if needed?
    // For now, simple cycle count.
  }
  return 0;
}

void Z80Node::reset() { _pins = z80_reset(&_cpu); }

// ─── Interrupciones ─────────────────────────────────────────────────────────

void Z80Node::trigger_int(int bus_data) {
  _int_data = static_cast<uint8_t>(bus_data & 0xFF);
  _int_pending = true;
}

void Z80Node::trigger_nmi() { _nmi_pending = true; }

// ─── Registros ───────────────────────────────────────────────────────────────

Dictionary Z80Node::get_registers() const {
  Dictionary d;
  d["PC"] = (int)_cpu.pc;
  d["SP"] = (int)_cpu.sp;
  d["AF"] = (int)_cpu.af;
  d["BC"] = (int)_cpu.bc;
  d["DE"] = (int)_cpu.de;
  d["HL"] = (int)_cpu.hl;
  d["IX"] = (int)_cpu.ix;
  d["IY"] = (int)_cpu.iy;
  d["AF2"] = (int)_cpu.af2;
  d["BC2"] = (int)_cpu.bc2;
  d["DE2"] = (int)_cpu.de2;
  d["HL2"] = (int)_cpu.hl2;
  d["I"] = (int)_cpu.ir >> 8;
  d["R"] = (int)_cpu.ir & 0xFF;
  d["IFF1"] = (int)_cpu.iff1;
  d["IFF2"] = (int)_cpu.iff2;
  d["IM"] = (int)_cpu.im;
  return d;
}

void Z80Node::set_pc(int addr) {
  _pins = z80_prefetch(&_cpu, static_cast<uint16_t>(addr));
}

// ─── Puertos ─────────────────────────────────────────────────────────────────

void Z80Node::set_port_in(int port, int value) {
  if (port < 0 || port >= PORT_SIZE)
    return;
  _ports_in[port] = static_cast<uint8_t>(value & 0xFF);
}

int Z80Node::get_port_out(int port) const {
  if (port < 0 || port >= PORT_SIZE)
    return 0;
  return _ports_out[port];
}

PackedByteArray Z80Node::get_ports_out() const {
  PackedByteArray out;
  out.resize(PORT_SIZE);
  memcpy(out.ptrw(), _ports_out, PORT_SIZE);
  return out;
}

PackedByteArray Z80Node::get_ports_in() const {
  PackedByteArray out;
  out.resize(PORT_SIZE);
  memcpy(out.ptrw(), _ports_in, PORT_SIZE);
  return out;
}

// ─── Bind methods ────────────────────────────────────────────────────────────

void Z80Node::_bind_methods() {
  ClassDB::bind_method(D_METHOD("get_memory"), &Z80Node::get_memory);
  ClassDB::bind_method(D_METHOD("set_memory", "data"), &Z80Node::set_memory);
  ClassDB::bind_method(D_METHOD("mem_read", "addr"), &Z80Node::mem_read);
  ClassDB::bind_method(D_METHOD("mem_write", "addr", "val"),
                       &Z80Node::mem_write);
  ClassDB::bind_method(D_METHOD("load_binary", "data", "base_addr"),
                       &Z80Node::load_binary);

  ClassDB::bind_method(D_METHOD("execute_cycles", "n"),
                       &Z80Node::execute_cycles);
  ClassDB::bind_method(D_METHOD("reset"), &Z80Node::reset);

  ClassDB::bind_method(D_METHOD("trigger_int", "bus_data"),
                       &Z80Node::trigger_int);
  ClassDB::bind_method(D_METHOD("trigger_nmi"), &Z80Node::trigger_nmi);

  ClassDB::bind_method(D_METHOD("get_registers"), &Z80Node::get_registers);
  ClassDB::bind_method(D_METHOD("set_pc", "addr"), &Z80Node::set_pc);

  ClassDB::bind_method(D_METHOD("set_port_in", "port", "value"),
                       &Z80Node::set_port_in);
  ClassDB::bind_method(D_METHOD("get_port_out", "port"),
                       &Z80Node::get_port_out);
  ClassDB::bind_method(D_METHOD("get_ports_out"), &Z80Node::get_ports_out);
  ClassDB::bind_method(D_METHOD("get_ports_in"), &Z80Node::get_ports_in);
}
