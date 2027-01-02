<p align="center">
  <img src="./assets/logo.png" alt="HP Tuners Log Analyzer & MAF Tuner" width="160" />
</p>

# HP Tuners Log Analyzer & MAF Tuner (Antigravity Plugin)

A native Windows AI tuning co-pilot for **HP Tuners VCM Scanner & VCM Editor** — decodes binary **`.hpl`** datalogs directly with **zero Python dependencies and zero manual CSV exports**. Built for GM **E38 / E67** (LS3, LS7, LSA, Gen IV trucks) and **P01 (`0411`) / P59** (Gen III LS1/LS6/LQ4/LQ9) platforms, NA or forced induction, pump gas or Flex Fuel.

## What It Does
- **Native Binary `.hpl` Decoder (`scripts/parse_hpl.ps1`):** Decompresses HP Tuners `CDG` binary blocks directly in PowerShell/C# with byte-exact verification (`exactBlocks=True`) — supporting **VCM Scanner Stable `5.2`** & **Beta `5.3.x`** (both saved `HPT` and unsaved AutoSave `SS` logs), **dynamic wideband transport-lag alignment**, **`-PostCatOffset`** adjustment, **0–100 Log Health Scorecard**, **RPM-vs-PE Charging Dropout Forensics**, **Idle Fan-On Heat-Soak & C5 FPR Pressure-Slope Detection**, **Transient / Tip-In Lean & KR Audit**, and **`-ComparePrev` revision convergence diffing**.
- **Deterministic MAF Calculator (`scripts/calc_maf_update.ps1`):** Combines closed-loop trims and lag-aligned WOT wideband error with hit-filtering, deadband, damping, step-clamping, and strict monotonicity to output paste-ready VCM Editor TSVs (and optional Windows Clipboard copy).
- **Flex Fuel–Safe Lambda & EQ Math:** Always computes MAF error in true **Lambda ($\lambda$) / Equivalence Ratio ($\phi$)** so variable ethanol blends (E10–E85 via GM/DSX Flex Fuel sensors) never skew fueling math, with automatic AEM OBD2 CAN (`PID 36`) wideband detection and transport-lag alignment.
- **Closed-Loop & WOT MAF Calibration (`150 Hz` E38/E67 & `125 Hz` P01/P59):** Generates hit-filtered steady-state STFT+LTFT histograms (excluding DFCO/coasting/transients) and settled PE wideband histograms with damped, strictly monotonic paste-ready VCM Editor corrections.
- **WOT Spark, Knock & Knock Learn Factor (`KLF`) Diagnostics:** Separates real high-load/peak-torque knock from part-throttle stoich roll-on knock and shift/torque-management retard, tracking Base Spark, Flex Fuel Spark Adder, IAT Spark, Burst Knock, and `KLF` across every pull.
- **Fuel System & Mechanical Health Checks:** Audits FPCM `Desired` vs. `Actual` fuel rail pressure, Injector Duty Cycle (`IDC %`), Bank 1 vs. Bank 2 trim splits (header/collector leak detection), oil pressure, battery voltage, and idle airflow.
- **Pre-E85 E38 Calibration Audit (`Stoich AFR` & `Flex Fuel Spark`):** Proactively checks `[ECM] 12300 - Stoich AFR` (fixing factory linear volume-% lean shifts on E50–E85 without corrupting a dialed gas MAF), zeros light-load `Spark Advance Flex Fuel` part-throttle KR traps, and flags ported-TB `P0121` rationality settings before test drives.
- **Live VCM Editor Automation (`scripts/vcm_editor.ps1`):** Drives HP Tuners VCM Editor (Stable `5.2` & Beta `5.3.x`) directly on Windows via DPI-aware native UI Automation — supports single edits and **multi-table JSON batch manifests (`apply-batch`)** with BEFORE reads, cell-by-cell readback verification, Markdown diff reports, and safety-gated **Save As** with automatic locked-desktop pure-Win32 fallback (never overwrites originals and never auto-flashes an ECM).
- **Live VCM Scanner Automation (`scripts/vcm_scanner.ps1`):** Automates read-only VCM Scanner workflows on Windows — XML-first `.Layout.xml` + `.Graphs.xml` merging (`<50 ms`, zero clicking), fast channel/layout loading, one-shot `connect → repoll → start-scan`, live pre-drive **`verify-channels`** diagnostics, and `stop → Save Log As → parse_hpl.ps1` with exact `Edit(1001)` filename readback protection.
- **Telemetry Dyno Estimator & Visual Charts (`scripts/dyno_estimate.ps1`):** Computes airflow-derived Uncorrected Crank & SAE J1349 HP/Torque curves directly from `.hpl` logs and optionally renders crisp 4K desktop, 9:16 mobile (iPhone/Pixel), or 16:9 mobile-first Facebook Cover PNG dyno sheets.
- **Customer Education, Enablement & Shareable Visuals (`skills/hptuners-customer-experience/`):** Transparent, non-black-box customer email workflow with an **Email #2 example-graphic + vehicle-photo trigger**, per-revision progress graphics over the owner's car, and streamlined WOT estimated dyno sheets (`scripts/render_customer_dyno.ps1` — `1920×1080` desktop & `1080×1920` FB/IG Story with safe zones).
- **Automated Regression Suite (`tests/run_tests.ps1`):** Validates JSON/AST syntax, privacy hygiene, XML layout merging, MAF math, dyno graphic rendering, and optional real `.hpl` logs before every release.
- **Direct-to-Clipboard VCM Editor Pasting (`Ctrl+V` Ready):** Also loads revised `MAF`, `Timing High Octane`, `Stoich AFR`, and `Flex Fuel Spark` tables straight to your Windows clipboard whenever you prefer manual pasting or remote handoff.
- **Clean Project Workspace Layout (`\LOGS`, `\TUNES`, `\ARTIFACTS`):** Keeps each vehicle build organized locally and in optional Google Sheets/Drive revision logs.

---

## Install in Antigravity (Windows)

### Option A — Clone Directly From GitHub (Recommended)
```powershell
git clone https://github.com/sakudog/hptuners-antigravity-plugin.git "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning"
```
To pull future updates:
```powershell
git -C "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning" pull
```

### Option B — Download & Unzip
1. Click **Code → Download ZIP** and extract into:
   ```text
   C:\Users\<YourUsername>\.gemini\config\plugins\hptuners-tuning\
   ```
   *(Make sure `plugin.json` sits directly inside that `hptuners-tuning\` folder.)*
2. Open **Antigravity → Customizations / Plugins** and verify **`hptuners-tuning`** is enabled.
3. *(Optional)* Install the **Google Sheets** plugin from the Antigravity Marketplace if you want live `V1 / V2 / V3` MAF and Spark revision tracking.

---

## Next Steps
- Read **[QUICKSTART.md](./QUICKSTART.md)** for full tool usage, standalone PowerShell CLI flags, recommended VCM Scanner channels, and the 5-step tuning workflow.
- Copy the blank template in **[VEHICLE_PROFILE.md](./VEHICLE_PROFILE.md)** into your first chat so the agent tailors bin spacing, wideband scaling, and safety checks to your exact build.

> **Safety Disclaimer:** Always inspect every table edit in VCM Editor (**Compare** view) before writing to an ECM. Never disable knock sensors or safety protections, and never flash another vehicle's calibration onto your ECM.
