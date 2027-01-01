---
name: hptuners-maf-tuning
description: >-
  Decode binary HP Tuners VCM Scanner (.hpl) datalogs natively (Stable 5.2 & Beta
  5.3.x), perform full MAF calibration analysis (closed-loop STFT+LTFT and wideband
  Lambda % error with optional post-cat offset), Flex Fuel verification, PE/WOT
  fueling checks, spark/knock diagnostics, telemetry-derived Crank/SAE dyno
  estimation & visual charts, live read-only VCM Scanner automation (config load,
  XML layout merging, connect, repoll, scan, save log), and verified live edits
  directly inside HP Tuners VCM Editor on Windows. Use whenever the user uploads or
  references an HP Tuners .hpl log or .hpt tune file, asks to automate VCM Scanner
  or VCM Editor, or asks for MAF, spark, fuel trim, FSCM, or dyno analysis.
---

# HP Tuners `.hpl` Log Analyzer & MAF Tuning Skill

This skill decodes native HP Tuners VCM Scanner `.hpl` binary logs directly using the bundled PowerShell/C# parser (`scripts/parse_hpl.ps1`)—no manual CSV export from VCM Scanner and no Python install required. It supports both standard saved `.hpl` files (`HPT ` header) and unsaved/cable-disconnected VCM Scanner AutoSave `.hpl` files (`SS` header).

## Workspace Directory Convention
Keep each vehicle build organized into a clean folder structure (local and/or Google Drive):
- **`\LOGS`** — Incoming and archived VCM Scanner `.hpl` datalogs
- **`\TUNES`** — `.hpt` tune backups (original baseline + versioned revisions)
- **`\ARTIFACTS`** — Generated paste-ready MAF/Spark CSVs, analysis reports (`.md`), build profiles, and exported log CSVs
- **`\HP TUNER CONFIGS`** — Vehicle-specific VCM Scanner configs (`.Channels.xml`, `.Layout.xml`, `.Gauges.xml`, `.Graphs.xml`)
- **`HP TUNERS CHANGE SOURCE`** (Google Sheet at project root) — 1:1 axis-matched copy/paste master sheet for managing binary `.hpt` table edits and revision/DTC history
- **`README.md`** (at project root) — Setup guide, tune lineage, and copy/paste workflow for the vehicle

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
   - Monitor **FPCM/FSCM `Desired` vs. `Actual` fuel rail pressure** when stepping up to E50–E85 (~30–40% higher fuel mass flow): on GM FSCM vehicles (e.g., 5th Gen Camaro ZL1/Z28), verify **`[FSCM] 6994 - Max Desired Pressure`** does not taper below `400 kPa` at high fuel flow (`>214 lb/h`), **`[FSCM] 6991 - Flow Rate vs. Press`** matches the installed injectors (up to the `63.5 lb/h` FSCM cap), **`[FSCM] 6998 - Openloop DC Multiplier`** is not inflated above stock (which causes `500+ kPa` decel spikes), and **`[ECM] 18102 - Fuel System Minimum Voltage`** only ramps to `15.0V` at high fuel flow (`≥ 32 g/s`) rather than pinning the alternator at idle/cruise. Always flash **BOTH ECM + FSCM** and rescale upper MAF cells if fixing a WOT rail-pressure droop.
   - On **ported throttle body** E38 builds throwing nuisance **`P0121`** (TPS-vs-MAP rationality), adjust `P0121 Min/Max MAP` (`0` / `100 kPa`) if exposed, or on newer E38 OSs (e.g., `12656198`) set **`Engine Diagnostics → DTCs → P0121`** to **`3 - No Error Reported`** (uncheck SES) while keeping `P0101`, `P0106`, `P0068`, `P2101`, and TPS voltage faults (`P0122/P0123/P0222/P0223`) enabled.
4. **Pre-93-Octane Track Prep Gate (Flex Fuel Builds Running Pump 93 Temporarily or Full-Time):**
   - **`[ECM] 12400` PE EQ Ratio (Gas):** Always audit the high-RPM cells (`5,000–8,000 RPM`)! Many GM E38 base tunes taper Gas PE down to **`1.156` (`0.865 λ` / ~12.7:1)** above 5,500 RPM — unsafe for sustained road-course WOT on 93 octane. Target **`1.19–1.20` (`0.833–0.840 λ`)** across `3,500–8,000 RPM` on NA pump-93 track builds.
   - **`[ECM] 12600` High Octane Spark Midrange Pocket:** Check corner-exit midrange cells (`2,800–4,400 RPM × 0.68–0.88 g/cyl`) for `26–27°` peaks and cap smoothly to `23.0–25.0°` for hot track heat soak while keeping cruise (`≤ 0.64 g/cyl`) and full WOT (`≥ 0.92 g/cyl`) clean.
   - **93-Octane Fuel Pump Margin:** Switching from E75 to 93 octane reduces required fuel volume by **~30%**, letting a fuel-pump-limited Flex Fuel car safely dial upper WOT MAF (`8,500+ Hz`) at full rail pressure before a pump upgrade — and with a density-weighted `[ECM] 12300` Stoich AFR curve, that dialed gas WOT MAF carries directly back over to E75 later.
5. **E38 Standalone Swap Playbook (No BCM — Alternator Dropouts & Dead-Headed C5 FPR):**
   - **Isolating Voltage Dropouts (`10.6–11.8V` under load/RPM):** On swaps without a GM BCM, check `System → General → Alternator`:
     - Verify `Fuel System Delay` (stock `20.0 s` blocks `[ECM] 18102` during short pulls).
     - Test **`Voltage Control = Not Fitted`** (and `ECM Override = Disabled`) to rule out ECM RVC/PWM load-shedding completely. If voltage holds `13.0–13.5V` during full WOT below `3,700 RPM` but still drops to `10.6–11.8V` above `4,000–5,200 RPM` **even with PE OFF**, the fault is 100% hardware — inspect for a mismatched **Gen-III 4-pin `AD244` + 2-to-4-pin adapter** (replace with a true OEM 2-pin `AD244` / `DR44G` plugged directly into the E38 2-pin harness), high-RPM brush bounce, or serpentine belt slip.
   - **Dead-Headed C5 Filter/Regulator Over-Pressure (`[ECM] 33392`):** A high-flow pump (e.g., Walbro 340 LPH+) dead-headed into a C5 Corvette filter/regulator overruns the bypass orifice at low flow (`~70–80 psi` at idle), creating a textbook **`-14% to -20%` idle-rich → `+5% to +8%` high-load-lean** trim slope. Never corrupt the MAF table to mask it: verify idle rail PSI with a rail gauge, use **`[ECM] 33392 - Injector Flow Mult vs. Fuel Flow`** (`0–40 lb/h`) as a clean temporary compensation without skewing airmass/spark load, and plan a true return-style 58 psi FPR conversion long-term.
   - **Open-Cone Fan-Wash & IAT Heat Soak:** Watch stationary idle (`ECT 75–88°C` vs `ECT ≥ 90°C` fan-on). A sudden **`±3–6%` trim jump** when the electric fan activates plus idle IAT climbing past `60°C (140°F)` requires a radiator fan-egress shield / airbox and straight MAF pipe before chasing idle MAF cells.
   - **Owner-Adapted Test SOPs:** Match test instructions to the owner's technical comfort — for non-technical swap owners, drop native VCM Editor Compare walkthroughs and provide a strict numbered **Step 0 → Step 5** checklist with explicit `PASS/STOP` voltage gates and exact filenames.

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
- `-PostCatOffset <lambda>` — Optional post-high-flow-cat wideband lean bias (e.g., `0.025`–`0.035`) subtracted during PE/WOT to display estimated pre-cat combustion Lambda without altering stoich closed-loop readings.
- `-WbLagMs <auto|-1|int>` — Dynamic wideband exhaust transport-lag alignment (default `-1` = auto-detected from PE onset transitions, clamped `100–500 ms`; pass `0` to disable).
- `-ComparePrev "<prev.hpl>"` — Prints a side-by-side **Revision Convergence Diff** table (Health Score, CL Mean Trim, B1–B2 Split, WOT Pre-Cat Lambda, WOT FRP, Pump DC, WOT KR, Peak Airflow, Peak IDC).
- `-JsonSummaryOut "<summary.json>"` — Exports structured per-bin CL/WB histograms and scorecard metrics for `calc_maf_update.ps1` and automated workflows.
- `-ExportCsv "<path.csv>"` — Export time-aligned decoded log data to CSV for custom charting or revision comparisons.
- **VCM Scanner Beta `5.3.x` Support:** Natively reads embedded UTF-8 channel names in `5.3.x` `SC` descriptor blocks (both saved `HPT ` and unsaved `SS` AutoSave logs) while staying 100% backward-compatible with `5.2`.
- **Automatic Diagnostics (`v1.6.0`):** Outputs a **0–100 Log Health Scorecard** (`PASS`/`WARN`/`ALERT` across 8 pillars including high-RPM voltage dropout alerts), a **Transient / Tip-In Lean & KR Audit** (`dTPS >= 18%/150ms`), **RPM-vs-PE Charging Voltage Forensics** (isolating mechanical high-RPM alternator/belt dropout from ECM PE load-shedding), **Idle Fan-On Heat-Soak & Trim-Shift Detection**, and **Dead-Headed C5 FPR Trim-Slope Detection**.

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
   - When the user prefers manual pasting (or for remote handoff to another tuner's laptop), load revised tables straight onto the Windows clipboard via `Set-Clipboard` and update their **`HP TUNERS CHANGE SOURCE`** Google Sheet.
   - If inside a vehicle project workspace with prior reports, compare current revision trims against the previous revision to confirm convergence toward **±2%**.

### Step 5: Live HP Tuners VCM Editor Automation (`scripts/vcm_editor.ps1` — Preferred for Local `.hpt` Edits)
When tuning a local `.hpt` file on Windows, prefer driving **HP Tuners VCM Editor** directly with the bundled DPI-aware UI Automation script (`scripts/vcm_editor.ps1`) to eliminate human copy/paste errors, shifted columns, or missed tabs while keeping the **`HP TUNERS CHANGE SOURCE`** Google Sheet and Drive backups synchronized:

1. **Launch VCM Editor as a persistent background daemon (`IsDaemon: true`):**
   Because normal command shells terminate child GUI processes on exit, always start VCM Editor with `Start-Process ... -Wait` in a daemon `run_command` call:
   ```powershell
   # Stable 5.2 (or pass -Beta to vcm_editor.ps1 when VCM Suite Beta 5.3.x is also open)
   Start-Process -FilePath 'C:\Program Files\HP Tuners\VCM Suite\VCM Editor.exe' -ArgumentList '"C:\path\to\Current_Tune.hpt"' -Wait
   # Or Beta 5.3.x (includes fixed E38 EOIT scaling):
   Start-Process -FilePath 'C:\Program Files\HP Tuners\VCM Suite (Beta)\VCM Editor.exe' -ArgumentList '"C:\path\to\Current_Tune.hpt"' -Wait
   ```
   Wait until `-Action status` confirms the target `.hpt` filename is loaded in `windowTitle`.

2. **Navigate, Read BEFORE, Apply Edit, Verify AFTER (`vcm_editor.ps1`):**
   ```powershell
   $vcm = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\vcm_editor.ps1"

   # Inspect status / open tables
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action status

   # Navigate to a table (omit -Parameter to discover all tabs/labels in the current tab)
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action nav -Category Engine -Tab Airflow -SubTab General -Parameter "Airflow vs. Frequency"

   # Read live BEFORE values directly from FlexGrid (also great for auto-populating Change Source sheets!)
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action read-table -TableMatch "Airflow vs. Frequency" -OutTsv "<scratch>\maf_before.tsv"

   # Apply a full 1D/2D matrix TSV (checks exact row x col dimensions and verifies every cell after paste!)
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action set-table -TableMatch "Airflow vs. Frequency" -TsvPath "<scratch>\maf_after.tsv"

   # Or apply a uniform scalar value (set / add / mult) with full readback verification
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action set-table -TableMatch "12080" -Mode set -Value 1000

   # Apply a multi-table JSON batch manifest (BEFORE read -> verified edits -> Diff Markdown -> safety-gated Save As in ONE fast pass!)
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action apply-batch -ManifestPath "<scratch>\edit_plan.json" -DiffOutPath "<scratch>\diff.md"

   # Deterministic paste-ready MAF table updater (damping + deadband + clamp + strict monotonicity)
   $mafCalc = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\calc_maf_update.ps1"
   powershell -NoProfile -ExecutionPolicy Bypass -File $mafCalc -BeforeTsv "<scratch>\maf_before.tsv" -LogPath "C:\path\to\Drive.hpl" -PostCatOffset 0.030 -Damping 0.65 -OutTsv "<scratch>\maf_after.tsv" -CopyToClipboard

   # Close open table windows between multi-table edits
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action close-tables
   ```

3. **Safety-Gated `Save As` (NEVER Overwrite Original `.hpt`):**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action save-as -OutPath "C:\path\to\TUNES\Car_AG_V13.hpt"
   ```
   - `save-as` refuses to overwrite existing `.hpt` files unless `-AllowOverwrite` is explicitly passed, automatically falls back from active-desktop menu clicks to **locked-desktop pure-Win32 (`UIA Expand` + non-blocking background runspace `Invoke` + `WM_SETTEXT`/`EN_CHANGE` + `BM_CLICK`)**, and always enforces a hard `Edit(1001)` `WM_GETTEXT` readback gate before committing Save.

4. **Mandatory Live-Edit Safety Guardrails:**
   - **Never auto-flash an ECM:** `vcm_editor.ps1` intentionally has no Flash/Write action. Always leave flashing to the user after they review VCM Editor's **Compare → View Comparison Log** against the previous `.hpt`.
   - **Always verify units & cell readback:** Confirm `units` from `read-table` (`lb/hr`, `rpm`, `EQ Ratio`, `°`, `kPa`, `V`) and confirm `verified: true, mismatchCount: 0` from `set-table` before saving.
   - **Keep `HP TUNERS CHANGE SOURCE` & backups synced:** Whenever applying live `.hpt` changes, also record the BEFORE/AFTER tables and revision summary in the vehicle's **`HP TUNERS CHANGE SOURCE`** Google Sheet (if one exists) and back up the new `.hpt` to Drive if requested.
   - **Special modal calculators:** Avoid unattended automation of multi-step modal calculators (e.g., Virtual VE Coefficient Generation, OS Patches / Segment Swaps) — walk through those interactively or verify visually.
   - **Hands-off notice:** Remind the user not to click in other windows during the brief (~5–20s) desktop automation pass.

### Step 6: Live HP Tuners VCM Scanner Automation (`scripts/vcm_scanner.ps1`)
Automate read-only **VCM Scanner** workflows (Stable `5.2` or Beta `5.3.x`) using `scripts/vcm_scanner.ps1` with DPI-aware pure-Win32 fast-path execution and `Edit(1001)`/`Edit(1148)` filename readback gates:

```powershell
$scan = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\vcm_scanner.ps1"

# Check live status (PID, Stable/Beta edition, VIN, Connected/Offline)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action status

# FAST XML-FIRST LAYOUT MERGE (zero mouse clicks! Combines Gauges/Chart Layout + Graphs XML into one master file)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action merge-layout `
  -BaseLayoutPath "C:\path\to\Dashboard.Layout.xml" `
  -GraphsPath "C:\path\to\Graphs.Graphs.xml" `
  -OutPath "C:\path\to\Master.Layout.xml"

# Load Channels & Master Layout into live VCM Scanner (~1s each)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action load-channels -ChannelsPath "C:\path\to\Car.Channels.xml"
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action load-layout -LayoutPath "C:\path\to\Master.Layout.xml"

# One-shot chained macro: Connect -> Repoll Supported Parameters -> Start Scanning
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action connect-and-log

# Live pre-drive Channels audit (flags any Unsupported or blank channels before driving!)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action verify-channels

# One-shot post-drive macro: Stop Scanning -> Save Log As (never overwrites) -> Run parse_hpl.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action stop-save-analyze `
  -OutPath "C:\path\to\Logs\Drive_SpotCheck.hpl" -MafStep 150 -PostCatOffset 0.030
```
- **Hard Safety Boundary:** `vcm_scanner.ps1` is strictly read-only — it intentionally provides NO `Controls & Special Functions`, NO DTC clearing, and NO ECU flashing.

### Step 7: Telemetry-Derived Dyno Estimation & Visual Charts (`scripts/dyno_estimate.ps1`)
Compute physics-based **Uncorrected Crank** and **SAE J1349 Corrected Crank** HP & Torque curves (obeying `TQ = HP × 5252 / RPM`, cross-checking `MAF g/s` and `Cylinder Airmass × RPM / 15`, and computing SAE J1349 correction from logged WOT `IAT` and Baro/MAP) — with optional headless Edge/Chrome PNG rendering (`desktop` 4K 16:9, `mobile` 9:16 iPhone/Pixel, or `fb-cover` 1640×922 mobile-first Facebook Cover):

```powershell
$dyno = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\dyno_estimate.ps1"

# Console HP/TQ table + SAE J1349 calculation directly from any .hpl log
powershell -NoProfile -ExecutionPolicy Bypass -File $dyno -Path "C:\path\to\Drive.hpl" -DrivetrainLoss 0.14

# Render a visual dyno chart PNG (desktop | mobile | fb-cover)
powershell -NoProfile -ExecutionPolicy Bypass -File $dyno -Path "C:\path\to\Drive.hpl" `
  -RenderFormat mobile -OutPng "C:\path\to\dyno_mobile.png" `
  -CarImagePath "C:\path\to\car.jpg" -VehicleTitle "2014 Camaro Z/28 · 7.0L LS7" `
  -Badge "Z/28 #00077" -StockHp 505 -Mods @("1-7/8 Headers + Hi-Flow Cats","Ported Intake/TB","FIC 850cc","E70 Flex Fuel")
```
