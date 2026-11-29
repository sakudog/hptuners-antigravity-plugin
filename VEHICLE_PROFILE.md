# Vehicle Configuration Profile Template (HP Tuners)

Copy and fill in the blank template below in your first Antigravity chat alongside your `.hpl` datalog (and optional Google Sheet link) so the agent configures bin spacing, wideband scaling, and safety checks for your exact setup.

---

## Blank Template (Copy & Paste Into Chat)

```markdown
Use the `hptuners-maf-tuning` skill to analyze my attached `.hpl` datalog.

**My Build Profile:**
- **Vehicle & Transmission:** [Year / Make / Model, Manual vs. Auto (6L80 / 4L60E / 4L80E / TR6060 / T56)]
- **Engine & ECM:** [Displacement, Engine Code (LS3 / LS7 / LSA / LQ9 / etc.), Compression Ratio, ECM (E38 / E67 / P01 / P59)]
- **Induction & Airflow Mods:** [NA vs. Supercharged/Turbo & target psi, CAI, Ported TB/Intake, Cam specs, Heads]
- **Exhaust & Wideband Placement:** [Stock manifolds vs. Long-Tube Headers, High-Flow/OEM Cats vs. Catless, Wideband brand/model (e.g., AEM 30-0334 CAN) & **Pre-Cat vs. Post-Cat** bung location]
- **Fuel System:** [Injectors (brand & cc/min @ 4 bar), Fuel Pump / FPCM vs. Return-style FPR, Flex Fuel sensor? (Y/N), Current fuel in tank (e.g., 93 pump / E10 / E50 / E85)]
- **Spark Plugs & Gap:** [Plug part # & gap, heat range]
- **Tuning Phase / Goal:** [e.g., Closed-loop MAF V1, Upper-end WOT MAF + Timing on 93, or Flex Fuel E85 validation]
```

---

## Example 1 — NA E38 LS7 / LS3 Street & Track Build
- **Vehicle & Transmission:** 2014 Camaro (TR6060 6-speed manual)
- **Engine & ECM:** 7.0L LS7 (11.0:1 NA), GM E38 ECM (single MAF table `0–15,000 Hz`, `150 Hz` steps, `lb/h`)
- **Induction & Airflow Mods:** Ported intake manifold & ported throttle body, factory cold-air intake
- **Exhaust & Wideband Placement:** 1-7/8" long-tube headers + high-flow cats; AEM X-Series OBD2 CAN (`30-0334`, native Lambda on `PID 36`), mounted **pre-cat**
- **Fuel System:** 850cc injectors, stock FPCM returnless fuel system, aftermarket Flex Fuel sensor, 93 octane (~E10–E15)
- **Spark Plugs & Gap:** Stock iridium (or NGK TR6IX @ `0.040"`)
- **Tuning Phase / Goal:** Dial closed-loop MAF within ±1.5%, then verify WOT fueling (`0.865 λ`), FPCM pressure, and `0.0°` KR High Octane spark on 93

---

## Example 2 — Gen III P01 (`0411`) Cammed / Boosted Truck
- **Vehicle & Transmission:** 2002 Silverado 1500 (4L80E, 3,200 stall converter)
- **Engine & ECM:** 6.0L LQ9 (10.1:1), GM P01 (`0411`) PCM (`125 Hz` MAF bins, `g/s`)
- **Induction & Airflow Mods:** 224/230 cam, 7875 turbo @ 8 psi, front-mount intercooler
- **Exhaust & Wideband Placement:** Catless 3" downpipe; wideband on external PRO Link / analog input (scaled in Lambda), mounted 18" post-turbo
- **Fuel System:** 80 lb/hr injectors, Walbro 450 pump, 1:1 manifold-referenced FPR @ 58 psi base, 93 octane
- **Spark Plugs & Gap:** NGK BR7EF @ `0.028"`
- **Tuning Phase / Goal:** Verify WOT fueling (`0.78–0.80 λ` under boost), IDC headroom (`< 80%`), IAT spark retard, and `0.0°` KR
