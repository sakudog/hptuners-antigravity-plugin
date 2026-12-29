# Quick Start Guide — HP Tuners Log Analyzer & MAF Tuner

This guide walks you step-by-step through installing the plugin, configuring your VCM Scanner channels, running either the Antigravity AI co-pilot or the standalone PowerShell binary `.hpl` decoder, and dialing in MAF, PE, and Spark safely one iteration at a time.

---

## 1. Install in Antigravity (Windows — No Python Required)

### Option A — Clone From GitHub (Recommended)
Open PowerShell and run:
```powershell
git clone https://github.com/sakudog/hptuners-antigravity-plugin.git "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning"
```
To pull updates later:
```powershell
git -C "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning" pull
```

### Option B — Download ZIP (No Git Needed)
1. Click **Code → Download ZIP** on [github.com/sakudog/hptuners-antigravity-plugin](https://github.com/sakudog/hptuners-antigravity-plugin).
2. Extract the contents directly into:
   ```text
   C:\Users\<YourUsername>\.gemini\config\plugins\hptuners-tuning\
   ```
3. **Verify the folder layout** (avoid double-nesting `hptuners-tuning\hptuners-tuning\`!):
   ```text
   C:\Users\<YourUsername>\.gemini\config\plugins\hptuners-tuning\
   ├── plugin.json          <-- MUST sit directly in this folder
   ├── README.md
   ├── QUICKSTART.md
   ├── VEHICLE_PROFILE.md
   ├── .gitignore
   ├── assets\logo.png
   └── skills\hptuners-maf-tuning\
       ├── SKILL.md
       └── scripts\
           ├── parse_hpl.ps1
           └── vcm_editor.ps1
   ```

### Enable Plugins in Antigravity
1. Open **Antigravity → Customizations / Plugins** and confirm **`hptuners-tuning`** is toggled **ON**.
2. *(Optional — Recommended)* Install the **Google Sheets** plugin from the Antigravity Marketplace if you want the agent to maintain versioned `V1 / V2 / V3` copy-paste MAF and Spark tables automatically.

---

## 2. How to Use the Tools Included

### Recommended Project Workspace Layout
Keep each vehicle's tuning files easy to inspect by organizing your build folder into three subfolders:
```text
<project-folder>\
├── LOGS\        <-- Drop VCM Scanner .hpl logs here (both saved & AutoSave .hpl files)
├── TUNES\       <-- Your .hpt tune backups and revision notes
└── ARTIFACTS\   <-- Generated MAF CSVs, analysis reports (.md), and exported log CSVs
```

### Tool 1: AI Tuning Co-Pilot (Antigravity Chat — Primary Workflow)
You do **not** have to export CSVs from VCM Scanner or run scripts manually:
1. Capture a clean datalog in **HP Tuners VCM Scanner** (`.hpl`).
   - *Accidentally unplugged the cable before saving?* Check `Documents\HP Tuners\VCM Scanner\Logs` (or `OneDrive\Documents\HP Tuners\VCM Scanner\Logs`) — `parse_hpl.ps1` natively recovers VCM Scanner's unsaved `SS` AutoSave `.hpl` files too!
2. Drag-and-drop your `.hpl` file into Antigravity chat (or point to it in `\LOGS`) along with your filled-in **[VEHICLE_PROFILE.md](./VEHICLE_PROFILE.md)**.
3. The agent will:
   - Decode the binary `.hpl` natively and verify byte-exact block integrity
   - Audit closed-loop STFT+LTFT trims, wideband Lambda error, FPCM fuel pressure, IDC %, knock retard, and `KLF`
   - Produce damped, strictly monotonic, paste-ready **VCM Editor** MAF and Spark table edits (and optionally append versioned `V1 / V2 / V3` blocks into your Google Sheet)

### Tool 2: Standalone PowerShell Binary `.hpl` Decoder (`parse_hpl.ps1`)
Run the native C#/PowerShell decoder directly from PowerShell anytime:

```powershell
# Decode a GM E38 / E67 log (150 Hz MAF bins)
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\parse_hpl.ps1" `
  -Path "C:\path\to\project\LOGS\street_log.hpl" -MafStep 150

# Decode a GM P01 / P59 Gen III log (125 Hz MAF bins) + export full time-aligned CSV
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\parse_hpl.ps1" `
  -Path "C:\path\to\project\LOGS\gen3_log.hpl" -MafStep 125 `
  -ExportCsv "C:\path\to\project\ARTIFACTS\gen3_log.csv"

# Override wideband channel or scaling mode (if logging gas-scale AFR instead of Lambda)
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\parse_hpl.ps1" `
  -Path "C:\path\to\project\LOGS\wot_log.hpl" -MafStep 150 `
  -WidebandCh 2 -WidebandMode lambda
```

**CLI Flags:**
| Flag | Default | Purpose |
| :--- | :--- | :--- |
| `-Path` | *(required)* | Path to binary `.hpl` log (supports both standard `HPT ` and VCM Scanner AutoSave `SS` logs) |
| `-MafStep` | `150` | MAF frequency bin step (`150` Hz for E38/E67, `125` Hz for P01/P59) |
| `-MinEct` | `75.0` | Minimum coolant temp (°C) for steady-state closed-loop MAF histogram |
| `-MaxDTps` | `3.0` | Max frame-to-frame TPS delta (`%`) to filter tip-in/tip-out transients |
| `-WidebandCh` | `-1` (auto) | Force a specific `ChIdx` for wideband O2 |
| `-WidebandMode` | `auto` | `auto`, `lambda`, `eq`, `afr1465`, or `afr1470` |
| `-CmdEqCh` | `-1` (auto) | Override auto-detected Commanded EQ Ratio / Lambda channel |
| `-EthanolCh` | `-1` (auto) | Override auto-detected Flex Fuel / Alcohol % channel |
| `-ExportCsv` | `""` | Write full time-aligned decoded channels to CSV for custom analysis/graphing |

### Tool 3: Live HP Tuners VCM Editor Automation (`vcm_editor.ps1`)
When editing local `.hpt` tunes on Windows, the plugin can drive **HP Tuners VCM Editor** directly via native, DPI-aware Windows UI Automation — eliminating shifted-column paste errors, missed tabs, or unit typos while verifying **every single cell** via live `FlexGrid` readback before saving to a new versioned `.hpt`:

```powershell
$vcm = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\vcm_editor.ps1"

# 1. Check currently open VCM Editor window & loaded .hpt
powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action status

# 2. Navigate Category -> Tab -> SubTab and open a table
powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action nav `
  -Category Engine -Tab Idle -SubTab RPM -Parameter Base

# 3. Read all axes & cell values directly from FlexGrid (exports JSON/TSV)
powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action read-table `
  -TableMatch 12080 -OutTsv "C:\path\to\idle_before.tsv"

# 4. Update all cells (scalar set/add/mult) OR paste a full 1D/2D matrix TSV with readback check
powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action set-table `
  -TableMatch 12080 -TsvPath "C:\path\to\idle_after.tsv"

# 5. Safety-gated File -> Save As to a brand-new .hpt (never overwrites original!)
powershell -NoProfile -ExecutionPolicy Bypass -File $vcm -Action save-as `
  -OutPath "C:\path\to\TUNES\MyCar_V13.hpt"
```

**`vcm_editor.ps1` Actions:**
| Action | Purpose |
| :--- | :--- |
| `status` | Returns running VCM Editor PID, loaded `.hpt` window title, active category, and open tables |
| `nav` | Navigates `-Category`, `-Tab`, `-SubTab`, and optionally opens `-Parameter` (with `-Group` disambiguation) or lists all visible parameters when `-Parameter` is omitted |
| `read-table` | Reads axes, units, and every data cell directly from an open `FlexGrid` table to JSON and/or `-OutTsv` |
| `set-table` | Applies either a scalar `-Value` (`-Mode set\|add\|mult`) or full 1D/2D `-TsvPath` paste with strict dimension validation and mandatory cell-by-cell readback check |
| `set-scalar` | Updates a single scalar `Edit` field paired with `-Parameter` and verifies readback |
| `save-as` | Opens `File → Save As` non-blockingly, pastes `-OutPath`, verifies `Edit(1001)` exact text before committing, and refuses to overwrite existing `.hpt` files unless `-AllowOverwrite` is passed |
| `close-tables` | Closes open `TableEditorForm` MDI child windows cleanly |

> **Hands-off & Human-in-the-Loop Rule:** Keep hands off the mouse/keyboard for the ~5–20 seconds while `vcm_editor.ps1` drives the desktop window. Pass `-Beta` when running **VCM Suite (Beta) 5.3.x** side-by-side with Stable `5.2`. `vcm_editor.ps1` intentionally has **no Flash / Write Calibration action** — always verify VCM Editor's **Compare** view and flash the vehicle yourself.

### Tool 4: Live HP Tuners VCM Scanner Automation (`vcm_scanner.ps1`)
Automates read-only **VCM Scanner** workflows (Stable `5.2` & Beta `5.3.x`) with fast XML-first layout merging and one-shot chained logging macros:

```powershell
$scan = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\vcm_scanner.ps1"

# Merge a Gauges/Chart Layout + Graphs XML directly on disk (<50ms, zero GUI clicking)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action merge-layout `
  -BaseLayoutPath "C:\path\to\Dashboard.Layout.xml" -GraphsPath "C:\path\to\Graphs.Graphs.xml" -OutPath "C:\path\to\Master.Layout.xml"

# Load Channels & Master Layout (~1s each with exact filename readback)
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action load-channels -ChannelsPath "C:\path\to\Car.Channels.xml"
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action load-layout   -LayoutPath   "C:\path\to\Master.Layout.xml"

# One-shot connect -> repoll supported parameters -> start scanning
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action connect-and-log

# One-shot stop scanning -> Save Log As (never overwrites) -> run parse_hpl.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File $scan -Action stop-save-analyze `
  -OutPath "C:\path\to\Logs\Drive_SpotCheck.hpl" -MafStep 150 -PostCatOffset 0.030
```

### Tool 5: Telemetry-Derived Dyno Estimator & Visual Charts (`dyno_estimate.ps1`)
Estimates **Uncorrected Crank** and **SAE J1349 Corrected Crank** HP & Torque curves (obeying `TQ = HP × 5252 / RPM`) straight from any `.hpl` log — with optional headless Edge/Chrome PNG rendering (`desktop` 4K, `mobile` 9:16 iPhone/Pixel, or `fb-cover` 1640×922):

```powershell
$dyno = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-maf-tuning\scripts\dyno_estimate.ps1"

# Print RPM-binned Crank & SAE HP/Torque table from any .hpl log
powershell -NoProfile -ExecutionPolicy Bypass -File $dyno -Path "C:\path\to\Drive.hpl" -DrivetrainLoss 0.14

# Render a visual dyno sheet PNG (desktop | mobile | fb-cover)
powershell -NoProfile -ExecutionPolicy Bypass -File $dyno -Path "C:\path\to\Drive.hpl" `
  -RenderFormat mobile -OutPng "C:\path\to\dyno_mobile.png" -CarImagePath "C:\path\to\car.jpg" `
  -VehicleTitle "My Build · 7.0L LS7" -Badge "LS7" -StockHp 505 -Mods @("1-7/8 Headers + Hi-Flow Cats","Ported Intake/TB","E85 Flex Fuel")
```

---

## 3. Recommended VCM Scanner Channel List (E38 / LS3 / LS7 / LSA)
Keep your channel count lean (~20 Hz effective polling) and include:
- **Core Engine & Load:** Engine RPM (`12`), Vehicle Speed (`13`), MAP (`11`), Dynamic Cylinder Airmass (`2321`), MAF Frequency (`2301`), MAF Airflow (`16`), ECT (`2124`), IAT (`2127`), Pedal (`2114`), ETC TPS (`2111`), Oil Pressure (`2120`), Battery Voltage (`2100`)
- **Fueling & Wideband:** Commanded Lambda/EQ (`68`), Commanded AFR Hi-Res (`6001`), Wideband Lambda (e.g., AEM OBD2 CAN `36`), STFT B1/B2 (`6`/`8`), LTFT B1/B2 (`7`/`9`), O2 B1S1/B2S1 (`6100`/`6102`), Injector Pulse Width B1/B2 (`6200`/`6201`), Alcohol % (`6020`)
- **FPCM (If Equipped):** Fuel Rail Pressure (`10`), Desired Fuel Pressure (`6510`), Fuel Pressure Requested (`6511`), Fuel Pump Commanded DC (`6506`)
- **Spark & Knock:** Timing Advance (`14`), Base Spark Advance (`2510`), Knock Retard (`2630`), Knock Learn Factor (`2610`), Burst Knock Retard (`2641`), IAT Spark (`2513`), Flex Fuel Spark (`2522`), Torque Mgmt Spark Retard (`2517`)

---

## 4. Recommended 5-Step Tuning Order
1. **Verify Channels, Pre-E85 Tables & Baseline Health:** Confirm wideband reads native Lambda ($\lambda$), ethanol % is stable, Bank 1 vs. Bank 2 trims match (no header leak), and fuel/oil pressure are healthy. On **E38 Flex Fuel** builds, also inspect **`[ECM] 12300 - Stoich AFR`** (`0–100%` Alcohol) and **`Spark Advance Flex Fuel`** *before* driving on E50–E85 (see safety notes below).
2. **Closed-Loop MAF (`Idle → Cruise`, STFT + LTFT):** Drive 15–20 minutes warmed up (`ECT >= 75°C`) across steady throttle/gears. Apply damped `50–75%` corrections until mean total trim converges inside **±1–2%**.
3. **WOT / Upper MAF (`PE Active`, Wideband λ):** Verify `COT` is disabled (or accounted for) and `PE Delay = 0.0 s`. Make clean 3rd/4th-gear sweeps on a **≥ 1/2 tank** of fuel. Check FPCM pressure and IDC first, then dial upper MAF Hz cells so measured λ tracks commanded λ cleanly.
4. **WOT Spark (`Timing High Octane`):** Only tune spark *after* WOT fueling is dialed and safe. Aim for **`0.0°` KR** and **`KLF = 0.00`** on your everyday pump octane (e.g., 93) across sustained high-gear pulls.
5. **Flex Fuel Validation (`E50–E85`) & Part-Throttle Polish:** Before doing WOT pulls on high ethanol, verify **`[ECM] 12300 - Stoich AFR`** (if E50–E85 shifts uniformly `+2.5–3.5%` lean across all Hz bins while gas MAF is `0%`, fix it in `Stoich AFR` `E25–E100` — never corrupt your gas MAF!) and zero out light/mid-load stoich (`0.08–0.72 g/cyl`) in **`Spark Advance Flex Fuel`** so Ethanol only adds timing under high load (`0.84+ g/cyl`).

---

## 5. Golden Safety Rules
- **Always review changes in VCM Editor Compare view** before flashing — whether you pasted from clipboard or used live **`vcm_editor.ps1`** automation. Never overwrite your previous `.hpt` (always Save As a new versioned filename), and never auto-flash an ECM.
- **Check E38 `Stoich AFR` & `Spark Advance Flex Fuel` BEFORE E50–E85 pulls:** Factory linear `Stoich AFR` (`14.68 → 8.98`) commonly runs `+2.5–3.5%` lean on E50–E85 due to ethanol density vs. volume-% math and pump blend variance, and factory `+2°` light-load Flex Spark causes part-throttle KR past MBT.
- **Never tune E85 timing "until it knocks" on the street:** High-octane ethanol stops knocking well past MBT — stop conservatively near known platform MBT without a dyno.
- **Never do WOT pulls on `< 1/4` tank** — fuel slosh under hard acceleration can cause sudden fuel-pressure drops and lean spikes.
- **Post-Cat Wideband Warning:** A wideband mounted *behind* a catalytic converter typically reads `~0.015–0.030 λ` (`~0.20–0.45` gas AFR) **leaner** than true pre-cat combustion at WOT. Do not chase aggressive lean targets until the wideband bung is pre-cat.
- **E38 Positive LTFT Carry-Over:** On GM E38 ECMs, positive LTFTs carry into WOT (adding fuel), while negative LTFTs clamp to `0%`. Always get closed-loop MAF close to `0%` before finalizing WOT MAF.
- **Never disable Knock Sensors or IAT Spark** — keep them active as your safety net.
- **Keep `.gitignore` intact** if you fork this repo — never commit personal `.hpl` datalogs or `.hpt` tune files to a public repository.
