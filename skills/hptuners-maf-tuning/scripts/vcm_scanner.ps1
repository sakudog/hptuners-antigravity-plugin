<#
.SYNOPSIS
  Fast, DPI-aware Windows automation driver for HP Tuners VCM Scanner (Stable 5.2 & Beta 5.3.x).
  Automates read-only logging workflows: config loading, XML layout merging, vehicle connect,
  parameter repoll, start/stop scanning, safety-gated Save Log As, and one-shot log decoding.

.DESCRIPTION
  Actions:
    status            - Show running VCM Scanner PID, Stable/Beta edition, window title, VIN,
                        connected state, and scanning state (JSON output).
    merge-layout      - Fast XML-only merge (zero GUI clicks) combining a base .Layout.xml
                        (Gauges + Chart vs Time) with a .Graphs.xml into a unified .Layout.xml.
    load-channels     - Load a .Channels.xml file into live VCM Scanner with filename readback.
    load-layout       - Load a .Layout.xml file via fast pure-Win32 Layout -> Open Layout (~1s).
    connect           - Connect to vehicle and wait for Connected title (aborts on error dialogs).
    repoll            - Run Vehicle -> Repoll For Supported Parameters and wait until complete.
    start-scan        - Start live datalogging via Vehicle -> Start Scanning.
    stop-scan         - Stop live datalogging via Vehicle -> Stop Scanning.
    save-log          - Save active log via Log File -> Save Log File As with Edit(1001) readback
                        verification (never overwrites existing .hpl unless -AllowOverwrite).
    connect-and-log   - One-shot fast macro: connect -> repoll -> start-scan.
    stop-save-analyze - One-shot fast macro: stop-scan -> save-log -> parse_hpl.ps1.
    verify-channels   - Live pre-drive audit of the Channels list: flags any Unsupported,
                        blank, or errored channels before you leave the driveway.

  SAFETY: Strictly read-only scanner operations. Intentionally provides NO Controls & Special
  Functions, NO DTC clearing, and NO ECU flashing.
#>

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet(
        'status', 'merge-layout', 'load-channels', 'load-layout', 'open-log',
        'connect', 'repoll', 'start-scan', 'stop-scan', 'save-log',
        'connect-and-log', 'stop-save-analyze', 'verify-channels'
    )]
    [string]$Action,

    [string]$ChannelsPath = '',
    [string]$LayoutPath = '',
    [string]$LogPath = '',
    [string]$BaseLayoutPath = '',
    [string]$GraphsPath = '',
    [string]$OutPath = '',
    [switch]$AllowOverwrite,

    [int]$TimeoutSec = 25,
    [int]$MafStep = 150,
    [double]$PostCatOffset = 0.0,
    [string]$ExportCsv = '',
    [string]$ScreenshotPath = ''
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

if (-not ([System.Management.Automation.PSTypeName]'VcmScanWin32').Type) {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public class VcmScanWin32 {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, int dx, int dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, StringBuilder lParam);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hDlg, int nIDDlgItem);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumChildProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);

    public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }

    public const uint LDOWN = 0x0002, LUP = 0x0004, WM_GETTEXT = 0x000D;

    public static void LeftClick(int x, int y) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(20);
        mouse_event(LDOWN, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(20);
        mouse_event(LUP, 0, 0, 0, UIntPtr.Zero);
    }

    public static string GetWinClass(IntPtr hWnd) {
        var sb = new StringBuilder(256);
        GetClassName(hWnd, sb, sb.Capacity);
        return sb.ToString();
    }

    public static string GetWinTitle(IntPtr hWnd) {
        var sb = new StringBuilder(512);
        GetWindowText(hWnd, sb, sb.Capacity);
        return sb.ToString();
    }

    public static string GetEditText(IntPtr hEdit) {
        var sb = new StringBuilder(2048);
        SendMessage(hEdit, WM_GETTEXT, (IntPtr)sb.Capacity, sb);
        return sb.ToString();
    }

    public static IntPtr FindDialogEdit(IntPtr hDlg) {
        // 1) Recursive search for modern Save As Edit(1001)
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(hDlg, (h, l) => {
            if (GetDlgCtrlID(h) == 1001 && GetWinClass(h) == "Edit") {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        if (found != IntPtr.Zero) return found;

        // 2) Classic Open dialog: ComboBoxEx32 -> ComboBox -> Edit (or ctrl 1148)
        IntPtr cbEx = FindWindowEx(hDlg, IntPtr.Zero, "ComboBoxEx32", null);
        if (cbEx != IntPtr.Zero) {
            IntPtr cb = FindWindowEx(cbEx, IntPtr.Zero, "ComboBox", null);
            if (cb != IntPtr.Zero) {
                IntPtr ed = FindWindowEx(cb, IntPtr.Zero, "Edit", null);
                if (ed != IntPtr.Zero) return ed;
            }
        }
        return GetDlgItem(hDlg, 1148);
    }
}
"@
}

[VcmScanWin32]::SetProcessDPIAware() | Out-Null

function Get-ScannerProcess {
    $p = Get-Process -Name "VCM Scanner" -ErrorAction SilentlyContinue |
        Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } |
        Select-Object -First 1
    if (-not $p) {
        throw "HP Tuners VCM Scanner is not running. Open VCM Scanner (Stable or Beta) first."
    }
    return $p
}

function Focus-Scanner([System.Diagnostics.Process]$Proc) {
    $h = $Proc.MainWindowHandle
    if ([VcmScanWin32]::IsIconic($h)) { [VcmScanWin32]::ShowWindow($h, 9) | Out-Null }
    [VcmScanWin32]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 120
    [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
    Start-Sleep -Milliseconds 80
    $r = New-Object VcmScanWin32+RECT
    [VcmScanWin32]::GetWindowRect($h, [ref]$r) | Out-Null
    return $r
}

function Click-TopMenuAndItem([System.Diagnostics.Process]$Proc, [string]$MenuName, [string]$ItemPattern) {
    $r = Focus-Scanner $Proc
    $h = $Proc.MainWindowHandle
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $miCond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
        [System.Windows.Automation.ControlType]::MenuItem
    )
    $topMenu = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $miCond) |
        Where-Object { $_.Current.Name -eq $MenuName } |
        Select-Object -First 1
    if (-not $topMenu) { throw "Top menu '$MenuName' not found." }
    $mr = $topMenu.Current.BoundingRectangle
    [VcmScanWin32]::LeftClick([int]($mr.Left + $mr.Width / 2), [int]($mr.Top + $mr.Height / 2))
    Start-Sleep -Milliseconds 220

    $desk = [System.Windows.Automation.AutomationElement]::RootElement
    $target = $desk.FindAll([System.Windows.Automation.TreeScope]::Descendants, $miCond) |
        Where-Object { $_.Current.Name -match $ItemPattern -and $_.Current.BoundingRectangle.Top -gt ($mr.Bottom - 2) } |
        Select-Object -First 1
    if (-not $target) {
        [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
        return @{ found = $false; enabled = $false; name = '' }
    }
    $enabled = [bool]$target.Current.IsEnabled
    $tName = $target.Current.Name
    if ($enabled) {
        $tr = $target.Current.BoundingRectangle
        [VcmScanWin32]::LeftClick([int]($tr.Left + $tr.Width / 2), [int]($tr.Top + $tr.Height / 2))
        Start-Sleep -Milliseconds 250
    } else {
        [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
    }
    return @{ found = $true; enabled = $enabled; name = $tName }
}

function Drive-FileDialog([string]$TargetPath, [ValidateSet('open', 'save')][string]$Mode) {
    # Wait up to 3s for #32770 file dialog
    $fg = [IntPtr]::Zero
    for ($i = 0; $i -lt 30; $i++) {
        $cand = [VcmScanWin32]::GetForegroundWindow()
        if ([VcmScanWin32]::GetWinClass($cand) -eq "#32770") { $fg = $cand; break }
        Start-Sleep -Milliseconds 100
    }
    if ($fg -eq [IntPtr]::Zero) {
        throw "Timed out waiting for Windows #32770 file dialog."
    }

    [System.Windows.Forms.Clipboard]::SetText($TargetPath)
    Start-Sleep -Milliseconds 60
    [System.Windows.Forms.SendKeys]::SendWait("%n")
    Start-Sleep -Milliseconds 60
    [System.Windows.Forms.SendKeys]::SendWait("^a^v")
    Start-Sleep -Milliseconds 150

    $hEdit = [VcmScanWin32]::FindDialogEdit($fg)
    $rb = if ($hEdit -ne [IntPtr]::Zero) { [VcmScanWin32]::GetEditText($hEdit) } else { "" }
    if ($rb -ne $TargetPath) {
        [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
        throw ("File dialog readback mismatch! Expected '{0}', got '{1}'. Aborted safely." -f $TargetPath, $rb)
    }

    $commitKey = if ($Mode -eq 'save') { "%s" } else { "%o" }
    [System.Windows.Forms.SendKeys]::SendWait($commitKey)
    Start-Sleep -Milliseconds 600
}

function Capture-ScreenIfRequested([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

function Invoke-MergeLayout([string]$BaseXml, [string]$GraphsXml, [string]$DestXml) {
    if (-not (Test-Path -LiteralPath $BaseXml)) { throw "BaseLayoutPath not found: $BaseXml" }
    if (-not (Test-Path -LiteralPath $GraphsXml)) { throw "GraphsPath not found: $GraphsXml" }
    if ([string]::IsNullOrWhiteSpace($DestXml)) { throw "OutPath is required for merge-layout." }

    [xml]$dash = Get-Content -Raw -LiteralPath $BaseXml
    [xml]$grph = Get-Content -Raw -LiteralPath $GraphsXml

    # Determine next Content ID and last dock parent ID
    $contents = @($dash.DocumentContents.Content)
    $maxId = ($contents | ForEach-Object { [int]$_.ID } | Measure-Object -Maximum).Maximum
    $parentId = ($contents | Select-Object -Last 1).ID

    # Remove existing Graph content if replacing
    foreach ($old in @($dash.DocumentContents.Content | Where-Object { $_.Name -eq "Graph" })) {
        $dash.DocumentContents.RemoveChild($old) | Out-Null
    }

    $gc = $dash.CreateElement("Content")
    $gc.SetAttribute("ID", [string]($maxId + 1))
    $gc.SetAttribute("Name", "Graph")
    $gc.SetAttribute("Parent", [string]$parentId)
    $gc.SetAttribute("DockAlignment", "1") # Right dock
    $gc.SetAttribute("Proportion", "0.50")
    $gc.SetAttribute("IsActiveContent", "True")
    $gc.SetAttribute("Text", "Graph")

    foreach ($tbl in @($grph.Graphs.Table)) {
        $gc.AppendChild($dash.ImportNode($tbl, $true)) | Out-Null
    }
    $dash.DocumentContents.AppendChild($gc) | Out-Null

    $dir = Split-Path -Parent $DestXml
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $ws = New-Object System.Xml.XmlWriterSettings
    $ws.Indent = $true
    $ws.Encoding = $utf8NoBom
    $w = [System.Xml.XmlWriter]::Create($DestXml, $ws)
    $dash.Save($w)
    $w.Close()

    return @{
        ok = $true
        action = 'merge-layout'
        outPath = $DestXml
        tablesMerged = @($grph.Graphs.Table).Count
    }
}

function Invoke-Connect([System.Diagnostics.Process]$Proc, [int]$WaitSec) {
    $h = $Proc.MainWindowHandle
    $t = [VcmScanWin32]::GetWinTitle($h)
    if ($t -match "Connected:") {
        return @{ ok = $true; alreadyConnected = $true; title = $t }
    }
    $res = Click-TopMenuAndItem $Proc "Vehicle" "^Connect$"
    if (-not $res.enabled) {
        throw "Vehicle -> Connect is disabled (already connected or interface unavailable)."
    }
    $loops = [Math]::Max(8, $WaitSec * 4)
    for ($i = 0; $i -lt $loops; $i++) {
        Start-Sleep -Milliseconds 250
        $tNow = [VcmScanWin32]::GetWinTitle($h)
        $fg = [VcmScanWin32]::GetForegroundWindow()
        if ($tNow -match "Connected:" -and $fg -eq $h) {
            return @{ ok = $true; alreadyConnected = $false; elapsedMs = ($i + 1) * 250; title = $tNow }
        }
        if ($fg -ne $h -and [VcmScanWin32]::GetWinClass($fg) -eq "#32770") {
            throw ("Dialog appeared during Connect: '{0}'" -f [VcmScanWin32]::GetWinTitle($fg))
        }
    }
    throw ("Timed out waiting for vehicle connection after {0}s. Title='{1}'" -f $WaitSec, [VcmScanWin32]::GetWinTitle($h))
}

function Invoke-Repoll([System.Diagnostics.Process]$Proc, [int]$WaitSec) {
    $h = $Proc.MainWindowHandle
    $res = Click-TopMenuAndItem $Proc "Vehicle" "Repoll"
    if (-not $res.enabled) {
        throw "Vehicle -> Repoll For Supported Parameters is disabled (not connected or currently scanning)."
    }
    Start-Sleep -Milliseconds 500
    $loops = [Math]::Max(12, $WaitSec * 4)
    for ($i = 0; $i -lt $loops; $i++) {
        if ([VcmScanWin32]::GetForegroundWindow() -eq $h -and $i -ge 2) {
            return @{ ok = $true; elapsedMs = ($i + 1) * 250 + 500 }
        }
        Start-Sleep -Milliseconds 250
    }
    throw "Timed out waiting for Repoll to finish."
}

function Invoke-StartScan([System.Diagnostics.Process]$Proc) {
    $res = Click-TopMenuAndItem $Proc "Vehicle" "^Start Scanning$"
    if (-not $res.enabled) {
        throw "Vehicle -> Start Scanning is disabled (not connected or already scanning)."
    }
    Start-Sleep -Milliseconds 1200
    return @{ ok = $true; scanning = $true; title = [VcmScanWin32]::GetWinTitle($Proc.MainWindowHandle) }
}

function Invoke-StopScan([System.Diagnostics.Process]$Proc) {
    $res = Click-TopMenuAndItem $Proc "Vehicle" "^Stop Scanning$"
    if (-not $res.enabled) {
        return @{ ok = $true; wasScanning = $false; message = "Scanner was not actively scanning." }
    }
    Start-Sleep -Milliseconds 1000
    return @{ ok = $true; wasScanning = $true; title = [VcmScanWin32]::GetWinTitle($Proc.MainWindowHandle) }
}

function Invoke-SaveLog([System.Diagnostics.Process]$Proc, [string]$DestPath, [bool]$Overwrite) {
    if ([string]::IsNullOrWhiteSpace($DestPath)) { throw "OutPath is required for save-log." }
    if ((Test-Path -LiteralPath $DestPath) -and -not $Overwrite) {
        throw "Refusing to overwrite existing .hpl file: $DestPath (use a new filename or -AllowOverwrite)."
    }
    $dir = Split-Path -Parent $DestPath
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $res = Click-TopMenuAndItem $Proc "Log File" "Save Log File As"
    if (-not $res.enabled) {
        throw "Log File -> Save Log File As is disabled (stop scanning first or no log is loaded)."
    }
    Drive-FileDialog -TargetPath $DestPath -Mode 'save'

    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-Path -LiteralPath $DestPath) {
            $l1 = (Get-Item -LiteralPath $DestPath).Length
            Start-Sleep -Milliseconds 300
            $l2 = (Get-Item -LiteralPath $DestPath).Length
            if ($l2 -gt 0 -and $l1 -eq $l2) {
                return @{ ok = $true; path = $DestPath; bytes = $l2 }
            }
        }
    }
    throw "Timed out waiting for saved .hpl file to flush to disk: $DestPath"
}

# === DISPATCH ===
if ($Action -eq 'merge-layout') {
    $out = Invoke-MergeLayout -BaseXml $BaseLayoutPath -GraphsXml $GraphsPath -DestXml $OutPath
    $out | ConvertTo-Json -Depth 4
    exit 0
}

$proc = Get-ScannerProcess
$hwnd = $proc.MainWindowHandle
$title = [VcmScanWin32]::GetWinTitle($hwnd)
$exePath = try { $proc.MainModule.FileName } catch { "" }
$edition = if ($exePath -match "Beta" -or $title -match "Beta") { "Beta" } else { "Stable" }
$vinMatch = [regex]::Match($title, '\b([A-HJ-NPR-Z0-9]{17})\b')
$vin = if ($vinMatch.Success) { $vinMatch.Groups[1].Value } else { "" }

switch ($Action) {
    'status' {
        $result = @{
            ok        = $true
            pid       = $proc.Id
            edition   = $edition
            exePath   = $exePath
            title     = $title
            vin       = $vin
            connected = ($title -match "Connected:")
            offline   = ($title -match "Offline:")
        }
        Capture-ScreenIfRequested $ScreenshotPath
        $result | ConvertTo-Json -Depth 4
    }

    'load-channels' {
        if (-not (Test-Path -LiteralPath $ChannelsPath)) { throw "ChannelsPath not found: $ChannelsPath" }
        $r = Focus-Scanner $proc
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
        $btnCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::Button
        )
        # Channels pane Open Config split button (normalized to 96-DPI logical pixels for 100%-250%+ scaling)
        $dpi = [VcmScanWin32]::GetDpiForWindow($hwnd)
        $scale = if ($dpi -gt 0) { $dpi / 96.0 } else { 1.0 }
        $wr = $root.Current.BoundingRectangle
        $openBtn = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btnCond) |
            Where-Object {
                $br = $_.Current.BoundingRectangle
                $lw = $br.Width / $scale
                $lx = ($br.Left - $wr.Left) / $scale
                $ly = ($br.Top - $wr.Top) / $scale
                $lw -ge 30 -and $lx -ge 0 -and $lx -lt 55 -and $ly -gt 80 -and $ly -lt 160
            } | Select-Object -First 1
        if (-not $openBtn) { throw "Could not locate Channels Open Config button." }
        $br = $openBtn.Current.BoundingRectangle
        [VcmScanWin32]::LeftClick([int]($br.Left + 12), [int]($br.Top + $br.Height / 2))
        Start-Sleep -Milliseconds 300

        if ([VcmScanWin32]::GetWinClass([VcmScanWin32]::GetForegroundWindow()) -ne "#32770") {
            $desk = [System.Windows.Automation.AutomationElement]::RootElement
            $miCond = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::MenuItem
            )
            $openItem = $desk.FindAll([System.Windows.Automation.TreeScope]::Descendants, $miCond) |
                Where-Object { $_.Current.Name -match "Open Channel" } | Select-Object -First 1
            if (-not $openItem) { throw "Open Channel Config popup menu item not found." }
            $or = $openItem.Current.BoundingRectangle
            [VcmScanWin32]::LeftClick([int]($or.Left + $or.Width / 2), [int]($or.Top + $or.Height / 2))
        }
        Drive-FileDialog -TargetPath $ChannelsPath -Mode 'open'
        Capture-ScreenIfRequested $ScreenshotPath
        @{ ok = $true; action = 'load-channels'; channelsPath = $ChannelsPath } | ConvertTo-Json -Depth 4
    }

    'load-layout' {
        if (-not (Test-Path -LiteralPath $LayoutPath)) { throw "LayoutPath not found: $LayoutPath" }
        $res = Click-TopMenuAndItem $proc "Layout" "^Open Layout$"
        if (-not $res.enabled) { throw "Layout -> Open Layout is unavailable." }
        Drive-FileDialog -TargetPath $LayoutPath -Mode 'open'
        Capture-ScreenIfRequested $ScreenshotPath
        @{ ok = $true; action = 'load-layout'; layoutPath = $LayoutPath } | ConvertTo-Json -Depth 4
    }

    'open-log' {
        if (-not (Test-Path -LiteralPath $LogPath)) { throw "LogPath not found: $LogPath" }
        $res = Click-TopMenuAndItem $proc "Log File" "^Open Log File$"
        if (-not $res.enabled) { throw "Log File -> Open Log File is unavailable." }
        Drive-FileDialog -TargetPath $LogPath -Mode 'open'
        $leaf = Split-Path -Leaf $LogPath
        $loaded = $false
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            $tNow = [VcmScanWin32]::GetWinTitle($hwnd)
            if ($tNow -like "*$leaf*") { $loaded = $true; break }
        }
        Capture-ScreenIfRequested $ScreenshotPath
        @{ ok = $loaded; action = 'open-log'; logPath = $LogPath; title = [VcmScanWin32]::GetWinTitle($hwnd) } | ConvertTo-Json -Depth 4
    }

    'connect' {
        $out = Invoke-Connect -Proc $proc -WaitSec $TimeoutSec
        Capture-ScreenIfRequested $ScreenshotPath
        $out | ConvertTo-Json -Depth 4
    }

    'repoll' {
        $out = Invoke-Repoll -Proc $proc -WaitSec $TimeoutSec
        Capture-ScreenIfRequested $ScreenshotPath
        $out | ConvertTo-Json -Depth 4
    }

    'start-scan' {
        $out = Invoke-StartScan -Proc $proc
        Capture-ScreenIfRequested $ScreenshotPath
        $out | ConvertTo-Json -Depth 4
    }

    'stop-scan' {
        $out = Invoke-StopScan -Proc $proc
        Capture-ScreenIfRequested $ScreenshotPath
        $out | ConvertTo-Json -Depth 4
    }

    'save-log' {
        $out = Invoke-SaveLog -Proc $proc -DestPath $OutPath -Overwrite ([bool]$AllowOverwrite)
        Capture-ScreenIfRequested $ScreenshotPath
        $out | ConvertTo-Json -Depth 4
    }

    'connect-and-log' {
        $c = Invoke-Connect -Proc $proc -WaitSec $TimeoutSec
        $rp = Invoke-Repoll -Proc $proc -WaitSec $TimeoutSec
        $sc = Invoke-StartScan -Proc $proc
        Capture-ScreenIfRequested $ScreenshotPath
        @{ ok = $true; action = 'connect-and-log'; connect = $c; repoll = $rp; scan = $sc } | ConvertTo-Json -Depth 5
    }

    'stop-save-analyze' {
        $st = Invoke-StopScan -Proc $proc
        $sv = Invoke-SaveLog -Proc $proc -DestPath $OutPath -Overwrite ([bool]$AllowOverwrite)
        Capture-ScreenIfRequested $ScreenshotPath
        $parser = Join-Path $PSScriptRoot "parse_hpl.ps1"
        Write-Output ("=== SAVED LOG: {0} ({1} bytes) ===" -f $sv.path, $sv.bytes)
        $pArgs = @{ Path = $sv.path; MafStep = $MafStep }
        if ($PostCatOffset -gt 0) { $pArgs.PostCatOffset = $PostCatOffset }
        if (-not [string]::IsNullOrWhiteSpace($ExportCsv)) { $pArgs.ExportCsv = $ExportCsv }
        & $parser @pArgs
    }

    'verify-channels' {
        $r = Focus-Scanner $proc
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
        $itemCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::DataItem
        )
        $treeCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::TreeItem
        )
        $rowCond = New-Object System.Windows.Automation.OrCondition($itemCond, $treeCond)
        $rows = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $rowCond)

        $live = @(); $blank = @(); $unsupported = @()
        foreach ($row in $rows) {
            $rr = $row.Current.BoundingRectangle
            # Left Channels pane only
            if ($rr.Width -le 0 -or ($rr.Left - $r.Left) -gt 460) { continue }
            $cells = $row.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
            $vals = @()
            foreach ($c in $cells) {
                $vp = $null
                if ($c.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$vp)) {
                    $vals += $vp.Current.Value
                } elseif ($c.Current.Name) {
                    $vals += $c.Current.Name
                }
            }
            if ($vals.Count -eq 0 -and $row.Current.Name) { $vals = @($row.Current.Name) }
            $chName = if ($vals.Count -ge 1) { [string]$vals[0] } else { '' }
            $chVal  = if ($vals.Count -ge 2) { [string]$vals[1] } else { '' }
            if ([string]::IsNullOrWhiteSpace($chName)) { continue }
            if ($chVal -match 'Unsupported|Error|Invalid') {
                $unsupported += @{ name = $chName; value = $chVal }
            } elseif ([string]::IsNullOrWhiteSpace($chVal)) {
                $blank += $chName
            } else {
                $live += @{ name = $chName; value = $chVal }
            }
        }
        Capture-ScreenIfRequested $ScreenshotPath
        @{
            ok                = ($unsupported.Count -eq 0)
            action            = 'verify-channels'
            connected         = ($title -match "Connected:")
            liveCount         = $live.Count
            blankCount        = $blank.Count
            unsupportedCount  = $unsupported.Count
            unsupported       = $unsupported
            blankChannels     = $blank
            sampleLive        = @($live | Select-Object -First 10)
        } | ConvertTo-Json -Depth 5
    }
}
