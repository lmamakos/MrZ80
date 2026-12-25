const PROGRAMS = [];
// A small Z-80: all documented instructions but the block I/O and the
// interrupt ones.  Registers are plain numbers; step() runs one instruction.
const SZ = new Uint8Array(256), PAR = new Uint8Array(256);
for (let i = 0; i < 256; i++) {
  let p = i; p ^= p >> 4; p ^= p >> 2; p ^= p >> 1;
  SZ[i] = (i & 0xA8) | (i ? 0 : 0x40);
  PAR[i] = SZ[i] | (p & 1 ? 0 : 4);
}
class Z80 {
  constructor(code, org) {
    this.m = new Uint8Array(65536); this.m.set(code, org);
    this.r = new Uint8Array(8);              // B C D E H L - A
    this.f = 0; this.alt = new Uint8Array(9);
    this.ix = 0; this.iy = 0; this.sp = 0xFFFF; this.pc = org;
    this.port = 0; this.data = 0; this.addr = org; this.wr = false; this.rd = false;
  }
  get bc() { return this.r[0] << 8 | this.r[1]; } set bc(v) { this.r[0] = v >> 8; this.r[1] = v; }
  get de() { return this.r[2] << 8 | this.r[3]; } set de(v) { this.r[2] = v >> 8; this.r[3] = v; }
  get hl() { return this.r[4] << 8 | this.r[5]; } set hl(v) { this.r[4] = v >> 8; this.r[5] = v; }
  get a() { return this.r[7]; } set a(v) { this.r[7] = v; }
  rb(p) { this.rd = true; this.addr = p &= 0xFFFF; return this.data = this.m[p]; }
  wb(p, v) { this.wr = true; this.addr = p &= 0xFFFF; this.data = this.m[p] = v; }
  rw(p) { return this.rb(p) | this.rb(p + 1) << 8; }
  ww(p, v) { this.wb(p, v & 255); this.wb(p + 1, v >> 8); }
  next() { const v = this.m[this.pc]; this.pc = this.pc + 1 & 0xFFFF; return v; }
  imm() { return this.next() | this.next() << 8; }
  push(v) { this.sp = this.sp - 2 & 0xFFFF; this.ww(this.sp, v); }
  pop() { const v = this.rw(this.sp); this.sp = this.sp + 2 & 0xFFFF; return v; }
  cond(y) { return !(this.f & [0x40, 1, 4, 0x80][y >> 1]) === !(y & 1); }
  alu(op, v) {
    const a = this.a, c = this.f & 1; let r;
    if (op < 2) {
      r = a + v + (op ? c : 0);
      this.f = SZ[r & 255] | (r >> 8) | ((a ^ v ^ r) & 16) | ((a ^ r) & (v ^ r) & 128) >> 5;
    } else if (op < 4 || op === 7) {
      r = a - v - (op === 3 ? c : 0);
      this.f = SZ[r & 255] | (r >> 8 & 1) | 2 | ((a ^ v ^ r) & 16) | ((a ^ v) & (a ^ r) & 128) >> 5;
      if (op === 7) { this.f = this.f & ~40 | v & 40; return; }
    } else {
      r = op === 4 ? a & v : op === 5 ? a ^ v : a | v;
      this.f = PAR[r] | (op === 4 ? 16 : 0);
    }
    this.a = r;
  }
  add16(x, y) {
    const r = x + y;
    this.f = this.f & 0xC4 | r >> 16 | (r >> 8 & 40) | ((x ^ y ^ r) >> 8 & 16);
    return r & 0xFFFF;
  }
  shift(op, v) {
    const c = this.f & 1; let r;
    switch (op) {
      case 0: r = v << 1 | v >> 7; break;    case 1: r = v >> 1 | v << 7; break;
      case 2: r = v << 1 | c; break;         case 3: r = v >> 1 | c << 7; break;
      case 4: r = v << 1; break;             case 5: r = v >> 1 | v & 128; break;
      case 6: r = v << 1 | 1; break;         default: r = v >> 1;
    }
    r &= 255; this.f = PAR[r] | (op & 1 ? v & 1 : v >> 7);
    return r;
  }
  step() {
    this.wr = this.rd = false;
    this.fetch = this.pc;
    let op = this.next(), ix = 0;
    while (op === 0xDD || op === 0xFD) { ix = op; op = this.next(); }
    if (op === 0xED) return this.ed();
    if (op === 0xCB) return this.cb(ix);
    const x = op >> 6, y = op >> 3 & 7, z = op & 7, p = y >> 1, q = y & 1;
    const H = () => ix === 0xDD ? this.ix : ix ? this.iy : this.hl;
    const setH = v => { if (ix === 0xDD) this.ix = v; else if (ix) this.iy = v; else this.hl = v; };
    const M = () => { if (!ix) return this.hl; const d = this.next(); return H() + (d << 24 >> 24) & 0xFFFF; };
    const half = i => ix && (i === 4 || i === 5);
    const get = i => half(i) ? (i === 4 ? H() >> 8 : H() & 255) : this.r[i];
    const put = (i, v) => { v &= 255;
      if (half(i)) setH(i === 4 ? H() & 255 | v << 8 : H() & 0xFF00 | v); else this.r[i] = v; };
    const rp = i => i === 0 ? this.bc : i === 1 ? this.de : i === 2 ? H() : this.sp;
    const setrp = (i, v) => { v &= 0xFFFF;
      if (i === 0) this.bc = v; else if (i === 1) this.de = v; else if (i === 2) setH(v); else this.sp = v; };
    if (x === 1) {
      if (op === 0x76) { this.pc = this.fetch; return; }
      if (z === 6) this.r[y] = this.rb(M());
      else if (y === 6) this.wb(M(), this.r[z]);
      else put(y, get(z));
      return;
    }
    if (x === 2) return this.alu(y, z === 6 ? this.rb(M()) : get(z));
    if (x === 0) switch (z) {
      case 0:
        if (y === 0) return;
        if (y === 1) { const t = this.alt[7] << 8 | this.alt[8]; this.alt[7] = this.a; this.alt[8] = this.f; this.a = t >> 8; this.f = t & 255; return; }
        { const d = this.next() << 24 >> 24;
          if (y === 2) this.r[0]--;
          if (y === 2 ? this.r[0] : y === 3 || this.cond(y - 4)) this.pc = this.pc + d & 0xFFFF; return; }
      case 1: if (q) setH(this.add16(H(), rp(p))); else setrp(p, this.imm()); return;
      case 2:
        if (p < 2) { const a = p ? this.de : this.bc; if (q) this.a = this.rb(a); else this.wb(a, this.a); return; }
        { const a = this.imm();
          if (p === 2) { if (q) setH(this.rw(a)); else this.ww(a, H()); }
          else if (q) this.a = this.rb(a); else this.wb(a, this.a); return; }
      case 3: setrp(p, rp(p) + (q ? -1 : 1)); return;
      case 4: case 5: {
        const at = y === 6 ? M() : 0, v = y === 6 ? this.rb(at) : get(y), r = (z === 4 ? v + 1 : v - 1) & 255;
        this.f = this.f & 1 | SZ[r] | (z === 4 ? (r & 15 ? 0 : 16) | (r === 128 ? 4 : 0)
          : 2 | (~r & 15 ? 0 : 16) | (r === 127 ? 4 : 0));
        if (y === 6) this.wb(at, r); else put(y, r); return; }
      case 6: if (y === 6) { const at = M(); this.wb(at, this.next()); } else put(y, this.next()); return;
      default: {
        const a = this.a, c = this.f & 1;
        if (y < 4) { const k = this.f & 0xC4, r = this.shift(y, a); this.a = r; this.f = k | r & 40 | this.f & 1; return; }
        if (y === 4) {
          let d = 0, cy = c; const h = this.f & 16, n = this.f & 2;
          if (h || (a & 15) > 9) d = 6;
          if (c || a > 0x99) { d |= 0x60; cy = 1; }
          const r = (n ? a - d : a + d) & 255; this.a = r;
          this.f = PAR[r] | n | cy | ((a ^ r) & 16); return; }
        if (y === 5) { this.a = ~a & 255; this.f = this.f & 0xC5 | this.a & 40 | 18; return; }
        this.f = this.f & 0xC4 | a & 40 | (y === 6 ? 1 : c ? 16 : 1); return; }
    }
    switch (z) {
      case 0: if (this.cond(y)) this.pc = this.pop(); return;
      case 1:
        if (!q) { const v = this.pop(); if (p === 3) { this.a = v >> 8; this.f = v & 255; } else setrp(p, v); return; }
        if (p === 0) this.pc = this.pop();
        else if (p === 1) for (let i = 0; i < 6; i++) { const t = this.r[i]; this.r[i] = this.alt[i]; this.alt[i] = t; }
        else if (p === 2) this.pc = H(); else this.sp = H();
        return;
      case 2: { const a = this.imm(); if (this.cond(y)) this.pc = a; return; }
      case 3:
        if (y === 0) this.pc = this.imm();
        else if (y === 2) { this.next(); this.port = this.data = this.a; this.out = true; }
        else if (y === 3) { this.next(); this.a = 255; }
        else if (y === 4) { const v = this.rw(this.sp); this.ww(this.sp, H()); setH(v); }
        else if (y === 5) { const t = this.de; this.de = this.hl; this.hl = t; }
        return;
      case 4: { const a = this.imm(); if (this.cond(y)) { this.push(this.pc); this.pc = a; } return; }
      case 5:
        if (!q) this.push(p === 3 ? this.a << 8 | this.f : rp(p));
        else { const a = this.imm(); this.push(this.pc); this.pc = a; }
        return;
      case 6: return this.alu(y, this.next());
      default: this.push(this.pc); this.pc = y * 8;
    }
  }
  cb(ix) {
    let at = 0;
    if (ix) at = (ix === 0xDD ? this.ix : this.iy) + (this.next() << 24 >> 24) & 0xFFFF;
    const op = this.next(), x = op >> 6, y = op >> 3 & 7, z = op & 7;
    if (!ix) at = this.hl;
    const mem = ix || z === 6, v = mem ? this.rb(at) : this.r[z];
    if (x === 1) {
      const t = v & 1 << y;
      this.f = this.f & 1 | 16 | (t ? t & 128 : 0x44) | (mem ? at >> 8 : v) & 40; return;
    }
    const r = x === 0 ? this.shift(y, v) : x === 2 ? v & ~(1 << y) : v | 1 << y;
    if (mem) this.wb(at, r);
    if (z !== 6) this.r[z] = r;
  }
  ed() {
    const op = this.next(), x = op >> 6, y = op >> 3 & 7, z = op & 7, p = y >> 1, q = y & 1;
    if (x === 2 && z < 2 && y > 3) {
      const d = y & 1 ? -1 : 1, v = this.rb(this.hl);
      if (z === 0) {
        this.wb(this.de, v); this.de = this.de + d & 0xFFFF;
        const n = v + this.a; this.f = this.f & 0xC1 | n & 8 | (n & 2) << 4;
      } else {
        const r = this.a - v & 255, h = (this.a ^ v ^ r) & 16, n = r - (h >> 4);
        this.f = this.f & 1 | 2 | r & 128 | (r ? 0 : 64) | h | n & 8 | (n & 2) << 4;
      }
      this.hl = this.hl + d & 0xFFFF; this.bc = this.bc - 1 & 0xFFFF;
      if (this.bc) this.f |= 4;
      if (y > 5 && this.bc && !(z && this.f & 64)) this.pc = this.fetch;
      return;
    }
    if (x !== 1) return;
    const rp = () => p === 0 ? this.bc : p === 1 ? this.de : p === 2 ? this.hl : this.sp;
    if (z === 2) {
      const a = this.hl, b = rp(), c = this.f & 1, r = q ? a + b + c : a - b - c;
      this.f = (r >> 8 & 0xA8) | (r & 0xFFFF ? 0 : 64) | (r >> 16 & 1) | ((a ^ b ^ r) >> 8 & 16)
        | (q ? 0 : 2) | ((q ? (a ^ r) & (b ^ r) : (a ^ b) & (a ^ r)) >> 13 & 4);
      this.hl = r & 0xFFFF;
    } else if (z === 3) {
      const a = this.imm();
      if (!q) this.ww(a, rp());
      else { const v = this.rw(a); if (p === 0) this.bc = v; else if (p === 1) this.de = v; else if (p === 2) this.hl = v; else this.sp = v; }
    } else if (z === 4) { const a = this.a; this.a = 0; this.alu(2, a); }
    else if (z === 7 && (y === 4 || y === 5)) {
      const m = this.rb(this.hl), a = this.a;
      if (y === 4) { this.wb(this.hl, m >> 4 | (a & 15) << 4); this.a = a & 240 | m & 15; }
      else { this.wb(this.hl, (m << 4 | a & 15) & 255); this.a = a & 240 | m >> 4; }
      this.f = PAR[this.a] | this.f & 1;
    }
  }
}
