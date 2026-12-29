#!/usr/bin/env python3
"""gen.py: writes data.h: input data, tables and the expected results of every kernel.

The expected results are computed here from the definitions (sums of products in whole numbers,
rounding, saturation), not with the C code. The transform is also compared with a floating-point
DFT and the Viterbi decoder with the bits that were sent. Results are compared as a checksum.
"""
import cmath, math, os, random
R = random.Random(20261229)
def rnd(v, n): return (v + (1 << (n - 1))) >> n
def sat(v, b): m = 1 << (b - 1); return max(-m, min(m - 1, v))
def crc(words):                                    # over 32-bit words, as in main.c
    h = 0x811C9DC5
    for w in words: h = ((h ^ (w & 0xFFFFFFFF)) * 0x01000193) & 0xFFFFFFFF; h ^= h >> 15
    return h
def pk(v): return [(v[i] & 0xFFFF) | (v[i + 1] & 0xFFFF) << 16 for i in range(0, len(v), 2)]
o = []
def arr(name, t, v, const=False):
    s = ", ".join(str(x) for x in v)
    o.append(f"DATA({t}, {name}, {len(v)}, {'const' if const else ''}) = {{ {s} }};" if False else f"{'const ' if const else ''}{t} {name}[{len(v)}] __attribute__((aligned(4))) = {{ {s} }};")
exp = {}
N = 256
# FIR: low-pass, windowed sinc, scaled so that a 32-bit sum cannot overflow
noise = [R.randint(-32768, 32767) for _ in range(N + 64)]
def lowpass(T, fc):
    h = [(2 * fc if k == (T - 1) / 2 else math.sin(2 * math.pi * fc * (k - (T - 1) / 2)) / (math.pi * (k - (T - 1) / 2))) * (0.54 - 0.46 * math.cos(2 * math.pi * k / (T - 1))) for k in range(T)]
    g = 0.95 / sum(abs(x) for x in h); return [round(32768 * x * g) for x in h]
for T in (32, 64):
    h = lowpass(T, 0.11); assert sum(abs(x) for x in h) <= 32768; hr = h[::-1]; arr(f"h{T}", "int16_t", hr)
    exp[f"fir{T}"] = crc(pk([sat(rnd(sum(h[k] * noise[n + T - 1 - k] for k in range(T)), 15), 16) for n in range(N)]))
arr("sig", "int16_t", noise)
# two biquad sections, Butterworth low-pass of order 4 at 0.1 of the sample rate
def section(q, f):
    w = 2 * math.pi * f; al = math.sin(w) / (2 * q); a0 = 1 + al; b = (1 - math.cos(w)) / 2 / a0; return [b, 2 * b, b, 2 * math.cos(w) / a0, -(1 - al) / a0]
S = [section(0.54119610, 0.1), section(1.3065630, 0.1)]; co = []; d = noise[:N]
for s in S:
    c = [round(16384 * v) for v in s]; assert sum(abs(v) for v in c) * 32768 + 8192 < 2**31; co += [c[0], c[1], c[2], c[3], 0, c[4]]
    x = [0, 0] + d; y = [0, 0]
    for n in range(N): y.append(sat(rnd(c[0] * x[n + 2] + c[1] * x[n + 1] + c[2] * x[n] + c[3] * y[n + 1] + c[4] * y[n], 14), 16))
    d = y[2:]
arr("bq", "int16_t", co); exp["biquad"] = crc(pk(d))
c = [round((1 << 30) * v) for v in S[1]]; x = [0, 0] + [R.randint(-2**31, 2**31 - 1) for _ in range(N)]; y = [0, 0]; g = round(0.7 * 2**31)
for n in range(N): y.append(sat(rnd(sum(p * q for p, q in zip(c, (x[n + 2], x[n + 1], x[n], y[n + 1], y[n]))), 30), 32))
arr("sig31", "int32_t", x[2:]); arr("bq31", "int32_t", c); o.append(f"#define GAIN31 {g}"); exp["biquad31"] = crc([sat(rnd(v * g, 31), 32) for v in y[2:]])
# FFT, 256 points, radix 4, every addition halves
def tw(k): a = -2 * math.pi * k / 256; return (min(32767, round(32768 * math.cos(a))), min(32767, max(-32768, round(32768 * math.sin(a)))))
T = []; s = 64
while s > 1:
    for j in range(s):
        for m in (1, 2, 3): T += tw(m * j * (64 // s))
    s //= 4
rev = [int(format(g, "06b")[::-1], 2) for g in range(64)]
arr("fft_tw", "int16_t", T); arr("fft_rev", "int16_t", [4 * r for r in rev])
zr = [round(9000 * math.cos(2 * math.pi * 19 * n / 256) + 6000 * math.cos(2 * math.pi * 77.3 * n / 256) + R.randint(-8000, 8000)) for n in range(256)]
zi = [round(9000 * math.sin(2 * math.pi * 19 * n / 256) + R.randint(-8000, 8000)) for n in range(256)]
arr("cplx", "int16_t", [v for p in zip(zr, zi) for v in p])
def add(a, b): return ((a[0] + b[0]) >> 1, (a[1] + b[1]) >> 1)
def sub(a, b): return ((a[0] - b[0]) >> 1, (a[1] - b[1]) >> 1)
def mj(a): return (a[1], -a[0])                                                   # times -j
def mul(a, w): return (sat(rnd(a[0] * w[0] - a[1] * w[1], 15), 16), sat(rnd(a[0] * w[1] + a[1] * w[0], 15), 16))
def fft4(z):                                       # recursive, natural order: another shape than the C code
    n = len(z); q = n // 4; o4 = [[], [], [], []]
    for j in range(q):
        a, b, c, d = (z[j + m * q] for m in range(4)); t0, t1, t2, t3 = add(a, c), sub(a, c), add(b, d), sub(b, d)
        r = [add(t0, t2), add(t1, mj(t3)), sub(t0, t2), sub(t1, mj(t3))]
        if n > 4: r = [r[0]] + [mul(r[m], tw(m * j * (256 // n))) for m in (1, 2, 3)]
        for m in range(4): o4[m].append(r[m])
    if n > 4: o4 = [fft4(v) for v in o4]
    return [o4[k % 4][k // 4] for k in range(n)]
Z = fft4(list(zip(zr, zi))); exp["fft"] = crc([(a & 0xFFFF) | (b & 0xFFFF) << 16 for a, b in Z])
ref = [sum(complex(zr[n], zi[n]) * cmath.exp(-2j * math.pi * k * n / 256) for n in range(256)) / 256 for k in range(256)]
snr = 10 * math.log10(sum(abs(v) ** 2 for v in ref) / sum(abs(complex(*a) - v) ** 2 for a, v in zip(Z, ref)))
assert snr > 45, snr
# dot product, matrix product 16 x 16, correlation with 64 complex samples at 32 lags
b = [R.randint(-32768, 32767) for _ in range(N)]; arr("vecb", "int16_t", b); v = sum(p * q for p, q in zip(noise, b)); exp["dot"] = crc([v, v >> 32])
ma = [R.randint(-8000, 8000) for _ in range(256)]; mb = [R.randint(-8000, 8000) for _ in range(256)]; arr("mata", "int16_t", ma); arr("matbt", "int16_t", [mb[k * 16 + j] for j in range(16) for k in range(16)])
exp["matmul"] = crc(pk([sat(rnd(sum(ma[i * 16 + k] * mb[k * 16 + j] for k in range(16)), 15), 16) for i in range(16) for j in range(16)]))
pre = [(R.choice((-700, 700)), R.choice((-700, 700))) for _ in range(64)]; arr("preamble", "int16_t", [v for p in pre for v in p])
rx = [[R.randint(-900, 900), R.randint(-900, 900)] for _ in range(96)]
for k in range(64): rx[13 + k][0] += pre[k][0] * 3; rx[13 + k][1] += pre[k][1] * 3
arr("rxsig", "int16_t", [v for p in rx for v in p]); C = []
for l in range(32):
    s = sum(complex(*rx[l + k]) * complex(*pre[k]).conjugate() for k in range(64)); C += [sat(rnd(int(s.real), 15), 16), sat(rnd(int(s.imag), 15), 16)]
assert max(range(32), key=lambda l: abs(complex(C[2 * l], C[2 * l + 1]))) == 13; exp["corr"] = crc(pk(C))
g, lim = 21000, 12000; y = [max(-lim, min(lim, rnd(v * g, 15))) for v in noise[:N]]; o.append(f"#define GAIN15 {g}\n#define LIMIT15 {lim}"); exp["limiter"] = crc(pk(y) + [max(0, max(y))])
# Viterbi: 256 bits and 6 zeros, K = 7, 171 133, soft bits with noise
def par(v): return bin(v).count("1") & 1
bits = [R.randint(0, 1) for _ in range(256)] + [0] * 6; st = 0; soft = []; wrong = 0
for u in bits:
    r = u << 6 | st; st = r >> 1
    for g in (0o171, 0o133):
        q = par(r & g); m = max(0, min(7, round(7 * q + R.gauss(0, 2.0)))); wrong += (m > 3) != q; soft.append(m)
arr("soft", "uint8_t", soft); arr("sent", "uint8_t", bits); code = [par(2 * s & 0o171) << 1 | par(2 * s & 0o133) for s in range(32)]
arr("vit_out", "uint8_t", code, True); o.append("#define VIT_STEPS 262\n#define VIT_PAIRS(X) " + " ".join(f"X({code[s]}, {code[s + 1]})" for s in range(0, 32, 2)))
exp["viterbi"] = crc(bits); assert wrong > 10
M = [0] + [4000] * 63; D = []                       # the decisions themselves are compared, too
for t in range(262):
    a, c = soft[2 * t], soft[2 * t + 1]; n = [0] * 64; w = [0, 0]
    for s in range(64):
        best = []
        for x in (0, 1): p = (s & 31) << 1 | x; r = (s >> 5) << 6 | p; best.append(M[p] + (7 - a if par(r & 0o171) else a) + (7 - c if par(r & 0o133) else c))
        n[s] = min(best); w[s >> 5] |= (best[1] < best[0]) << (s & 31)
    M = n; D += w
exp["vitdec"] = crc(D)
out = ["/* written by gen.py; do not edit */", "#ifndef DATA_H", "#define DATA_H", "#include <stdint.h>"]
decl = [l.split(" __attribute__")[0] for l in o if "__attribute__" in l]
out += [f"extern {d};" for d in decl] + [l for l in o if l.startswith("#define")] + [f"#define EXP_{k.upper()} 0x{v:08x}u" for k, v in exp.items()] + ["#ifdef DATA_HERE"] + [l for l in o if "__attribute__" in l] + ["#endif", "#endif"]
open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "data.h"), "w").write("\n".join(out) + "\n")
print(f"data.h: FFT against floating point {snr:.1f} dB, {wrong} of {len(soft)} received code bits wrong before decoding")
