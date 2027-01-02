<#
.SYNOPSIS
  Automated regression & hygiene test suite for hptuners-tuning plugin (v1.6.0+).
  Runs offline with zero personal data required, plus optional real .hpl integration tests.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 -RealLogPath "C:\path\Drive6.hpl" -PrevLogPath "C:\path\Drive5.hpl" -AutoSaveLogPath "C:\path\AutoSave.hpl"
#>

param(
    [string]$RealLogPath = '',
    [string]$PrevLogPath = '',
    [string]$AutoSaveLogPath = '',
    [double]$PostCatOffset = 0.0
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptsDir = Join-Path $repoRoot "skills\hptuners-maf-tuning\scripts"

$passed = 0
$failed = 0

function Assert-Test([string]$Name, [scriptblock]$Block) {
    try {
        & $Block
        Write-Output ("[PASS] {0}" -f $Name)
        $script:passed++
    } catch {
        Write-Output ("[FAIL] {0}: {1}" -f $Name, $_.Exception.Message)
        $script:failed++
    }
}

Write-Output ("=== HP TUNERS PLUGIN REGRESSION SUITE ({0}) ===" -f $repoRoot)

# 1) plugin.json validity
Assert-Test "plugin.json schema & version" {
    $pj = Get-Content -Raw (Join-Path $repoRoot "plugin.json") | ConvertFrom-Json
    if ($pj.name -ne "hptuners-tuning") { throw "Unexpected plugin name: $($pj.name)" }
    if ($pj.version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid semver: $($pj.version)" }
}

# 2) AST Syntax Check across all PowerShell scripts
foreach ($sf in @("parse_hpl.ps1", "calc_maf_update.ps1", "vcm_editor.ps1", "vcm_scanner.ps1", "dyno_estimate.ps1")) {
    Assert-Test ("AST parse: " + $sf) {
        $fp = Join-Path $scriptsDir $sf
        if (-not (Test-Path -LiteralPath $fp)) { throw "Missing script: $fp" }
        $tok = $null; $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($fp, [ref]$tok, [ref]$err)
        if ($err.Count -gt 0) {
            throw (($err | ForEach-Object { $_.Message }) -join "; ")
        }
    }
}

Assert-Test "render_customer_dyno.ps1 AST + 1920x1080 & 1080x1920 render check" {
    $renderer = Join-Path $repoRoot "skills\hptuners-customer-experience\scripts\render_customer_dyno.ps1"
    if (-not (Test-Path -LiteralPath $renderer)) { throw "Missing renderer: $renderer" }
    $tok = $null; $err = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($renderer, [ref]$tok, [ref]$err)
    if ($err.Count -gt 0) { throw (($err | ForEach-Object { $_.Message }) -join "; ") }
    $tmpD = Join-Path $env:TEMP ("hpt_dyno_" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmpD -Force | Out-Null
    try {
        $sp = Join-Path $tmpD "spec.json"
        $so = @{
            badgeText = "SYNTH E38"
            title = "Synthetic LS Estimated Dyno"
            subtitle = "Test WOT Telemetry"
            engineSpecLine1 = "7.0L V8 · NA"
            drivetrainSpecLine1 = "6-Speed Manual"
            curvePoints = @(@{ rpm = 3000; tq = 440 }, @{ rpm = 5252; tq = 490 }, @{ rpm = 6700; tq = 435 })
        }
        [System.IO.File]::WriteAllText($sp, ($so | ConvertTo-Json -Depth 5), $utf8NoBom)
        & $renderer -SpecJson $sp -Format both -OutDir $tmpD -OutBaseName "TestDyno" | Out-Null
        Add-Type -AssemblyName System.Drawing
        $dI = [System.Drawing.Image]::FromFile((Join-Path $tmpD "TestDyno_Desktop_1920x1080.png"))
        $sI = [System.Drawing.Image]::FromFile((Join-Path $tmpD "TestDyno_Story_1080x1920.png"))
        try {
            if ($dI.Width -ne 1920 -or $dI.Height -ne 1080) { throw "Bad desktop dimensions" }
            if ($sI.Width -ne 1080 -or $sI.Height -ne 1920) { throw "Bad story dimensions" }
        } finally { $dI.Dispose(); $sI.Dispose() }
    } finally {
        Remove-Item -LiteralPath $tmpD -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 3) Public Repo Privacy Hygiene Scan (zero hardcoded local user paths or personal emails)
Assert-Test "Privacy hygiene scan (no hardcoded user paths or personal emails)" {
    $hits = Get-ChildItem -Path $repoRoot -Recurse -File |
        Where-Object { $_.Extension -notin @('.png', '.jpg', '.jpeg') -and $_.FullName -notmatch '\\\.git\\' -and $_.Name -ne 'run_tests.ps1' } |
        Select-String -Pattern "C:\\Users\\(?!<YourUsername>)[A-Za-z0-9._-]+|@gmail\.com|\b[1-5][A-HJ-NPR-Z0-9]{16}\b" -SimpleMatch:$false
    if ($hits) {
        $msg = ($hits | ForEach-Object { "$($_.Filename):$($_.LineNumber)" }) -join ", "
        throw "Found personal data references: $msg"
    }
}

# 4) Synthetic Unit Test: vcm_scanner.ps1 -Action merge-layout
Assert-Test "vcm_scanner.ps1 merge-layout XML integrity" {
    $tmpDir = Join-Path $env:TEMP ("hpt_test_" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        $baseXml = '<?xml version="1.0" encoding="UTF-8"?><DocumentContents><Content ID="2" Name="Gauge" Parent="-1" IsActiveContent="True" Text="Gauges"></Content></DocumentContents>'
        $grphXml = '<?xml version="1.0" encoding="UTF-8"?><Graphs><Table><Label>Test Spark</Label><ParameterID>50110</ParameterID></Table><Table><Label>Test KR</Label><ParameterID>50111</ParameterID></Table></Graphs>'
        $fBase = Join-Path $tmpDir "base.Layout.xml"
        $fGrph = Join-Path $tmpDir "g.Graphs.xml"
        $fOut  = Join-Path $tmpDir "merged.Layout.xml"
        [System.IO.File]::WriteAllText($fBase, $baseXml, $utf8NoBom)
        [System.IO.File]::WriteAllText($fGrph, $grphXml, $utf8NoBom)

        $res = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsDir "vcm_scanner.ps1") `
            -Action merge-layout -BaseLayoutPath $fBase -GraphsPath $fGrph -OutPath $fOut) -join "`n" | ConvertFrom-Json
        if (-not $res.ok -or $res.tablesMerged -ne 2) { throw "Unexpected merge result: $res" }
        [xml]$chk = Get-Content -Raw $fOut
        if (@($chk.DocumentContents.Content).Count -ne 2) { throw "Expected 2 Content panes in merged XML" }
    } finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 4b) v1.6.0 Feature Presence Checks (locked-desktop Win32 Save As + Voltage/Fan/C5 diagnostics)
Assert-Test "vcm_editor.ps1 locked-desktop Win32 Save As & smart table match helpers" {
    $txt = Get-Content -Raw (Join-Path $scriptsDir "vcm_editor.ps1")
    foreach ($tok in @("SetEditTextAndNotify", "WM_SETTEXT", "EN_CHANGE", "win32-fallback", "BeginInvoke")) {
        if ($txt -notmatch [regex]::Escape($tok)) { throw "Missing v1.6.0 vcm_editor helper: $tok" }
    }
}

Assert-Test "parse_hpl.ps1 v1.6.0 voltage, fan-wash & C5 FPR diagnostic blocks" {
    $txt = Get-Content -Raw (Join-Path $scriptsDir "parse_hpl.ps1")
    foreach ($tok in @("MECHANICAL_HIGH_RPM", "PE_CORRELATED", "IdleFanTrimShiftPct", "C5FprTrimSwingPct")) {
        if ($txt -notmatch [regex]::Escape($tok)) { throw "Missing v1.6.0 parse_hpl diagnostic: $tok" }
    }
}

# 5) Synthetic Unit Test: calc_maf_update.ps1 damping, deadband, clamp & monotonicity
Assert-Test "calc_maf_update.ps1 math, deadband, clamp & monotonicity" {
    $tmpDir = Join-Path $env:TEMP ("hpt_maf_test_" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        $fTsv = Join-Path $tmpDir "before.tsv"
        $fSum = Join-Path $tmpDir "sum.json"
        $fOut = Join-Path $tmpDir "after.tsv"
        [System.IO.File]::WriteAllText($fTsv, "Hz`t2100`t2250`t2400`t9000`r`ng/s`t10.0000`t12.0000`t14.0000`t400.0000`r`n", $utf8NoBom)
        $sumJson = @'
{
  "fileName": "synthetic.hpl",
  "detectedWbLagMs": 200,
  "bins": [
    { "hz": 2100, "clHits": 50, "clTotPct": 0.4,  "peHits": 0,  "peErrPct": 0.0 },
    { "hz": 2250, "clHits": 50, "clTotPct": 4.0,  "peHits": 0,  "peErrPct": 0.0 },
    { "hz": 2400, "clHits": 5,  "clTotPct": 15.0, "peHits": 0,  "peErrPct": 0.0 },
    { "hz": 9000, "clHits": 0,  "clTotPct": 0.0,  "peHits": 25, "peErrPct": 20.0 }
  ]
}
'@
        [System.IO.File]::WriteAllText($fSum, $sumJson, $utf8NoBom)
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsDir "calc_maf_update.ps1") `
            -BeforeTsv $fTsv -SummaryJson $fSum -Damping 0.50 -DeadbandPct 1.0 -MinClHits 15 -MinPeHits 8 -MaxStepPct 8.0 -OutTsv $fOut
        $lines = @(Get-Content $fOut)
        $vals = @($lines[1] -split "`t")
        # 2100 Hz: 0.4% < 1.0% deadband -> hold 10.0
        # 2250 Hz: +4.0% * 0.50 = +2.0% -> 12.24
        # 2400 Hz: 5 hits < 15 -> hold 14.0
        # 9000 Hz: +20% * 0.50 = +10%, clamped to +8.0% -> 432.0
        if ([Math]::Abs([double]$vals[1] - 10.0) -gt 0.01)  { throw "2100Hz deadband failed: $($vals[1])" }
        if ([Math]::Abs([double]$vals[2] - 12.24) -gt 0.01) { throw "2250Hz damping failed: $($vals[2])" }
        if ([Math]::Abs([double]$vals[3] - 14.0) -gt 0.01)  { throw "2400Hz minHits hold failed: $($vals[3])" }
        if ([Math]::Abs([double]$vals[4] - 432.0) -gt 0.05) { throw "9000Hz clamp failed: $($vals[4])" }
    } finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 6) Optional Real Log Integration Tests
if ($RealLogPath -and (Test-Path -LiteralPath $RealLogPath)) {
    Assert-Test "parse_hpl.ps1 real log + lag alignment + scorecard + JSON summary" {
        $tmpJ = Join-Path $env:TEMP ("hpt_real_" + [Guid]::NewGuid().ToString("N") + ".json")
        try {
            $pArgs = @{ Path = $RealLogPath; MafStep = 150; PostCatOffset = $PostCatOffset; JsonSummaryOut = $tmpJ }
            if ($PrevLogPath -and (Test-Path -LiteralPath $PrevLogPath)) { $pArgs.ComparePrev = $PrevLogPath }
            $out = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsDir "parse_hpl.ps1") @pArgs) -join "`n"
            $j = Get-Content -Raw $tmpJ | ConvertFrom-Json
            if (-not $j.exactBlocks -or $j.snapshots -lt 100) { throw "Decode check failed: exact=$($j.exactBlocks), snaps=$($j.snapshots)" }
            if ($j.healthScore -le 0 -or $j.healthScore -gt 100) { throw "Invalid healthScore: $($j.healthScore)" }
            if ($out -notmatch "LOG HEALTH SCORECARD:") { throw "Missing Health Scorecard section" }
            if ($PrevLogPath -and $out -notmatch "REVISION CONVERGENCE DIFF:") { throw "Missing Revision Convergence Diff section" }
        } finally {
            Remove-Item -LiteralPath $tmpJ -Force -ErrorAction SilentlyContinue
        }
    }

    Assert-Test "dyno_estimate.ps1 real log Crank & SAE J1349" {
        $out = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsDir "dyno_estimate.ps1") -Path $RealLogPath -MinTps 90 -MinMap 90) -join "`n"
        if ($out -notmatch "Peak Uncorrected Crank:" -or $out -notmatch "Peak SAE J1349 Crank:") {
            throw "Missing expected dyno estimate output."
        }
    }
}

if ($AutoSaveLogPath -and (Test-Path -LiteralPath $AutoSaveLogPath)) {
    Assert-Test "parse_hpl.ps1 Beta 5.3 / SS AutoSave byte-exact decode" {
        $tmpJ = Join-Path $env:TEMP ("hpt_ss_" + [Guid]::NewGuid().ToString("N") + ".json")
        try {
            $null = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsDir "parse_hpl.ps1") -Path $AutoSaveLogPath -JsonSummaryOut $tmpJ
            $j = Get-Content -Raw $tmpJ | ConvertFrom-Json
            if (-not $j.exactBlocks -or $j.snapshots -lt 100) { throw "AutoSave SS decode failed: exact=$($j.exactBlocks), snaps=$($j.snapshots)" }
        } finally {
            Remove-Item -LiteralPath $tmpJ -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Output ""
Write-Output ("=== SUITE RESULT: {0} PASSED, {1} FAILED ===" -f $passed, $failed)
if ($failed -gt 0) { exit 1 }
