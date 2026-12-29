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
- **NEVER Overwrite an Original `.hpt` or Existing `.hpl`:** Never use `Ctrl+S` on a baseline tune. Always use `vcm_editor.ps1 -Action save-as` and `vcm_scanner.ps1 -Action save-log` to new versioned filenames (both enforce an `Edit(1001)` filename readback gate and refuse to overwrite existing files).
- **Mandatory Readback Verification:** Always check table `units` via `-Action read-table` before editing and confirm `verified: true, mismatchCount: 0` from `-Action set-table` before saving.
- **No Unattended Modal Calculators:** Do not blindly automate multi-step modal calculators (e.g., Virtual VE Coefficient Generation, OS Segment Swaps) without interactive confirmation.

## 3. E38 Calibration & Scanner Config Hygiene
- **Pre-E85 Audit:** Before E50–E85 pulls on any GM E38/E67 Flex Fuel build, audit `[ECM] 12300 - Stoich AFR`, `Spark Advance Flex Fuel` (zero light-load stoich cells `0.08–0.72 g/cyl`), `COT`, `PE Delay`, and FSCM pressure/injector tables (`[FSCM] 6991`, `6994`, `6998`, `[ECM] 18102`).
- **Post-Cat Wideband Awareness:** Always check the vehicle's wideband sensor mounting location before chasing mild (`+1.5% to +3.5%`) WOT lean errors — a wideband mounted **post-high-flow catalytic converter** typically reads **`0.015–0.035 λ` leaner** under WOT while reading near `1.00 λ` at stoich cruise. Use `parse_hpl.ps1 -PostCatOffset <lambda>` when applicable.
- **2010 E38 (`OS 12635863`) Scanner Channels:** Keep channel lists lean (`<= 30` channels), never include 2014-only broken PIDs (`2522` Flex Spark, `6100`/`6102` GM O2), use SAE `O2 B1/B2 (20/24)`, and instruct users to run **Vehicle → Repoll Supported Parameters** on first connect.

## 4. Unified Vehicle Folder & Outbound Communication Safety
- Use the unified folder layout for all vehicles (`Z28AG` and every `SIDEQUESTS` car): `LOGS/`, `TUNES/`, `ARTIFACTS/`, `HP TUNER CONFIGS/`, root `README.md`, and root **`HP TUNERS CHANGE SOURCE`** (`HP TUNERS CHANGE SOURCE - <FirstName>` for Sidequests).
- **Drafts Only for Third-Party Emails:** Always create Gmail drafts (`gmail mutate create-draft`) — never send emails to third parties (e.g., Sidequests owners) without explicit approval.
- **No Automatic Drive Sharing Changes:** Never alter Google Drive sharing permissions unless explicitly requested; remind the user to verify Editor access before sending setup emails.
