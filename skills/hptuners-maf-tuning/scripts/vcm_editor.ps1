<#
.SYNOPSIS
  Native Windows UI Automation driver for HP Tuners VCM Editor (zero Python required).
  Supports read-back verified 1D/2D table inspection, scalar edits, full-matrix paste,
  and safety-gated Save As without ever overwriting the original .hpt or flashing an ECM.

.DESCRIPTION
  Actions:
    status      - Show running VCM Editor PID, loaded .hpt title, and open table windows.
    nav         - Navigate Category -> Tab -> SubTab and optionally open a Parameter table.
    read-table  - Read all headers and numeric cells directly from an open FlexGrid table.
    set-table   - Set all cells (via scalar -Value & -Mode set|add|mult) OR paste a full
                  1D/2D matrix (-TsvPath), with mandatory dimension & cell readback checks.
    set-scalar  - Set a single scalar Edit control in the current tab and verify readback.
    save-as     - Safety-gated File -> Save As to a brand-new .hpt file (never Ctrl+S).
    apply-batch - Execute a JSON manifest of multiple nav/read/set-table/set-scalar edits +
                  optional safety-gated save-as in ONE fast PowerShell pass with full diff report.
    close-tables- Close open TableEditorForm MDI windows cleanly.

  SAFETY: This script intentionally provides NO Flash / Write Calibration capability.
  Always inspect changes in VCM Editor Compare view before writing to a vehicle.
#>

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'nav', 'read-table', 'set-table', 'set-scalar', 'save-as', 'apply-batch', 'close-tables')]
    [string]$Action,

    [string]$ManifestPath = '',
    [string]$DiffOutPath = '',

    [string]$Category = '',
    [string]$Tab = '',
    [string]$SubTab = '',
    [string]$Group = '',
    [string]$Parameter = '',

    [string]$TableMatch = '',
    [ValidateSet('set', 'add', 'mult')]
    [string]$Mode = 'set',
    [string]$Value = '',
    [string]$TsvPath = '',
    [double]$VerifyTolerance = 0.05,

    [string]$OutPath = '',
    [string]$OutJson = '',
    [string]$OutTsv = '',
    [switch]$AllowOverwrite,
    [switch]$Beta
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms

if (-not ([System.Management.Automation.PSTypeName]'VcmWin32').Type) {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public class VcmWin32 {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, StringBuilder lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, string lParam);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public const uint MOUSEEVENTF_LEFTDOWN = 0x02;
    public const uint MOUSEEVENTF_LEFTUP   = 0x04;
    public const uint WM_CLOSE             = 0x0010;
    public const uint WM_SETTEXT           = 0x000C;
    public const uint WM_GETTEXT           = 0x000D;
    public const uint WM_COMMAND           = 0x0111;
    public const uint EN_CHANGE            = 0x0300;
    public const uint BM_CLICK             = 0x00F5;

    public static IntPtr FindDialogForPid(uint targetPid, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == targetPid && IsWindowVisible(h)) {
                var sb = new StringBuilder(256);
                GetWindowText(h, sb, 256);
                if (sb.ToString() == title) {
                    found = h;
                    return false;
                }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static IntPtr FindEdit1001(IntPtr hDlg) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(hDlg, (h, l) => {
            var sb = new StringBuilder(64);
            GetClassName(h, sb, 64);
            if (sb.ToString() == "Edit" && GetDlgCtrlID(h) == 1001) {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static IntPtr FindButtonByText(IntPtr hDlg, string label) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(hDlg, (h, l) => {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(64);
            GetClassName(h, cls, 64);
            if (cls.ToString() == "Button") {
                var txt = new StringBuilder(64);
                SendMessage(h, WM_GETTEXT, (IntPtr)64, txt);
                if (txt.ToString() == label) {
                    found = h;
                    return false;
                }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static string GetText(IntPtr hWnd) {
        var sb = new StringBuilder(1024);
        SendMessage(hWnd, WM_GETTEXT, (IntPtr)1024, sb);
        return sb.ToString();
    }

    public static void SetEditTextAndNotify(IntPtr hEdit, string text) {
        SendMessage(hEdit, WM_SETTEXT, IntPtr.Zero, text);
        IntPtr parent = GetParent(hEdit);
        if (parent != IntPtr.Zero) {
            int ctrlId = GetDlgCtrlID(hEdit);
            IntPtr wParam = (IntPtr)(((int)EN_CHANGE << 16) | (ctrlId & 0xFFFF));
            SendMessage(parent, WM_COMMAND, wParam, hEdit);
        }
    }
}
"@
}

# Always enable DPI awareness so UIA BoundingRectangle matches physical screen coordinates
[VcmWin32]::SetProcessDPIAware() | Out-Null

function Get-VcmProcess {
    $procs = @(Get-Process -Name 'VCM Editor' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
    if ($procs.Count -eq 0) {
        throw "VCM Editor is not running. Launch VCM Editor (Stable or Beta) with a .hpt file first."
    }
    if ($Beta) {
        $betaProc = $procs | Where-Object {
            $_.MainWindowTitle -match 'Beta' -or ($(try { $_.MainModule.FileName } catch { '' }) -match 'Beta')
        } | Select-Object -First 1
        if ($betaProc) { return $betaProc }
    }
    return $procs[0]
}

function Focus-VcmWindow($proc) {
    if ([VcmWin32]::IsIconic($proc.MainWindowHandle)) {
        [VcmWin32]::ShowWindow($proc.MainWindowHandle, 9) | Out-Null
    }
    [VcmWin32]::SetForegroundWindow($proc.MainWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 120
    try {
        [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
        Start-Sleep -Milliseconds 80
    } catch {
        # Locked/unfocused desktop blocks SendKeys; continue safely via UIA/Win32
    }
}

function Click-RectCenter($rect) {
    if ($rect.IsEmpty -or $rect.Width -le 0 -or $rect.Height -le 0) {
        throw "Cannot click element with empty BoundingRectangle."
    }
    $cx = [int]($rect.Left + $rect.Width / 2.0)
    $cy = [int]($rect.Top + $rect.Height / 2.0)
    [VcmWin32]::SetCursorPos($cx, $cy) | Out-Null
    Start-Sleep -Milliseconds 25
    [VcmWin32]::mouse_event([VcmWin32]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 20
    [VcmWin32]::mouse_event([VcmWin32]::MOUSEEVENTF_LEFTUP, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 90
}

function Get-OpenTableWindows($root) {
    $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'TableEditorForm'
    )
    $wins = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    $list = New-Object System.Collections.ArrayList
    foreach ($w in $wins) { [void]$list.Add($w) }
    if ($list.Count -eq 0) {
        # VCM Editor Beta 5.3.x strips AutomationId='TableEditorForm'; match MDI child Windows containing FlexGrid
        $winCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window
        )
        $fgCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::NameProperty, 'FlexGrid'
        )
        foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $winCond)) {
            if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $fgCond)) {
                [void]$list.Add($w)
            }
        }
    }
    return ,$list
}

function Get-ParameterGroupWindow($root, [string]$expectedName = '') {
    $gw = $root.FindFirst(
        [System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'ParameterGroupForm'))
    )
    if ($gw) { return $gw }
    # VCM Editor Beta 5.3.x strips AutomationId='ParameterGroupForm'; match MDI child Window containing TabItems
    $winCond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window
    )
    $tabCond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem
    )
    $knownCats = @('Engine', 'Engine Diag', 'Trans', 'Trans Diag', 'Fuel Sys', 'System', 'Speedo', 'OS')
    $candidates = @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $winCond))
    if (-not [string]::IsNullOrWhiteSpace($expectedName)) {
        $exact = $candidates | Where-Object { $_.Current.Name -eq $expectedName } | Select-Object -First 1
        if ($exact) { return $exact }
    }
    foreach ($c in $candidates) {
        if ($knownCats -contains $c.Current.Name) { return $c }
    }
    foreach ($c in $candidates) {
        if ($c.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $tabCond)) { return $c }
    }
    return $null
}

function Resolve-TableWindow($root, [string]$matchText) {
    $tables = Get-OpenTableWindows $root
    if ($tables.Count -eq 0) {
        throw "No open TableEditorForm window found in VCM Editor."
    }
    if ([string]::IsNullOrWhiteSpace($matchText)) {
        return $tables[0]
    }
    foreach ($t in $tables) {
        if ($t.Current.Name -like "*$matchText*") {
            return $t
        }
    }
    # Fallback: strip parenthetical qualifiers (e.g., "EQ Ratio (Gas)" -> "EQ Ratio")
    $baseMatch = ($matchText -replace '\s*\([^)]*\)\s*', ' ').Trim()
    if (-not [string]::IsNullOrWhiteSpace($baseMatch) -and $baseMatch -ne $matchText) {
        $hits = @($tables | Where-Object { $_.Current.Name -like "*$baseMatch*" })
        if ($hits.Count -eq 1) { return $hits[0] }
    }
    $names = ($tables | ForEach-Object { $_.Current.Name }) -join '; '
    throw "No open table matched '$matchText'. Open tables: $names"
}

function Read-FlexGrid($tableWin) {
    $grid = $tableWin.FindFirst(
        [System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'FlexGrid'))
    )
    if (-not $grid) {
        throw "FlexGrid not found inside '$($tableWin.Current.Name)'."
    }

    # Try to read unit label on toolStrip1 (or fallback Hyperlink in Beta 5.3.x)
    $units = ''
    $ts1 = $tableWin.FindFirst(
        [System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'toolStrip1'))
    )
    $hlCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Hyperlink)
    $unitLink = if ($ts1) { $ts1.FindFirst([System.Windows.Automation.TreeScope]::Children, $hlCond) } else { $tableWin.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $hlCond) }
    if ($unitLink) { $units = $unitLink.Current.Name }

    $rows = $grid.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
    $matrix = New-Object System.Collections.ArrayList
    foreach ($r in $rows) {
        $cells = $r.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
        $rowVals = New-Object System.Collections.ArrayList
        foreach ($c in $cells) {
            $vp = $null
            if ($c.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$vp)) {
                [void]$rowVals.Add($vp.Current.Value)
            } else {
                [void]$rowVals.Add('')
            }
        }
        [void]$matrix.Add(@($rowVals))
    }

    $colAxis = if ($matrix.Count -gt 0 -and $matrix[0].Count -gt 1) { @($matrix[0][1..($matrix[0].Count - 1)]) } else { @() }
    $rowAxis = @()
    $dataRows = @()
    for ($r = 1; $r -lt $matrix.Count; $r++) {
        $rowAxis += $matrix[$r][0]
        if ($matrix[$r].Count -gt 1) {
            $dataRows += ,(@($matrix[$r][1..($matrix[$r].Count - 1)]))
        } else {
            $dataRows += ,@()
        }
    }

    return [ordered]@{
        title    = $tableWin.Current.Name
        units    = $units
        rowCount = $dataRows.Count
        colCount = $colAxis.Count
        colAxis  = $colAxis
        rowAxis  = $rowAxis
        data     = $dataRows
    }
}

function Parse-NumericCell([string]$s) {
    $clean = ($s -replace ',', '').Trim()
    $d = 0.0
    if ([double]::TryParse($clean, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
        return $d
    }
    return $null
}

$proc = Get-VcmProcess
$root = [System.Windows.Automation.AutomationElement]::FromHandle($proc.MainWindowHandle)

switch ($Action) {
    'status' {
        $tables = Get-OpenTableWindows $root
        $tableNames = @($tables | ForEach-Object { $_.Current.Name })
        $engWin = Get-ParameterGroupWindow $root
        $exePath = try { $proc.MainModule.FileName } catch { '' }
        $edition = if ($exePath -match 'Beta' -or $proc.MainWindowTitle -match 'Beta') { 'Beta' } else { 'Stable' }
        $res = [ordered]@{
            pid             = $proc.Id
            edition         = $edition
            exePath         = $exePath
            windowTitle     = $proc.MainWindowTitle
            activeCategory  = if ($engWin) { $engWin.Current.Name } else { '' }
            openTableCount  = $tableNames.Count
            openTables      = $tableNames
        }
        Write-Output ($res | ConvertTo-Json -Depth 5)
    }

    'close-tables' {
        $tables = Get-OpenTableWindows $root
        $closed = @()
        foreach ($t in $tables) {
            $closed += $t.Current.Name
            $hwnd = [IntPtr]$t.Current.NativeWindowHandle
            if ($hwnd -ne [IntPtr]::Zero) {
                [VcmWin32]::PostMessage($hwnd, [VcmWin32]::WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
            }
        }
        Start-Sleep -Milliseconds 250
        Write-Output (@{ closedCount = $closed.Count; closed = $closed } | ConvertTo-Json -Depth 4)
    }

    'nav' {
        Focus-VcmWindow $proc

        if (-not [string]::IsNullOrWhiteSpace($Category)) {
            $tsEdit = $root.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'toolStripEdit'))
            )
            $catCtrl = $null
            if ($tsEdit) {
                $catCtrl = $tsEdit.FindFirst(
                    [System.Windows.Automation.TreeScope]::Children,
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Category))
                )
            }
            if (-not $catCtrl) {
                # VCM Editor Beta 5.3.x removes AutomationId='toolStripEdit'; toggleable toolbar items are Button (unchecked) or CheckBox (checked)
                $catCtrl = $root.FindFirst(
                    [System.Windows.Automation.TreeScope]::Descendants,
                    (New-Object System.Windows.Automation.AndCondition(
                        (New-Object System.Windows.Automation.OrCondition(
                            (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)),
                            (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox))
                        )),
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Category))
                    ))
                )
            }
            if (-not $catCtrl) { throw "Category '$Category' button not found on toolbar." }
            # Only click if it isn't already the active checked Category window (clicking a CheckBox toggles it closed!)
            $alreadyOpen = Get-ParameterGroupWindow $root $Category
            if (-not ($alreadyOpen -and $alreadyOpen.Current.Name -eq $Category)) {
                Click-RectCenter $catCtrl.Current.BoundingRectangle
                Start-Sleep -Milliseconds 350
            }
        }

        $groupWin = Get-ParameterGroupWindow $root $Category
        if (-not $groupWin) { throw "ParameterGroupForm not visible." }

        if (-not [string]::IsNullOrWhiteSpace($Tab)) {
            $tabItem = $groupWin.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.AndCondition(
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)),
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Tab))
                ))
            )
            if (-not $tabItem) { throw "Tab '$Tab' not found in '$($groupWin.Current.Name)'." }
            $tabItem.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 300
        }

        if (-not [string]::IsNullOrWhiteSpace($SubTab)) {
            $subTabs = $groupWin.FindAll(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.AndCondition(
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)),
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $SubTab))
                ))
            )
            if ($subTabs.Count -eq 0) { throw "SubTab '$SubTab' not found." }
            # Pick the first matching sub-tab (or second if top-level Tab shared the same name, e.g. Airflow -> Airflow)
            $pick = $subTabs[0]
            if ($subTabs.Count -gt 1 -and $SubTab -eq $Tab) { $pick = $subTabs[1] }
            $pick.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 300
        }

        if (-not [string]::IsNullOrWhiteSpace($Parameter)) {
            $labels = $groupWin.FindAll(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.AndCondition(
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'label1')),
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Parameter))
                ))
            )
            if ($labels.Count -eq 0) {
                # VCM Editor Beta 5.3.x strips AutomationId='label1'; match Text by Name directly
                $labels = $groupWin.FindAll(
                    [System.Windows.Automation.TreeScope]::Descendants,
                    (New-Object System.Windows.Automation.AndCondition(
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Text)),
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Parameter))
                    ))
                )
            }
            if ($labels.Count -eq 0) { throw "Parameter '$Parameter' not found on current tab." }

            $chosen = $labels[0]
            if (-not [string]::IsNullOrWhiteSpace($Group) -and $labels.Count -gt 1) {
                # Find the group header text and choose the label closest below it
                $grpHeader = $groupWin.FindFirst(
                    [System.Windows.Automation.TreeScope]::Descendants,
                    (New-Object System.Windows.Automation.AndCondition(
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Text)),
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Group))
                    ))
                )
                if ($grpHeader) {
                    $gRect = $grpHeader.Current.BoundingRectangle
                    $bestDist = [double]::MaxValue
                    foreach ($lbl in $labels) {
                        $r = $lbl.Current.BoundingRectangle
                        if ($r.Top -ge $gRect.Top - 5) {
                            $dist = [Math]::Sqrt([Math]::Pow($r.Left - $gRect.Left, 2) + [Math]::Pow($r.Top - $gRect.Top, 2))
                            if ($dist -lt $bestDist) { $bestDist = $dist; $chosen = $lbl }
                        }
                    }
                }
            }
            Click-RectCenter $chosen.Current.BoundingRectangle
            Start-Sleep -Milliseconds 450
            $tables = Get-OpenTableWindows $root
            Write-Output (@{
                category   = $groupWin.Current.Name
                opened     = $Parameter
                openTables = @($tables | ForEach-Object { $_.Current.Name })
            } | ConvertTo-Json -Depth 4)
        } else {
            # Discovery mode: list visible parameter labels and tabs
            $all = $groupWin.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
            $params = @()
            $textFallback = @()
            $tabs = @()
            foreach ($e in $all) {
                if ($e.Current.AutomationId -eq 'label1' -and $e.Current.Name) { $params += $e.Current.Name }
                elseif ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::TabItem -and $e.Current.Name) { $tabs += $e.Current.Name }
                elseif ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Text -and $e.Current.Name) { $textFallback += $e.Current.Name }
            }
            if ($params.Count -eq 0) { $params = $textFallback }
            Write-Output (@{
                category   = $groupWin.Current.Name
                tabs       = $tabs
                parameters = $params
            } | ConvertTo-Json -Depth 4)
        }
    }

    'read-table' {
        $tblWin = Resolve-TableWindow $root $TableMatch
        $data = Read-FlexGrid $tblWin
        if (-not [string]::IsNullOrWhiteSpace($OutJson)) {
            [System.IO.File]::WriteAllText($OutJson, ($data | ConvertTo-Json -Depth 10), $utf8NoBom)
        }
        if (-not [string]::IsNullOrWhiteSpace($OutTsv)) {
            $lines = New-Object System.Collections.ArrayList
            foreach ($r in $data.data) { [void]$lines.Add(($r -join "`t")) }
            [System.IO.File]::WriteAllText($OutTsv, ($lines -join "`r`n"), $utf8NoBom)
        }
        Write-Output ($data | ConvertTo-Json -Depth 10)
    }

    'set-table' {
        Focus-VcmWindow $proc
        $tblWin = Resolve-TableWindow $root $TableMatch
        $before = Read-FlexGrid $tblWin

        $grid = $tblWin.FindFirst(
            [System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'FlexGrid'))
        )

        $expectedMatrix = $null

        if (-not [string]::IsNullOrWhiteSpace($TsvPath)) {
            if (-not (Test-Path $TsvPath)) { throw "TSV file not found: $TsvPath" }
            $rawLines = Get-Content $TsvPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            $parsedRows = @()
            foreach ($ln in $rawLines) {
                $cols = $ln -split "`t"
                $parsedRows += ,$cols
            }
            if ($parsedRows.Count -ne $before.rowCount) {
                throw "DIMENSION MISMATCH ABORT: TSV has $($parsedRows.Count) row(s), but live table '$($before.title)' has $($before.rowCount) data row(s)."
            }
            for ($r = 0; $r -lt $parsedRows.Count; $r++) {
                if ($parsedRows[$r].Count -ne $before.colCount) {
                    throw "DIMENSION MISMATCH ABORT: TSV row $r has $($parsedRows[$r].Count) col(s), but live table '$($before.title)' has $($before.colCount) data col(s)."
                }
            }
            $expectedMatrix = $parsedRows

            # Put exact TSV on clipboard, click top-left data cell (Column 1 Row 1), and Ctrl+V
            $tsvText = ($rawLines -join "`r`n")
            [System.Windows.Forms.Clipboard]::SetText($tsvText)
            $topLeft = $grid.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Column 1 Row 1'))
            )
            if (-not $topLeft) { throw "Top-left data cell 'Column 1 Row 1' not found." }
            Click-RectCenter $topLeft.Current.BoundingRectangle
            Start-Sleep -Milliseconds 120
            [System.Windows.Forms.SendKeys]::SendWait('^v')
            Start-Sleep -Milliseconds 450
        } elseif (-not [string]::IsNullOrWhiteSpace($Value)) {
            $numVal = Parse-NumericCell $Value
            if ($null -eq $numVal) { throw "Invalid numeric -Value '$Value'." }

            # Compute expected matrix from BEFORE values
            $expectedMatrix = @()
            for ($r = 0; $r -lt $before.rowCount; $r++) {
                $erow = @()
                for ($c = 0; $c -lt $before.colCount; $c++) {
                    $b = Parse-NumericCell $before.data[$r][$c]
                    if ($Mode -eq 'set')  { $erow += $numVal }
                    elseif ($Mode -eq 'add')  { $erow += ($b + $numVal) }
                    elseif ($Mode -eq 'mult') { $erow += ($b * $numVal) }
                }
                $expectedMatrix += ,$erow
            }

            # Click Column 0 Row 0 to select all data cells
            $corner = $grid.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Column 0 Row 0'))
            )
            if (-not $corner) { throw "Corner cell 'Column 0 Row 0' not found." }
            Click-RectCenter $corner.Current.BoundingRectangle
            Start-Sleep -Milliseconds 150

            $ts1 = $tblWin.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'toolStrip1'))
            )
            $ts1Children = $ts1.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
            $editIdx = -1
            for ($i = 0; $i -lt $ts1Children.Count; $i++) {
                if ($ts1Children[$i].Current.ControlType -eq [System.Windows.Automation.ControlType]::Edit) { $editIdx = $i; break }
            }
            if ($editIdx -lt 3) { throw "Could not locate toolbar Edit and =/+/x buttons." }

            $ts1Children[$editIdx].GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Value)
            Start-Sleep -Milliseconds 120

            $btnOffset = switch ($Mode) { 'set' { 3 } 'add' { 2 } 'mult' { 1 } }
            Click-RectCenter $ts1Children[$editIdx - $btnOffset].Current.BoundingRectangle
            Start-Sleep -Milliseconds 400
        } else {
            throw "Specify either -Value (with -Mode set|add|mult) or -TsvPath."
        }

        # Mandatory AFTER readback verification
        $after = Read-FlexGrid $tblWin
        $mismatches = New-Object System.Collections.ArrayList
        $totalCells = $after.rowCount * $after.colCount
        for ($r = 0; $r -lt $after.rowCount; $r++) {
            for ($c = 0; $c -lt $after.colCount; $c++) {
                $exp = Parse-NumericCell ([string]$expectedMatrix[$r][$c])
                $act = Parse-NumericCell ([string]$after.data[$r][$c])
                if ($null -eq $exp -or $null -eq $act -or [Math]::Abs($act - $exp) -gt $VerifyTolerance) {
                    [void]$mismatches.Add([ordered]@{
                        row = $r; col = $c
                        rowLabel = $after.rowAxis[$r]; colLabel = $after.colAxis[$c]
                        expected = $expectedMatrix[$r][$c]; actual = $after.data[$r][$c]
                    })
                }
            }
        }

        $report = [ordered]@{
            title          = $after.title
            units          = $after.units
            totalCells     = $totalCells
            verified       = ($mismatches.Count -eq 0)
            mismatchCount  = $mismatches.Count
            mismatches     = @($mismatches | Select-Object -First 15)
            beforeFirstRow = if ($before.data.Count -gt 0) { $before.data[0] } else { @() }
            afterFirstRow  = if ($after.data.Count -gt 0)  { $after.data[0] } else { @() }
        }
        Write-Output ($report | ConvertTo-Json -Depth 8)
        if ($mismatches.Count -gt 0) {
            throw "VERIFICATION FAILED: $($mismatches.Count) cell(s) exceeded tolerance $VerifyTolerance."
        }
    }

    'set-scalar' {
        if ([string]::IsNullOrWhiteSpace($Parameter) -or [string]::IsNullOrWhiteSpace($Value)) {
            throw "set-scalar requires -Parameter and -Value."
        }
        Focus-VcmWindow $proc
        $groupWin = Get-ParameterGroupWindow $root $Category
        if (-not $groupWin) { throw "ParameterGroupForm not visible." }

        $lbl = $groupWin.FindFirst(
            [System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.AndCondition(
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'label1')),
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $Parameter))
            ))
        )
        if (-not $lbl) { throw "Scalar label '$Parameter' not found." }
        $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
        $parent = $walker.GetParent($lbl)
        $edit = $parent.FindFirst(
            [System.Windows.Automation.TreeScope]::Children,
            (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Edit))
        )
        if (-not $edit) { throw "No scalar Edit control paired with '$Parameter'." }
        $vp = $edit.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        $beforeVal = $vp.Current.Value
        $vp.SetValue($Value)
        Start-Sleep -Milliseconds 150
        [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
        Start-Sleep -Milliseconds 150
        $afterVal = $vp.Current.Value
        Write-Output (@{
            parameter = $Parameter
            before    = $beforeVal
            after     = $afterVal
            verified  = ($afterVal -eq $Value -or ((Parse-NumericCell $afterVal) -eq (Parse-NumericCell $Value)))
        } | ConvertTo-Json -Depth 4)
    }

    'save-as' {
        if ([string]::IsNullOrWhiteSpace($OutPath)) {
            throw "save-as requires -OutPath '<absolute-path.hpt>'."
        }
        if (-not $OutPath.EndsWith('.hpt', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "OutPath must end with .hpt: $OutPath"
        }
        if ((Test-Path $OutPath) -and (-not $AllowOverwrite)) {
            throw "SAFETY ABORT: '$OutPath' already exists. Choose a new versioned filename or pass -AllowOverwrite explicitly."
        }

        $origTitle = $proc.MainWindowTitle
        Focus-VcmWindow $proc

        # Open File -> Save As (fast click on active desktop, automatic UIA Expand + background runspace Invoke fallback on locked desktop)
        $fileMenu = $root.FindFirst(
            [System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.AndCondition(
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)),
                (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'File'))
            ))
        )
        if (-not $fileMenu) { throw "File menu not found." }

        $bgPs = $null
        $saveMode = 'active'
        $hDlg = [IntPtr]::Zero

        # Attempt 1: Active-desktop non-blocking menu click
        try {
            Click-RectCenter $fileMenu.Current.BoundingRectangle
            Start-Sleep -Milliseconds 250
            $desk = [System.Windows.Automation.AutomationElement]::RootElement
            $saveAsItem = $desk.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.AndCondition(
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)),
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Save As'))
                ))
            )
            if (-not $saveAsItem) {
                $saveAsItem = $desk.FindFirst(
                    [System.Windows.Automation.TreeScope]::Descendants,
                    (New-Object System.Windows.Automation.AndCondition(
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)),
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Save As...'))
                    ))
                )
            }
            if ($saveAsItem) {
                Click-RectCenter $saveAsItem.Current.BoundingRectangle
                for ($i = 0; $i -lt 15; $i++) {
                    Start-Sleep -Milliseconds 200
                    $hDlg = [VcmWin32]::FindDialogForPid([uint32]$proc.Id, 'Save As')
                    if ($hDlg -ne [IntPtr]::Zero) { break }
                }
            }
        } catch {
            $hDlg = [IntPtr]::Zero
        }

        # Attempt 2: Locked/unfocused desktop fallback (UIA ExpandCollapse + non-blocking background runspace Invoke)
        if ($hDlg -eq [IntPtr]::Zero) {
            $saveMode = 'win32-fallback'
            $expPat = $null
            if ($fileMenu.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$expPat)) {
                $expPat.Expand()
                Start-Sleep -Milliseconds 300
            }
            $desk = [System.Windows.Automation.AutomationElement]::RootElement
            $saveAsItem = $desk.FindFirst(
                [System.Windows.Automation.TreeScope]::Descendants,
                (New-Object System.Windows.Automation.AndCondition(
                    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)),
                    (New-Object System.Windows.Automation.OrCondition(
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Save As')),
                        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Save As...'))
                    ))
                ))
            )
            if (-not $saveAsItem) { throw "Save As menu item not found (active click and UIA Expand fallback both failed)." }
            $bgPs = [PowerShell]::Create()
            [void]$bgPs.AddScript({
                param($item)
                Add-Type -AssemblyName UIAutomationClient
                Add-Type -AssemblyName UIAutomationTypes
                $inv = $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                $inv.Invoke()
            }).AddArgument($saveAsItem)
            $null = $bgPs.BeginInvoke()

            for ($i = 0; $i -lt 25; $i++) {
                Start-Sleep -Milliseconds 200
                $hDlg = [VcmWin32]::FindDialogForPid([uint32]$proc.Id, 'Save As')
                if ($hDlg -ne [IntPtr]::Zero) { break }
            }
        }

        try {
            if ($hDlg -eq [IntPtr]::Zero) { throw "Save As dialog did not open." }

            $hEdit = [VcmWin32]::FindEdit1001($hDlg)
            if ($hEdit -eq [IntPtr]::Zero) { throw "File name Edit(1001) not found in Save As dialog." }

            [VcmWin32]::SetForegroundWindow($hDlg) | Out-Null
            Start-Sleep -Milliseconds 220

            # Populate Edit(1001): try real clipboard paste on active desktop, auto-fallback to pure Win32 WM_SETTEXT + EN_CHANGE on locked desktop
            if ($saveMode -eq 'active') {
                try {
                    [System.Windows.Forms.Clipboard]::SetText($OutPath)
                    [System.Windows.Forms.SendKeys]::SendWait('%n')
                    Start-Sleep -Milliseconds 150
                    [System.Windows.Forms.SendKeys]::SendWait('^a')
                    Start-Sleep -Milliseconds 100
                    [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}')
                    Start-Sleep -Milliseconds 100
                    [System.Windows.Forms.SendKeys]::SendWait('^v')
                    Start-Sleep -Milliseconds 250
                } catch {
                    $saveMode = 'win32-fallback'
                }
            }
            if ([VcmWin32]::GetText($hEdit) -ne $OutPath) {
                $saveMode = 'win32-fallback'
                [VcmWin32]::SetEditTextAndNotify($hEdit, $OutPath)
                Start-Sleep -Milliseconds 200
            }

            # HARD SAFETY GATE: verify Edit(1001) equals exact OutPath before committing Save
            $actualText = [VcmWin32]::GetText($hEdit)
            if ($actualText -ne $OutPath) {
                throw "SAFETY ABORT: Save As Edit(1001) read back '$actualText' instead of '$OutPath'!"
            }

            # Commit Save: prefer pure Win32 BM_CLICK on '&Save' (works on both active and locked desktops)
            $hSaveBtn = [VcmWin32]::FindButtonByText($hDlg, '&Save')
            if ($hSaveBtn -ne [IntPtr]::Zero) {
                [VcmWin32]::PostMessage($hSaveBtn, [VcmWin32]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
            } else {
                [System.Windows.Forms.SendKeys]::SendWait('%s')
            }

            # Wait for Confirm Save As (only click Yes if AllowOverwrite) or completion
            for ($i = 0; $i -lt 25; $i++) {
                Start-Sleep -Milliseconds 250
                $hConf = [VcmWin32]::FindDialogForPid([uint32]$proc.Id, 'Confirm Save As')
                if ($hConf -ne [IntPtr]::Zero) {
                    if ($AllowOverwrite) {
                        $hYes = [VcmWin32]::FindButtonByText($hConf, '&Yes')
                        if ($hYes -ne [IntPtr]::Zero) { [VcmWin32]::PostMessage($hYes, [VcmWin32]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
                    } else {
                        $hNo = [VcmWin32]::FindButtonByText($hConf, '&No')
                        if ($hNo -ne [IntPtr]::Zero) { [VcmWin32]::PostMessage($hNo, [VcmWin32]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
                        throw "SAFETY ABORT: Confirm Save As popped up unexpectedly; clicked No to protect existing file."
                    }
                }
                $pNow = Get-Process -Id $proc.Id -ErrorAction SilentlyContinue
                if ((Test-Path $OutPath) -and $pNow.MainWindowTitle -like "*$([System.IO.Path]::GetFileName($OutPath))*") {
                    break
                }
            }
        } finally {
            if ($bgPs) { try { $bgPs.Dispose() } catch {} }
        }

        if (-not (Test-Path $OutPath)) {
            throw "Save As did not create expected file: $OutPath"
        }
        $savedInfo = Get-Item $OutPath
        $pFinal = Get-Process -Id $proc.Id
        Write-Output (@{
            saved           = $true
            saveMode        = $saveMode
            previousTitle   = $origTitle
            newTitle        = $pFinal.MainWindowTitle
            path            = $savedInfo.FullName
            sizeBytes       = $savedInfo.Length
            lastWriteTime   = $savedInfo.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
        } | ConvertTo-Json -Depth 4)
    }

    'apply-batch' {
        if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath)) {
            throw "apply-batch requires an existing -ManifestPath '<batch.json>'."
        }
        $manifest = Get-Content -Raw -LiteralPath $ManifestPath | ConvertFrom-Json
        $ops = @($manifest.edits)
        if ($ops.Count -eq 0) { throw "Manifest contains no 'edits' entries." }

        $scriptSelf = $MyInvocation.MyCommand.Path
        $batchResults = New-Object System.Collections.ArrayList
        $diffLines = New-Object System.Collections.ArrayList
        [void]$diffLines.Add("# VCM Editor Batch Calibration Diff")
        [void]$diffLines.Add("- **Source Window:** $($proc.MainWindowTitle)")
        [void]$diffLines.Add("- **Executed:** $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
        [void]$diffLines.Add("")

        foreach ($op in $ops) {
            # 1) Navigate to target table/parameter
            $navArgs = @{ Action = 'nav' }
            if ($Beta) { $navArgs.Beta = $true }
            if ($op.category)  { $navArgs.Category  = [string]$op.category }
            if ($op.tab)       { $navArgs.Tab       = [string]$op.tab }
            if ($op.subTab)    { $navArgs.SubTab    = [string]$op.subTab }
            if ($op.group)     { $navArgs.Group     = [string]$op.group }
            if ($op.parameter) { $navArgs.Parameter = [string]$op.parameter }
            $navJson = (& $scriptSelf @navArgs) -join "`n"
            $navObj = try { $navJson | ConvertFrom-Json } catch { $null }

            if ($op.type -eq 'scalar') {
                $scArgs = @{ Action = 'set-scalar'; Parameter = [string]$op.parameter; Value = [string]$op.value }
                if ($Beta) { $scArgs.Beta = $true }
                $scJson = (& $scriptSelf @scArgs) -join "`n"
                $scObj = $scJson | ConvertFrom-Json
                if (-not $scObj.verified) { throw "Batch ABORT: Scalar '$($op.parameter)' readback failed!" }
                [void]$batchResults.Add($scObj)
                [void]$diffLines.Add("## Scalar: $($op.parameter)")
                [void]$diffLines.Add("- Before: ``$($scObj.before)`` -> After: ``$($scObj.after)`` (Verified: ``$($scObj.verified)``)")
                [void]$diffLines.Add("")
            } else {
                $tMatch = if ($op.tableMatch) {
                    [string]$op.tableMatch
                } elseif ($navObj -and $navObj.openTables -and @($navObj.openTables).Count -eq 1) {
                    [string]@($navObj.openTables)[0]
                } else {
                    [string]$op.parameter
                }
                # Read BEFORE
                $rdArgs = @{ Action = 'read-table'; TableMatch = $tMatch }
                if ($Beta) { $rdArgs.Beta = $true }
                if ($op.outBeforeTsv) { $rdArgs.OutTsv = [string]$op.outBeforeTsv }
                $beforeObj = ((& $scriptSelf @rdArgs) -join "`n") | ConvertFrom-Json

                # Apply Edit with mandatory readback
                $stArgs = @{ Action = 'set-table'; TableMatch = $tMatch }
                if ($Beta) { $stArgs.Beta = $true }
                if ($op.tsvPath) { $stArgs.TsvPath = [string]$op.tsvPath }
                else {
                    $stArgs.Mode = if ($op.mode) { [string]$op.mode } else { 'set' }
                    $stArgs.Value = [string]$op.value
                }
                if ($op.tolerance) { $stArgs.VerifyTolerance = [double]$op.tolerance }
                $afterObj = ((& $scriptSelf @stArgs) -join "`n") | ConvertFrom-Json
                if (-not $afterObj.verified) { throw "Batch ABORT: Table '$tMatch' readback failed (mismatches=$($afterObj.mismatchCount))!" }

                [void]$batchResults.Add([ordered]@{
                    table    = $beforeObj.tableTitle
                    units    = $beforeObj.units
                    rows     = $beforeObj.rows
                    cols     = $beforeObj.cols
                    verified = $afterObj.verified
                    mismatches = $afterObj.mismatchCount
                })
                [void]$diffLines.Add("## Table: $($beforeObj.tableTitle) ($($beforeObj.units))")
                [void]$diffLines.Add("- Dimensions: ``$($beforeObj.rows) x $($beforeObj.cols)`` | Verified: ``$($afterObj.verified)`` | Mismatches: ``$($afterObj.mismatchCount)``")
                [void]$diffLines.Add("")

                # Close table cleanly before next op
                $clArgs = @{ Action = 'close-tables' }
                if ($Beta) { $clArgs.Beta = $true }
                $null = & $scriptSelf @clArgs
            }
        }

        $saveResult = $null
        if ($manifest.saveAsPath) {
            $svArgs = @{ Action = 'save-as'; OutPath = [string]$manifest.saveAsPath }
            if ($Beta) { $svArgs.Beta = $true }
            if ($AllowOverwrite) { $svArgs.AllowOverwrite = $true }
            $saveResult = ((& $scriptSelf @svArgs) -join "`n") | ConvertFrom-Json
            [void]$diffLines.Add("## Saved Revision")
            [void]$diffLines.Add("- Path: ``$($saveResult.path)`` ($($saveResult.sizeBytes) bytes)")
        }

        $diffPath = if (-not [string]::IsNullOrWhiteSpace($DiffOutPath)) { $DiffOutPath } elseif ($manifest.diffOutPath) { [string]$manifest.diffOutPath } else { '' }
        if ($diffPath) {
            [System.IO.File]::WriteAllText($diffPath, ($diffLines -join "`r`n"), $utf8NoBom)
        }

        Write-Output (@{
            ok          = $true
            action      = 'apply-batch'
            editsApplied = $batchResults.Count
            results     = @($batchResults)
            saved       = $saveResult
            diffReport  = $diffPath
        } | ConvertTo-Json -Depth 6)
    }
}
