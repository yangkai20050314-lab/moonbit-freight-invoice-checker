# moonbit-freight-invoice-checker

[![MoonBit CI](https://github.com/yangkai20050314-lab/moonbit-freight-invoice-checker/actions/workflows/ci.yml/badge.svg)](https://github.com/yangkai20050314-lab/moonbit-freight-invoice-checker/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

**货运发票计费重量与费用核对工具（纯 MoonBit 确定性库 + 离线 CLI）**

Deterministic **post-billing freight invoice audit library and offline CLI** written in pure MoonBit (zero external dependencies). Given structured parcel dimensions/actual weights, contract rating rules, invoice headers, and carrier charge lines, it produces traceable per-piece vs. consolidated chargeable weight audits, exact integer-cent invoice reconciliation, permutation-invariant duplicate/conflict quarantine, and fail-closed validation reports (Markdown & JSON).

> **Synthetic Data Notice**: All built-in examples, CSV fixtures, and test suites use 100% synthetic data. This tool does not connect to email accounts, perform OCR, or upload any private or customer records. Contract divisors, rounding steps, and billing modes are configurable inputs rather than hardcoded carrier tariffs.

---

## Why This Exists & Ecosystem Differentiation

Before building this package, we audited the `mooncakes.io` registry (`5,057` modules as of `2026-12-30`) to ensure clear non-overlapping scope:

- **`xvkong834/moonbit-freight-calculator`**: A forward freight-rating & quoting rule engine (route selection, ladder pricing, surcharges, quote generation). By contrast, `moonbit-freight-invoice-checker` focuses on **post-billing carrier invoice auditing** from the shipper/finance side:
  1. **Per-Piece vs. Consolidated Chargeable Weight Comparison**: Explicitly audits per-piece rounding sum (`12 + 8.5 = 20.5 kg`) against consolidated shipment rounding (`14 kg`), surfacing the exact billing-mode gap (`+6.5 kg`).
  2. **Leading-Zero Text Key Isolation**: Keeps invoice, shipment, and line keys as strict strings (`"001"` and `"1"` never collide or merge).
  3. **Signed Integer-Cent Variance Attribution & Four-Quantity (A/B/C/P) Settlement Split**: Separates **Contract Expected `A`**, **Verified Invoice Details `B`**, **Invoice Stated Total `C`**, and **Confirmed Settled Paid `P`**, explicitly distinguishing **Invoice Detail Sum Mismatch (`C - B != 0`)** from **Carrier Overcharge (`C - B == 0` and `P - A > 0`)**, while refusing to declare overcollection without settled payment receipts and never double-counting compound gaps.
  4. **Permutation-Invariant Deduplication & Full-Group Conflict Quarantine**: Exact duplicate rows are counted once with dropped source rows logged; conflicting values under the same `(invoice_id, line_key)` or `(invoice_id, receipt_id)` quarantine the **entire** group and block settlement regardless of input row order.
  5. **Fail-Closed Validation**: Missing dimensions, missing/mismatched units, non-positive divisors, formula-prefixed text (`=1000`), and mixed currencies (`USD` + `EUR`) immediately block affected shipments/invoices without silently substituting `0` or performing automatic FX conversion.
- **`qwerty353323/parceltally` / `gehongyig-ai/dispatchlens`**: Focus on parcel manifest snapshots or EDI DESADV D.96A carton validation rather than dimensional chargeable-weight arithmetic and invoice charge variance auditing.
- **`WanderHY/csv-reconcile` / `kklein1998/rowcheck` / `bzcz-code/csv-tidy` / `Wchwch777/moonverity`**: General-purpose CSV cleaning or table diffing toolkits without freight dimensional-weight rules, billing-mode gap auditing, or carrier invoice currency/rebate semantics.

---

## Core Architecture

```text
.github/
  workflows/
    ci.yml                        # GitHub Actions CI: moonc >= 1.0.0-rc3 guard, check, build, test, CLI, package
.moonignore                       # Excludes CI/build files from mooncakes.io package archive
moon.mod                          # MoonBit v1.0 module manifest (Apache-2.0, zero external deps)
LICENSE                           # Apache License 2.0
examples/
  parcels.csv                     # Synthetic parcel dimensions & actual weights (T1-T7 baseline)
  invoices.csv                    # Synthetic invoice headers (leading zeros, variance, edge cases)
  charges.csv                     # Synthetic charge lines (rebates, duplicates, conflicts, mixed FX)
  settlement_parcels.csv          # Synthetic 135 USD contract-vs-settlement parcel fixture
  settlement_contracts.csv        # Synthetic contract pricing fixture (rate, fuel_bps, fixed fee/rebate)
  settlement_invoices.csv         # Synthetic 135 USD stated invoice headers (Case A/B/Unsettled/Both)
  settlement_charges.csv          # Synthetic 135 USD invoice charge lines
  settlement_payments.csv         # Synthetic settled payment receipts fixture
scripts/
  verify.ps1                      # Reproducible multi-target check/build/test/CLI/package runner
src/
  moon.pkg                        # Library package manifest
  types.mbt                       # Fixed-point domain types, issue codes, and verdict structures
  weight.mbt                      # Overflow-safe exact integer volumetric/chargeable weight engine
  invoice.mbt                     # Leading-zero isolation, deduplication, conflict quarantine, reconciliation
  settlement.mbt                  # 4-quantity (A/B/C/P) contract expected vs invoice vs settled payment audit
  csv.mbt                         # Strict RFC 4180 CSV parsers (parcels, headers, charges, contracts, receipts)
  report.mbt                      # Deterministic Markdown and JSON formatters (baseline + A/B/C/P settlement)
  weight_test.mbt                 # Unit tests for T1, T2, T3, T7 (parcel) & non-terminating divisors
  invoice_test.mbt                # Unit tests for T4, T5, T6a, T6b (all 6 permutations), T7 (mixed FX)
  settlement_test.mbt             # Unit tests for 4-quantity A/B/C/P separation (135 USD, 220 CNY, edge cases)
  csv_test.mbt                    # CSV parsing, leading-zero preservation, formula-rejection tests
  report_test.mbt                 # Deterministic Markdown & JSON rendering tests
  integration_test.mbt            # End-to-end CSV pipeline & full-table row reversal invariance tests
  cmd/main/
    moon.pkg                      # Executable package manifest
    main.mbt                      # Offline CLI runner printing T1-T7 & A/B/C/P settlement audit reports
```

---

## Quick Start

Requires MoonBit toolchain (`moon >= 0.1.20261218`, `moonc >= v1.0.0-rc3`).

### Install as a Library (mooncakes.io)

```bash
moon add yangkai20050314-lab/freight_invoice_checker
```

Package documentation URL (once published on mooncakes.io): `https://mooncakes.io/docs/yangkai20050314-lab/freight_invoice_checker`

### Local Check, Build, Test & Package

```bash
# Verify toolchain version (moonc >= v1.0.0-rc3)
moon version --all
moonc -v

# Format & type-check across targets (deny warnings)
moon fmt --check
moon check --deny-warn --target wasm-gc
moon check --deny-warn --target js
moon check --deny-warn --target wasm
moon check --deny-warn --target native

# Build artifacts across wasm-gc, js, and wasm targets
moon build --target wasm-gc
moon build --target js
moon build --target wasm

# Run full unit + integration test suite across targets
moon test --target wasm-gc
moon test --target js
moon test --target wasm

# Run offline 7-scenario CLI demonstration (wasm-gc & js)
moon run --target wasm-gc src/cmd/main
moon run --target js src/cmd/main

# Generate docs & verify mooncakes.io package archive
moon doc
moon package --list
```

On Windows PowerShell (also supports portable `$env:MOON_HOME`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify.ps1
```

---

## Seven-Scenario Acceptance Matrix (Synthetic Baseline)

Default contract rule used in baseline tests: `cm`, `kg`, divisor `5000`, per-piece `max(actual, volumetric)` rounded up to `0.5 kg`, currency amounts in exact integer cents.

| Case | Scenario | Synthetic Input | Verified Outcome |
|---|---|---|---|
| **T1** | Volumetric cargo | Piece `A`: `40×30×50 cm`, actual `5 kg` | Vol `12 kg`, chargeable **`12 kg`** (never rounds to `12.5`) |
| **T2** | Dense heavy cargo | Piece `B`: `20×20×20 cm`, actual `8.01 kg` | Vol `1.6 kg`, chargeable **`8.5 kg`** |
| **T3** | Multi-piece vs. consolidated | Shipment `001` containing `A` + `B` (both orders) | Per-piece **`20.5 kg`**; consolidated ref `14 kg` (mode gap `6.5 kg`), never substituted |
| **T4** | Leading-zero keys & rebates | `001`: `12000 + 1500 - 500 = 13000`; `1`: `900` | `001` (`MATCHED`, `0`) & `1` (`MATCHED`, `0`) strictly isolated |
| **T5** | Minor overcharge attribution | `001` stated total changed to `13007` | `VARIANCE_FOUND`, signed variance **`+7 cents`** (`+0.07`), source rows preserved; `1` unaffected |
| **T6a/b** | Exact duplicate & key conflict | `R5` exact copy of `R2`; `R6` conflicting `1600` across all 6 permutations | `T6a`: duplicate counted once (`13000`); `T6b`: all 3 `F02` rows quarantined, `001` `BLOCKED` (`detail_sum=null`, uncontested ref `11500`), `1` stays `900` |
| **T7** | Invalid input & mixed currency | Missing length, missing unit, divisor `0`/`-5000`, `001` `F02=EUR`, formula `=1000` | Affected entities immediately `BLOCKED` with explicit `IssueCode`s; no silent `0` fill, no auto-FX; unaffected invoice `1` still passes |

---

## Four-Quantity (A/B/C/P) Contract & Settlement Separation (`audit_settlements`)

To separate **invoice arithmetic errors** from **carrier overcharging**, `audit_settlements` reuses `audit_shipments` and `audit_invoices` and tracks four independent integer-cent quantities under the same `(invoice_id, currency)`:

- **`A` (`expected_total_cents`)**: Authoritative contract expected total computed from verified chargeable weight and `ContractPricingInput` (`base_freight + percentage_fuel + fixed_surcharge - fixed_discount`).
- **`B` (`detail_sum_cents`)**: Verified sum of post-deduplication invoice charge lines.
- **`C` (`stated_total_cents`)**: Invoice header billed total (never treated as confirmed paid cash by itself).
- **`P` (`settled_paid_cents`)**: Confirmed net settled amount across verified `PaymentReceiptInput` rows (`None` if no settled receipt exists).

Example (`SHP-135`: `40×30×50 cm`, actual `5 kg` → `12 kg` chargeable × `$10/kg` + `$15` fuel − `$5` rebate = **`A = $130.00`**):

| Scenario | `A` Expected | `B` Details | `C` Stated | `P` Settled | Layer-1 `C - B` | Layer-2 `P - A` | Classification |
|---|---:|---:|---:|---:|---:|---:|---|
| **Case A (Carrier Overcharge)** | `13000` | `13500` | `13500` | `13500` | `0` | **`+500`** | `CARRIER_OVERCHARGE` |
| **Case B (Detail Sum Mismatch)** | `13000` | `13000` | `13500` | `13000` | **`+500`** | `0` | `DETAIL_SUM_MISMATCH` |
| **Unsettled Overbill (No Receipt)** | `13000` | `13500` | `13500` | `None` | `0` | `None` (`C-A=+500`) | `UNSETTLED_OVERBILL` |
| **Compound (Non-Stacking)** | `13000` | `13000` | `13500` | `13500` | **`+500`** | **`+500`** | `DETAIL_SUM_MISMATCH_AND_OVERCHARGE` |

---

## Precision & Design Guarantees

- **Zero Floating-Point Drift**: Lengths are represented in `0.01 cm` (`Int64`), weights in `10^-6 kg` (`Int64`), and money in integer minor units (`Int64`). Volumetric ceiling uses exact quotient-remainder arithmetic `ceil((q + r/d) / step)` without intermediate multiplication overflow.
- **Deterministic Lexicographical Order**: All shipment IDs, invoice IDs, line keys, currencies, and conflict groups are sorted via explicit code-point lexicographical comparison (`"001" < "1"`) rather than runtime-dependent ordering.
- **Fail-Closed Settlement**: Any invoice with unresolved conflicts, missing fields, unparseable numbers, or mixed currencies outputs `status = Blocked`, `detail_sum_cents = None`, and `variance_cents = None`.

---

## Transparency & AI Assistance Disclosure

This repository was developed with AI coding assistance (architecture design, MoonBit implementation, test authoring, and documentation drafting) under human supervision and verified locally against the real MoonBit v1.0 compiler (`wasm-gc` and `js` targets) with zero external third-party source code copied. Licensed under **Apache-2.0**.
