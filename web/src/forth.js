// A miniature Forth for the page: 16-bit cells, threaded code, one task.
class Forth {
  constructor(type, port) {
    this.type = type; this.port = port; this.s = []; this.r = []; this.vars = [];
    this.base = 10; this.words = new Map(); this.def = null; this.running = false;
    const d = this, S = this.s, w = v => v << 16 >> 16;
    const bin = f => () => { const b = d.pop(), a = d.pop(); S.push(w(f(a, b))); };
    const flag = f => bin((a, b) => f(a, b) ? -1 : 0);
    const div = (a, b) => { if (!b) throw 'division by zero'; return Math.floor(a / b); };
    const P = {
      '+': bin((a, b) => a + b), '-': bin((a, b) => a - b), '*': bin((a, b) => Math.imul(a, b)),
      '/': bin(div), MOD: bin((a, b) => a - b * div(a, b)), AND: bin((a, b) => a & b), OR: bin((a, b) => a | b),
      XOR: bin((a, b) => a ^ b), LSHIFT: bin((a, b) => a << b), RSHIFT: bin((a, b) => (a & 65535) >> b),
      MIN: bin(Math.min), MAX: bin(Math.max), '=': flag((a, b) => a === b), '<>': flag((a, b) => a !== b),
      '<': flag((a, b) => a < b), '>': flag((a, b) => a > b),
      '0=': () => S.push(d.pop() ? 0 : -1), '0<': () => S.push(d.pop() < 0 ? -1 : 0),
      NEGATE: () => S.push(w(-d.pop())), INVERT: () => S.push(~d.pop()), ABS: () => S.push(Math.abs(d.pop())),
      '1+': () => S.push(w(d.pop() + 1)), '1-': () => S.push(w(d.pop() - 1)), '2*': () => S.push(w(d.pop() << 1)), '2/': () => S.push(d.pop() >> 1),
      DUP: () => { const a = d.pop(); S.push(a, a); }, DROP: () => { d.pop(); },
      SWAP: () => { const b = d.pop(), a = d.pop(); S.push(b, a); }, OVER: () => { const b = d.pop(), a = d.pop(); S.push(a, b, a); },
      ROT: () => { const c = d.pop(), b = d.pop(), a = d.pop(); S.push(b, c, a); },
      '2DUP': () => { const b = d.pop(), a = d.pop(); S.push(a, b, a, b); }, '2DROP': () => { d.pop(); d.pop(); },
      '.': () => d.type(d.num(d.pop()) + ' '), 'U.': () => d.type(d.num(d.pop() & 65535) + ' '),
      '.S': () => d.type(S.map(v => d.num(v)).join(' ') + ' '),
      EMIT: () => d.type(String.fromCharCode(d.pop() & 127)), CR: () => d.type('\n'), SPACE: () => d.type(' '),
      SPACES: () => d.type(' '.repeat(Math.max(0, Math.min(200, d.pop())))),
      I: () => S.push(w(d.r[d.r.length - 1])), J: () => S.push(w(d.r[d.r.length - 3])),
      '>R': () => { d.r.push(d.pop()); }, 'R>': () => S.push(d.r.pop()), 'R@': () => S.push(d.r[d.r.length - 1]),
      '@': () => S.push(d.vars[d.cell(d.pop())]), '!': () => { const a = d.cell(d.pop()); d.vars[a] = d.pop(); },
      '+!': () => { const a = d.cell(d.pop()); d.vars[a] = w(d.vars[a] + d.pop()); },
      'PC!': () => { const p = d.pop() & 255, v = d.pop() & 255; if (p === 255) d.port(v); },
      MS: () => { d.wait = Math.max(0, d.pop()); }, DECIMAL: () => { d.base = 10; }, HEX: () => { d.base = 16; },
      WORDS: () => d.type([...d.words.keys()].reverse().join(' ') + ' '),
    };
    for (const k in P) this.words.set(k, { f: P[k] });
  }
  pop() { if (!this.s.length) throw 'stack underflow'; return this.s.pop(); }
  cell(a) { if (!(a in this.vars)) throw 'not a variable'; return a; }
  num(v) { return v.toString(this.base).toUpperCase(); }
  number(t) {
    const m = /^(-?)([0-9A-Z]+)$/i.exec(t), v = m && [...m[2].toUpperCase()].every(c => parseInt(c, 36) < this.base) ? parseInt(m[2], this.base) : NaN;
    return isNaN(v) ? null : (m[1] ? -v : v) << 16 >> 16;
  }
  // One line; resolves when it has run.
  async line(text) {
    const toks = text.trim().split(/\s+/).filter(Boolean), re = /\S+/g;
    let m;
    this.stop = false; this.running = true;
    try {
      while ((m = re.exec(text))) {
        const t = m[0], u = t.toUpperCase(), D = this.def;
        const until = c => { const e = text.indexOf(c, re.lastIndex + 1); if (e < 0) throw 'missing ' + c; const s = text.slice(re.lastIndex + 1, e); re.lastIndex = e + 1; return s; };
        const name = () => { m = re.exec(text); if (!m) throw 'name?'; return m[0].toUpperCase(); };
        if (u === '\\') break;
        if (u === '(') { until(')'); continue; }
        if (u === ':') { if (D) throw 'already compiling'; this.def = { name: name(), c: [], k: [] }; continue; }
        if (u === 'VARIABLE') { const a = 0x4000 + 2 * this.words.size; this.vars[a] = 0; this.words.set(name(), { f: () => this.s.push(a) }); continue; }
        if (u === 'CONSTANT') { const v = this.pop(); this.words.set(name(), { f: () => this.s.push(v) }); continue; }
        if (u === '."') { const s = until('"'); if (D) D.c.push({ o: 'p', f: () => this.type(s) }); else this.type(s); continue; }
        if (D && this.flow(u, D)) continue;
        const w = D && u === 'RECURSE' ? D : this.words.get(u);
        const n = w ? null : this.number(t);
        if (!w && n === null) throw t + '?';
        const op = w ? (w.c ? { o: 'c', w } : { o: 'p', f: w.f }) : { o: 'l', v: n };
        if (D) D.c.push(op); else await this.run([op]);
      }
      return toks.length && this.def ? '' : 'ok';
    } catch (e) {
      this.s.length = this.r.length = 0; this.def = null; this.base = 10;
      return typeof e === 'string' ? e : 'error';
    } finally { this.running = false; }
  }
  flow(u, D) {
    const c = D.c, k = D.k, here = () => c.length, from = q => { const x = k.pop(); if (!x || !q.includes(x.t)) throw 'unbalanced ' + u; return x; };
    const br = o => { const b = { o, t: 0 }; c.push(b); return b; };
    switch (u) {
      case ';': if (k.length) throw 'unbalanced ;'; this.words.delete(D.name); this.words.set(D.name, D); this.def = null; break;
      case 'IF': k.push({ t: 'if', b: br('z') }); break;
      case 'ELSE': { const x = from(['if']), b = br('b'); x.b.t = here(); k.push({ t: 'if', b }); break; }
      case 'THEN': from(['if']).b.t = here(); break;
      case 'BEGIN': k.push({ t: 'begin', a: here() }); break;
      case 'UNTIL': br('z').t = from(['begin']).a; break;
      case 'AGAIN': br('b').t = from(['begin']).a; break;
      case 'WHILE': { const x = from(['begin']); k.push({ t: 'while', a: x.a, b: br('z') }); break; }
      case 'REPEAT': { const x = from(['while']); br('b').t = x.a; x.b.t = here(); break; }
      case 'DO': c.push({ o: 'd' }); k.push({ t: 'do', a: here() }); break;
      case 'LOOP': { const x = from(['do']), b = br('n'); b.t = x.a; break; }
      case '+LOOP': { const x = from(['do']), b = br('+'); b.t = x.a; break; }
      case 'EXIT': c.push({ o: 'x' }); break;
      default: return false;
    }
    return true;
  }
  async run(code) {
    const calls = [], s = this.s, r = this.r; let ip = 0, n = 0;
    for (;;) {
      if (ip >= code.length) { if (!calls.length) return; [code, ip] = calls.pop(); continue; }
      const q = code[ip++];
      switch (q.o) {
        case 'l': s.push(q.v); break;
        case 'p': q.f(); break;
        case 'c': if (calls.length > 2000) throw 'return stack overflow'; calls.push([code, ip]); code = q.w.c; ip = 0; break;
        case 'b': ip = q.t; break;
        case 'z': if (!this.pop()) ip = q.t; break;
        case 'x': ip = code.length; break;
        case 'd': { const i = this.pop(), l = this.pop(); r.push(l, i); break; }
        case 'n': { const i = r.length - 1; r[i]++; if ((r[i] - r[i - 1] & 65535) === 0) r.length -= 2; else ip = q.t; break; }
        case '+': { const st = this.pop(), i = r.length - 1, a = r[i] - r[i - 1]; r[i] += st; const b = r[i] - r[i - 1];
          if (a < 0 !== b < 0) r.length -= 2; else ip = q.t; }
      }
      if (this.wait !== undefined || ++n > 30000) {
        const t = this.wait || 0; this.wait = undefined; n = 0;
        await new Promise(f => setTimeout(f, t));
        if (this.stop) throw 'stopped';
      }
      if (s.length > 1000) throw 'stack overflow';
    }
  }
}
