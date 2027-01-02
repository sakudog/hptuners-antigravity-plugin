---
name: hptuners-customer-experience
description: >-
  Customer education, enablement, email lifecycle cadence, and custom vehicle
  progress + shareable social WOT estimated dyno graphics for HP Tuners
  (E38/E67/P01/P59) builds. Use whenever composing customer tuning emails,
  onboarding a build, delivering revision updates, or rendering per-update
  progress graphics and social-ready estimated dyno sheets (1920x1080 desktop
  & 1080x1920 mobile FB/IG Story).
---

# HP Tuners — Customer Education, Enablement & Visuals Skill

Great remote tuning is **not** sending mystery `.hpt` files back and forth — it is **education, transparency, and owner enablement**, paired with custom visual milestones over the owner's own car/truck that prove every fix in real data and give them shareable social-ready graphics once WOT is dialed in.

## 1. Core Customer Communication Principles
1. **Educate, Don't Black-Box:** Every customer email must clearly explain:
   - **What the `.hpl` datalog proved** (exact numbers: STFT/LTFT %, B1–B2 bank balance, WOT wideband Lambda vs. EQ Ratio, FPCM Desired vs. Actual FRP, Knock Retard / KLF, IDC %, IAT heat-soak, charging voltage vs. RPM/PE).
   - **Why it happened physically or in calibration** (e.g., dead-headed C5 FPR idle pressure spike vs. high-flow load recovery, high-RPM alternator/belt dropout vs. ECM RVC, fan-wash IAT heat-soak, density-weighted E85 Stoich AFR vs. gas MAF integrity, or post-cat wideband lean bias).
   - **What exact tables changed** in the new `.hpt` revision (backed by BEFORE/AFTER tables in **`HP TUNERS CHANGE SOURCE`**).
   - **How to verify & test safely:** Always instruct the customer to inspect changes via **VCM Editor → Compare → View Comparison Log** before flashing, provide their lean `.Channels.xml` / `.Layout.xml` with a reminder to run **Vehicle → Repoll Supported Parameters** when needed, and give a short, focused test-log recipe (one subsystem at a time).
2. **Empower Direct Access:** Include direct links to their private Google Drive subfolders (`TUNES/`, `ARTIFACTS/`, `HP TUNER CONFIGS/`) and their **`HP TUNERS CHANGE SOURCE`** sheet.
3. **Human-in-the-Loop Outbound Discipline & Privacy:**
   - Stage every outbound customer email as a draft and show the full `To`, `Subject`, `Body`, attachments, and any pending Drive share target in chat for explicit approval before sending.
   - Keep all customer Drive folders **Restricted** (never `anyoneWithLink`).

---

## 2. Email Lifecycle & Mandatory Visual Triggers

### Email #1 — Onboarding & Baseline Intake
- Warm welcome + build intake (`VEHICLE_PROFILE.md`: Engine/Cam/Heads, Fuel System/Injectors/FPCM/FPR, Wideband location pre- vs. post-cat, Flex Fuel status, Trans/Gear, Cooling Fans).
- Share their private Drive workspace (`LOGS/`, `TUNES/`, `ARTIFACTS/`, `HP TUNER CONFIGS/`) and request their baseline `.hpt`, scanner configs, and clean baseline `.hpl` log.

### Email #2 — MANDATORY GRAPHIC EXAMPLE & VEHICLE PHOTO TRIGGER
- **Trigger:** On the **second customer email** (first baseline `.hpl` audit / V1 calibration delivery):
  1. Attach or link the built-in zero-PII example graphics (`assets/example_dyno_desktop.png` and/or `assets/example_dyno_story.png` in this plugin root) showing how logged telemetry, fixes, and WOT dyno sheets look over a customer's build.
  2. **Explicitly ask the customer to reply with a clean side-profile or 3/4 photo of their vehicle** so you can use it as the custom background image for every update graphic and their upcoming WOT estimated dyno sheet!
- **Copy-Ready Callout Block for Email #2:**
  > **Custom Build Progress & Dyno Graphics:** I like to include a custom visual update with each tune revision — and once we start dialing in WOT pulls, a clean shareable estimated dyno sheet (desktop + mobile Story format) showing peak HP & TQ straight from your real `.hpl` log data. Here's an example of how they turn out! Reply with a clean side-profile or 3/4 photo of your car and I'll build your custom background starting with the next update.

### Every Subsequent Revision Email (V2, V3, V4... — Living Progress Graphic)
- Render and deliver an updated **`1920×1080` Progress Graphic** over the customer's vehicle photo on **every update**:
  - Header with build title, ECM/hardware subtitle, date stamp, and Antigravity/Gemini branding.
  - Real logged telemetry chart(s) or before/after metrics (LTFT convergence, voltage isolation, FPCM rail pressure recovery, knock elimination).
  - 3–4 concise status cards (`FIXED`, `PROVEN`, `MAPPED`, `NEXT UP`) so the owner sees momentum immediately.
- Save to local `ARTIFACTS/`, sync to Google Drive `ARTIFACTS/`, and link/attach in the email.

### WOT Dial-In Milestone — Shareable Estimated Dyno Sheets (Desktop + Mobile Story)
- **Trigger:** As soon as clean WOT pulls are verified (steady FPCM/fuel pressure, dialed PE Lambda, `0.00°` steady KR, healthy charging & oil pressure):
  1. Compute physics-grounded **Estimated Flywheel (Crank) HP & TQ** and **Estimated Rear-Wheel (RWHP / RWTQ)** from logged MAF airflow (`g/s` / `lb/min`), IPW fuel flow, and **SAE J1349** atmospheric correction (`Baro` + `IAT`), strictly enforcing `HP = TQ × RPM / 5252` at every RPM!
  2. Render **BOTH** streamlined, dyno-first graphics using `scripts/render_customer_dyno.ps1 -Format both` (or `dyno_estimate.ps1`):
     - **`1920×1080` Desktop Streamlined Dyno Sheet** (75%+ uncluttered HP/TQ/RPM chart, `5,252 RPM` crossover, max 3 peak badges, compact 2-line Engine/Drivetrain hardware strip).
     - **`1080×1920` Mobile Social Story Dyno Sheet (9:16)** built for Facebook & Instagram Stories with top & bottom **`~155 px`** UI safe zones so profile headers and reply bars never obscure any numbers.

```powershell
$renderer = "$env:USERPROFILE\.gemini\config\plugins\hptuners-tuning\skills\hptuners-customer-experience\scripts\render_customer_dyno.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File $renderer `
  -SpecJson "<scratch>\dyno_spec.json" `
  -Format both `
  -OutDir "<ProjectDir>\ARTIFACTS" `
  -OutBaseName "<Vehicle>_Estimated_Dyno_<MMDDYYYY>"
```

## 3. Mandatory Visual Quality Gate
Before uploading any graphic to Google Drive or attaching it to a customer email:
1. Open the rendered PNG with `read_file` (`MediaResolution: "high"`).
2. Confirm zero text overlap, zero clipped borders, clean contrast over the vehicle photo, and exact `5,252 RPM` HP/TQ crossover alignment.
3. Save to local `ARTIFACTS/` AND sync to Google Drive `ARTIFACTS/` so the customer always has full-resolution access.
