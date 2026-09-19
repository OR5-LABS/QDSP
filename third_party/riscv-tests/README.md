# Vendored riscv-tests sources

Upstream: <https://github.com/riscv-software-src/riscv-tests>, commit
`34e6b6d1e7936b526075432fb730d89148623484` (2026-06-03), BSD 3-clause
(see [`LICENSE`](LICENSE)).

Only the files Naada's `run_isa.sh` needs are vendored:

| Path | Why |
|---|---|
| `isa/rv32ui/*.S` (42) | RV32I user-level suite. Each file is a thin wrapper that includes its `rv64ui` body. |
| `isa/rv64ui/*.S` (42) | The bodies included by `isa/rv32ui/*.S`. |
| `isa/rv32um/*.S` (8) | RV32M multiply/divide suite (self-contained). |
| `isa/rv32mi/*.S` (16) | RV32 machine-mode suite. Vendored for completeness: every one of these is **skipped** on Naada (it implements no CSRs and takes no traps) — `run_isa.sh` prints each skip with its reason. |
| `isa/rv64mi/*.S`, `isa/rv64si/*.S` | The bodies included by `isa/rv32mi/*.S`. |
| `isa/macros/scalar/test_macros.h` | `TEST_CASE` / `TEST_PASSFAIL` macros used by every test. |

The upstream `env/` (`p`, `v`) is **not** vendored: it needs machine-mode CSRs
and a trap handler, which Naada does not implement. Naada's own bare-metal
replacement for `riscv_test.h` and the link script live in
[`../../isa/env/`](../../isa/env) and are MIT-licensed like the rest of this
repository.

No upstream file has been modified.
