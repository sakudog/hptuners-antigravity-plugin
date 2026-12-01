---
name: hptuners-maf-tuning
description: >-
  Decode binary HP Tuners VCM Scanner (.hpl) datalogs natively and perform full
  MAF calibration analysis (closed-loop STFT+LTFT and wideband Lambda % error),
  Flex Fuel verification, PE/WOT fueling checks, spark/knock diagnostics, idle
  airflow evaluation, and paste-special VCM Editor MAF correction generation.
  Use whenever the user uploads or references an HP Tuners .hpl log file or asks
  for help tuning a MAF table, fuel trims, or engine datalog from VCM Scanner.
---

# HP Tuners `.hpl` Log Analyzer & MAF Tuning Skill

This skill decodes native HP Tuners VCM Scanner `.hpl` binary logs directly using the bundled PowerShell/C# parser (`scripts/parse_hpl.ps1`)—no manual CSV export from VCM Scanner and no Python install required. It supports both standard saved `.hpl` files (`HPT ` header) and unsaved/cable-disconnected VCM Scanner AutoSave `.hpl` files (`SS` header).

## Workspace Directory Convention
Keep each vehicle build organized into three clean subfolders under its project directory:
- **`\LOGS`** — Incoming and archived VCM Scanner `.hpl` datalogs
- **`\TUNES`** — `.hpt` tune backups and revision notes
- **`\ARTIFACTS`** — Generated paste-ready MAF/Spark CSVs, analysis reports (`.md`), and exported log CSVs

## Workflow

### Step 0: Pre-E85 / Flex Fuel & E38 Calibration Intake Check (ALWAYS CHECK BEFORE E50–E85 TEST DRIVES)
Whenever tuning a Flex Fuel GM **E38 / E67** vehicle (especially *before* switching from pump gas `E0–E20` to `E50–E85` test drives or WOT pulls), request and audit these calibration tables in VCM Editor upfront:
1. **`[ECM] 12300 - Stoich AFR` (`Fuel → General → Stoich AFR`, `0–100%` Alcohol):**
   - **Why check upfront:** GM's factory linear `Stoich AFR` curve (`~14.68` @ E0 → `~8.98` @ E100) treats ethanol volume % linearly rather than mass-density-weighted stoichiometry (ethanol is denser than gasoline: `0.789` vs `~0.740 g/mL`, causing `~0.7–0.9%` lean error at E50–E65 by physics alone) and ignores real-world pump E85/gasoline blend variance. Even when pump-gas MAF trims are dead-on `0%`, high-ethanol blends (`E50–E85`) routinely shift **`+2.5% to +3.5%` leaner uniformly across all Hz bands**.
   - **How to fix cleanly (NEVER corrupt a dialed gas MAF table for an ethanol shift!):** Once pump-gas (`E0–E20`) MAF is dialed, leave `0.0–18.8%` untouched in `Stoich AFR` and verify/correct `E25–E100%` (typically `~-2% to -3%` lower stoich across `E56–E100`, smoothly blended from `E25–E50`) before doing WOT pulls on E50–E85.
2. **`Spark Advance Flex Fuel` (`Spark → Advance → Flex Fuel`):**
   - **Part-Throttle KR Trap:** Many base Flex Fuel tables add `+2.0°` everywhere from `0.08–0.80 g/cyl`, pushing high-compression NA engines (LS3/LS7) past MBT (`35°–40°`) into `1°–2°` stoich cruise KR on E50–E85 for zero power gain.
   - **Pre-drive fix:** Zero out (`0.0°`) light/mid-load stoich cells (`0.08–0.72 g/cyl`), taper smoothly through `0.76–0.84 g/cyl`, and apply the full Ethanol spark adder strictly at high load (`0.84–1.36 g/cyl`).
   - **Never tune E85 WOT timing "until it knocks" on the street:** High-octane ethanol stops knocking well past MBT; stop ~`1°–1.5°` below known platform MBT without a chassis dyno.
3. **`COT`, `PE`, `FPCM` & Ported-TB `P0121` Check:**
   - Confirm **`COT`** status (disable or account for it before WOT MAF tuning) and **`PE Delay = 0.0 s`**.
   - Monitor **FPCM `Desired` vs. `Actual` fuel rail pressure** when stepping up to E50–E85 (~30% higher fuel flow can reveal high-RPM pressure sag before IDC maxes out).
   - On **ported throttle body** E38 builds throwing nuisance **`P0121`** (TPS-vs-MAP rationality), adjust `P0121 Min/Max MAP` (`0` / `100 kPa`) if exposed, or on newer E38 OSs (e.g., `12656198`) set **`Engine Diagnostics → DTCs → P0121`** to **`3 - No Error Reported`** (uncheck SES) while keeping `P0101`, `P0106`, `P0068`, `P2101`, and TPS voltage faults (`P0122/P0123/P0222/P0223`) enabled.

### Step 1: Decode and Inspect the `.hpl` Log
Run the bundled PowerShell/C# parser on the `.hpl` file:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\parse_hpl.ps1" -Path "<absolute-path-to-log.hpl>" -MafStep 150
```

**Key options:**
- `-MafStep 150` — Use `150` Hz bins for GM **E38 / E67** ECMs (Low/High MAF tables, e.g., LS3/LS7/LSA) or `125` Hz bins for GM **P01 (`0411`) / P59** Gen III PCMs.
- `-MinEct 75` — Minimum coolant temp (°C) for steady-state closed-loop MAF histograms (default `75`).
- `-MaxDTps 3.0` — Max throttle change per frame (`%`) to filter out transient tip-in/tip-out spikes (default `3.0`).
- `-WidebandCh <chIdx>` — Override auto-detected wideband channel index if the AEM / CAN / PRO Link wideband uses a custom or non-standard PID.
- `-WidebandMode <auto|lambda|eq|afr1465|afr1470>` — Specify how the wideband channel is scaled (default `auto`).
- `-CmdEqCh <chIdx>` — Override auto-detected Commanded EQ Ratio / Lambda channel index.
- `-ExportCsv "<path.csv>"` — Export time-aligned decoded log data to CSV for custom charting or revision comparisons.

### Step 2: Verify Channel Mapping & Vehicle Profile
1. Inspect the parser's **Metadata** output (VCM Scanner version, VIN, OS/Calibration IDs) and **Channel Inventory** (all `ChIdx`, `ParamId`, `Unit`, sample counts, min/mean/median/max).
2. Always confirm `exact=True` on all decompressed `CDG` blocks and `0` leftover bytes.
3. On a new vehicle or channel config (especially **E38 with CAN-bus widebands like AEM 30-0334** or **DSX Flex Fuel**), double-check which `ChIdx` maps to:
   - MAF Frequency (`Hz`) and MAF Airflow (`g/s`)
   - Commanded Equivalence Ratio (`ϕ` / `PID 6010` / SAE `PID 68`) or Commanded AFR (`PID 6001`)
   - Wideband O2 (AEM OBD2 CAN / SAE `PID 36`/`52` / External Input)
   - Ethanol / Alcohol % (SAE `PID 82` or GM Flex Fuel PID)
   - Knock Retard (`PID 2630`)
   - If the wideband channel wasn't auto-detected or uses gas-scale AFR instead of Lambda, re-run with `-WidebandCh` and `-WidebandMode`.

### Step 3: Apply Flex Fuel & Lambda Math Rules (CRITICAL)
When Flex Fuel is present (variable ethanol content, e.g., E10–E85):
- **Never tune MAF error using gas-scale AFR directly** — stoich AFR shifts continuously with ethanol % (E0 = 14.68, E10 = 14.08, E20 ≈ 13.50, E85 ≈ 9.76).
- **Always work in Lambda ($\lambda$) or Equivalence Ratio ($\phi = 1/\lambda$):**
  - Closed-loop steady state ($\phi_{\text{cmd}} = 1.00$):
    $$\text{MAF Error \%} = \frac{(\text{STFT}_1 + \text{LTFT}_1) + (\text{STFT}_2 + \text{LTFT}_2)}{2}$$
  - Wideband (closed-loop and WOT/PE):
    $$\text{MAF Error \%} = \left(\frac{\lambda_{\text{meas}}}{\lambda_{\text{cmd}}} - 1\right) \times 100 = \left(\lambda_{\text{meas}} \times \phi_{\text{cmd}} - 1\right) \times 100$$
  - Sign convention: **Positive % = Lean (ADD % to MAF table)**; **Negative % = Rich (SUBTRACT % from MAF table)**.
  - **AEM Gas-Scale AFR trap:** If an AEM OBD2 wideband is configured to broadcast gas-scale AFR instead of Lambda, divide its reading by its *fixed* display multiplier (`14.65` or `14.70` depending on gauge setting) to recover true $\lambda_{\text{meas}}$—never divide by the current ethanol stoich AFR.

### Step 4: Analyze & Report Findings
Structure the interpretation clearly for the tuner:
1. **Session & Vehicle Summary:** VIN/ECM/OS, duration, drive profile (idle/cruise/WOT), ethanol % (if Flex Fuel), ECT/IAT range, and whether PE / DFCO / Wideband were active.
2. **MAF Calibration Table (Closed-Loop & WOT Wideband):**
   - Present Hz bins with hit counts, current MAF `g/s`, Bank 1 vs Bank 2 total trims (closed loop), and Wideband Lambda % Error (especially under PE/WOT).
   - Recommend **50%–75% of the error** per iteration for large swings (>5%) to avoid overshooting, and highlight **smoothing** across transitions (especially across the E38 Low/High MAF table boundary).
   - Flag low-hit cells (`< 10` steady hits) so the tuner doesn't chase noise.
   - Never extrapolate WOT / high-Hz cells without wideband confirmation under PE.
3. **Safety & Fueling Checks:**
   - **PE / WOT Fueling:** Verify PE activates promptly at high MAP/TPS, check commanded $\lambda$ (typically `0.84–0.87` gas, `0.80–0.84` on higher ethanol/E85, depending on build), and compare measured vs commanded $\lambda$.
   - **Knock Retard (`KR`):** Report peak KR, RPM/MAP/TPS/timing where it occurred, and distinguish real knock from shift torque management or false/header knock.
   - **Injector Duty Cycle (IDC):** Calculate $\text{IDC \%} = (\text{IPW}_{\text{ms}} \times \text{RPM}) / 1200$ and warn if approaching `>80–85%` (especially on higher ethanol blends).
   - **Bank-to-Bank Balance & O2 Health:** Compare B1 vs B2 trims and O2 switching; flag >4–5% bank splits (possible header/collector exhaust leak, common with long-tube headers).
4. **Idle, Airflow, & Mechanical Health:**
   - Idle RPM stability, MAP kPa, spark swing, IAC / ETC throttle %, Base Running Airflow vs LTIT/adaptive idle trims.
   - Misfire counters, battery/charging voltage, ECT/IAT/oil/trans temps (and trans shift times / TCC slip if auto).
5. **Paste-Special Multipliers, Direct Clipboard Loading & Revision Tracking:**
   - Offer (or output) clean paste-special correction multipliers (e.g., `0.94` for `-6%` or `+3.2%` multiply-by-%) or full tab-delimited VCM Editor grids aligned to the ECM's exact axes.
   - On Windows, offer to load each revised table (`MAF`, `Timing High Octane`, `Stoich AFR`, `Spark Advance Flex Fuel`) straight onto the user's clipboard via `Set-Clipboard` so they can click the top-left cell in VCM Editor and press `Ctrl+V`, then verify in **Compare → View Comparison Log**.
   - If inside a vehicle project workspace with prior reports, compare current revision trims against the previous revision to confirm convergence toward **±2%**.
