---
description: Guardrails and workflow standards for HP Tuners live VCM Editor automation, E38/P01 tuning hygiene, and unified vehicle Drive workspaces.
---

# HP Tuners Local & Sidequests Tuning Rules

## 1. Prefer Live VCM Editor & VCM Scanner Automation on Windows
- When modifying a local HP Tuners `.hpt` file on Windows, prefer driving **HP Tuners VCM Editor** directly via `skills/hptuners-maf-tuning/scripts/vcm_editor.ps1` (supports both Stable `5.2` and Beta `5.3.x`) instead of asking the user to manually navigate tabs, change dropdowns, or paste tables.
- When managing **HP Tuners VCM Scanner** (Stable `5.2` or Beta `5.3.x`), prefer `skills/hptuners-maf-tuning/scripts/vcm_scanner.ps1` — edit/merge `.Layout.xml` and `.Channels.xml` directly on disk first (`-Action merge-layout`), then load in one fast pure-Win32 pass, and chain multi-step logging flows (`connect-and-log`, `stop-save-analyze`) to avoid slow round-trips.
- Always launch `VCM Editor.exe` using `Start-Process ... -Wait` in a daemon `run_command` (`IsDaemon: true`) so the window stays alive across tool calls, and remind the user to keep hands off mouse/keyboard during the brief (~5–20 s) edit pass.
- **Keep `HP TUNERS CHANGE SOURCE` Synced:** Whenever applying live `.hpt` edits, also update the vehicle's **`HP TUNERS CHANGE SOURCE`** Google Sheet (BEFORE/AFTER tables + Revision/DTC log) and back up the saved `.hpt` when appropriate.

## 2. Hard Calibration Safety Guardrails
- **NEVER Auto-Flash an ECM:** Never invoke `Flash → Write Calibration` or automate ECU flashing, and never invoke VCM Scanner `Controls & Special Functions` or DTC clears automatically. Always instruct the user to review VCM Editor's **Compare → View Comparison Log** against the prior `.hpt` and flash the vehicle themselves.
- **NEVER Overwrite an Original `.hpt` or Existing `.hpl`:** Never use `Ctrl+S` on a baseline tune. Always use `vcm_editor.ps1 -Action save-as` (includes automatic locked-desktop pure-Win32 fallback) and `vcm_scanner.ps1 -Action save-log` to new versioned filenames (both enforce an `Edit(1001)` filename readback gate and refuse to overwrite existing files).
- **Mandatory Readback Verification:** Always check table `units` via `-Action read-table` before editing and confirm `verified: true, mismatchCount: 0` from `-Action set-table` before saving.
- **No Unattended Modal Calculators:** Do not blindly automate multi-step modal calculators (e.g., Virtual VE Coefficient Generation, OS Segment Swaps) without interactive confirmation.

## 3. E38 Calibration & Scanner Config Hygiene
- **Pre-E85 & 93-Octane Track Audit:** Before E50–E85 pulls on any GM E38/E67 Flex Fuel build, audit `[ECM] 12300 - Stoich AFR` (use density-weighted curve, never skew gas MAF for an ethanol offset), `Spark Advance Flex Fuel` (zero light-load stoich cells `0.08–0.72 g/cyl`), `COT`, `PE Delay`, and FSCM tables (`[FSCM] 6991`, `6994`, `6998`, `[ECM] 18102`). Before 93-octane track sessions, also audit `[ECM] 12400 - PE EQ Ratio (Gas)` (eliminate factory `1.156` / `0.865 λ` high-RPM taper → `1.19–1.20`) and midrange `2,800–4,400 RPM` corner-exit spark pockets (`[ECM] 12600`).
- **E38 Standalone Swap Hygiene (No BCM / C5 FPR):** Isolate high-RPM voltage dropouts (`<12.2V`) via `Voltage Control = Not Fitted` and RPM-vs-PE analysis (ruling out ECM RVC vs. mismatched 4-pin alternator / belt slip). Compensate dead-headed C5 FPR idle over-pressure via `[ECM] 33392` rather than distorting MAF, and check fan-on idle IAT heat-soak (`≥60°C`) & trim shifts before dialing idle MAF.
- **Post-Cat Wideband Awareness:** Always check the vehicle's wideband sensor mounting location before chasing mild (`+1.5% to +3.5%`) WOT lean errors — a wideband mounted **post-high-flow catalytic converter** typically reads **`0.015–0.035 λ` leaner** under WOT while reading near `1.00 λ` at stoich cruise. Use `parse_hpl.ps1 -PostCatOffset <lambda>` when applicable.
- **2010 E38 (`OS 12635863`) Scanner Channels:** Keep channel lists lean (`<= 30` channels), never include 2014-only broken PIDs (`2522` Flex Spark, `6100`/`6102` GM O2), use SAE `O2 B1/B2 (20/24)`, and instruct users to run **Vehicle → Repoll Supported Parameters** on first connect.

## 4. Unified Vehicle Folder & Outbound Communication Safety
- Use the unified folder layout for all vehicles (`Z28AG` and every `SIDEQUESTS` car): `LOGS/`, `TUNES/`, `ARTIFACTS/`, `HP TUNER CONFIGS/`, root `README.md`, and root **`HP TUNERS CHANGE SOURCE`** (`HP TUNERS CHANGE SOURCE - <FirstName>` for Sidequests).
- **Human-in-the-Loop Execution (Agent Handles Put / Get / Share / Send):** The user is the human-in-the-loop approver—never tell the user to manually click Share in Google Drive or Send in Gmail. Handle all Drive uploads, pulls, folder/sheet sharing, and outbound emails directly via CLI. For every outbound third-party email, **stage the Gmail draft AND show the full email (`To`, `Subject`, `Body`) plus any pending Drive share target in chat for user review**—once the user approves, execute `gdrive mutate share` (if needed) and `gmail mutate send-draft` directly.
- **Customer Education, Enablement & Milestone Graphics (`hptuners-customer-experience`):**
  - Always explain *what* the `.hpl` log proved, *why* it happened physically or in calibration, *what* changed, and *how* the customer verifies it via VCM Editor **Compare → View Comparison Log** before flashing.
  - **Email #2 Visual Trigger:** On the second customer email (first baseline audit / V1 pass), include an example progress graphic and ask the customer for a clean side-profile or 3/4 photo of their vehicle to use as their custom graphic background.
  - **Per-Update & WOT Social Graphics:** Deliver an updated progress graphic with every tune revision, and once clean WOT pulls are logged, generate both a streamlined Desktop (`1920×1080`) and Mobile FB/IG Story (`1080×1920`) estimated dyno sheet (`render_customer_dyno.ps1`) showing peak HP & TQ from real log data so the customer can share it on social media.
