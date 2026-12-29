// The DSP instructions of the first QDSP on both cores: cmp <first seed> <programs>
// Each program is a straight line of 8,000 instructions: the nine old DSP instructions, loads, stores,
// multiplies and additions between them, 32-bit and 16-bit code. The register writes and stores of the
// two cores are compared one by one.
#include "Vold.h"
#include "Vnew.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <random>
#include <vector>
typedef uint32_t u32; typedef uint64_t u64;
struct Ev { u32 k, a, v; };                      // 0: rd = a, value v;  1: store to a, data v
static u32 ora[16384], nra[16384], imem[8192];
int main(int ac, char **av) {
  int s0 = atoi(av[1]), n = atoi(av[2]); u64 dsp = 0, evs = 0, count[16] = {0};
  for (int s = s0; s < s0 + n; s++) {
    std::mt19937 g(s); auto R = [&](u32 m) { return g() % m; }; std::vector<uint16_t> c; int nd = 0;
    auto w = [&](u32 v) { c.push_back(v); c.push_back(v >> 16); };
    static const u32 cor[] = {0x80008000, 0x7fff7fff, 0x7fff8000, 0x80007fff, 0x80000000, 0x7fffffff, 0xffffffff, 0x00010001, 0xffff0000, 0x0000ffff, 1, 0x40004000};
    auto li = [&](u32 r, u32 v) { w(((v + 0x800) & ~0xfffu) | r << 7 | 0x37); w((v & 0xfff) << 20 | r << 15 | r << 7 | 0x13); };
    auto r = [&]() { return R(4) ? 10 + R(6) : 1 + R(31); }; auto d = [&]() { u32 x = 1 + R(31); return x == 8 ? 9 : R(3) ? 10 + R(6) : x; };
    for (u32 i = 1; i < 32; i++) li(i, i == 8 ? 0x80000000 : R(2) ? cor[R(12)] : g());
    while (c.size() < 15900) { u32 k = R(16);
      if (k < 10) { u32 f = R(9); if (f == 2 && R(4)) f = 0; count[f]++; nd++; w(f == 8 ? r() << 20 | r() << 15 | d() << 7 | 0x2b : r() << 20 | r() << 15 | f << 12 | d() << 7 | 0x0b); }
      else if (k == 10) li(10 + R(6), R(3) ? cor[R(12)] : (u32)((int32_t)g() >> R(32)));
      else if (k == 11) w((R(500)) << 20 | 8 << 15 | (R(2) ? 2 : R(2)) << 12 | d() << 7 | 3);
      else if (k == 12) { u32 o = R(500); w((o >> 5) << 25 | r() << 20 | 8 << 15 | R(3) << 12 | (o & 31) << 7 | 0x23); }
      else if (k == 13) w(1u << 25 | r() << 20 | r() << 15 | R(4) << 12 | d() << 7 | 0x33);
      else if (k == 14) w(R(4096) << 20 | r() << 15 | d() << 7 | 0x13);
      else c.push_back(0x0001 | (10 + R(6)) << 7 | (1 + R(31)) << 2); }                        // c.addi
    w(0x6f); if (c.size() & 1) c.push_back(1); u32 end = 2 * (c.size() - 2) & ~3u; (void)end; memset(imem, 0, sizeof imem); for (size_t i = 0; i < c.size() && i < 16384; i++) imem[i / 2] |= (u32)c[i] << (16 * (i & 1));
    for (int i = 0; i < 16384; i++) ora[i] = nra[i] = g();
    std::deque<Ev> eo, en; VerilatedContext co, cn; Vold o{&co}; Vnew t{&cn}; bool fo = false, fn = false;
    auto put = [](std::deque<Ev> &q, u32 *m, u32 a, u32 v, u32 be) { u32 k = 0; for (int i = 0; i < 4; i++) if (be >> i & 1) k |= 255u << (8 * i); u32 &x = m[a >> 2 & 16383]; x = (x & ~k) | (v & k); q.push_back({1, a & ~3u, v & k}); };
    auto pop = [&]() { while (!eo.empty() && !en.empty()) { Ev a = eo.front(), b = en.front(); eo.pop_front(); en.pop_front(); evs++; if (memcmp(&a, &b, sizeof a)) { printf("DIFFERENCE seed %d event %lu: old %u %08x %08x, new %u %08x %08x\n", s, evs, a.k, a.a, a.v, b.k, b.a, b.v); return false; } } return true; };
    std::deque<Ev> ro, rn, so, sn;                  // registers and stores separately: the new core stores earlier than it retires
    auto cmp = [&](std::deque<Ev> &x, std::deque<Ev> &y) { eo.swap(x); en.swap(y); bool k = pop(); eo.swap(x); en.swap(y); return k; };
    o.rst = t.rst = 1; o.clk = t.clk = 0; t.irq = 0; o.eval(); t.eval(); u32 ir = 0, dr = 0;
    for (int c2 = 0; c2 < 60000 && !(fo && fn); c2++) {
      if (!fo) { for (int k = 0; k < 2; k++) { o.imem_rdata = imem[o.imem_addr >> 2 & 8191]; o.dmem_rdata = ora[o.dmem_addr >> 2 & 16383]; o.eval(); }
        if (!o.rst) { if (o.retire_valid && o.retire_instr == 0x6f) fo = true; if (o.retire_rd_we && o.retire_rd) ro.push_back({0, o.retire_rd, o.retire_rd_val}); if (o.dmem_we) put(so, ora, o.dmem_addr, o.dmem_wdata, o.dmem_be); }
        o.clk = 1; o.eval(); o.clk = 0; if (c2 == 4) o.rst = 0; o.eval(); }
      if (!fn) { ir = imem[t.imem_addr >> 2 & 8191]; dr = nra[t.dmem_addr >> 2 & 16383];
        if (!t.rst) { if (t.retire_valid && t.retire_instr == 0x6f) fn = true; if (t.retire_rd_we && t.retire_rd) rn.push_back({0, t.retire_rd, t.retire_rd_val}); if (t.dmem_we) put(sn, nra, t.dmem_addr, t.dmem_wdata, t.dmem_be); }
        t.clk = 1; t.eval(); t.imem_rdata = ir; t.dmem_rdata = dr; t.clk = 0; if (c2 == 4) t.rst = 0; t.eval(); }
      if ((c2 & 255) == 0 && (!cmp(ro, rn) || !cmp(so, sn))) return 1;
    }
    if (!cmp(ro, rn) || !cmp(so, sn)) return 1;
    if (!fo || !fn || !ro.empty() || !rn.empty() || !so.empty() || !sn.empty() || memcmp(ora, nra, sizeof ora)) { printf("DIFFERENCE seed %d: end %d %d, left over %zu %zu %zu %zu\n", s, fo, fn, ro.size(), rn.size(), so.size(), sn.size()); return 1; }
    dsp += nd;
  }
  static const char *nm[] = {"QMAC", "QRDACC", "QCLR", "PADD16", "QRDSAT", "QSETACC", "CMULR", "CMULI", "ACS"};
  printf("OK programs %d..%d: %lu old DSP instructions, %lu register writes and stores equal on both cores\n", s0, s0 + n - 1, dsp, evs);
  for (int i = 0; i < 9; i++) printf("  %s %lu\n", nm[i], count[i]);
  return 0;
}
