class_name Z80Dasm
# Z80 disassembler — pure GDScript
# Z80Dasm.disasm(read_cb, pc) -> {text: String, length: int}
# read_cb: Callable(addr:int)->int  (returns byte at address)

static func disasm(rd: Callable, pc: int) -> Dictionary:
	var b := _rb(rd, pc)
	match b:
		0xCB: return _decode_cb(rd, pc, "", 0)
		0xDD: return _decode_xy(rd, pc, "IX")
		0xED: return _decode_ed(rd, pc)
		0xFD: return _decode_xy(rd, pc, "IY")
	return _decode_main(rd, pc, b, "HL", "H", "L")

# ─── helpers ──────────────────────────────────────────────────────────────────

static func _rb(rd: Callable, a: int) -> int:
	return rd.call(a & 0xFFFF) & 0xFF

static func _rw(rd: Callable, a: int) -> int:
	return _rb(rd, a) | (_rb(rd, a + 1) << 8)

static func _sext(b: int) -> int:
	b &= 0xFF
	return b if b < 128 else b - 256

static func _rel(pc: int, e: int) -> int:
	return (pc + 2 + _sext(e)) & 0xFFFF

static func _h2(v: int) -> String:
	return "%02Xh" % (v & 0xFF)

static func _h4(v: int) -> String:
	return "%04Xh" % (v & 0xFFFF)

static func _disp(d: int) -> String:
	var v := _sext(d)
	if v == 0:   return "+0"
	if v > 0:    return "+%02Xh" % v
	return "-%02Xh" % (-v)

static func _rn(n: int, hl: String, h: String, l: String) -> String:
	return (["B","C","D","E",h,l,"(%s)" % hl,"A"])[n & 7]

static func _rp(n: int, hl: String) -> String:
	return (["BC","DE",hl,"SP"])[n & 3]

static func _rp2(n: int, hl: String) -> String:
	return (["BC","DE",hl,"AF"])[n & 3]

static func _cc(n: int) -> String:
	return (["NZ","Z","NC","C","PO","PE","P","M"])[n & 7]

static func _alu(op: int, operand: String) -> String:
	return (["ADD A,","ADC A,","SUB ","SBC A,","AND ","XOR ","OR ","CP "])[op & 7] + operand

static func _rot(op: int, operand: String) -> String:
	return (["RLC","RRC","RL","RR","SLA","SRA","SLL","SRL"])[op & 7] + " " + operand

# ─── main opcode table (also used by DD/FD with substituted names) ────────────

static func _decode_main(rd: Callable, pc: int, b: int, hl: String, h: String, l: String) -> Dictionary:
	var x := (b >> 6) & 3
	var y := (b >> 3) & 7
	var z := b & 7
	var p := y >> 1
	var q := y & 1

	# x=1: LD r,r' (or HALT)
	if x == 1:
		if b == 0x76:
			return {text="HALT", length=1}
		return {text="LD %s,%s" % [_rn(y,hl,h,l), _rn(z,hl,h,l)], length=1}

	# x=2: ALU A,r
	if x == 2:
		return {text=_alu(y, _rn(z,hl,h,l)), length=1}

	# x=0
	if x == 0:
		match z:
			0:
				match y:
					0: return {text="NOP", length=1}
					1: return {text="EX AF,AF'", length=1}
					2:
						var e := _rb(rd, pc+1)
						return {text="DJNZ %s" % _h4(_rel(pc,e)), length=2}
					3:
						var e := _rb(rd, pc+1)
						return {text="JR %s" % _h4(_rel(pc,e)), length=2}
					_:
						var e := _rb(rd, pc+1)
						var ccs := ["NZ","Z","NC","C"]
						return {text="JR %s,%s" % [ccs[y-4], _h4(_rel(pc,e))], length=2}
			1:
				if q == 0:
					return {text="LD %s,%s" % [_rp(p,hl), _h4(_rw(rd,pc+1))], length=3}
				else:
					return {text="ADD %s,%s" % [hl, _rp(p,hl)], length=1}
			2:
				match y:
					0: return {text="LD (BC),A", length=1}
					1: return {text="LD A,(BC)", length=1}
					2: return {text="LD (DE),A", length=1}
					3: return {text="LD A,(DE)", length=1}
					4: return {text="LD (%s),%s"  % [_h4(_rw(rd,pc+1)), hl], length=3}
					5: return {text="LD %s,(%s)"  % [hl, _h4(_rw(rd,pc+1))], length=3}
					6: return {text="LD (%s),A"   % _h4(_rw(rd,pc+1)), length=3}
					7: return {text="LD A,(%s)"   % _h4(_rw(rd,pc+1)), length=3}
			3:
				if q == 0:
					return {text="INC %s" % _rp(p,hl), length=1}
				else:
					return {text="DEC %s" % _rp(p,hl), length=1}
			4: return {text="INC %s" % _rn(y,hl,h,l), length=1}
			5: return {text="DEC %s" % _rn(y,hl,h,l), length=1}
			6:
				return {text="LD %s,%s" % [_rn(y,hl,h,l), _h2(_rb(rd,pc+1))], length=2}
			7:
				var t7 := ["RLCA","RRCA","RLA","RRA","DAA","CPL","SCF","CCF"]
				return {text=t7[y], length=1}

	# x=3
	match z:
		0: return {text="RET %s" % _cc(y), length=1}
		1:
			if q == 0:
				return {text="POP %s" % _rp2(p,hl), length=1}
			match p:
				0: return {text="RET", length=1}
				1: return {text="EXX", length=1}
				2: return {text="JP (%s)" % hl, length=1}
				3: return {text="LD SP,%s" % hl, length=1}
		2: return {text="JP %s,%s" % [_cc(y), _h4(_rw(rd,pc+1))], length=3}
		3:
			match y:
				0: return {text="JP %s" % _h4(_rw(rd,pc+1)), length=3}
				2: return {text="OUT (%s),A" % _h2(_rb(rd,pc+1)), length=2}
				3: return {text="IN A,(%s)" % _h2(_rb(rd,pc+1)), length=2}
				4: return {text="EX (SP),%s" % hl, length=1}
				5: return {text="EX DE,HL", length=1}
				6: return {text="DI", length=1}
				7: return {text="EI", length=1}
		4: return {text="CALL %s,%s" % [_cc(y), _h4(_rw(rd,pc+1))], length=3}
		5:
			if q == 0:
				return {text="PUSH %s" % _rp2(p,hl), length=1}
			if p == 0:
				return {text="CALL %s" % _h4(_rw(rd,pc+1)), length=3}
		6: return {text=_alu(y, _h2(_rb(rd,pc+1))), length=2}
		7: return {text="RST %02Xh" % (y * 8), length=1}

	return {text="DB %s" % _h2(b), length=1}

# ─── CB prefix ────────────────────────────────────────────────────────────────

static func _decode_cb(rd: Callable, pc: int, xy: String, disp: int) -> Dictionary:
	# plain CB: op at pc+1, length=2
	# DDCB/FDCB: disp at pc+2, op at pc+3, length=4
	var op_off := 1 if xy.is_empty() else 3
	var length  := 2 if xy.is_empty() else 4
	var op  := _rb(rd, pc + op_off)
	var bit := (op >> 3) & 7
	var ri  := op & 7
	var x   := (op >> 6) & 3

	var ind := ""
	if xy.is_empty():
		ind = _rn(ri, "HL", "H", "L")
	else:
		ind = "(%s%s)" % [xy, _disp(disp)]

	match x:
		0: return {text=_rot(op >> 3, ind), length=length}
		1:
			var target := ind if xy.is_empty() else "(%s%s)" % [xy, _disp(disp)]
			return {text="BIT %d,%s" % [bit, target], length=length}
		2:
			var target := ind if xy.is_empty() else "(%s%s)" % [xy, _disp(disp)]
			if not xy.is_empty() and ri != 6:
				return {text="RES %d,%s -> %s" % [bit, target, _rn(ri,"HL","H","L")], length=length}
			return {text="RES %d,%s" % [bit, target], length=length}
		3:
			var target := ind if xy.is_empty() else "(%s%s)" % [xy, _disp(disp)]
			if not xy.is_empty() and ri != 6:
				return {text="SET %d,%s -> %s" % [bit, target, _rn(ri,"HL","H","L")], length=length}
			return {text="SET %d,%s" % [bit, target], length=length}

	return {text="DB CBh,%s" % _h2(op), length=length}

# ─── ED prefix ────────────────────────────────────────────────────────────────

static func _decode_ed(rd: Callable, pc: int) -> Dictionary:
	var op := _rb(rd, pc+1)
	var x  := (op >> 6) & 3
	var y  := (op >> 3) & 7
	var z  := op & 7
	var p  := y >> 1

	if x == 1:
		match z:
			0:
				if y == 6: return {text="IN F,(C)", length=2}
				return {text="IN %s,(C)" % _rn(y,"HL","H","L"), length=2}
			1:
				if y == 6: return {text="OUT (C),0", length=2}
				return {text="OUT (C),%s" % _rn(y,"HL","H","L"), length=2}
			2:
				if y & 1:
					return {text="ADC HL,%s" % _rp(p,"HL"), length=2}
				return {text="SBC HL,%s" % _rp(p,"HL"), length=2}
			3:
				var nn := _rw(rd, pc+2)
				if y & 1:
					return {text="LD %s,(%s)" % [_rp(p,"HL"), _h4(nn)], length=4}
				return {text="LD (%s),%s" % [_h4(nn), _rp(p,"HL")], length=4}
			4: return {text="NEG", length=2}
			5:
				if y == 1: return {text="RETI", length=2}
				return {text="RETN", length=2}
			6:
				var im_t := [0,0,1,2,0,0,1,2]
				return {text="IM %d" % im_t[y], length=2}
			7:
				var t7 := ["LD I,A","LD R,A","LD A,I","LD A,R","RRD","RLD","NOP*","NOP*"]
				return {text=t7[y], length=2}

	if x == 2:
		var blk: Dictionary = {
			0xA0:"LDI",  0xA1:"CPI",  0xA2:"INI",  0xA3:"OUTI",
			0xA8:"LDD",  0xA9:"CPD",  0xAA:"IND",  0xAB:"OUTD",
			0xB0:"LDIR", 0xB1:"CPIR", 0xB2:"INIR", 0xB3:"OTIR",
			0xB8:"LDDR", 0xB9:"CPDR", 0xBA:"INDR", 0xBB:"OTDR"
		}
		if op in blk:
			return {text=blk[op], length=2}

	return {text="DB EDh,%s" % _h2(op), length=2}

# ─── DD / FD prefix ───────────────────────────────────────────────────────────

static func _decode_xy(rd: Callable, pc: int, xy: String) -> Dictionary:
	var b1 := _rb(rd, pc+1)

	# XYCB
	if b1 == 0xCB:
		var d := _rb(rd, pc+2)
		return _decode_cb(rd, pc, xy, d)

	var xh := xy + "H"
	var xl := xy + "L"
	var ind_xy := "(%s)" % xy   # placeholder; real (xy+d) needs displacement byte

	var x := (b1 >> 6) & 3
	var y := (b1 >> 3) & 7
	var z := b1 & 7
	var p := y >> 1
	var q := y & 1

	# Instructions that reference (HL) need an explicit displacement byte
	if x == 1 and (y == 6 or z == 6) and b1 != 0x76:
		var d  := _rb(rd, pc+2)
		var ind := "(%s%s)" % [xy, _disp(d)]
		if y == 6:
			return {text="LD %s,%s" % [ind, _rn(z,"HL","H","L")], length=3}
		else:
			return {text="LD %s,%s" % [_rn(y,"HL","H","L"), ind], length=3}

	if x == 2 and z == 6:
		var d  := _rb(rd, pc+2)
		var ind := "(%s%s)" % [xy, _disp(d)]
		return {text=_alu(y, ind), length=3}

	if x == 0:
		match z:
			4:
				if y == 6:
					var d := _rb(rd, pc+2)
					return {text="INC (%s%s)" % [xy, _disp(d)], length=3}
			5:
				if y == 6:
					var d := _rb(rd, pc+2)
					return {text="DEC (%s%s)" % [xy, _disp(d)], length=3}
			6:
				if y == 6:
					var d := _rb(rd, pc+2)
					var n := _rb(rd, pc+3)
					return {text="LD (%s%s),%s" % [xy, _disp(d), _h2(n)], length=4}

	# All other instructions: substitute HL→xy, H→xyH, L→xyL in _decode_main
	# pc+1 is the start of the "real" instruction (after prefix byte)
	var res := _decode_main(rd, pc+1, b1, xy, xh, xl)
	res["length"] += 1   # account for the prefix byte
	return res
