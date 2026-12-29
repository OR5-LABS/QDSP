// QDSP against Spike, instruction by instruction. sim <first seed> <seeds> <instructions per seed> [verbose]
// Spike executes everything except the DSP instructions; those are executed by dspref.h on Spike's
// registers and memory, and the hardware loop is applied to Spike's pc after every instruction.
// Compared for every instruction: PC, encoding (32-bit ones), trap or not, destination register and
// value, the words it stored, the RVFI report (source registers, next PC, store mask), then mstatus,
// mie, mtvec, mscratch, mepc, mcause, mtval, minstret and all 15 DSP state registers. The memories
// are compared at the end of each program.
// Interrupts: the core chooses the moment. Spike then gets the same lines and must take the same
// interrupt at the same PC. If an enabled line was high before an instruction came into the execute
// stage, the interrupt must be taken before that instruction: also directly after the CSR write or
// MRET that enables it. Every difference that is accepted is counted under its name.
#include "Vdut.h"
#include "Vdut___024root.h"
#include "verilated.h"
#include "ref.h"
#include "dspref.h"
#include "gen.h"
#include "core.h"            // ISA string, features, accepted differences of this core
#include <cstdio>
#include <deque>
#include <map>
#include <string>
typedef uint64_t u64;
static std::map<std::string, u64> ok, seen;
static const char *dspname(u32 i) { static char b[40]; sprintf(b, "dsp %02x.%u.%02x", i & 0x7f, i >> 12 & 7, (i & 0x7f) == 0x5b ? 0 : i >> 25); return b; }
int main(int ac, char **av) {
  int s0 = ac > 1 ? atoi(av[1]) : 1, cnt = ac > 2 ? atoi(av[2]) : 20, N = ac > 3 ? atoi(av[3]) : 10000; bool vb = ac > 4 && av[4][0] != '+';
  const char *e = getenv("RVFI"); bool rvfi = !e || atoi(e);
  u64 tot = 0, traps = 0, irqs = 0, cyc = 0, dsps = 0, loops = 0; Feat F; core_features(F);
  for (int s = s0; s < s0 + cnt; s++) {
    static Ref *ref = nullptr; delete ref; ref = new Ref(core_isa(), CORE_PRIV, CORE_PMP); Ref &r = *ref; memset(r.mem, 0, MEMB); for (int i = 0; i < 32; i++) r.s()->XPR.write(i, 0);
    Gen g(s, r.mem, F); g.program(s); DspRef dsp;
    VerilatedContext cx; cx.commandArgs(ac, av); Vdut t{&cx}; auto &memc = t.rootp->dut__DOT__memc; for (u32 a = 0; a < MEMB; a += 4) memc[a / 4] = r.word(a);
    std::mt19937 q(s * 7 + 1); std::deque<Store> ds; int n = 0, idle = 0, run = 0, held[3] = {0, 0, 0}; bool usei = CORE_IRQ && s % 4;
    bool evalnow = false, plainstore = false, afterirq = false; std::deque<std::string> hist; char b[400];
    t.rst = 1; t.irq = 0; t.clk = 0; t.eval();
    auto lines = [](u32 v) { return (v & 1) << 7 | (v >> 1 & 1) << 3 | (v >> 2 & 1) << 11; };
    auto fail = [&](const std::string &w) { printf("DIFFERENCE seed %d instruction %d: %s\n", s, n, w.c_str()); for (auto &h : hist) printf("   %s\n", h.c_str());
      printf("   core  pc=%08x in=%08x trap=%d we=%d x%d=%08x\n", t.pc, t.in, t.trap, t.we, t.rd, t.val);
      printf("   core  mstatus=%08x mcause=%08x mepc=%08x mtval=%08x mie=%08x mtvec=%08x mscratch=%08x minstret=%llx\n", t.c_mstatus, t.c_mcause, t.c_mepc, t.c_mtval, t.c_mie, t.c_mtvec, t.c_mscratch, (unsigned long long)t.c_minstret);
      printf("   spike pc=%08x mstatus=%08x mcause=%08x mepc=%08x mtval=%08x mie=%08x mtvec=%08x mscratch=%08x minstret=%llx\n", r.pc(), r.csr(0x300), r.csr(0x342), r.csr(0x341), r.csr(0x343), r.csr(0x304), r.csr(0x305), r.csr(0x340), (unsigned long long)r.s()->minstret->read());
      printf("   dsp core "); for (int i = 0; i < 15; i++) printf(" %x", t.st[i]); printf("\n   dsp model"); for (int i = 0; i < 15; i++) printf(" %x", dsp.s.r[i]); puts(""); return 1; };
    bool stop = false;
    for (u64 c = 0; n < N && !stop; c++) {
      t.clk = 1; t.eval(); t.clk = 0; if (c == 4) t.rst = 0;
      if (usei && c > 300) for (int i = 0; i < 3; i++) { if (held[i] > 0) held[i]--; else if (q() % (s % 4 == 2 ? 60 : 300) == 0) held[i] = 1 + q() % (s % 4 == 3 ? 200 : 40); t.irq = (t.irq & ~(1 << i)) | (held[i] > 0) << i; }
      t.eval(); if (c < 5) continue; cyc++;
      if (t.wv) { u32 m = 0; for (int i = 0; i < 4; i++) if (t.wb >> i & 1) m |= 255u << (8 * i); ds.push_back({t.wa & (MEMB - 1) & ~3u, t.wd & m, m}); }
      if (t.v) {
        idle = 0; bool dtrap = t.trap, dwe = t.we && t.rd; u32 drd = t.rd, dval = t.val;
        // an enabled interrupt whose line was high before this instruction came into the execute stage
        if (CORE_IRQ && n && (lines(t.due) & r.csr(0x304)) && (r.csr(0x300) & 8)) return fail(evalnow ? "interrupt pending and enabled by the CSR write or MRET just executed, but the next instruction runs first" : "an enabled interrupt is not taken");
        u32 pc = r.pc(), raw = r.word(pc); if (hist.size() > 11) hist.pop_front(); sprintf(b, "%08x: %08x", pc, raw); hist.push_back(b); if (vb) puts(b);
        if (t.pc != pc) return fail("PC");
        if ((raw & 3) == 3 && !dtrap && t.in != raw) return fail("encoding");
        if (t.intr != afterirq) return fail(afterirq ? "RVFI: rvfi_intr is not set for the first instruction of the handler" : "RVFI: rvfi_intr is set without an interrupt"); afterirq = false;
        if (rvfi) for (int j = 0; j < 2; j++) { u32 a = j ? t.rs2 : t.rs1, v = j ? t.rs2v : t.rs1v;
          if (!dtrap && v != (u32)r.s()->XPR[a]) { sprintf(b, "RVFI: rs%d x%u: core %08x, Spike %08x", j + 1, a, v, (u32)r.s()->XPR[a]); return fail(b); } }
        bool sc = (raw & 0xF800707F) == 0x1800202F, lr = (raw & 0xF800707F) == 0x1000202F;
        if (sc && !dtrap && plainstore) { u32 a = r.s()->XPR[raw >> 15 & 31]; bool wrote = !ds.empty();
          if ((drd ? dval == 1 : !wrote) && r.p->get_mmu()->check_load_reservation(a, 4)) { ok["SC fails after another store of this hart since LR (Zalrsc: SC may fail spuriously; not a constrained loop)"]++; r.p->get_mmu()->yield_load_reservation(); } }
        u32 cn = 0, lastcsr = 0; bool xret = raw == 0x30200073; if ((raw & 0x7f) == 0x73 && (raw >> 12 & 3)) cn = raw >> 20;
        bool ret, isd = DspRef::custom(raw) && DspRef::legal(raw); unsigned rd = 0; u32 v = 0; bool we = false; std::vector<Store> st;
        if (isd) {
          auto ld = [&](u32 a, int k) { u32 x = 0; for (int i = 0; i < k; i++) x |= (u32)r.mem[(a + i) & (MEMB - 1)] << (8 * i); return x; };
          auto o = dsp.exec(raw, pc, r.s()->XPR[raw >> 15 & 31], r.s()->XPR[raw >> 20 & 31], ld); dsps++; seen[dspname(raw)]++;
          if (o.mem == 2) { u32 w0 = o.addr & ~3u, dd[2] = {0, 0}, kk[2] = {0, 0}; for (int i = 0; i < o.bytes; i++) { u32 a = o.addr + i, sh = 8 * (a & 3); int w = (a & ~3u) != w0; dd[w] |= (o.data >> (8 * i) & 255) << sh; kk[w] |= 255u << sh; r.mem[a & (MEMB - 1)] = o.data >> (8 * i); }
            st.push_back({w0, dd[0], kk[0]}); if (kk[1]) st.push_back({w0 + 4, dd[1], kk[1]}); }
          if (o.rd) { rd = raw >> 7 & 31; v = o.v; we = rd != 0; r.s()->XPR.write(rd, (s32)v); }
          r.s()->pc = o.next; r.s()->minstret->bump(1); ret = true;
        } else { ret = r.step(); if (ret) r.stores(st); }
        if (!ret && !dtrap) return fail("Spike traps, the core does not"); if (ret && dtrap) return fail("the core traps, Spike does not");
        if (ret) { u32 nx = dsp.loop(raw, pc, r.pc()); if (nx != r.pc()) { loops++; r.s()->pc = nx; } }
        if (ret && cn && ((raw >> 12 & 3) == 1 || (raw >> 15 & 31))) lastcsr = cn;
        evalnow = ret && (xret || (lastcsr >= 0x300 && lastcsr <= 0x306) || lastcsr == 0x344);
        n++; tot++; if (!ret) { traps++; seen["cause " + std::to_string(r.csr(0x342))]++; if (++run > 300) stop = true; } else run = 0;
        if (!isd) { we = ret && r.reg(rd, v); if (we && rd == 0) we = false; }
        if (we && cn && dwe && drd == rd && dval != v) { const char *why = accept_read(cn, dval, v, t.rmip); if (why) { ok[why]++; v = dval; r.s()->XPR.write(rd, (s32)v); } }
        if (dwe != we || (we && (drd != rd || dval != v))) { sprintf(b, "register: core we=%d x%d=%08x, reference we=%d x%u=%08x", dwe, drd, dval, we, rd, v); return fail(b); }
        if (rvfi && t.pcw != r.pc()) { sprintf(b, "RVFI: next pc: core %08x, reference %08x", t.pcw, r.pc()); return fail(b); }
        if (rvfi && (raw & 0x7f) != 0x2f && (t.wmask != 0) != !st.empty()) return fail("RVFI: rvfi_mem_wmask does not say whether the instruction stored");
        for (auto &x : st) { if (ds.empty()) return fail("store missing"); Store y = ds.front(); ds.pop_front(); if (y.a != (x.a & (MEMB - 1)) || y.d != x.d || y.m != x.m) { sprintf(b, "store: core [%x]=%08x/%08x, reference [%x]=%08x/%08x", y.a, y.d, y.m, x.a, x.d, x.m); return fail(b); } }
        if (!ds.empty()) return fail("the core stored something that the reference does not store");
        if (lr && ret) plainstore = false; else if (!st.empty() && !sc) plainstore = true;
        if (sc && ret) seen[we && v ? "SC failed" : "SC stored"]++;
        // machine state after this instruction
        static const char *nm[] = {"mstatus", "mie", "mtvec", "mscratch", "mepc", "mcause", "mtval"}; static const int num[] = {0x300, 0x304, 0x305, 0x340, 0x341, 0x342, 0x343};
        u32 d[] = {t.c_mstatus, t.c_mie, t.c_mtvec, t.c_mscratch, t.c_mepc, t.c_mcause, t.c_mtval};
        for (int i = 0; i < 7; i++) if (d[i] != r.csr(num[i])) { u32 x = r.csr(num[i]); const char *why = accept(num[i], d[i], x, lastcsr, raw, !ret, r); if (!why) { sprintf(b, "%s: core %08x, Spike %08x", nm[i], d[i], x); return fail(b); } ok[why]++; r.s()->csrmap[num[i]]->write(d[i]); if (r.csr(num[i]) != d[i]) return fail(std::string("accepted value cannot be set in Spike: ") + nm[i]); }
        if (t.c_minstret != r.s()->minstret->read()) return fail("minstret");
        for (int i = 0; i < 15; i++) if (t.st[i] != dsp.s.r[i]) { sprintf(b, "DSP state register %d: core %08x, model %08x", i, t.st[i], dsp.s.r[i]); return fail(b); }
      } else if (++idle > 2000) return fail("the core stopped");
      // the interrupt that the core takes, after everything that has retired
      if (t.irq_now) { r.s()->mip->backdoor_write_with_mask(0x888, lines(t.pmip)); u32 was = r.pc(); bool ret = r.step(); r.s()->mip->backdoor_write_with_mask(0x888, 0);
        if (ret || !(r.csr(0x342) >> 31) || r.csr(0x341) != was) return fail("the core took an interrupt that Spike does not take");
        if (evalnow) seen["interrupt directly after the CSR write or MRET that enables or could enable it"]++; irqs++; seen["interrupt " + std::to_string(r.csr(0x342) & 31)]++;
        if (dsp.s.r[14]) seen["interrupt while a hardware loop is active"]++;
        sprintf(b, "interrupt %d at %08x", r.csr(0x342) & 31, was); if (hist.size() > 11) hist.pop_front(); hist.push_back(b); if (vb) puts(b);
        evalnow = false; afterirq = true; idle = 0; }
    }
    // memory at the end; instructions still in the pipeline may have stored already
    auto last = memc;                             // as it is now; the accesses under way show up in the next clocks
    for (int i = 0; i < 4; i++) { t.clk = 1; t.eval(); t.clk = 0; t.eval(); if (t.wv) ds.push_back({t.wa & (MEMB - 1) & ~3u, 0, 0}); }
    for (u32 a = 0; a < MEMB; a += 4) if (last[a / 4] != r.word(a)) { bool p = false; for (auto &x : ds) p |= x.a == a; if (!p) { printf("DIFFERENCE seed %d: memory %05x core %08x reference %08x\n", s, a, (u32)last[a / 4], r.word(a)); return 1; } }
  }
  printf("OK seeds %d..%d: %lu instructions equal to the reference, %lu DSP instructions, %lu loop jumps, %lu traps, %lu interrupts, %lu cycles\n", s0, s0 + cnt - 1, tot, dsps, loops, traps, irqs, cyc);
  for (auto &x : seen) printf("  %s: %lu\n", x.first.c_str(), x.second); for (auto &x : ok) printf("  accepted: %s: %lu\n", x.first.c_str(), x.second);
  return 0;
}
