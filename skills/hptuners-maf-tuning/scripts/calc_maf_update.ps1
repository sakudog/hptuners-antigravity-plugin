<#
.SYNOPSIS
  Deterministic, monotonic MAF table calculator for GM E38/E67 (150 Hz) & P01/P59 (125 Hz).
  Combines closed-loop STFT+LTFT trims and lag-aligned WOT wideband Lambda error (with optional
  post-cat offset) to produce a paste-ready VCM Editor AFTER TSV + diff report.

.DESCRIPTION
  Inputs:
    -BeforeTsv    Tab-delimited MAF table exported from VCM Editor (or vcm_editor.ps1 read-table).
                  Supports either:
                    (a) Two-row format: Row 1 = Hz axis headers, Row 2 = g/s (or lb/min) values
                    (b) Two-column format: Col 1 = Hz, Col 2 = airflow value
    -LogPath      Path to .hpl log (auto-runs parse_hpl.ps1 -JsonSummaryOut), OR
    -SummaryJson  Pre-generated JSON summary from parse_hpl.ps1 -JsonSummaryOut

  Safety & Hygiene:
    - Ignores low-hit bins (< MinHits) so noise is never chased.
    - Applies configurable damping (default 0.65 = 65% of measured error) and clamps max change
      per revision (default +/-8.0%) to prevent overshoot.
    - Enforces strict monotonicity across edited bins and gently blends boundary transitions.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BeforeTsv,

    [string]$LogPath = '',
    [string]$SummaryJson = '',

    [int]$MafStep = 150,
    [double]$PostCatOffset = 0.0,
    [int]$WbLagMs = -1,
    [double]$Damping = 0.65,
    [int]$MinClHits = 15,
    [int]$MinPeHits = 8,
    [double]$DeadbandPct = 1.0,
    [double]$MaxStepPct = 8.0,
    [int]$WotCutoffHz = 7200,
    [switch]$SmoothNeighbors,
    [switch]$CopyToClipboard,
    [string]$OutTsv = ''
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

if (-not (Test-Path -LiteralPath $BeforeTsv)) { throw "BeforeTsv not found: $BeforeTsv" }
if ([string]::IsNullOrWhiteSpace($LogPath) -and [string]::IsNullOrWhiteSpace($SummaryJson)) {
    throw "Provide either -LogPath '<file.hpl>' or -SummaryJson '<summary.json>'."
}

$tmpJson = ''
if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
    $parser = Join-Path $PSScriptRoot "parse_hpl.ps1"
    $tmpJson = Join-Path $env:TEMP ("hpt_maf_sum_" + [Guid]::NewGuid().ToString("N") + ".json")
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $parser `
        -Path $LogPath -MafStep $MafStep -PostCatOffset $PostCatOffset -WbLagMs $WbLagMs -JsonSummaryOut $tmpJson
    $SummaryJson = $tmpJson
}

try {
    $sum = Get-Content -Raw -LiteralPath $SummaryJson | ConvertFrom-Json
    $binMap = @{}
    foreach ($b in @($sum.bins)) {
        $binMap[[int]$b.hz] = $b
    }

    # Parse BEFORE TSV (supports 2-row horizontal VCM Editor format OR N-row 2-column Hz\tVal format)
    $rawLines = @(Get-Content -LiteralPath $BeforeTsv | Where-Object { $_.Trim().Length -gt 0 })
    if ($rawLines.Count -lt 2) { throw "BeforeTsv must have at least 2 non-empty lines." }

    $r0 = @($rawLines[0] -split "`t")
    $r1 = @($rawLines[1] -split "`t")
    $isHorizontal = ($r0.Count -gt 3 -and $r1.Count -ge ($r0.Count - 1))

    $hzList = New-Object System.Collections.Generic.List[int]
    $valList = New-Object System.Collections.Generic.List[double]
    $rowLabel = ''
    $hasLeadBlank = $false

    if ($isHorizontal) {
        $startIdx = 0
        $tmpNum = 0.0
        if (-not [double]::TryParse($r0[0].Trim(), [ref]$tmpNum)) {
            $startIdx = 1
            $hasLeadBlank = $true
            $rowLabel = $r1[0]
        }
        for ($i = $startIdx; $i -lt $r0.Count; $i++) {
            $h = 0.0; $v = 0.0
            if ([double]::TryParse($r0[$i].Trim(), [ref]$h) -and [double]::TryParse($r1[$i].Trim(), [ref]$v)) {
                $hzList.Add([int][Math]::Round($h))
                $valList.Add($v)
            }
        }
    } else {
        foreach ($ln in $rawLines) {
            $p = @($ln -split "`t")
            $h = 0.0; $v = 0.0
            if ($p.Count -ge 2 -and [double]::TryParse($p[0].Trim(), [ref]$h) -and [double]::TryParse($p[1].Trim(), [ref]$v)) {
                $hzList.Add([int][Math]::Round($h))
                $valList.Add($v)
            }
        }
    }

    if ($hzList.Count -lt 4) { throw "Could not parse MAF Hz/Value cells from $BeforeTsv" }

    $after = New-Object double[] $valList.Count
    $mults = New-Object double[] $valList.Count
    $sources = New-Object string[] $valList.Count
    $hitsArr = New-Object int[] $valList.Count

    for ($i = 0; $i -lt $hzList.Count; $i++) {
        $hz = $hzList[$i]
        $v0 = $valList[$i]
        $mults[$i] = 1.0
        $sources[$i] = "hold"
        $hitsArr[$i] = 0

        if ($binMap.ContainsKey($hz)) {
            $b = $binMap[$hz]
            $usePe = ($hz -ge $WotCutoffHz -and [int]$b.peHits -ge $MinPeHits)
            $useCl = (-not $usePe -and [int]$b.clHits -ge $MinClHits)

            $rawErr = 0.0
            if ($usePe) {
                $rawErr = [double]$b.peErrPct
                $sources[$i] = "PE_WB"
                $hitsArr[$i] = [int]$b.peHits
            } elseif ($useCl) {
                $rawErr = [double]$b.clTotPct
                $sources[$i] = "CL_TRIM"
                $hitsArr[$i] = [int]$b.clHits
            }

            if ($sources[$i] -ne "hold" -and [Math]::Abs($rawErr) -ge $DeadbandPct) {
                $stepPct = [Math]::Max(-$MaxStepPct, [Math]::Min($MaxStepPct, $rawErr * $Damping))
                $mults[$i] = 1.0 + ($stepPct / 100.0)
            }
        }
        $after[$i] = [Math]::Round($v0 * $mults[$i], 4)
    }

    # Optional 3-point gentle neighbor smoothing on multipliers for edited bins
    if ($SmoothNeighbors) {
        $sm = New-Object double[] $mults.Count
        for ($i = 0; $i -lt $mults.Count; $i++) {
            if ($i -gt 0 -and $i -lt ($mults.Count - 1) -and $sources[$i] -ne "hold") {
                $sm[$i] = 0.2 * $mults[$i - 1] + 0.6 * $mults[$i] + 0.2 * $mults[$i + 1]
            } else {
                $sm[$i] = $mults[$i]
            }
            $after[$i] = [Math]::Round($valList[$i] * $sm[$i], 4)
        }
    }

    # Enforce strict monotonicity across airflow table
    $monoFixes = 0
    for ($i = 1; $i -lt $after.Count; $i++) {
        if ($after[$i] -le $after[$i - 1] -and $valList[$i] -gt $valList[$i - 1]) {
            $after[$i] = [Math]::Round($after[$i - 1] + [Math]::Max(0.05, ($valList[$i] - $valList[$i - 1]) * 0.5), 4)
            $monoFixes++
        }
    }

    Write-Output ("=== DETERMINISTIC MAF UPDATE ({0} | Damping={1:P0} | Deadband=+/-{2:F1}% | PostCat=-{3:F3}L | WbLag={4}ms) ===" -f $sum.fileName, $Damping, $DeadbandPct, $PostCatOffset, $sum.detectedWbLagMs)
    Write-Output "   Hz  | Source  | Hits |   Before |    After |   Delta%"
    Write-Output "-------+---------+------+----------+----------+---------"
    $changed = 0
    for ($i = 0; $i -lt $hzList.Count; $i++) {
        $dPct = if ($valList[$i] -gt 0) { (($after[$i] / $valList[$i]) - 1.0) * 100.0 } else { 0.0 }
        if ([Math]::Abs($dPct) -ge 0.05) {
            $changed++
            Write-Output ("{0,6} | {1,-7} | {2,4} | {3,8:F3} | {4,8:F3} | {5,7:+0.00;-0.00;0.00}%" -f $hzList[$i], $sources[$i], $hitsArr[$i], $valList[$i], $after[$i], $dPct)
        }
    }
    Write-Output ("Changed bins: {0}/{1} | Monotonic fixes: {2}" -f $changed, $hzList.Count, $monoFixes)

    # Build output TSV matching input format (or single paste-ready value row for clipboard)
    $valStrs = @($after | ForEach-Object { $_.ToString("F4", [System.Globalization.CultureInfo]::InvariantCulture) })
    $outLines = @()
    if ($isHorizontal) {
        if ($hasLeadBlank) {
            $outLines += ($r0[0] + "`t" + ($hzList -join "`t"))
            $outLines += ($rowLabel + "`t" + ($valStrs -join "`t"))
        } else {
            $outLines += ($hzList -join "`t")
            $outLines += ($valStrs -join "`t")
        }
    } else {
        for ($i = 0; $i -lt $hzList.Count; $i++) {
            $outLines += ("{0}`t{1}" -f $hzList[$i], $valStrs[$i])
        }
    }
    $tsvText = ($outLines -join "`r`n") + "`r`n"

    if (-not [string]::IsNullOrWhiteSpace($OutTsv)) {
        [System.IO.File]::WriteAllText($OutTsv, $tsvText, $utf8NoBom)
        Write-Output ("Saved paste-ready TSV: {0}" -f $OutTsv)
    }
    if ($CopyToClipboard) {
        Add-Type -AssemblyName System.Windows.Forms
        # Copy pure data row for direct Ctrl+V into VCM Editor MAF cells
        [System.Windows.Forms.Clipboard]::SetText(($valStrs -join "`t"))
        Write-Output "Copied updated MAF data row to Windows Clipboard (ready for Ctrl+V in VCM Editor)."
    }
} finally {
    if ($tmpJson -and (Test-Path -LiteralPath $tmpJson)) {
        Remove-Item -LiteralPath $tmpJson -Force -ErrorAction SilentlyContinue
    }
}
