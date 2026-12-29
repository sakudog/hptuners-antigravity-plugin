<#
.SYNOPSIS
  Telemetry-derived Crank & SAE J1349 HP/Torque estimator and optional visual dyno sheet
  renderer for HP Tuners .hpl datalogs (or exported CSVs). Zero Python dependencies.

.DESCRIPTION
  Computes RPM-binned WOT airflow (MAF g/s & Cylinder Airmass cross-check), SAE J1349 ambient
  air-density correction factor from logged IAT & Baro/MAP, Uncorrected & SAE Crank HP/TQ
  (obeying TQ = HP * 5252 / RPM), and estimated WHP/WTQ.

  Optionally renders a crisp PNG dyno sheet via headless Edge/Chrome in:
    - desktop  (3840x2160 4K 16:9)
    - mobile   (2160x3840 Retina 9:16 for iPhone / Pixel)
    - fb-cover (1640x922 16:9 mobile-first Facebook Cover with bottom-left avatar safe zone)
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Path,

    [double]$MinTps = 90.0,
    [double]$MinMap = 90.0,
    [int]$MinRpm = 3000,
    [double]$DrivetrainLoss = 0.14,
    [double]$HpPerGramSec = 0.0,   # 0 = auto from ethanol % (1.275 gas -> 1.305 E70-E85)
    [double]$BaroKpa = 0.0,        # 0 = auto from peak MAP
    [double]$PostCatOffset = 0.0,

    [ValidateSet('none', 'desktop', 'mobile', 'fb-cover')]
    [string]$RenderFormat = 'none',
    [string]$OutPng = '',
    [string]$CarImagePath = '',
    [string]$VehicleTitle = 'HP Tuners Vehicle · Estimated Flywheel Dyno',
    [string]$Badge = 'HP TUNERS',
    [string]$CalibrationLabel = 'ANTIGRAVITY TUNING CO-PILOT',
    [int]$StockHp = 0,
    [string[]]$Mods = @()
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Input file not found: $Path"
}

$csvPath = $Path
$tempCsv = ''
if ($Path -match '\.hpl$') {
    $parser = Join-Path $PSScriptRoot "parse_hpl.ps1"
    $tempCsv = Join-Path $env:TEMP ("hpt_dyno_" + [Guid]::NewGuid().ToString("N") + ".csv")
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $parser -Path $Path -ExportCsv $tempCsv
    $csvPath = $tempCsv
}

try {
    $rows = Import-Csv -LiteralPath $csvPath
    if ($rows.Count -eq 0) { throw "No rows decoded from $Path" }

    $cols = $rows[0].PSObject.Properties.Name
    function Pick-Col([string]$pat) {
        $cols | Where-Object { $_ -match $pat } | Select-Object -First 1
    }

    $cRpm  = Pick-Col "Engine_RPM"
    $cMaf  = Pick-Col "MAF_Airflow"
    $cCyl  = Pick-Col "Cylinder_Airmass"
    $cMap  = Pick-Col "^MAP_|MAP_ch"
    $cTps  = Pick-Col "Throttle_Position|ETC_Throttle"
    $cIat  = Pick-Col "^IAT_|IAT_\("
    $cEth  = Pick-Col "Alcohol|Ethanol"
    $cSpk  = Pick-Col "Timing_Advance"
    $cKr   = Pick-Col "^Knock_Retard_"
    $cFrp  = Pick-Col "Fuel_Rail_Pressure"
    $cFpDc = Pick-Col "Fuel_Pump_Commanded_DC"
    $cIpw  = Pick-Col "Injector_Pulse_Width_B1"
    $cWb   = Pick-Col "Wideband|WB"
    $cCmdL = Pick-Col "Commanded_Lambda"

    if (-not $cRpm -or -not $cMaf) {
        throw "Required columns (RPM, MAF_Airflow) not found in log."
    }

    # Ambient / ethanol context
    $ethAvg = 0.0
    if ($cEth) {
        $ethVals = $rows | Where-Object { [double]$_.$cRpm -gt 500 } | ForEach-Object { [double]$_.$cEth }
        if ($ethVals.Count -gt 0) { $ethAvg = ($ethVals | Measure-Object -Average).Average }
    }

    $effHpPerGs = if ($HpPerGramSec -gt 0) {
        $HpPerGramSec
    } else {
        # Linearly blend 1.275 (E0-E10) -> 1.305 (E70-E85) for ethanol combustion efficiency & cooling
        1.275 + 0.030 * [Math]::Min(1.0, [Math]::Max(0.0, ($ethAvg - 10.0) / 65.0))
    }

    $wot = @($rows | Where-Object {
        $rpm = [double]$_.$cRpm
        $tpsOk = if ($cTps) { [double]$_.$cTps -ge $MinTps } else { $true }
        $mapOk = if ($cMap) { [double]$_.$cMap -ge $MinMap } else { $true }
        $rpm -ge $MinRpm -and $tpsOk -and $mapOk
    })
    if ($wot.Count -lt 5) {
        throw "Fewer than 5 qualifying WOT frames found (MinTps=$MinTps, MinMap=$MinMap, MinRpm=$MinRpm)."
    }

    $baro = if ($BaroKpa -gt 0) {
        $BaroKpa
    } elseif ($cMap) {
        ($rows | ForEach-Object { [double]$_.$cMap } | Measure-Object -Maximum).Maximum
    } else {
        101.3
    }
    $iatC = if ($cIat) {
        ($wot | ForEach-Object { [double]$_.$cIat } | Measure-Object -Average).Average
    } else {
        25.0
    }
    $iatF = $iatC * 9.0 / 5.0 + 32.0

    # SAE J1349 correction factor (dry air approximation, ~1 kPa vapor pressure)
    $pDry = [Math]::Max(80.0, $baro - 1.0)
    $saeCf = 1.180 * ((99.0 / $pDry) * [Math]::Sqrt(($iatC + 273.15) / 298.15)) - 0.180

    # Group into 250 RPM bins
    $curve = @()
    $bins = $wot | Group-Object { [int]([Math]::Floor([double]$_.$cRpm / 250.0) * 250) } | Sort-Object { [int]$_.Name }
    foreach ($b in $bins) {
        $rpmAvg = ($b.Group | ForEach-Object { [double]$_.$cRpm } | Measure-Object -Average).Average
        $mafAvg = ($b.Group | ForEach-Object { [double]$_.$cMaf } | Measure-Object -Average).Average
        $airGs  = $mafAvg
        if ($cCyl) {
            $cylAvg = ($b.Group | ForEach-Object { [double]$_.$cCyl } | Measure-Object -Average).Average
            $calcGs = $cylAvg * $rpmAvg / 15.0
            if ($calcGs -gt 20 -and [Math]::Abs($calcGs - $mafAvg) / [Math]::Max(1.0, $mafAvg) -lt 0.12) {
                $airGs = ($mafAvg + $calcGs) / 2.0
            }
        }
        $hpUnc = $airGs * $effHpPerGs
        $tqUnc = $hpUnc * 5252.0 / $rpmAvg
        $hpSae = $hpUnc * $saeCf
        $tqSae = $tqUnc * $saeCf
        $spkAvg = if ($cSpk) { ($b.Group | ForEach-Object { [double]$_.$cSpk } | Measure-Object -Average).Average } else { 0.0 }
        $krMax  = if ($cKr)  { ($b.Group | ForEach-Object { [double]$_.$cKr  } | Measure-Object -Maximum).Maximum } else { 0.0 }
        $frpAvg = if ($cFrp) { ($b.Group | ForEach-Object { [double]$_.$cFrp } | Measure-Object -Average).Average } else { 0.0 }
        $idcAvg = if ($cIpw) { ($b.Group | ForEach-Object { ([double]$_.$cIpw * [double]$_.$cRpm) / 1200.0 } | Measure-Object -Average).Average } else { 0.0 }

        $curve += [PSCustomObject]@{
            RpmBin  = [int]$b.Name
            RpmAvg  = [Math]::Round($rpmAvg, 0)
            Hits    = $b.Count
            AirGs   = [Math]::Round($airGs, 1)
            HpUnc   = [Math]::Round($hpUnc, 1)
            TqUnc   = [Math]::Round($tqUnc, 1)
            HpSae   = [Math]::Round($hpSae, 1)
            TqSae   = [Math]::Round($tqSae, 1)
            Spark   = [Math]::Round($spkAvg, 1)
            KrMax   = [Math]::Round($krMax, 2)
            FrpKpa  = [Math]::Round($frpAvg, 1)
            IdcPct  = [Math]::Round($idcAvg, 1)
        }
    }

    $pkHp = $curve | Sort-Object HpUnc -Descending | Select-Object -First 1
    $pkTq = $curve | Sort-Object TqUnc -Descending | Select-Object -First 1
    $whpUnc = [Math]::Round($pkHp.HpUnc * (1.0 - $DrivetrainLoss), 0)
    $whpSae = [Math]::Round($pkHp.HpSae * (1.0 - $DrivetrainLoss), 0)

    Write-Output "=== TELEMETRY DYNO ESTIMATE ==="
    Write-Output ("Source: {0} ({1} WOT frames)" -f (Split-Path -Leaf $Path), $wot.Count)
    Write-Output ("Conditions: IAT={0:F1}F ({1:F1}C) | Baro={2:F1} kPa | Ethanol={3:F1}% | Eff={4:F3} hp/(g/s) | SAE CF={5:F3}" -f $iatF, $iatC, $baro, $ethAvg, $effHpPerGs, $saeCf)
    Write-Output ("Peak Uncorrected Crank: {0:F0} HP @ {1} RPM | {2:F0} lb-ft @ {3} RPM (Est. ~{4} WHP)" -f $pkHp.HpUnc, $pkHp.RpmAvg, $pkTq.TqUnc, $pkTq.RpmAvg, $whpUnc)
    Write-Output ("Peak SAE J1349 Crank:   {0:F0} HP @ {1} RPM | {2:F0} lb-ft @ {3} RPM (Est. ~{4} rwhp)" -f $pkHp.HpSae, $pkHp.RpmAvg, $pkTq.TqSae, $pkTq.RpmAvg, $whpSae)
    Write-Output ""
    Write-Output "RPM   | Hits | Air_g/s | Unc_HP | Unc_TQ | SAE_HP | SAE_TQ | Spk  | KRmax | FRP  | IDC%"
    Write-Output "------+------+---------+--------+--------+--------+--------+------+-------+------+-----"
    foreach ($c in $curve) {
        Write-Output ("{0,5} | {1,4} | {2,7:F1} | {3,6:F1} | {4,6:F1} | {5,6:F1} | {6,6:F1} | {7,4:F1} | {8,5:F2} | {9,4:F0} | {10,4:F1}" -f $c.RpmAvg, $c.Hits, $c.AirGs, $c.HpUnc, $c.TqUnc, $c.HpSae, $c.TqSae, $c.Spark, $c.KrMax, $c.FrpKpa, $c.IdcPct)
    }

    if ($RenderFormat -ne 'none') {
        if ([string]::IsNullOrWhiteSpace($OutPng)) {
            $OutPng = Join-Path (Get-Location) ("dyno_" + $RenderFormat + ".png")
        }
        $browser = @(
            "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            "C:\Program Files\Microsoft\Edge\Application\msedge.exe",
            "C:\Program Files\Google\Chrome\Application\chrome.exe"
        ) | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $browser) { throw "Headless Edge/Chrome not found for PNG rendering." }

        $b64Car = ''
        if (-not [string]::IsNullOrWhiteSpace($CarImagePath) -and (Test-Path -LiteralPath $CarImagePath)) {
            $b64Car = [Convert]::ToBase64String([IO.File]::ReadAllBytes($CarImagePath))
        }

        $wPx = 1920; $hPx = 1080; $scale = 2
        if ($RenderFormat -eq 'mobile')   { $wPx = 1080; $hPx = 1920; $scale = 2 }
        if ($RenderFormat -eq 'fb-cover') { $wPx = 1640; $hPx = 922;  $scale = 1 }

        $ptsJson = ($curve | ForEach-Object {
            [ordered]@{ rpm = $_.RpmAvg; hpUnc = $_.HpUnc; tqUnc = $_.TqUnc; hpSae = $_.HpSae; tqSae = $_.TqSae }
        }) | ConvertTo-Json -Compress
        if (-not $ptsJson.StartsWith('[')) { $ptsJson = '[' + $ptsJson + ']' }

        $modsHtml = if ($Mods.Count -gt 0) {
            ($Mods | ForEach-Object { "<li><span class='dot'></span><span>$_</span></li>" }) -join ""
        } else {
            "<li><span class='dot'></span><span>Logged WOT Airflow: $($pkHp.AirGs) g/s · Ethanol $([Math]::Round($ethAvg,1))%</span></li>"
        }
        $carTag = if ($b64Car) { "<img class='car-bg' src='data:image/jpeg;base64,$b64Car' />" } else { "" }
        $stockJs = if ($StockHp -gt 0) { $StockHp } else { 0 }

        $html = @"
<!DOCTYPE html><html><head><meta charset="UTF-8"><style>
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:${wPx}px;height:${hPx}px;overflow:hidden;background:radial-gradient(circle at 55% 40%,#132038 0%,#090e18 65%,#05080f 100%);color:#f1f5f9;font-family:'Segoe UI',sans-serif}
.wrap{width:100%;height:100%;padding:28px 34px;display:flex;flex-direction:column;gap:16px}
.hdr{display:flex;justify-content:space-between;align-items:center}
.badge{background:linear-gradient(135deg,#dc2626,#991b1b);border:1.5px solid #f87171;color:#fff;font-weight:900;font-size:20px;padding:6px 15px;border-radius:8px}
.neon{background:linear-gradient(90deg,rgba(30,58,138,.8),rgba(88,28,135,.8));border:1.5px solid #818cf8;color:#e0e7ff;font-weight:800;font-size:16px;padding:7px 18px;border-radius:999px}
.title{font-size:36px;font-weight:900;color:#fff}
.sub{font-size:16px;color:#94a3b8;font-weight:600}
.cards{display:grid;grid-template-columns:1fr 1fr;gap:16px}
.card{background:rgba(15,23,42,.92);border:1.8px solid rgba(56,189,248,.55);border-radius:14px;padding:14px 18px}
.card.sae{border-color:rgba(52,211,153,.55)}
.big{font-size:48px;font-weight:900;line-height:1}.tq{font-size:28px;font-weight:800;margin-left:12px}
.panel{position:relative;flex:1;background:rgba(12,19,34,.92);border:1.5px solid rgba(148,163,184,.25);border-radius:16px;overflow:hidden;padding:12px}
.car-bg{position:absolute;inset:0;width:85%;height:105%;margin:auto;object-fit:contain;opacity:.32;mix-blend-mode:lighten;pointer-events:none}
svg{position:relative;z-index:2;width:100%;height:100%}
.mods{background:rgba(15,23,42,.92);border:1.5px solid rgba(167,139,250,.5);border-radius:14px;padding:14px 18px}
.mods ul{display:grid;grid-template-columns:1fr 1fr;gap:8px 18px;list-style:none;margin-top:8px}
.mods li{font-size:15px;color:#cbd5e1;display:flex;align-items:center;gap:8px;font-weight:600}
.dot{width:8px;height:8px;border-radius:50%;background:#38bdf8;flex-shrink:0}
</style></head><body><div class="wrap">
<div class="hdr"><div style="display:flex;align-items:center;gap:14px"><span class="badge">$Badge</span><div><div class="title">$VehicleTitle</div><div class="sub">IAT $([Math]::Round($iatF,0))&deg;F &middot; Baro $([Math]::Round($baro,0)) kPa &middot; Ethanol $([Math]::Round($ethAvg,1))% &middot; SAE CF $([Math]::Round($saeCf,3))</div></div></div><span class="neon">&#10022; $CalibrationLabel</span></div>
<div class="cards">
  <div class="card"><div style="color:#7dd3fc;font-weight:800;font-size:14px">UNCORRECTED CRANK ($([Math]::Round($iatF,0))&deg;F)</div><div><span class="big" style="color:#38bdf8">$([Math]::Round($pkHp.HpUnc,0)) HP</span><span class="tq" style="color:#fb923c">$([Math]::Round($pkTq.TqUnc,0)) lb-ft</span></div><div class="sub">Est. ~$whpUnc WHP &middot; Peak Airflow $($pkHp.AirGs) g/s @ $($pkHp.RpmAvg) RPM</div></div>
  <div class="card sae"><div style="color:#6ee7b7;font-weight:800;font-size:14px">SAE J1349 CORRECTED (77&deg;F STD)</div><div><span class="big" style="color:#34d399">$([Math]::Round($pkHp.HpSae,0)) HP</span><span class="tq" style="color:#fbbf24">$([Math]::Round($pkTq.TqSae,0)) lb-ft</span></div><div class="sub">Est. ~$whpSae rwhp &middot; Drivetrain Loss $([Math]::Round($DrivetrainLoss*100,0))%</div></div>
</div>
<div class="panel">$carTag<svg id="g" viewBox="0 0 1000 500"></svg></div>
<div class="mods"><div style="font-weight:800;font-size:16px">Build &amp; Modifications</div><ul>$modsHtml</ul></div>
</div><script>
const pts=$ptsJson, stockHp=$stockJs, svg=document.getElementById('g'), NS='http://www.w3.org/2000/svg';
const el=(t,a)=>{const n=document.createElementNS(NS,t);for(const[k,v]of Object.entries(a||{}))n.setAttribute(k,v);svg.appendChild(n);return n};
const L=60,R=940,T=20,B=455,W=R-L,H=B-T;
const minR=Math.floor(Math.min(...pts.map(p=>p.rpm))/500)*500, maxR=Math.ceil(Math.max(...pts.map(p=>p.rpm))/500)*500;
const maxY=Math.ceil(Math.max(...pts.map(p=>Math.max(p.hpUnc,p.tqUnc)),stockHp)/50)*50+50;
const minY=Math.max(0,Math.floor(Math.min(...pts.map(p=>Math.min(p.hpSae,p.tqSae)))/50)*50-50);
const x=r=>L+((r-minR)/Math.max(500,maxR-minR))*W, y=v=>B-((v-minY)/Math.max(50,maxY-minY))*H;
for(let v=minY;v<=maxY;v+=50){el('line',{x1:L,y1:y(v),x2:R,y2:y(v),stroke:'rgba(148,163,184,.2)'});const tl=el('text',{x:L-8,y:y(v)+4,'text-anchor':'end',fill:'#94a3b8','font-size':13,'font-weight':700});tl.textContent=v;}
for(let r=minR;r<=maxR;r+=500){el('line',{x1:x(r),y1:T,x2:x(r),y2:B,stroke:'rgba(148,163,184,.15)'});const tx=el('text',{x:x(r),y:B+22,'text-anchor':'middle',fill:'#cbd5e1','font-size':13,'font-weight':700});tx.textContent=r;}
if(stockHp>0){el('line',{x1:L,y1:y(stockHp),x2:R,y2:y(stockHp),stroke:'rgba(248,113,113,.45)','stroke-dasharray':'4,5'});}
const path=k=>'M '+pts.map(p=>x(p.rpm).toFixed(1)+','+y(p[k]).toFixed(1)).join(' L ');
el('path',{d:path('tqSae'),fill:'none',stroke:'#fbbf24','stroke-width':3,'stroke-dasharray':'8,5'});
el('path',{d:path('hpSae'),fill:'none',stroke:'#34d399','stroke-width':3.4,'stroke-dasharray':'8,5'});
el('path',{d:path('tqUnc'),fill:'none',stroke:'#fb923c','stroke-width':4.4});
el('path',{d:path('hpUnc'),fill:'none',stroke:'#38bdf8','stroke-width':4.8});
</script></body></html>
"@
        $tmpHtml = Join-Path $env:TEMP ("hpt_dyno_" + [Guid]::NewGuid().ToString("N") + ".html")
        [System.IO.File]::WriteAllText($tmpHtml, $html, $utf8NoBom)
        $uri = "file:///" + ($tmpHtml -replace "\\", "/")
        & $browser --headless=new --disable-gpu --hide-scrollbars --window-size="$wPx,$hPx" --force-device-scale-factor=$scale --screenshot="$OutPng" "$uri" 2>&1 | Out-Null
        Remove-Item -LiteralPath $tmpHtml -Force -ErrorAction SilentlyContinue
        Write-Output ("Rendered PNG ({0}): {1}" -f $RenderFormat, $OutPng)
    }
} finally {
    if ($tempCsv -and (Test-Path -LiteralPath $tempCsv)) {
        Remove-Item -LiteralPath $tempCsv -Force -ErrorAction SilentlyContinue
    }
}
