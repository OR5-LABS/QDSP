// The DSP instructions as a program, written from the instruction list and not from the RTL:
// whole numbers in 64 and 128 bits, one function for one instruction. Used by the comparison
// with Spike (which executes everything else) and by the generator.
#pragma once
#include <cstdint>
struct DspState { uint32_t r[15]; };   // numbered as in DSPRD: acc32 flag A0l A0h A1l A1h V0 V1 P0..P3 LSTART LLAST LCOUNT
struct DspRef {
  typedef int64_t i64; typedef uint32_t u32; typedef int32_t s32;
  DspState s{};
  struct Out { bool rd = false; u32 v = 0; u32 next = 0; int mem = 0; /* 1 load, 2 store */ u32 addr = 0, data = 0; int bytes = 0; };
  static i64 lim(i64 v, int bits, bool &o) { i64 hi = ((i64)1 << (bits - 1)) - 1, lo = -hi - 1; if (v > hi) { o = true; return hi; } if (v < lo) { o = true; return lo; } return v; }
  static i64 lo(u32 x) { return (int16_t)(x & 0xffff); }
  static i64 hi(u32 x) { return (int16_t)(x >> 16); }
  static u32 two(i64 h, i64 l) { return (u32)(h & 0xffff) << 16 | (u32)(l & 0xffff); }
  static bool custom(u32 i) { u32 o = i & 0x7f; return o == 0x0b || o == 0x2b || o == 0x5b || o == 0x7b; }
  static bool legal(u32 i) {
    u32 op = i & 0x7f, f3 = i >> 12 & 7, f7 = i >> 25, rd = i >> 7 & 31, a = i >> 15 & 31, b = i >> 20 & 31;
    static const int count0[5] = {8, 7, 6, 4, 4};
    if (op == 0x0b) return f7 < 5 && (int)f3 < count0[f7];
    if (op == 0x2b) switch (f3) {
      case 0: return f7 < 2;
      case 1: return a == 0 && (f7 & 0x60) == 0 && (f7 & 0x0c) != 0x0c;
      case 2: return a == 0 && f7 == 0 && b < 15;
      case 3: return rd == 0 && f7 == 0 && b < 15;
      default: return false; }
    if (op == 0x5b) switch (f3) {
      case 0: case 1: case 4: case 5: return a < 4;
      case 2: return a < 4 && f7 == 0;
      case 3: return b == 0 && (i >> 31) == 0;
      case 6: return rd < 4 && f7 == 0;
      default: return false; }
    if (op == 0x7b) { if (f7 > 31) return false; if (!(f7 & 4) && (rd || f7 >> 3)) return false; return f3 < 6 || !(f7 & 1); }
    return false; }
  i64 acc(int k) const { return (i64)((uint64_t)s.r[3 + 2 * k] << 32 | s.r[2 + 2 * k]); }
  void acc(int k, i64 v) { s.r[2 + 2 * k] = (u32)v; s.r[3 + 2 * k] = (u32)((uint64_t)v >> 32); }
  static u32 acs(u32 pm, u32 d0, u32 d1, u32 &bit) { u32 c0 = (pm & 0xffff) + d0, c1 = (pm >> 16) + d1; if (c0 > 65535) c0 = 65535; if (c1 > 65535) c1 = 65535; bit = c0 <= c1 ? 0 : 1; return bit ? c1 : c0; }
  static i64 r15(i64 p, bool &o) { return lim((p + 16384) >> 15, 16, o); }
  // x, y: register values; ld(address, bytes): memory
  template <class L> Out exec(u32 i, u32 pc, u32 x, u32 y, L ld) {
    Out o; o.next = pc + 4; u32 op = i & 0x7f, f3 = i >> 12 & 7, f7 = i >> 25, rdf = i >> 7 & 31, a = i >> 15 & 31, b = i >> 20 & 31; bool c = false;
    auto put = [&](i64 v) { o.rd = true; o.v = (u32)v; };
    i64 XL = lo(x), XH = hi(x), YL = lo(y), YH = hi(y);
    if (op == 0x0b) switch (f7 * 8 + f3) {
      case 0: { i64 v = lim((i64)(s32)s.r[0] + (i64)(s32)x * (i64)(s32)y, 32, c); s.r[0] = (u32)v; put(v); break; }
      case 1: put(s.r[0]); break;
      case 2: s.r[0] = 0; s.r[1] = 0; break;
      case 3: { i64 h = lim(XH + YH, 16, c), l = lim(XL + YL, 16, c); put(two(h, l)); break; }
      case 4: put(s.r[1]); break;
      case 5: s.r[0] = x; s.r[1] = 0; put(x); break;
      case 6: put(XL * YL - XH * YH); break;
      case 7: put(XL * YH + XH * YL); break;
      case 8: { i64 h = lim(XH - YH, 16, c), l = lim(XL - YL, 16, c); put(two(h, l)); break; }
      case 9: put(two((XH + YH) >> 1, (XL + YL) >> 1)); break;
      case 10: put(two((XH - YH) >> 1, (XL - YL) >> 1)); break;
      case 11: put(two((XH + YL) >> 1, (XL - YH) >> 1)); break;       // x + j y
      case 12: put(two((XH - YL) >> 1, (XL + YH) >> 1)); break;       // x - j y
      case 13: put(two(XH < YH ? XH : YH, XL < YL ? XL : YL)); break;
      case 14: put(two(XH > YH ? XH : YH, XL > YL ? XL : YL)); break;
      case 16: put(two(YL, XL)); break;
      case 17: put(two(YH, XH)); break;
      case 18: put(two(YL, XH)); break;
      case 19: put(two(YH, XL)); break;
      case 20: put((s32)x < (s32)y ? x : y); break;
      case 21: put((s32)x > (s32)y ? x : y); break;
      case 24: put(lim((i64)(s32)x + (s32)y, 32, c)); break;
      case 25: put(lim((i64)(s32)x - (s32)y, 32, c)); break;
      case 26: { i64 m = (i64)1 << b, v = (s32)x; put(v >= m ? m - 1 : v < -m ? -m : v); break; }
      case 27: { i64 m = (i64)1 << b, v = (s32)x; put(v >= m ? m - 1 : v < 0 ? 0 : v); break; }
      case 32: { i64 h = r15(XH * YH, c), l = r15(XL * YL, c); put(two(h, l)); break; }
      case 33: { i64 h = r15(XL * YH + XH * YL, c), l = r15(XL * YL - XH * YH, c); put(two(h, l)); break; }
      case 34: { i64 h = r15(XH * YL - XL * YH, c), l = r15(XL * YL + XH * YH, c); put(two(h, l)); break; }
      case 35: put(lim(((i64)(s32)x * (i64)(s32)y + (1 << 30)) >> 31, 32, c)); break;
    } else if (op == 0x2b) switch (f3) {
      case 0: { u32 b0, b1, m0 = acs(x, y & 0xffff, y >> 16, b0); if (!f7) { put(b0 << 16 | m0); break; }
        u32 m1 = acs(x, y >> 16, y & 0xffff, b1); put(m1 << 16 | m0); s.r[6] = s.r[6] >> 1 | b0 << 31; s.r[7] = s.r[7] >> 1 | b1 << 31; break; }
      case 1: { int n = b + 32 * (f7 >> 4 & 1); __int128 v = acc(f7 & 1); if ((f7 & 2) && n) v += (__int128)1 << (n - 1); v >>= n; int m = f7 >> 2 & 3;
        if (m) { int bits = m == 1 ? 32 : 16; __int128 h = ((__int128)1 << (bits - 1)) - 1; if (v > h) { v = h; c = true; } else if (v < -h - 1) { v = -h - 1; c = true; } } put((i64)v); break; }
      case 2: put(s.r[b]); break;
      case 3: s.r[b] = b == 1 ? x & 1 : b == 12 || b == 13 ? x & ~1u : x; break;
    } else if (op == 0x5b) {
      if (f3 == 3) { u32 off = (i >> 8 & 15) << 1 | (i >> 25 & 63) << 5 | (i >> 7 & 1) << 11; s.r[12] = pc + 4; s.r[13] = pc + off; s.r[14] = x; }
      else { bool store = f3 >= 4; int k = f3 == 6 ? rdf : a, n = f3 == 1 || f3 == 5 ? 2 : 4; o.addr = s.r[8 + k]; o.bytes = n; o.mem = store ? 2 : 1;
        s32 imm = store ? (s32)((s32)i >> 25) * 32 + (s32)rdf : (s32)i >> 20;
        if (store) o.data = n == 2 ? y & 0xffff : y; else { u32 v = ld(o.addr, n); put(n == 2 ? (s32)(int16_t)v : (s32)v); }
        s.r[8 + k] += f3 == 2 ? y : f3 == 6 ? x : (u32)imm; }
    } else { int k = f7 & 1; i64 A = f7 & 2 ? 0 : acc(k), A1 = f7 & 2 ? 0 : acc(1); auto add = [](i64 p, i64 q) { return (i64)((uint64_t)p + (uint64_t)q); };
      switch (f3) {
      case 0: acc(k, add(A, XL * YL + XH * YH)); break;
      case 1: acc(k, add(A, -(XL * YL) - XH * YH)); break;
      case 2: acc(k, add(A, XL * YL - XH * YH)); break;
      case 3: acc(k, add(A, XL * YH + XH * YL)); break;
      case 4: acc(k, add(A, XH * YL - XL * YH)); break;
      case 5: acc(k, add(A, (i64)(s32)x * (i64)(s32)y)); break;
      case 6: acc(0, add(A, XL * YL - XH * YH)); acc(1, add(A1, XL * YH + XH * YL)); break;
      case 7: acc(0, add(A, XL * YL + XH * YH)); acc(1, add(A1, XH * YL - XL * YH)); break; }
      if (f7 & 4) { u32 p = 8 + (f7 >> 3); o.mem = 1; o.addr = s.r[p]; o.bytes = 4; put(ld(o.addr, 4)); s.r[p] += 4; } }
    if (c) s.r[1] = 1;
    return o; }
  // Does this instruction, at the end of the loop body, ignore the loop?
  static bool skips(u32 raw) { u32 o = raw & 0x7f, q = raw & 3, f = raw >> 13 & 7;
    if (q == 3) return o == 0x63 || o == 0x6f || o == 0x67 || raw == 0x30200073 || (o == 0x5b && (raw >> 12 & 7) == 3) || (o == 0x2b && (raw >> 12 & 7) == 3 && (raw >> 20 & 15) >= 12);
    if (q == 1) return f == 1 || f == 5 || f == 6 || f == 7;
    return q == 2 && f == 4 && (raw >> 2 & 31) == 0; }
  // after an instruction at pc that retired and goes on at next
  u32 loop(u32 raw, u32 pc, u32 next) { if (pc != s.r[13] || s.r[14] == 0 || skips(raw)) return next; return --s.r[14] ? s.r[12] : next; }
};
