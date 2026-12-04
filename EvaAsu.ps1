# ======================================================================
#   EvaAsu  -  Beyond Digital.        Windows Optimizer (GUI)
#   Run via EvaAsu.vbs (no console) or:  powershell -ExecutionPolicy Bypass -File EvaAsu.ps1
# ======================================================================
param(
    [switch]$Worker,
    [string]$Ids = '',
    [switch]$Undo,
    [switch]$Restore,
    [string]$LogFile = ''
)

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$script:EvaFile = $PSCommandPath
$script:Ver = '2.0'
$script:LogFile = $LogFile

# ---------------------------------------------------------------- admin / console
if (-not $Worker) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        if ($PSCommandPath) {
            Start-Process -FilePath powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',"`"$PSCommandPath`"")
        }
        return
    }
    if (-not $env:WT_SESSION) {
        try {
            Add-Type -Namespace EvaCon -Name Win -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int c);'
            [void][EvaCon.Win]::ShowWindow([EvaCon.Win]::GetConsoleWindow(), 0)
        } catch {}
    }
}

# ------------------------------------------------------------------ logging
function Say([string]$m) {
    if ($script:LogFile) {
        try { [IO.File]::AppendAllText($script:LogFile, $m + "`r`n", (New-Object System.Text.UTF8Encoding($false))) } catch {}
    }
}
filter Say-Out {
    $s = ("$_" -replace "`0", '').Trim()
    if ($s -match '[A-Za-z0-9]' -and $s -notmatch '[█▒]') { Say $s }
}

# ------------------------------------------------------------------ helpers
function HexToInt([string]$h) { [BitConverter]::ToInt32([BitConverter]::GetBytes([Convert]::ToUInt32($h, 16)), 0) }
function Set-Reg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
}
function Remove-Reg([string]$Path, [string]$Name) { Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction SilentlyContinue }
function Remove-Key([string]$Path) { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue }
function X { $exe = $args[0]; $rest = @($args | Select-Object -Skip 1); & $exe @rest 2>&1 | Out-Null }
function Svc-Off([string[]]$names) { foreach ($s in $names) { X sc.exe stop $s; X sc.exe config $s start= disabled } }
function Svc-Set([string]$n, [string]$mode) { X sc.exe config $n start= $mode }
function Task-Set([string[]]$tasks, [bool]$enable) {
    foreach ($t in $tasks) { if ($enable) { X schtasks.exe /change /tn $t /enable } else { X schtasks.exe /change /tn $t /disable } }
}
function Test-Winget { if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'winget not found - install "App Installer" from Microsoft Store' } }
function Install-WingetApp([string]$id) {
    Test-Winget
    winget install -e --id $id --accept-package-agreements --accept-source-agreements 2>&1 | Say-Out
    if ($LASTEXITCODE -ne 0) { throw "winget exit code $LASTEXITCODE" }
}
function Uninstall-WingetApp([string]$id) {
    Test-Winget
    winget uninstall -e --id $id 2>&1 | Say-Out
    if ($LASTEXITCODE -ne 0) { throw "winget exit code $LASTEXITCODE" }
}
function Restart-EvaExplorer {
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}
function New-EvaRestorePoint {
    try {
        Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' SystemRestorePointCreationFrequency 0
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description 'EvaAsu' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Say 'restore point created'
    } catch { Say ('could not create restore point: ' + $_.Exception.Message) }
}

function Free-EvaRam {
    if (-not ('EvaMem.N' -as [type])) {
        Add-Type -Namespace EvaMem -Name N -MemberDefinition @'
[DllImport("ntdll.dll")] public static extern int NtSetSystemInformation(int cls, IntPtr info, int len);
[DllImport("advapi32.dll", SetLastError=true)] public static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
[DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern bool LookupPrivilegeValue(string sys, string name, out long luid);
[DllImport("advapi32.dll", SetLastError=true)] public static extern bool AdjustTokenPrivileges(IntPtr tok, bool dis, ref TokPriv tp, int len, IntPtr prev, IntPtr relen);
[StructLayout(LayoutKind.Sequential, Pack=1)] public struct TokPriv { public int Count; public long Luid; public int Attr; }
'@
    }
    $before = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
    $tok = [IntPtr]::Zero
    [void][EvaMem.N]::OpenProcessToken([System.Diagnostics.Process]::GetCurrentProcess().Handle, 0x28, [ref]$tok)
    $luid = [long]0
    [void][EvaMem.N]::LookupPrivilegeValue($null, 'SeProfileSingleProcessPrivilege', [ref]$luid)
    $tp = New-Object 'EvaMem.N+TokPriv'
    $tp.Count = 1; $tp.Luid = $luid; $tp.Attr = 2
    [void][EvaMem.N]::AdjustTokenPrivileges($tok, $false, [ref]$tp, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    foreach ($cmd in 2, 3, 4) {
        $ptr = [Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($ptr, $cmd)
        [void][EvaMem.N]::NtSetSystemInformation(80, $ptr, 4)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)
    }
    Start-Sleep -Milliseconds 400
    $after = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
    [math]::Max(0, [math]::Round(($after - $before) / 1024))
}

function Set-EvaWallpaper {
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    if (-not ('EvaWall.W' -as [type])) {
        Add-Type -Namespace EvaWall -Name W -MemberDefinition '[DllImport("user32.dll",CharSet=CharSet.Auto)] public static extern int SystemParametersInfo(int a,int b,string c,int d);'
    }
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $w = [Math]::Max(1920, $b.Width); $h = [Math]::Max(1080, $b.Height)
    $dir = "$env:ProgramData\EvaAsu"; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $file = "$dir\EvaAsu-wallpaper.png"
    $bmp = New-Object System.Drawing.Bitmap -ArgumentList $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect = New-Object System.Drawing.Rectangle -ArgumentList 0, 0, $w, $h
    $c1 = [System.Drawing.Color]::FromArgb(255, 11, 11, 18)
    $c2 = [System.Drawing.Color]::FromArgb(255, 44, 18, 90)
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush -ArgumentList $rect, $c1, $c2, ([single]35)
    $g.FillRectangle($lg, $rect)
    $gp = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp.AddEllipse([int]($w * 0.30), [int]($h * 0.10), [int]($w * 0.75), [int]($h * 0.95))
    $pg = New-Object System.Drawing.Drawing2D.PathGradientBrush -ArgumentList $gp
    $pg.CenterColor = [System.Drawing.Color]::FromArgb(120, 139, 61, 255)
    $pg.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 139, 61, 255))
    $g.FillPath($pg, $gp)
    $pen = New-Object System.Drawing.Pen -ArgumentList ([System.Drawing.Color]::FromArgb(14, 182, 111, 255)), ([single]1)
    for ($x = 0; $x -lt $w; $x += 90) { $g.DrawLine($pen, $x, 0, $x, $h) }
    for ($y = 0; $y -lt $h; $y += 90) { $g.DrawLine($pen, 0, $y, $w, $y) }
    $font = New-Object System.Drawing.Font -ArgumentList 'Georgia', ([single]($h / 7)), ([System.Drawing.FontStyle]::Bold)
    $tb = New-Object System.Drawing.SolidBrush -ArgumentList ([System.Drawing.Color]::FromArgb(30, 182, 111, 255))
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rf = New-Object System.Drawing.RectangleF -ArgumentList 0, 0, ([single]$w), ([single]$h)
    $g.DrawString('EvaAsu', $font, $tb, $rf, $sf)
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose(); $lg.Dispose(); $pg.Dispose(); $pen.Dispose(); $font.Dispose(); $tb.Dispose()
    $cur = (Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name Wallpaper -ErrorAction SilentlyContinue).Wallpaper
    if ($cur -and ($cur -ne $file)) { Set-Reg 'HKCU:\Software\EvaAsu' PrevWallpaper $cur 'String' }
    Set-Reg 'HKCU:\Control Panel\Desktop' WallpaperStyle '10' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' TileWallpaper '0' 'String'
    [void][EvaWall.W]::SystemParametersInfo(20, 0, $file, 3)
}
function Restore-EvaWallpaper {
    if (-not ('EvaWall.W' -as [type])) {
        Add-Type -Namespace EvaWall -Name W -MemberDefinition '[DllImport("user32.dll",CharSet=CharSet.Auto)] public static extern int SystemParametersInfo(int a,int b,string c,int d);'
    }
    $prev = (Get-ItemProperty 'HKCU:\Software\EvaAsu' -Name PrevWallpaper -ErrorAction SilentlyContinue).PrevWallpaper
    if (-not $prev) { $prev = '' }
    [void][EvaWall.W]::SystemParametersInfo(20, 0, $prev, 3)
}

# ------------------------------------------------------- tweak registry
$script:Tweaks = @()
function Add-Tweak {
    param([string]$Cat, [string]$Name, [string]$Desc, [string[]]$Tags = @(), [switch]$Warn, [scriptblock]$Apply, [scriptblock]$Undo)
    $id = "$Cat-$($script:Tweaks.Count)"
    $script:Tweaks += [pscustomobject]@{ Id = $id; Cat = $Cat; Name = $Name; Desc = $Desc; Tags = $Tags; Warn = [bool]$Warn; Apply = $Apply; Undo = $Undo }
}

$guidRx = '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})'
$TelemetryTasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector'
)
$BloatApps = @('Microsoft.BingNews','Microsoft.BingWeather','Microsoft.GetHelp','Microsoft.Getstarted',
    'Microsoft.MicrosoftSolitaireCollection','Microsoft.WindowsFeedbackHub','Microsoft.MixedReality.Portal',
    'Microsoft.SkypeApp','Clipchamp.Clipchamp','MicrosoftTeams','MSTeams','Microsoft.People',
    'Microsoft.MicrosoftOfficeHub','Microsoft.WindowsMaps','Microsoft.549981C3F5F10')
$CDM = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$CDMVals = @('SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled','RotatingLockScreenOverlayEnabled',
    'PreInstalledAppsEnabled','OemPreInstalledAppsEnabled','SubscribedContent-338388Enabled','SubscribedContent-338389Enabled',
    'SubscribedContent-353694Enabled','SubscribedContent-353696Enabled')
$MM = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$Adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$Pers = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$DWM = 'HKCU:\Software\Microsoft\Windows\DWM'

# ===================================================== PERFORMANCE
Add-Tweak -Cat 'perf' -Name 'Ultimate Performance power plan' -Desc 'Max-performance plan with no CPU throttling' -Tags 'full','safe' -Apply {
    $list = (powercfg -list | Out-String)
    $g = $null
    if ($list -match "$guidRx\s+\(Ultimate Performance\)") { $g = $Matches[1] } else {
        $o = (powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 2>&1 | Out-String)
        if ($o -match $guidRx) { $g = $Matches[1] }
    }
    if ($g) { X powercfg -setactive $g } else { X powercfg -setactive SCHEME_MIN }
} -Undo {
    X powercfg -setactive SCHEME_BALANCED
}

Add-Tweak -Cat 'perf' -Name 'Disable power saving (USB / PCIe / core parking)' -Desc 'No USB suspend, PCIe link saving or core parking' -Tags 'full' -Apply {
    $s = 'SCHEME_CURRENT'
    X powercfg -setacvalueindex $s 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0
    X powercfg -setacvalueindex $s SUB_PCIEXPRESS ASPM 0
    X powercfg -setacvalueindex $s SUB_PROCESSOR CPMINCORES 100
    X powercfg -setactive $s
} -Undo {
    $s = 'SCHEME_CURRENT'
    X powercfg -setacvalueindex $s 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1
    X powercfg -setacvalueindex $s SUB_PCIEXPRESS ASPM 1
    X powercfg -setacvalueindex $s SUB_PROCESSOR CPMINCORES 0
    X powercfg -setactive $s
}

Add-Tweak -Cat 'perf' -Name 'Disable hibernation' -Desc 'Frees disk space. On an HDD leave it ON: Fast Startup makes HDD boots faster' -Apply {
    X powercfg -h off
} -Undo {
    X powercfg -h on
}

Add-Tweak -Cat 'perf' -Name 'Visual effects: best performance' -Desc 'Animations off, smooth fonts kept' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' VisualFXSetting 2
    Set-Reg 'HKCU:\Control Panel\Desktop' UserPreferencesMask ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) 'Binary'
    Set-Reg 'HKCU:\Control Panel\Desktop' MenuShowDelay '0' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' FontSmoothing '2' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' DragFullWindows '1' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop\WindowMetrics' MinAnimate '0' 'String'
    Set-Reg $Adv TaskbarAnimations 0
    Set-Reg $Adv ListviewAlphaSelect 0
    Set-Reg $Adv ListviewShadow 0
    Set-Reg $DWM EnableAeroPeek 0
} -Undo {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' VisualFXSetting 0
    Set-Reg 'HKCU:\Control Panel\Desktop' UserPreferencesMask ([byte[]](0x9E,0x1E,0x07,0x80,0x12,0x00,0x00,0x00)) 'Binary'
    Set-Reg 'HKCU:\Control Panel\Desktop' MenuShowDelay '400' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop\WindowMetrics' MinAnimate '1' 'String'
    Set-Reg $Adv TaskbarAnimations 1
    Set-Reg $Adv ListviewAlphaSelect 1
    Set-Reg $Adv ListviewShadow 1
    Set-Reg $DWM EnableAeroPeek 1
}

Add-Tweak -Cat 'perf' -Name 'Disable transparency effects' -Desc 'Less GPU/CPU load from the blur effect' -Tags 'full','lowend' -Apply {
    Set-Reg $Pers EnableTransparency 0
} -Undo {
    Set-Reg $Pers EnableTransparency 1
}

Add-Tweak -Cat 'perf' -Name 'Faster shutdown + no startup delay' -Desc 'Shorter service/app kill timeouts, instant startup apps' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control' WaitToKillServiceTimeout '2000' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' WaitToKillAppTimeout '5000' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' HungAppTimeout '3000' 'String'
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' StartupDelayInMSec 0
} -Undo {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control' WaitToKillServiceTimeout '5000' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' WaitToKillAppTimeout '20000' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' HungAppTimeout '5000' 'String'
    Remove-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' StartupDelayInMSec
}

Add-Tweak -Cat 'perf' -Name 'CPU foreground priority boost' -Desc 'Evidence is mixed. Optional, small effect' -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' Win32PrioritySeparation 38
} -Undo {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' Win32PrioritySeparation 2
}

Add-Tweak -Cat 'perf' -Name 'NTFS: stop last-access updates' -Desc 'Fewer disk writes on every file read' -Tags 'full','safe','lowend' -Apply {
    X fsutil behavior set disablelastaccess 1
} -Undo {
    X fsutil behavior set disablelastaccess 2
}

Add-Tweak -Cat 'perf' -Name 'Defender: lighter background scans' -Desc 'Protection stays ON. Scans run at low priority and lower CPU load' -Tags 'safe','lowend' -Apply {
    Set-MpPreference -EnableLowCpuPriority $true -ScanAvgCPULoadFactor 20 -ThrottleForScheduledScanOnly $false -DisableCpuThrottleOnIdleScans $false -ErrorAction Stop
} -Undo {
    Set-MpPreference -EnableLowCpuPriority $false -ScanAvgCPULoadFactor 50 -ThrottleForScheduledScanOnly $true -DisableCpuThrottleOnIdleScans $true -ErrorAction Stop
}

# ========================================================= GAMING
Add-Tweak -Cat 'game' -Name 'Game Mode ON, Game Bar / DVR OFF' -Desc 'Game Mode on, no background recording, fullscreen opts off' -Tags 'full','safe' -Apply {
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' AutoGameModeEnabled 1
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' AllowAutoGameMode 1
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' ShowStartupPanel 0
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' UseNexusForGameBarEnabled 0
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_Enabled 0
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_FSEBehaviorMode 2
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_HonorUserFSEBehaviorMode 1
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_DXGIHonorFSEWindowsCompatible 1
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' AppCaptureEnabled 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' AllowGameDVR 0
} -Undo {
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' ShowStartupPanel 1
    Set-Reg 'HKCU:\Software\Microsoft\GameBar' UseNexusForGameBarEnabled 1
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_Enabled 1
    Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_FSEBehaviorMode 0
    Remove-Reg 'HKCU:\System\GameConfigStore' GameDVR_HonorUserFSEBehaviorMode
    Remove-Reg 'HKCU:\System\GameConfigStore' GameDVR_DXGIHonorFSEWindowsCompatible
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' AppCaptureEnabled 1
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' AllowGameDVR
}

Add-Tweak -Cat 'game' -Name 'Hardware-accelerated GPU scheduling' -Desc 'Lower latency on supported GPUs (restart needed)' -Tags 'full' -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' HwSchMode 2
} -Undo {
    Remove-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' HwSchMode
}

Add-Tweak -Cat 'game' -Name 'Game CPU / GPU priority (MMCSS)' -Desc 'Evidence is mixed. Benefit is small or unmeasurable on many PCs' -Apply {
    Set-Reg $MM SystemResponsiveness 0
    Set-Reg $MM NetworkThrottlingIndex (HexToInt 'FFFFFFFF')
    Set-Reg "$MM\Tasks\Games" 'GPU Priority' 8
    Set-Reg "$MM\Tasks\Games" Priority 6
    Set-Reg "$MM\Tasks\Games" 'Scheduling Category' 'High' 'String'
    Set-Reg "$MM\Tasks\Games" 'SFIO Priority' 'High' 'String'
} -Undo {
    Set-Reg $MM SystemResponsiveness 20
    Set-Reg $MM NetworkThrottlingIndex 10
    Set-Reg "$MM\Tasks\Games" 'GPU Priority' 8
    Set-Reg "$MM\Tasks\Games" Priority 2
    Set-Reg "$MM\Tasks\Games" 'Scheduling Category' 'Medium' 'String'
    Set-Reg "$MM\Tasks\Games" 'SFIO Priority' 'Normal' 'String'
}

Add-Tweak -Cat 'game' -Name 'Disable mouse acceleration' -Desc '1:1 mouse movement (enhance pointer precision off)' -Tags 'full','safe' -Apply {
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseSpeed '0' 'String'
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseThreshold1 '0' 'String'
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseThreshold2 '0' 'String'
} -Undo {
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseSpeed '1' 'String'
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseThreshold1 '6' 'String'
    Set-Reg 'HKCU:\Control Panel\Mouse' MouseThreshold2 '10' 'String'
}

Add-Tweak -Cat 'game' -Name 'Disable Sticky / Filter Keys popups' -Desc 'No popup when you tap Shift five times in a game' -Tags 'full','safe' -Apply {
    Set-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' Flags '506' 'String'
    Set-Reg 'HKCU:\Control Panel\Accessibility\ToggleKeys' Flags '58' 'String'
    Set-Reg 'HKCU:\Control Panel\Accessibility\Keyboard Response' Flags '122' 'String'
} -Undo {
    Set-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' Flags '510' 'String'
    Set-Reg 'HKCU:\Control Panel\Accessibility\ToggleKeys' Flags '62' 'String'
    Set-Reg 'HKCU:\Control Panel\Accessibility\Keyboard Response' Flags '126' 'String'
}

Add-Tweak -Cat 'game' -Name 'Disable Memory Integrity (VBS / HVCI)' -Desc 'May add FPS on older CPUs but lowers security. Microsoft advises keeping it on. Updates may turn it back on' -Warn -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' Enabled 0
} -Undo {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' Enabled 1
}

Add-Tweak -Cat 'game' -Name 'Disable Virtual Machine Platform' -Desc 'Microsoft lists it as a gaming factor. Breaks WSL2, Android apps and some emulators' -Warn -Apply {
    Disable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -NoRestart -ErrorAction Stop | Out-Null
} -Undo {
    Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -NoRestart -ErrorAction Stop | Out-Null
}

# ======================================================== NETWORK
Add-Tweak -Cat 'net' -Name 'TCP tuning' -Desc 'Autotuning normal, RSS on, ECN / timestamps / heuristics off' -Tags 'full','safe' -Apply {
    X netsh int tcp set global autotuninglevel=normal
    X netsh int tcp set global rss=enabled
    X netsh int tcp set global ecncapability=disabled
    X netsh int tcp set global timestamps=disabled
    X netsh int tcp set heuristics disabled
} -Undo {
    X netsh int tcp set global autotuninglevel=normal
    X netsh int tcp set heuristics enabled
}

Add-Tweak -Cat 'net' -Name 'Disable Nagle algorithm (lower ping)' -Desc 'Only helps TCP real-time apps that do not set it themselves. Small effect' -Apply {
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces' | ForEach-Object {
        New-ItemProperty -LiteralPath $_.PSPath -Name TcpAckFrequency -Value 1 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -LiteralPath $_.PSPath -Name TCPNoDelay -Value 1 -PropertyType DWord -Force | Out-Null
    }
} -Undo {
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces' | ForEach-Object {
        Remove-ItemProperty -LiteralPath $_.PSPath -Name TcpAckFrequency -ErrorAction SilentlyContinue
        Remove-ItemProperty -LiteralPath $_.PSPath -Name TCPNoDelay -ErrorAction SilentlyContinue
    }
}

Add-Tweak -Cat 'net' -Name 'DNS: Cloudflare (1.1.1.1)' -Desc 'Fast, privacy-friendly DNS on active adapters' -Tags 'full' -Apply {
    Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ServerAddresses @('1.1.1.1','1.0.0.1') }
    Clear-DnsClientCache
} -Undo {
    Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ResetServerAddresses }
    Clear-DnsClientCache
}

Add-Tweak -Cat 'net' -Name 'DNS: Google (8.8.8.8)' -Desc 'Alternative to Cloudflare. Do not select both' -Apply {
    Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ServerAddresses @('8.8.8.8','8.8.4.4') }
    Clear-DnsClientCache
} -Undo {
    Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ResetServerAddresses }
    Clear-DnsClientCache
}

Add-Tweak -Cat 'net' -Name 'Disable network adapter power saving' -Desc 'The adapter never sleeps, so no random lag spikes' -Tags 'full' -Apply {
    Get-NetAdapter -Physical | ForEach-Object { Disable-NetAdapterPowerManagement -Name $_.Name -NoRestart -ErrorAction SilentlyContinue }
} -Undo {
    Get-NetAdapter -Physical | ForEach-Object { Enable-NetAdapterPowerManagement -Name $_.Name -NoRestart -ErrorAction SilentlyContinue }
}

Add-Tweak -Cat 'net' -Name 'Remove QoS reserved bandwidth' -Desc 'Lets your apps use 100% of the bandwidth' -Tags 'full' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched' NonBestEffortLimit 0
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched' NonBestEffortLimit
}

Add-Tweak -Cat 'net' -Name 'Disable Delivery Optimization (P2P)' -Desc 'Stops uploading Windows updates to other PCs' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' DODownloadMode 0
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' DODownloadMode
}

# ============================================================ MEMORY (RAM)
Add-Tweak -Cat 'ram' -Name 'Free RAM now (working sets + standby list)' -Desc 'Instantly releases cached memory. Effect is temporary by design' -Tags 'ram','lowend' -Apply {
    $mb = Free-EvaRam
    Say "freed about $mb MB"
}

Add-Tweak -Cat 'ram' -Name 'Disable SysMain (Superfetch) + Prefetch' -Desc 'Tests are mixed: about 100 MB less cache but apps can launch slower. Only if SysMain itself spikes CPU or disk' -Apply {
    Svc-Off 'SysMain'
    $pf = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
    Set-Reg $pf EnablePrefetcher 0
    Set-Reg $pf EnableSuperfetch 0
} -Undo {
    $pf = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
    Svc-Set 'SysMain' 'auto'
    X sc.exe start SysMain
    Set-Reg $pf EnablePrefetcher 3
    Set-Reg $pf EnableSuperfetch 3
}

Add-Tweak -Cat 'ram' -Name 'Disable Windows Search indexer' -Desc 'Saves about 50-300 MB and disk activity on HDDs. File search becomes slower' -Tags 'ram','lowend' -Apply {
    Svc-Off 'WSearch'
} -Undo {
    Svc-Set 'WSearch' 'delayed-auto'
    X sc.exe start WSearch
}

Add-Tweak -Cat 'ram' -Name 'Merge svchost processes (fewer processes)' -Desc 'Fewer service processes. WinUtil suggests it for PCs with 12 GB RAM or less. Restart needed' -Tags 'ram','lowend' -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control' SvcHostSplitThresholdInKB 67108864
} -Undo {
    Remove-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control' SvcHostSplitThresholdInKB
}

Add-Tweak -Cat 'ram' -Name 'Browser memory saver (Edge + Chrome)' -Desc 'Idle tabs sleep after 5 minutes and release memory' -Tags 'ram','lowend' -Apply {
    $e = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    Set-Reg $e SleepingTabsEnabled 1
    Set-Reg $e SleepingTabsTimeout 300
    Set-Reg $e EfficiencyModeEnabled 1
    $c = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    Set-Reg $c HighEfficiencyModeEnabled 1
    Set-Reg $c MemorySaverModeSavings 1
} -Undo {
    $e = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    Remove-Reg $e SleepingTabsEnabled
    Remove-Reg $e SleepingTabsTimeout
    Remove-Reg $e EfficiencyModeEnabled
    $c = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    Remove-Reg $c HighEfficiencyModeEnabled
    Remove-Reg $c MemorySaverModeSavings
}

Add-Tweak -Cat 'ram' -Name 'Disable Print Spooler' -Desc 'Only if you never print. Printing stops working' -Warn -Apply {
    Svc-Off 'Spooler'
} -Undo {
    Svc-Set 'Spooler' 'auto'
    X sc.exe start Spooler
}

Add-Tweak -Cat 'ram' -Name 'Disable Bluetooth + touch keyboard services' -Desc 'Only if you do not use Bluetooth or touch input' -Warn -Apply {
    Svc-Off 'bthserv','TabletInputService'
} -Undo {
    Svc-Set 'bthserv' 'demand'
    Svc-Set 'TabletInputService' 'demand'
}

Add-Tweak -Cat 'ram' -Name 'Disable Connected Devices Platform' -Desc 'Stops cross-device and nearby-sharing background service' -Apply {
    Svc-Off 'CDPSvc'
} -Undo {
    Svc-Set 'CDPSvc' 'delayed-auto'
}

Add-Tweak -Cat 'ram' -Name 'Disable Geolocation service' -Desc 'Apps can no longer read your location' -Apply {
    Svc-Off 'lfsvc'
} -Undo {
    Svc-Set 'lfsvc' 'demand'
}

Add-Tweak -Cat 'ram' -Name 'Disable Xbox background services' -Desc 'Breaks the Xbox app and Game Pass. Skip if you use them' -Warn -Apply {
    Svc-Off 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc'
} -Undo {
    foreach ($s in 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc') { Svc-Set $s 'demand' }
}

# ============================================ PRIVACY & DEBLOAT
Add-Tweak -Cat 'priv' -Name 'Disable telemetry and tracking' -Desc 'Policy, DiagTrack service and telemetry tasks' -Tags 'full','safe','ram','lowend' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' AllowTelemetry 0
    Svc-Off 'DiagTrack','dmwappushservice'
    Task-Set $TelemetryTasks $false
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' AllowTelemetry
    Svc-Set 'DiagTrack' 'auto'
    Svc-Set 'dmwappushservice' 'demand'
    Task-Set $TelemetryTasks $true
}

Add-Tweak -Cat 'priv' -Name 'Disable ads, suggestions and auto-installs' -Desc 'No promoted apps, tips or lock-screen ads' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' DisableWindowsConsumerFeatures 1
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' Enabled 0
    foreach ($v in $CDMVals) { Set-Reg $CDM $v 0 }
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' DisableWindowsConsumerFeatures
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' Enabled 1
    foreach ($v in $CDMVals) { Set-Reg $CDM $v 1 }
}

Add-Tweak -Cat 'priv' -Name 'Disable Bing / web results in Start search' -Desc 'Start search stays local and faster' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' BingSearchEnabled 0
    Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions 1
} -Undo {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' BingSearchEnabled 1
    Remove-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions
}

Add-Tweak -Cat 'priv' -Name 'Disable Search highlights' -Desc 'No dynamic banners or web content in the search box' -Tags 'full','safe','lowend' -Apply {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' IsDynamicSearchBoxEnabled 0
} -Undo {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' IsDynamicSearchBoxEnabled 1
}

Add-Tweak -Cat 'priv' -Name 'Disable Copilot, Widgets and News' -Desc 'Removes the AI and news panels (also frees RAM)' -Tags 'full','ram','lowend' -Apply {
    Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' TurnOffWindowsCopilot 1
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' AllowNewsAndInterests 0
} -Undo {
    Remove-Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' TurnOffWindowsCopilot
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' AllowNewsAndInterests
}

Add-Tweak -Cat 'priv' -Name 'Disable background apps' -Desc 'Store apps stop running when closed' -Tags 'full','ram','lowend' -Apply {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' GlobalUserDisabled 1
} -Undo {
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' GlobalUserDisabled 0
}

Add-Tweak -Cat 'priv' -Name 'Disable Activity History and Recall / AI' -Desc 'No timeline upload, no AI data analysis' -Tags 'full','safe' -Apply {
    $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
    Set-Reg $p EnableActivityFeed 0
    Set-Reg $p PublishUserActivities 0
    Set-Reg $p UploadUserActivities 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' DisableAIDataAnalysis 1
} -Undo {
    $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
    Remove-Reg $p EnableActivityFeed
    Remove-Reg $p PublishUserActivities
    Remove-Reg $p UploadUserActivities
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' DisableAIDataAnalysis
}

Add-Tweak -Cat 'priv' -Name 'Disable Windows Error Reporting' -Desc 'No crash reports are sent, service disabled' -Tags 'full','ram','lowend' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' Disabled 1
    Svc-Off 'WerSvc'
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' Disabled
    Svc-Set 'WerSvc' 'demand'
}

Add-Tweak -Cat 'priv' -Name 'Edge: no startup boost or background mode' -Desc 'Edge stops preloading and running in the background' -Tags 'full','ram','lowend' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' StartupBoostEnabled 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' BackgroundModeEnabled 0
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' StartupBoostEnabled
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' BackgroundModeEnabled
}

Add-Tweak -Cat 'priv' -Name 'Remove bloatware apps' -Desc 'News, Weather, Solitaire, Teams, Skype, Clipchamp and more' -Tags 'full','ram','lowend' -Apply {
    foreach ($a in $BloatApps) {
        Get-AppxPackage -AllUsers -Name $a -ErrorAction SilentlyContinue | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
        Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $a | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
    }
} -Undo {
    Say 'removed apps can be reinstalled from the Microsoft Store'
}

Add-Tweak -Cat 'priv' -Name 'Uninstall OneDrive' -Desc 'Removes the OneDrive app. Your files stay on disk' -Warn -Apply {
    Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
    $p = "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"
    if (-not (Test-Path $p)) { $p = "$env:SystemRoot\System32\OneDriveSetup.exe" }
    if (-not (Test-Path $p)) { throw 'OneDriveSetup.exe not found (already removed?)' }
    Start-Process $p -ArgumentList '/uninstall' -Wait
} -Undo {
    Install-WingetApp 'Microsoft.OneDrive'
}

Add-Tweak -Cat 'priv' -Name 'Disable SMBv1 (security)' -Desc 'Closes an old and vulnerable file-sharing protocol' -Tags 'full','safe' -Apply {
    Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -Confirm:$false -ErrorAction Stop
} -Undo {
    Set-SmbServerConfiguration -EnableSMB1Protocol $true -Force -Confirm:$false -ErrorAction Stop
}

Add-Tweak -Cat 'priv' -Name 'Disable Remote Assistance' -Desc 'No inbound remote-help connections' -Tags 'full' -Apply {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance' fAllowToGetHelp 0
} -Undo {
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance' fAllowToGetHelp 1
}

# ================================================= SERVICES / UPDATES
Add-Tweak -Cat 'svc' -Name 'Disable unneeded services' -Desc 'Maps, Fax, Retail demo, Phone, Parental Controls, NFC, WMP sharing' -Tags 'full','ram','lowend' -Apply {
    Svc-Off 'MapsBroker','RetailDemo','Fax','WMPNetworkSvc','PhoneSvc','WpcMonSvc','SEMgrSvc','ScDeviceEnum'
} -Undo {
    Svc-Set 'MapsBroker' 'delayed-auto'
    foreach ($s in 'RetailDemo','Fax','WMPNetworkSvc','PhoneSvc','WpcMonSvc','SEMgrSvc','ScDeviceEnum') { Svc-Set $s 'demand' }
}

Add-Tweak -Cat 'svc' -Name 'No forced auto-restart after updates' -Desc 'Windows will not reboot while you are logged in' -Tags 'full','safe' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' NoAutoRebootWithLoggedOnUsers 1
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' NoAutoRebootWithLoggedOnUsers
}

Add-Tweak -Cat 'svc' -Name 'Stop Windows Update replacing GPU drivers' -Desc 'Keeps your NVIDIA / AMD driver. You update it manually' -Tags 'full' -Apply {
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' ExcludeWUDriversInQualityUpdate 1
    Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' SearchOrderConfig 0
} -Undo {
    Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' ExcludeWUDriversInQualityUpdate
    Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' SearchOrderConfig 1
}

# ============================================ AESTHETICS (no perf cost)
Add-Tweak -Cat 'aes' -Name 'Dark mode (apps + system)' -Desc 'Dark theme everywhere' -Tags 'aes' -Apply {
    Set-Reg $Pers AppsUseLightTheme 0
    Set-Reg $Pers SystemUsesLightTheme 0
} -Undo {
    Set-Reg $Pers AppsUseLightTheme 1
    Set-Reg $Pers SystemUsesLightTheme 1
}

Add-Tweak -Cat 'aes' -Name 'EvaAsu purple accent color' -Desc 'Royal Purple on Start, taskbar, title bars and borders' -Tags 'aes' -Apply {
    Set-Reg $DWM AccentColor (HexToInt 'FFFF3D8B')
    Set-Reg $DWM ColorizationColor (HexToInt 'C48B3DFF')
    Set-Reg $DWM ColorizationAfterglow (HexToInt 'C48B3DFF')
    Set-Reg $DWM ColorPrevalence 1
    Set-Reg $Pers ColorPrevalence 1
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent' AccentColorMenu (HexToInt 'FFFF3D8B')
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent' StartColorMenu (HexToInt 'FFFF3D8B')
} -Undo {
    Set-Reg $DWM AccentColor (HexToInt 'FFD77800')
    Set-Reg $DWM ColorizationColor (HexToInt 'C40078D7')
    Set-Reg $DWM ColorizationAfterglow (HexToInt 'C40078D7')
    Set-Reg $DWM ColorPrevalence 0
    Set-Reg $Pers ColorPrevalence 0
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent' AccentColorMenu (HexToInt 'FFD77800')
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent' StartColorMenu (HexToInt 'FFD77800')
}

Add-Tweak -Cat 'aes' -Name 'EvaAsu wallpaper' -Desc 'Generated black and purple glow wallpaper (restorable)' -Tags 'aes' -Apply {
    Set-EvaWallpaper
} -Undo {
    Restore-EvaWallpaper
}

Add-Tweak -Cat 'aes' -Name 'Show file extensions and hidden files' -Desc 'See .exe / .bat / .png and hidden items' -Tags 'aes' -Apply {
    Set-Reg $Adv HideFileExt 0
    Set-Reg $Adv Hidden 1
} -Undo {
    Set-Reg $Adv HideFileExt 1
    Set-Reg $Adv Hidden 2
}

Add-Tweak -Cat 'aes' -Name 'Explorer opens This PC + compact view' -Desc 'A cleaner, denser file manager' -Tags 'aes' -Apply {
    Set-Reg $Adv LaunchTo 1
    Set-Reg $Adv UseCompactMode 1
} -Undo {
    Set-Reg $Adv LaunchTo 2
    Set-Reg $Adv UseCompactMode 0
}

Add-Tweak -Cat 'aes' -Name 'Classic right-click menu (Windows 11)' -Desc 'Full context menu without "Show more options"' -Tags 'aes' -Apply {
    $k = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
    New-Item -Path $k -Force | Out-Null
    Set-ItemProperty -Path $k -Name '(default)' -Value ''
} -Undo {
    Remove-Key 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
}

Add-Tweak -Cat 'aes' -Name 'Clean taskbar (left, no Widgets / Chat / Task View)' -Desc 'Left-aligned with a search icon only' -Tags 'aes' -Apply {
    try { Set-Reg $Adv TaskbarAl 0 } catch {}
    try { Set-Reg $Adv ShowTaskViewButton 0 } catch {}
    try { Set-Reg $Adv TaskbarDa 0 } catch {}
    try { Set-Reg $Adv TaskbarMn 0 } catch {}
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 1
} -Undo {
    try { Set-Reg $Adv TaskbarAl 1 } catch {}
    try { Set-Reg $Adv ShowTaskViewButton 1 } catch {}
    try { Set-Reg $Adv TaskbarDa 1 } catch {}
    try { Set-Reg $Adv TaskbarMn 1 } catch {}
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 2
}

Add-Tweak -Cat 'aes' -Name 'Desktop icons: This PC, User, Control Panel' -Desc 'The classic useful desktop icons' -Tags 'aes' -Apply {
    $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
    foreach ($g in '{20D04FE0-3AEA-1069-A2D8-08002B30309D}','{59031a47-3f72-44a7-89c5-5595fe6b30ee}','{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}') { Set-Reg $p $g 0 }
} -Undo {
    $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
    foreach ($g in '{20D04FE0-3AEA-1069-A2D8-08002B30309D}','{59031a47-3f72-44a7-89c5-5595fe6b30ee}','{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}') { Set-Reg $p $g 1 }
}

Add-Tweak -Cat 'aes' -Name 'Crisp ClearType fonts' -Desc 'Sharper text rendering' -Tags 'aes' -Apply {
    Set-Reg 'HKCU:\Control Panel\Desktop' FontSmoothing '2' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' FontSmoothingType 2
} -Undo {
    Set-Reg 'HKCU:\Control Panel\Desktop' FontSmoothing '2' 'String'
    Set-Reg 'HKCU:\Control Panel\Desktop' FontSmoothingType 2
}

# ================================================ TOOLS & MAINTENANCE
Add-Tweak -Cat 'tools' -Name 'Clean temp files and recycle bin' -Desc 'Temp, error reports, thumbnail cache, recycle bin' -Apply {
    $drv = $env:SystemDrive.TrimEnd(':')
    $before = (Get-PSDrive -Name $drv).Free
    foreach ($p in @("$env:TEMP\*", "$env:SystemRoot\Temp\*", "$env:ProgramData\Microsoft\Windows\WER\*", "$env:LOCALAPPDATA\Microsoft\Windows\Explorer\thumbcache_*.db")) {
        Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue
    }
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $after = (Get-PSDrive -Name $drv).Free
    Say ("freed about {0} MB" -f [math]::Round(($after - $before) / 1MB))
}

Add-Tweak -Cat 'tools' -Name 'Clear Windows Update download cache' -Desc 'Deletes old downloaded update files' -Apply {
    Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
    Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
}

Add-Tweak -Cat 'tools' -Name 'Disable reserved storage (frees about 7 GB)' -Desc 'Gives the space back. Updates need free space, so keep some free' -Apply {
    dism.exe /Online /Set-ReservedStorageState /State:Disabled 2>&1 | Say-Out
} -Undo {
    dism.exe /Online /Set-ReservedStorageState /State:Enabled 2>&1 | Say-Out
}

Add-Tweak -Cat 'tools' -Name 'Component store cleanup (DISM)' -Desc 'Shrinks WinSxS. Can take several minutes' -Apply {
    dism.exe /online /Cleanup-Image /StartComponentCleanup 2>&1 | Say-Out
}

Add-Tweak -Cat 'tools' -Name 'Repair Windows (DISM + SFC)' -Desc 'Scans and repairs corrupted system files. Takes a while' -Apply {
    dism.exe /online /Cleanup-Image /RestoreHealth 2>&1 | Say-Out
    sfc.exe /scannow 2>&1 | Say-Out
}

Add-Tweak -Cat 'tools' -Name 'Optimize drives (SSD TRIM / HDD defrag)' -Desc 'Picks the right method for each drive type automatically' -Apply {
    Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter } | ForEach-Object {
        Say "optimizing $($_.DriveLetter): ..."
        Optimize-Volume -DriveLetter $_.DriveLetter -Verbose 4>&1 | Say-Out
    }
}

Add-Tweak -Cat 'tools' -Name 'Reset network stack' -Desc 'Winsock and IP reset plus DNS flush. Restart afterwards' -Apply {
    X netsh winsock reset
    X netsh int ip reset
    X ipconfig /flushdns
    Say 'done - restart your PC to finish'
}

Add-Tweak -Cat 'tools' -Name 'Open Startup Apps manager' -Desc 'Turn off apps you do not need at boot (saves RAM)' -Tags 'lowend' -Apply {
    Start-Process 'ms-settings:startupapps'
}

Add-Tweak -Cat 'tools' -Name 'Restart Explorer' -Desc 'Applies taskbar and theme changes instantly' -Apply {
    Restart-EvaExplorer
}

Add-Tweak -Cat 'tools' -Name 'Create restore point' -Desc 'A safety snapshot before experimenting' -Apply {
    New-EvaRestorePoint
}

Add-Tweak -Cat 'tools' -Name 'Show system info (CPU / GPU / RAM / disks)' -Desc 'Quick hardware summary in the log' -Apply {
    $os = (Get-CimInstance Win32_OperatingSystem).Caption
    $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim()
    $gpu = (Get-CimInstance Win32_VideoController | ForEach-Object Name) -join ' | '
    $ram = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    Say "OS  : $os"
    Say "CPU : $cpu"
    Say "GPU : $gpu"
    Say "RAM : $ram GB"
    Get-PhysicalDisk | ForEach-Object { Say ("DISK: {0}  [{1}]  {2} GB" -f $_.FriendlyName, $_.MediaType, [math]::Round($_.Size / 1GB)) }
}

Add-Tweak -Cat 'tools' -Name "Install 'evaasu' command + Desktop shortcut" -Desc 'Launch from any terminal or from a desktop icon' -Apply {
    if (-not $script:EvaFile) { throw 'Run EvaAsu from the .ps1 file to install it' }
    $dest = Join-Path $env:ProgramFiles 'EvaAsu'
    New-Item -ItemType Directory -Force -Path "$dest\core" | Out-Null
    if ((Resolve-Path -LiteralPath $script:EvaFile).Path -ne "$dest\core\EvaAsu.ps1") {
        Copy-Item -LiteralPath $script:EvaFile -Destination "$dest\core\EvaAsu.ps1" -Force
    }
    $vbs = @'
Set sh = CreateObject("Shell.Application")
Set fso = CreateObject("Scripting.FileSystemObject")
d = fso.GetParentFolderName(WScript.ScriptFullName)
sh.ShellExecute "powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & d & "\EvaAsu.ps1""", d, "runas", 0
'@
    Set-Content -LiteralPath "$dest\core\EvaAsu.vbs" -Value $vbs -Encoding ASCII
    Set-Content -LiteralPath "$dest\evaasu.cmd" -Value "@echo off`r`nstart `"`" wscript.exe `"%~dp0core\EvaAsu.vbs`"" -Encoding ASCII
    $png = [Convert]::FromBase64String($script:LogoB64)
    $ico = New-Object System.Collections.Generic.List[byte]
    $ico.AddRange([byte[]](0, 0, 1, 0, 1, 0, 128, 128, 0, 0, 1, 0, 32, 0))
    $ico.AddRange([BitConverter]::GetBytes([int]$png.Length))
    $ico.AddRange([BitConverter]::GetBytes([int]22))
    $ico.AddRange($png)
    [IO.File]::WriteAllBytes("$dest\core\EvaAsu.ico", $ico.ToArray())
    $p = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $p) { $p = '' }
    if (($p -split ';') -notcontains $dest) { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';' + $dest).TrimStart(';'), 'User') }
    $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'EvaAsu.lnk'
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    $s.TargetPath = "$env:SystemRoot\System32\wscript.exe"
    $s.Arguments = "`"$dest\core\EvaAsu.vbs`""
    $s.WorkingDirectory = $dest
    $s.IconLocation = "$dest\core\EvaAsu.ico"
    $s.Save()
    Say "installed to $dest - open a NEW terminal and type: evaasu"
}

# ================================================ APPS (winget)
$AppList = @(
    @('Brave Browser', 'Brave.Brave'), @('Firefox', 'Mozilla.Firefox'), @('Google Chrome', 'Google.Chrome'),
    @('7-Zip', '7zip.7zip'), @('VLC media player', 'VideoLAN.VLC'), @('Notepad++', 'Notepad++.Notepad++'),
    @('Visual Studio Code', 'Microsoft.VisualStudioCode'), @('Git', 'Git.Git'), @('PowerToys', 'Microsoft.PowerToys'),
    @('Everything (instant search)', 'voidtools.Everything'), @('ShareX', 'ShareX.ShareX'),
    @('Steam', 'Valve.Steam'), @('Epic Games Launcher', 'EpicGames.EpicGamesLauncher'), @('Discord', 'Discord.Discord'),
    @('HWiNFO (sensors)', 'REALiX.HWiNFO'), @('MSI Afterburner', 'Guru3D.Afterburner')
)
foreach ($a in $AppList) {
    $id = $a[1]
    Add-Tweak -Cat 'apps' -Name $a[0] -Desc "winget: $id" -Apply ([scriptblock]::Create("Install-WingetApp '$id'")) -Undo ([scriptblock]::Create("Uninstall-WingetApp '$id'"))
}

$script:LogoB64 = @'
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
'@

# ============================================================ WORKER MODE
if ($Worker) {
    if ($Ids -notmatch '^[a-z]+-\d+(,[a-z]+-\d+)*$') { exit }
    if ($LogFile -and -not $LogFile.StartsWith($env:TEMP, [StringComparison]::OrdinalIgnoreCase)) { exit }
    $explorer = $false
    if ($Restore) { Say '@@INFO|Creating restore point...'; New-EvaRestorePoint }
    foreach ($id in ($Ids -split ',' | Where-Object { $_ })) {
        $t = $script:Tweaks | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if (-not $t) { continue }
        $sb = if ($Undo) { $t.Undo } else { $t.Apply }
        Say "@@START|$id|$($t.Name)"
        if (-not $sb) { Say ('@@INFO|nothing to ' + $(if ($Undo) { 'undo' } else { 'apply' }) + ' for this item'); Say "@@OK|$id"; continue }
        if ($t.Cat -eq 'aes') { $explorer = $true }
        try { & $sb | Out-Null; Say "@@OK|$id" } catch { Say "@@FAIL|$id|$($_.Exception.Message)" }
    }
    if ($explorer) { Say '@@INFO|Restarting Explorer to apply visual changes...'; try { Restart-EvaExplorer } catch {} }
    Say '@@DONE'
    exit
}

# ============================================================== GUI
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, Microsoft.VisualBasic

if (-not $script:EvaFile) {
    [void][System.Windows.MessageBox]::Show('Please save EvaAsu.ps1 to a file and run it from there.', 'EvaAsu')
    return
}

# ------------------------------------------------------------ language
$script:Lang = 'en'
$savedLang = $null
try { $savedLang = (Get-ItemProperty 'HKCU:\Software\EvaAsu' -Name Lang -ErrorAction Stop).Lang } catch {}
if ($savedLang -eq 'ar' -or $savedLang -eq 'en') { $script:Lang = $savedLang }
elseif ((Get-UICulture).TwoLetterISOLanguageName -eq 'ar') { $script:Lang = 'ar' }

$script:ArT = @{
    'Ultimate Performance power plan' = @('خطة طاقة الأداء الأقصى', 'خطة بأعلى أداء بدون خنق المعالج')
    'Disable power saving (USB / PCIe / core parking)' = @('تعطيل توفير الطاقة (USB / PCIe / إيقاف أنوية المعالج)', 'بدون إيقاف USB أو توفير طاقة PCIe أو إيقاف أنوية المعالج')
    'Disable hibernation' = @('تعطيل السبات', 'يوفر مساحة على القرص. على HDD اتركه شغّال لأن Fast Startup يسرّع الإقلاع')
    'Visual effects: best performance' = @('المؤثرات البصرية: أفضل أداء', 'إيقاف الحركات مع الإبقاء على نعومة الخطوط')
    'Disable transparency effects' = @('تعطيل الشفافية', 'حمل أقل على كرت الشاشة والمعالج من تأثير التمويه')
    'Faster shutdown + no startup delay' = @('إيقاف تشغيل أسرع وبدون تأخير عند البدء', 'مهلة أقصر لإغلاق الخدمات والتطبيقات، وبرامج البدء تشتغل فوراً')
    'CPU foreground priority boost' = @('أولوية أعلى للتطبيق النشط', 'الأدلة متضاربة. اختياري وتأثيره صغير')
    'NTFS: stop last-access updates' = @('NTFS: إيقاف تحديث وقت آخر وصول', 'كتابات أقل على القرص عند كل قراءة ملف')
    'Defender: lighter background scans' = @('Defender: فحص أخف بالخلفية', 'الحماية تبقى شغّالة. الفحص يشتغل بأولوية واطئة وحمل أقل على المعالج')
    'Game Mode ON, Game Bar / DVR OFF' = @('تشغيل Game Mode وإيقاف Game Bar / DVR', 'Game Mode شغّال، بدون تسجيل بالخلفية، وبدون تحسينات ملء الشاشة')
    'Hardware-accelerated GPU scheduling' = @('جدولة GPU بالعتاد', 'زمن استجابة أقل على كروت الشاشة المدعومة (يحتاج إعادة تشغيل)')
    'Game CPU / GPU priority (MMCSS)' = @('أولوية الألعاب للمعالج والكرت (MMCSS)', 'الأدلة متضاربة. الفائدة صغيرة أو غير ملموسة على كثير من الأجهزة')
    'Disable mouse acceleration' = @('تعطيل تسارع الماوس', 'حركة ماوس 1:1 (إيقاف تحسين دقة المؤشر)')
    'Disable Sticky / Filter Keys popups' = @('تعطيل نوافذ Sticky / Filter Keys', 'ما تظهر نافذة إذا ضغطت Shift خمس مرات داخل اللعبة')
    'Disable Memory Integrity (VBS / HVCI)' = @('تعطيل Memory Integrity (VBS / HVCI)', 'قد يزيد FPS على المعالجات القديمة لكنه يقلل الأمان. مايكروسوفت تنصح بتركه شغّال، والتحديثات قد ترجعه')
    'Disable Virtual Machine Platform' = @('تعطيل Virtual Machine Platform', 'مايكروسوفت تذكره كعامل مؤثر على الألعاب. يعطّل WSL2 وتطبيقات أندرويد وبعض المحاكيات')
    'TCP tuning' = @('تحسين TCP', 'Autotuning طبيعي، RSS شغّال، وإيقاف ECN والطوابع الزمنية وheuristics')
    'Disable Nagle algorithm (lower ping)' = @('تعطيل خوارزمية Nagle (تقليل Ping)', 'يفيد فقط تطبيقات TCP اللحظية اللي ما تضبطها بنفسها. تأثيره صغير')
    'DNS: Cloudflare (1.1.1.1)' = @('DNS: Cloudflare (1.1.1.1)', 'DNS سريع ومحترم للخصوصية على الكروت الفعّالة')
    'DNS: Google (8.8.8.8)' = @('DNS: Google (8.8.8.8)', 'بديل عن Cloudflare. لا تختار الاثنين')
    'Disable network adapter power saving' = @('تعطيل توفير الطاقة لكرت الشبكة', 'الكرت ما ينام، فما تصير قفزات Ping عشوائية')
    'Remove QoS reserved bandwidth' = @('إزالة حجز عرض النطاق (QoS)', 'يخلي برامجك تستخدم 100% من عرض النطاق')
    'Disable Delivery Optimization (P2P)' = @('تعطيل Delivery Optimization (P2P)', 'يمنع رفع تحديثات ويندوز لأجهزة ثانية')
    'Free RAM now (working sets + standby list)' = @('تفريغ الرام الآن', 'يحرر الذاكرة المخزنة فوراً. تأثيره مؤقت بطبيعته')
    'Disable SysMain (Superfetch) + Prefetch' = @('تعطيل SysMain (Superfetch) و Prefetch', 'الاختبارات متضاربة: يوفر حوالي 100 ميغا كاش لكن بعض التطبيقات تفتح أبطأ. فقط إذا SysMain نفسه يرفع المعالج أو القرص')
    'Disable Windows Search indexer' = @('تعطيل فهرسة بحث ويندوز', 'يوفر حوالي 50-300 ميغا ويقلل نشاط القرص على HDD. البحث بالملفات يصير أبطأ')
    'Merge svchost processes (fewer processes)' = @('دمج عمليات svchost (عمليات أقل)', 'عمليات خدمات أقل. WinUtil يقترحه للأجهزة بـ 12 جيجا رام أو أقل. يحتاج إعادة تشغيل')
    'Browser memory saver (Edge + Chrome)' = @('توفير ذاكرة المتصفح (Edge + Chrome)', 'التبويبات الخاملة تنام بعد 5 دقائق وتحرر ذاكرتها')
    'Disable Print Spooler' = @('تعطيل Print Spooler', 'فقط إذا ما تطبع أبداً. الطباعة تتوقف')
    'Disable Bluetooth + touch keyboard services' = @('تعطيل خدمات البلوتوث ولوحة اللمس', 'فقط إذا ما تستخدم البلوتوث أو اللمس')
    'Disable Connected Devices Platform' = @('تعطيل Connected Devices Platform', 'يوقف خدمة الخلفية الخاصة بالمشاركة بين الأجهزة')
    'Disable Geolocation service' = @('تعطيل خدمة الموقع', 'التطبيقات ما تكدر تقرأ موقعك')
    'Disable Xbox background services' = @('تعطيل خدمات Xbox بالخلفية', 'يعطّل تطبيق Xbox وGame Pass. لا تختاره إذا تستخدمهم')
    'Disable telemetry and tracking' = @('تعطيل التتبع وجمع البيانات', 'سياسة + خدمة DiagTrack + مهام التتبع المجدولة')
    'Disable ads, suggestions and auto-installs' = @('تعطيل الإعلانات والاقتراحات والتثبيت التلقائي', 'بدون تطبيقات مروَّجة أو نصائح أو إعلانات شاشة القفل')
    'Disable Bing / web results in Start search' = @('تعطيل نتائج Bing والويب بقائمة ابدأ', 'البحث بقائمة ابدأ يبقى محلي وأسرع')
    'Disable Search highlights' = @('تعطيل Search highlights', 'بدون لوحات ديناميكية أو محتوى ويب بصندوق البحث')
    'Disable Copilot, Widgets and News' = @('تعطيل Copilot وWidgets والأخبار', 'يزيل لوحات الذكاء الاصطناعي والأخبار (ويوفر رام أيضاً)')
    'Disable background apps' = @('تعطيل تطبيقات الخلفية', 'تطبيقات Store تتوقف عن الاشتغال بعد إغلاقها')
    'Disable Activity History and Recall / AI' = @('تعطيل سجل النشاط وRecall / الذكاء الاصطناعي', 'بدون رفع الخط الزمني وبدون تحليل البيانات بالذكاء الاصطناعي')
    'Disable Windows Error Reporting' = @('تعطيل تقارير أخطاء ويندوز', 'ما تنرسل تقارير الأعطال، والخدمة معطلة')
    'Edge: no startup boost or background mode' = @('Edge: بدون Startup Boost أو وضع الخلفية', 'Edge يتوقف عن التحميل المسبق والاشتغال بالخلفية')
    'Remove bloatware apps' = @('حذف التطبيقات الزائدة', 'الأخبار والطقس وSolitaire وTeams وSkype وClipchamp وغيرها')
    'Uninstall OneDrive' = @('إزالة OneDrive', 'يحذف تطبيق OneDrive. ملفاتك تبقى على القرص')
    'Disable SMBv1 (security)' = @('تعطيل SMBv1 (أمان)', 'يغلق بروتوكول مشاركة ملفات قديم وضعيف')
    'Disable Remote Assistance' = @('تعطيل المساعدة عن بعد', 'بدون اتصالات مساعدة عن بعد واردة')
    'Disable unneeded services' = @('تعطيل الخدمات غير الضرورية', 'الخرائط والفاكس والعرض التجريبي والهاتف والرقابة الأبوية وNFC ومشاركة WMP')
    'No forced auto-restart after updates' = @('بدون إعادة تشغيل إجبارية بعد التحديث', 'ويندوز ما يعيد التشغيل وانت مسجل دخول')
    'Stop Windows Update replacing GPU drivers' = @('منع Windows Update من استبدال تعريف كرت الشاشة', 'يحافظ على تعريف NVIDIA / AMD. تحدّثه أنت يدوياً')
    'Dark mode (apps + system)' = @('الوضع الداكن (التطبيقات + النظام)', 'ثيم داكن بكل مكان')
    'EvaAsu purple accent color' = @('لون EvaAsu البنفسجي', 'Royal Purple على قائمة ابدأ وشريط المهام وأشرطة العنوان والحواف')
    'EvaAsu wallpaper' = @('خلفية EvaAsu', 'خلفية سوداء بتوهج بنفسجي تُولَّد تلقائياً (يمكن استرجاع القديمة)')
    'Show file extensions and hidden files' = @('إظهار امتدادات الملفات والملفات المخفية', 'تشوف .exe / .bat / .png والعناصر المخفية')
    'Explorer opens This PC + compact view' = @('Explorer يفتح على This PC مع عرض مضغوط', 'مدير ملفات أنظف وأكثر كثافة')
    'Classic right-click menu (Windows 11)' = @('قائمة كليك يمين الكلاسيكية (ويندوز 11)', 'القائمة الكاملة بدون "إظهار المزيد من الخيارات"')
    'Clean taskbar (left, no Widgets / Chat / Task View)' = @('شريط مهام نظيف (يسار، بدون Widgets / Chat / Task View)', 'محاذاة لليسار مع أيقونة بحث فقط')
    'Desktop icons: This PC, User, Control Panel' = @('أيقونات سطح المكتب: This PC والمستخدم ولوحة التحكم', 'أيقونات سطح المكتب الكلاسيكية المفيدة')
    'Crisp ClearType fonts' = @('خطوط ClearType أوضح', 'عرض نصوص أحد وأوضح')
    'Clean temp files and recycle bin' = @('تنظيف الملفات المؤقتة وسلة المحذوفات', 'Temp وتقارير الأخطاء وكاش المصغرات وسلة المحذوفات')
    'Clear Windows Update download cache' = @('مسح كاش تحميل Windows Update', 'يحذف ملفات التحديث القديمة المحمّلة')
    'Disable reserved storage (frees about 7 GB)' = @('تعطيل التخزين المحجوز (يحرر حوالي 7 جيجا)', 'يرجّع المساحة. التحديثات تحتاج مساحة فارغة فخلّي شوية')
    'Component store cleanup (DISM)' = @('تنظيف Component Store (DISM)', 'يقلل حجم WinSxS. قد ياخذ عدة دقائق')
    'Repair Windows (DISM + SFC)' = @('إصلاح ويندوز (DISM + SFC)', 'يفحص ويصلح ملفات النظام التالفة. ياخذ وقت')
    'Optimize drives (SSD TRIM / HDD defrag)' = @('تحسين الأقراص (TRIM لـ SSD / Defrag لـ HDD)', 'يختار الطريقة المناسبة لكل نوع قرص تلقائياً')
    'Reset network stack' = @('إعادة ضبط حزمة الشبكة', 'Winsock وإعادة ضبط IP مع مسح DNS. أعد التشغيل بعدها')
    'Open Startup Apps manager' = @('فتح مدير برامج بدء التشغيل', 'عطّل البرامج اللي ما تحتاجها وقت الإقلاع (يوفر رام)')
    'Restart Explorer' = @('إعادة تشغيل Explorer', 'يطبق تغييرات شريط المهام والثيم فوراً')
    'Create restore point' = @('إنشاء نقطة استعادة', 'لقطة أمان قبل ما تجرب')
    'Show system info (CPU / GPU / RAM / disks)' = @('عرض معلومات الجهاز (CPU / GPU / RAM / الأقراص)', 'ملخص سريع للمواصفات بالسجل')
    'Install ''evaasu'' command + Desktop shortcut' = @('تثبيت أمر evaasu واختصار سطح المكتب', 'شغّل الأداة من أي ترمينال أو من أيقونة سطح المكتب')
}

$script:CatAr = @{
    'presets' = @('الإعدادات الجاهزة', 'اختيارات بنقرة وحدة. اختر إعداداً، راجع التعديلات، ثم اضغط تشغيل.')
    'perf' = @('الأداء', 'الطاقة والمؤثرات والإقلاع وسلوك القرص مضبوطة للسرعة.')
    'game' = @('الألعاب', 'زمن استجابة أقل، وثبات أفضل بالإطارات، وانقطاعات أقل.')
    'net' = @('الشبكة', 'Ping أقل واتصال أنظف.')
    'ram' = @('الذاكرة (RAM)', 'قلّل استهلاك الذاكرة بالخلفية. اختر بالضبط شنو تريد تطفي.')
    'priv' = @('الخصوصية وإزالة الزوائد', 'أزل التتبع والإعلانات والتطبيقات الجاهزة الزايدة.')
    'svc' = @('الخدمات والتحديثات', 'خلّي ويندوز هادي ويمكن التنبؤ بسلوكه.')
    'aes' = @('المظهر (بدون تأثير على الأداء)', 'الشكل والإحساس بألوان EvaAsu البنفسجية. ولا واحد منها يكلف أداء.')
    'tools' = @('الأدوات والصيانة', 'تنظيف وإصلاح وأدوات نظام. هذي إجراءات تُنفَّذ مرة وحدة.')
    'apps' = @('التطبيقات', 'ثبّت تطبيقات مشهورة عبر winget.')
}

$script:PresetAr = @{
    'lowend' = @('جهاز ضعيف', 'للأجهزة الضعيفة (رام 4-8 جيجا، HDD): مؤثرات أخف، عمليات خلفية أقل، Defender ألطف، وبدون تغييرات خطرة.')
    'full' = @('ألعاب كامل', 'الأداء والألعاب والشبكة والخصوصية وإزالة الزوائد. يتخطى العناصر المعلّمة بتحذير.')
    'safe' = @('آمن ومتوازن', 'مجموعة قليلة المخاطر. بدون حذف تطبيقات وبدون تغيير خدمات.')
    'ram' = @('رام قليل', 'كل شي يقلل استهلاك الذاكرة بالخلفية بدون ما يخرب ميزات.')
    'aes' = @('حزمة المظهر', 'وضع داكن، لون بنفسجي، خلفية، وشريط مهام أنظف.')
}

$script:Str = @{
    'ready' = @('Ready', 'جاهز')
    'selectRec' = @('Select recommended', 'تحديد الموصى به')
    'clear' = @('Clear', 'مسح')
    'clearAll' = @('Clear all selections', 'مسح كل الاختيارات')
    'freeRam' = @('Free RAM now', 'تفريغ الرام الآن')
    'memory' = @('MEMORY', 'الذاكرة')
    'apply' = @('Apply', 'تطبيق')
    'undo' = @('Undo', 'تراجع')
    'restore' = @('Restore point first', 'نقطة استعادة أولاً')
    'log' = @('Log', 'السجل')
    'run' = @('Run selected ({0})', 'تشغيل المحدد ({0})')
    'chipSafe' = @('SAFE', 'آمن')
    'chipCaution' = @('CAUTION', 'تحذير')
    'nothingSel' = @('Nothing selected. Tick the tweaks you want first.', 'ما اخترت شي. علّم على التعديلات اللي تريدها أول.')
    'changed' = @('EvaAsu.ps1 changed on disk after it started. Close and reopen EvaAsu.', 'تغيّر ملف EvaAsu.ps1 على القرص بعد التشغيل. سكّر الأداة وافتحها من جديد.')
    'running' = @('Running...', 'جاري التنفيذ...')
    'modeApply' = @('APPLY', 'تطبيق')
    'modeUndo' = @('UNDO', 'تراجع')
    'header' = @('EvaAsu - {0} {1} item(s)', 'EvaAsu - {0} لـ {1} عنصر')
    'done' = @('done', 'تم')
    'failed' = @('failed: ', 'فشل: ')
    'unexpected' = @('The worker process ended unexpectedly.', 'انتهت العملية الخلفية بشكل غير متوقع.')
    'finished' = @('Finished: {0} ok, {1} failed. A restart is recommended for some changes.', 'انتهى: {0} نجح، {1} فشل. يُنصح بإعادة التشغيل لبعض التغييرات.')
    'freeing' = @('Freeing memory...', 'جاري تفريغ الذاكرة...')
    'freed' = @('Freed about {0} MB of RAM (Windows refills its cache over time - that is normal).', 'تم تحرير حوالي {0} ميغا من الرام (ويندوز يعيد ملء الكاش مع الوقت وهذا طبيعي).')
    'freeFail' = @('Could not free RAM: ', 'تعذر تفريغ الرام: ')
    'presetPick' = @('Pick a preset to select its tweaks. You can still change anything in each category.', 'اختر إعداداً جاهزاً حتى يحدد تعديلاته. تكدر تغيّر أي شي بكل قسم.')
    'presetSel' = @('{0} tweaks selected. Review them in each category, then press Run.', 'تم تحديد {0} تعديل. راجعها بكل قسم ثم اضغط تشغيل.')
    'presetCleared' = @('Selection cleared.', 'تم مسح الاختيارات.')
    'detected' = @('Detected: {0} GB RAM, system drive type: {1}. ', 'تم اكتشاف: {0} جيجا رام، نوع قرص النظام: {1}. ')
    'unknown' = @('unknown', 'غير معروف')
    'recHdd' = @('Recommended: Low-End PC preset. On an HDD keep Fast Startup and SysMain ON.', 'الموصى به: إعداد "جهاز ضعيف". على HDD خلّي Fast Startup وSysMain شغّالين.')
    'recLow' = @('Recommended: Low-End PC preset.', 'الموصى به: إعداد "جهاز ضعيف".')
    'recOk' = @('Recommended: Safe and Balanced, or Full Gaming.', 'الموصى به: "آمن ومتوازن" أو "ألعاب كامل".')
}

function L([string]$k) { $v = $script:Str[$k]; if ($script:Lang -eq 'ar') { $v[1] } else { $v[0] } }
function Lf([string]$k) { [string]::Format((L $k), [object[]]$args) }
function Get-TName($t) { if ($script:Lang -eq 'ar' -and $script:ArT.ContainsKey($t.Name)) { $script:ArT[$t.Name][0] } else { $t.Name } }
function Get-TDesc($t) { if ($script:Lang -eq 'ar' -and $script:ArT.ContainsKey($t.Name)) { $script:ArT[$t.Name][1] } else { $t.Desc } }
function Get-CatName($c) { if ($script:Lang -eq 'ar') { $script:CatAr[$c.Id][0] } else { $c.Name } }
function Get-CatSub($c) { if ($script:Lang -eq 'ar') { $script:CatAr[$c.Id][1] } else { $c.Sub } }
function Get-PresetName($p) { if ($script:Lang -eq 'ar') { $script:PresetAr[$p.Tag][0] } else { $p.Name } }
function Get-PresetDesc($p) { if ($script:Lang -eq 'ar') { $script:PresetAr[$p.Tag][1] } else { $p.Desc } }

$script:SelfHash = (Get-FileHash -LiteralPath $script:EvaFile -Algorithm SHA256).Hash
$script:Cats = @(
    @{ Id = 'presets'; Name = 'Presets';             Sub = 'One-click selections. Pick a preset, review the tweaks, then press Run.' },
    @{ Id = 'perf';    Name = 'Performance';         Sub = 'Power, visuals, startup and disk behaviour tuned for speed.' },
    @{ Id = 'game';    Name = 'Gaming';              Sub = 'Lower latency, steadier frame pacing and fewer interruptions.' },
    @{ Id = 'net';     Name = 'Network';             Sub = 'Lower ping and a cleaner connection.' },
    @{ Id = 'ram';     Name = 'Memory (RAM)';        Sub = 'Cut background memory use. Pick exactly what you want to turn off.' },
    @{ Id = 'priv';    Name = 'Privacy & Debloat';   Sub = 'Remove tracking, ads and preinstalled clutter.' },
    @{ Id = 'svc';     Name = 'Services & Updates';  Sub = 'Keep Windows quiet and predictable.' },
    @{ Id = 'aes';     Name = 'Aesthetics';          Sub = 'Look and feel in EvaAsu purple. None of these cost performance.' },
    @{ Id = 'tools';   Name = 'Tools & Maintenance'; Sub = 'Cleanup, repair and system utilities. These are run-once actions.' },
    @{ Id = 'apps';    Name = 'Apps';                Sub = 'Install popular apps with winget.' }
)
$script:Presets = @(
    @{ Name = 'Low-End PC';      Tag = 'lowend'; Desc = 'For weak PCs (4-8 GB RAM, HDD): lighter visuals, fewer background processes, gentler Defender, no risky changes.' },
    @{ Name = 'Full Gaming';     Tag = 'full'; Desc = 'Performance, gaming, network, privacy and debloat. Skips items marked Caution.' },
    @{ Name = 'Safe & Balanced'; Tag = 'safe'; Desc = 'A low-risk subset. No debloat and no service changes.' },
    @{ Name = 'Low RAM';         Tag = 'ram';  Desc = 'Everything that trims background memory without breaking features.' },
    @{ Name = 'Aesthetics Pack'; Tag = 'aes';  Desc = 'Dark mode, purple accent, wallpaper and a cleaner taskbar.' }
)

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="EvaAsu" Width="1100" Height="720" MinWidth="1000" MinHeight="620"
        WindowStartupLocation="CenterScreen" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" ResizeMode="CanMinimize"
        FontFamily="Sora, IBM Plex Sans Arabic, Segoe UI Variable Display, Segoe UI"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False"/>
                </Track.DecreaseRepeatButton>
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border Background="#3B2A70" CornerRadius="4" Margin="1,0"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
                <Track.IncreaseRepeatButton>
                  <RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False"/>
                </Track.IncreaseRepeatButton>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="#1E1E2A" CornerRadius="3"/>
              <Border x:Name="PART_Indicator" HorizontalAlignment="Left" CornerRadius="3">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                    <GradientStop Color="#5A2EFF" Offset="0"/>
                    <GradientStop Color="#B66FFF" Offset="1"/>
                  </LinearGradientBrush>
                </Border.Background>
              </Border>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="WinBtn" TargetType="Button">
      <Setter Property="Width" Value="40"/>
      <Setter Property="Height" Value="30"/>
      <Setter Property="Foreground" Value="#9C98B5"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="8" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#2A2145"/>
                <Setter Property="Foreground" Value="#F5F5FA"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="GhostBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#D9D3F5"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="#14141F" BorderBrush="#2A2A3E" BorderThickness="1" CornerRadius="10" Padding="14,8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#8B3DFF"/>
                <Setter TargetName="Bd" Property="Background" Value="#1A1530"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="PrimaryBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="12" Padding="24,11">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                  <GradientStop Color="#5A2EFF" Offset="0"/>
                  <GradientStop Color="#8B3DFF" Offset="0.6"/>
                  <GradientStop Color="#B66FFF" Offset="1"/>
                </LinearGradientBrush>
              </Border.Background>
              <Border.Effect>
                <DropShadowEffect Color="#8B3DFF" BlurRadius="18" ShadowDepth="0" Opacity="0.5"/>
              </Border.Effect>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.9"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.75"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="PresetBtn" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
      <Setter Property="Width" Value="300"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="14" Background="#14141F" BorderBrush="#2A2A3E" BorderThickness="1" Padding="18,16">
              <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#8B3DFF"/>
                <Setter TargetName="Bd" Property="Background" Value="#1A1530"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="NavBtn" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9C98B5"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Bd" CornerRadius="10" Padding="12,9" Background="Transparent">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="Dot" Text="◆" FontSize="9" Foreground="#4B4766" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#171722"/>
                <Setter Property="Foreground" Value="#F5F5FA"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background">
                  <Setter.Value>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                      <GradientStop Color="#445A2EFF" Offset="0"/>
                      <GradientStop Color="#118B3DFF" Offset="1"/>
                    </LinearGradientBrush>
                  </Setter.Value>
                </Setter>
                <Setter TargetName="Dot" Property="Foreground" Value="#B66FFF"/>
                <Setter Property="Foreground" Value="#F5F5FA"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SegBtn" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9C98B5"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Bd" CornerRadius="9" Padding="16,7" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#8B3DFF"/>
                <Setter Property="Foreground" Value="#FFFFFF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="MiniCheck" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#B9B3D6"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="Bx" Width="17" Height="17" CornerRadius="5" BorderThickness="1.5" BorderBrush="#4B4766" Margin="0,0,8,0">
                <Path x:Name="Tick" FlowDirection="LeftToRight" Data="M3.5,8.5 L7,12 L13.5,5" Stroke="#FFFFFF" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bx" Property="Background" Value="#8B3DFF"/>
                <Setter TargetName="Bx" Property="BorderBrush" Value="#B66FFF"/>
                <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="TweakCard" TargetType="CheckBox">
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="Card" Background="#14141F" BorderBrush="#262636" BorderThickness="1" CornerRadius="12" Padding="14,12">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Border x:Name="Box" Width="22" Height="22" CornerRadius="7" BorderThickness="1.5" BorderBrush="#4B4766" Background="Transparent" VerticalAlignment="Top" Margin="0,2,14,0">
                  <Path x:Name="Tick" FlowDirection="LeftToRight" Data="M5,11 L9,15 L17,6" Stroke="#FFFFFF" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
                </Border>
                <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Card" Property="BorderBrush" Value="#5A3DB0"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Card" Property="BorderBrush" Value="#8B3DFF"/>
                <Setter TargetName="Card" Property="Background" Value="#1A1530"/>
                <Setter TargetName="Box" Property="Background" Value="#8B3DFF"/>
                <Setter TargetName="Box" Property="BorderBrush" Value="#B66FFF"/>
                <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="Root" CornerRadius="18" Background="#0B0B12" BorderBrush="#2A2145" BorderThickness="1">
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="260"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <Border Grid.Column="0" CornerRadius="18,0,0,18" Background="#0E0E18" BorderBrush="#1B1B28" BorderThickness="0,0,1,0">
        <Grid Margin="18,22,18,18">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Margin="4,0,0,16">
            <StackPanel Orientation="Horizontal">
              <Image x:Name="LogoImg" FlowDirection="LeftToRight" Width="54" Height="54" RenderOptions.BitmapScalingMode="HighQuality"/>
              <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
                <TextBlock Text="EvaAsu" FontFamily="Georgia" FontWeight="Bold" FontSize="28" Foreground="#F5F5FA"/>
                <TextBlock Text="Beyond Digital." FontSize="12" Foreground="#B66FFF"/>
              </StackPanel>
            </StackPanel>
            <Rectangle Height="2" Margin="0,18,0,0" RadiusX="1" RadiusY="1">
              <Rectangle.Fill>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                  <GradientStop Color="#005A2EFF" Offset="0"/>
                  <GradientStop Color="#8B3DFF" Offset="0.5"/>
                  <GradientStop Color="#00B66FFF" Offset="1"/>
                </LinearGradientBrush>
              </Rectangle.Fill>
            </Rectangle>
          </StackPanel>

          <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
            <StackPanel x:Name="NavHost"/>
          </ScrollViewer>

          <Border Grid.Row="2" Margin="0,12,0,0" CornerRadius="14" Background="#14141F" BorderBrush="#262636" BorderThickness="1" Padding="14">
            <StackPanel>
              <TextBlock x:Name="MemLabel" Text="MEMORY" FontSize="10" FontWeight="SemiBold" Foreground="#9C98B5"/>
              <TextBlock x:Name="RamText" Text="-" FontSize="17" FontWeight="SemiBold" Foreground="#F5F5FA" Margin="0,2,0,8"/>
              <ProgressBar x:Name="RamBar" Minimum="0" Maximum="100" Value="0"/>
              <Button x:Name="BtnFree" Content="Free RAM now" Style="{StaticResource GhostBtn}" Margin="0,12,0,0"/>
            </StackPanel>
          </Border>
        </Grid>
      </Border>

      <Grid Grid.Column="1">
        <Grid.RowDefinitions>
          <RowDefinition Height="44"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Border x:Name="TitleBar" Grid.Row="0" Background="Transparent">
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,8,14,0" VerticalAlignment="Top">
            <Button x:Name="BtnLang" Content="AR" Style="{StaticResource WinBtn}" Width="82" FontSize="12.5"/>
            <Button x:Name="BtnMin" Content="–" Style="{StaticResource WinBtn}"/>
            <Button x:Name="BtnClose" Content="×" Style="{StaticResource WinBtn}" FontSize="18"/>
          </StackPanel>
        </Border>

        <Grid Grid.Row="1" Margin="30,0,30,14">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <StackPanel>
            <TextBlock x:Name="PageTitle" Text="Presets" FontSize="26" FontWeight="SemiBold" Foreground="#F5F5FA"/>
            <TextBlock x:Name="PageSub" Text="" FontSize="13" Foreground="#9C98B5" Margin="0,3,0,0" TextWrapping="Wrap"/>
          </StackPanel>
          <StackPanel x:Name="PageBtns" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Bottom">
            <Button x:Name="BtnAll" Content="Select recommended" Style="{StaticResource GhostBtn}" Margin="0,0,8,0"/>
            <Button x:Name="BtnClear" Content="Clear" Style="{StaticResource GhostBtn}"/>
          </StackPanel>
        </Grid>

        <ScrollViewer x:Name="ListHost" Grid.Row="2" Margin="30,0,18,0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"/>

        <Border Grid.Row="3" Margin="30,12,30,0" Background="#11111B" CornerRadius="14" BorderBrush="#262636" BorderThickness="1" Padding="12">
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <Border Grid.Column="0" Background="#0B0B12" CornerRadius="11" Padding="3" VerticalAlignment="Center">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbApply" Content="Apply" GroupName="mode" IsChecked="True" Style="{StaticResource SegBtn}"/>
                <RadioButton x:Name="RbUndo" Content="Undo" GroupName="mode" Style="{StaticResource SegBtn}"/>
              </StackPanel>
            </Border>
            <CheckBox x:Name="ChkRestore" Grid.Column="1" Content="Restore point first" IsChecked="True" Style="{StaticResource MiniCheck}" Margin="16,0,0,0" VerticalAlignment="Center"/>
            <StackPanel Grid.Column="2" Margin="18,0,18,0" VerticalAlignment="Center">
              <TextBlock x:Name="Status" Text="Ready" FontSize="12" Foreground="#9C98B5" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="Prog" Minimum="0" Maximum="1" Value="0" Margin="0,6,0,0"/>
            </StackPanel>
            <Button x:Name="BtnLog" Grid.Column="3" Content="Log" Style="{StaticResource GhostBtn}" Margin="0,0,10,0"/>
            <Button x:Name="BtnRun" Grid.Column="4" Content="Run selected (0)" Style="{StaticResource PrimaryBtn}"/>
          </Grid>
        </Border>

        <Border x:Name="LogPanel" Grid.Row="4" Visibility="Collapsed" Margin="30,10,30,16" Height="170" CornerRadius="12" Background="#09090F" BorderBrush="#262636" BorderThickness="1">
          <TextBox x:Name="LogBox" IsReadOnly="True" Background="Transparent" Foreground="#CFC8F0" BorderThickness="0" FontFamily="Cascadia Mono, Consolas" FontSize="12" Padding="12,10" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"/>
        </Border>
        <Border Grid.Row="4" Height="0" Margin="0,0,0,16"/>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

try {
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
    $script:Win = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    [void][System.Windows.MessageBox]::Show("EvaAsu could not build its window:`n`n" + $_.Exception.Message, 'EvaAsu')
    return
}
foreach ($n in 'TitleBar','MemLabel','BtnLang','BtnMin','BtnClose','LogoImg','NavHost','RamText','RamBar','BtnFree','PageTitle','PageSub','PageBtns','BtnAll','BtnClear','ListHost','RbApply','RbUndo','ChkRestore','Status','Prog','BtnLog','BtnRun','LogPanel','LogBox') {
    Set-Variable -Name $n -Value $script:Win.FindName($n) -Scope Script
}

function Br([string]$hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }

# logo + window icon
try {
    $bytes = [Convert]::FromBase64String($script:LogoB64)
    $ms = New-Object System.IO.MemoryStream -ArgumentList (, $bytes)
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = $ms; $bi.EndInit(); $bi.Freeze()
    $script:LogoImg.Source = $bi
    $script:Win.Icon = $bi
} catch {}

# ----- cards
function New-Chip([string]$text, [string]$fg, [string]$bg) {
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = New-Object System.Windows.CornerRadius -ArgumentList 6
    $b.Padding = New-Object System.Windows.Thickness -ArgumentList 7, 1, 7, 2
    $b.Margin = New-Object System.Windows.Thickness -ArgumentList 10, 0, 0, 0
    $b.Background = Br $bg
    $b.VerticalAlignment = 'Center'
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text; $t.FontSize = 10; $t.FontWeight = 'SemiBold'; $t.Foreground = Br $fg
    $b.Child = $t
    $b
}
function Update-Count {
    $n = @($script:Tweaks | Where-Object { $_.Ctrl -and $_.Ctrl.IsChecked }).Count
    $script:BtnRun.Content = (Lf 'run' $n)
}
function New-Card($t) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $script:Win.FindResource('TweakCard')
    $g = New-Object System.Windows.Controls.Grid
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $c1.Width = New-Object System.Windows.GridLength -ArgumentList 1, 'Star'
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $c2.Width = [System.Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2)
    $sp = New-Object System.Windows.Controls.StackPanel
    $row = New-Object System.Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $tn = New-Object System.Windows.Controls.TextBlock
    $tn.Text = (Get-TName $t); $tn.FontSize = 14; $tn.FontWeight = 'SemiBold'; $tn.Foreground = Br '#F5F5FA'
    [void]$row.Children.Add($tn)
    $chipB = $null; $chipKind = ''
    if ($t.Warn) { $chipB = New-Chip (L 'chipCaution') '#FFBE3C' '#26FFBE3C'; $chipKind = 'chipCaution' }
    elseif ($t.Tags -contains 'safe') { $chipB = New-Chip (L 'chipSafe') '#B66FFF' '#268B3DFF'; $chipKind = 'chipSafe' }
    if ($chipB) { [void]$row.Children.Add($chipB) }
    $td = New-Object System.Windows.Controls.TextBlock
    $td.Text = (Get-TDesc $t); $td.FontSize = 12; $td.Foreground = Br '#9C98B5'; $td.TextWrapping = 'Wrap'
    $td.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 3, 0, 0
    [void]$sp.Children.Add($row); [void]$sp.Children.Add($td)
    $st = New-Object System.Windows.Controls.TextBlock
    $st.FontSize = 15; $st.FontWeight = 'Bold'; $st.VerticalAlignment = 'Center'
    $st.Margin = New-Object System.Windows.Thickness -ArgumentList 12, 0, 0, 0
    [System.Windows.Controls.Grid]::SetColumn($st, 1)
    [void]$g.Children.Add($sp); [void]$g.Children.Add($st)
    $cb.Content = $g
    $cb.Add_Checked({ Update-Count }); $cb.Add_Unchecked({ Update-Count })
    $t | Add-Member -NotePropertyName Ctrl -NotePropertyValue $cb -Force
    $t | Add-Member -NotePropertyName St -NotePropertyValue $st -Force
    $t | Add-Member -NotePropertyName NameTb -NotePropertyValue $tn -Force
    $t | Add-Member -NotePropertyName DescTb -NotePropertyValue $td -Force
    $t | Add-Member -NotePropertyName ChipTb -NotePropertyValue $(if ($chipB) { $chipB.Child } else { $null }) -Force
    $t | Add-Member -NotePropertyName ChipKind -NotePropertyValue $chipKind -Force
    $cb
}

$script:Panels = @{}
foreach ($c in $script:Cats) {
    if ($c.Id -eq 'presets') { continue }
    $p = New-Object System.Windows.Controls.StackPanel
    $p.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 10, 0
    foreach ($t in @($script:Tweaks | Where-Object { $_.Cat -eq $c.Id })) { [void]$p.Children.Add((New-Card $t)) }
    $script:Panels[$c.Id] = $p
}

# ----- presets page
$script:PresetPanel = New-Object System.Windows.Controls.StackPanel
$script:PresetPanel.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 10, 0
$script:PresetCtrls = @()
$wrap = New-Object System.Windows.Controls.WrapPanel
[void]$script:PresetPanel.Children.Add($wrap)
$script:PresetInfo = New-Object System.Windows.Controls.TextBlock
$script:PresetInfo.FontSize = 13; $script:PresetInfo.Foreground = Br '#B66FFF'; $script:PresetInfo.TextWrapping = 'Wrap'
$script:PresetInfo.Margin = New-Object System.Windows.Thickness -ArgumentList 2, 8, 0, 0
$script:PresetInfo.Text = (L 'presetPick')
[void]$script:PresetPanel.Children.Add($script:PresetInfo)
foreach ($pr in $script:Presets) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $script:Win.FindResource('PresetBtn')
    $b.Tag = $pr.Tag
    $sp = New-Object System.Windows.Controls.StackPanel
    $h = New-Object System.Windows.Controls.TextBlock
    $h.Text = (Get-PresetName $pr); $h.FontSize = 17; $h.FontWeight = 'SemiBold'; $h.Foreground = Br '#F5F5FA'
    $d = New-Object System.Windows.Controls.TextBlock
    $d.Text = (Get-PresetDesc $pr); $d.FontSize = 12; $d.Foreground = Br '#9C98B5'; $d.TextWrapping = 'Wrap'
    $d.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 5, 0, 0
    [void]$sp.Children.Add($h); [void]$sp.Children.Add($d)
    $b.Content = $sp
    $b.Add_Click({
        param($s, $e)
        $tag = [string]$s.Tag
        foreach ($t in $script:Tweaks) { $t.Ctrl.IsChecked = (($t.Tags -contains $tag) -and (-not $t.Warn)) }
        Update-Count
        $n = @($script:Tweaks | Where-Object { $_.Ctrl.IsChecked }).Count
        $script:PresetInfo.Text = (Lf 'presetSel' $n)
    })
    [void]$wrap.Children.Add($b)
    $script:PresetCtrls += [pscustomobject]@{ Pr = $pr; Title = $h; Desc = $d }
}
$clr = New-Object System.Windows.Controls.Button
$clr.Style = $script:Win.FindResource('GhostBtn')
$clr.Content = (L 'clearAll')
$clr.HorizontalAlignment = 'Left'
$clr.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 14, 0, 0
$clr.Add_Click({
    foreach ($t in $script:Tweaks) { $t.Ctrl.IsChecked = $false }
    Update-Count
    $script:PresetInfo.Text = (L 'presetCleared')
})
[void]$script:PresetPanel.Children.Add($clr)

# ----- pages / nav
$script:CurPage = 'presets'
function Show-Page([string]$id) {
    $script:CurPage = $id
    $cat = $script:Cats | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    $script:PageTitle.Text = (Get-CatName $cat)
    $script:PageSub.Text = (Get-CatSub $cat)
    if ($id -eq 'presets') {
        $script:PageBtns.Visibility = 'Collapsed'
        $script:ListHost.Content = $script:PresetPanel
    } else {
        $script:PageBtns.Visibility = 'Visible'
        $script:ListHost.Content = $script:Panels[$id]
    }
    $script:ListHost.ScrollToTop()
}
$first = $null
foreach ($c in $script:Cats) {
    $rb = New-Object System.Windows.Controls.RadioButton
    $rb.Style = $script:Win.FindResource('NavBtn')
    $rb.Content = (Get-CatName $c)
    $rb.GroupName = 'nav'
    $rb.Tag = $c.Id
    $rb.Add_Checked({ param($s, $e) Show-Page ([string]$s.Tag) })
    [void]$script:NavHost.Children.Add($rb)
    if (-not $first) { $first = $rb }
}
$first.IsChecked = $true

$script:BtnAll.Add_Click({
    foreach ($t in @($script:Tweaks | Where-Object { $_.Cat -eq $script:CurPage })) { $t.Ctrl.IsChecked = (-not $t.Warn) }
    Update-Count
})
$script:BtnClear.Add_Click({
    foreach ($t in @($script:Tweaks | Where-Object { $_.Cat -eq $script:CurPage })) { $t.Ctrl.IsChecked = $false }
    Update-Count
})

# ----- window chrome
$script:TitleBar.Add_MouseLeftButtonDown({ param($s, $e) if ($e.ButtonState -eq 'Pressed') { $script:Win.DragMove() } })
$script:BtnMin.Add_Click({ $script:Win.WindowState = 'Minimized' })
$script:BtnClose.Add_Click({ $script:Win.Close() })
$script:BtnLog.Add_Click({
    if ($script:LogPanel.Visibility -eq 'Visible') { $script:LogPanel.Visibility = 'Collapsed' } else { $script:LogPanel.Visibility = 'Visible' }
})

# ----- RAM meter
$script:CI = New-Object Microsoft.VisualBasic.Devices.ComputerInfo
function Update-Ram {
    try {
        $tot = [double]$script:CI.TotalPhysicalMemory
        $free = [double]$script:CI.AvailablePhysicalMemory
        $used = $tot - $free
        $script:RamText.Text = [string][char]0x200E + ('{0:N1} / {1:N1} GB' -f ($used / 1GB), ($tot / 1GB))
        $script:RamBar.Value = [math]::Round(($used / $tot) * 100)
    } catch {}
}
Update-Ram
function Get-SysHint {
    $ram = [math]::Round([double]$script:CI.TotalPhysicalMemory / 1GB)
    $media = 'unknown'
    try {
        $dn = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop | Get-Disk).Number
        $media = [string](Get-PhysicalDisk -ErrorAction Stop | Where-Object { [int]$_.DeviceId -eq $dn } | Select-Object -First 1).MediaType
    } catch {}
    $mediaShown = if ($media -eq 'unknown') { L 'unknown' } else { $media }
    $txt = (Lf 'detected' $ram $mediaShown)
    if ($media -eq 'HDD') { $txt += (L 'recHdd') }
    elseif ($ram -le 8) { $txt += (L 'recLow') }
    else { $txt += (L 'recOk') }
    $txt
}

$script:RamTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:RamTimer.Interval = [TimeSpan]::FromSeconds(3)
$script:RamTimer.Add_Tick({ Update-Ram })
$script:RamTimer.Start()
$script:BtnFree.Add_Click({
    $script:Status.Text = (L 'freeing')
    try {
        $mb = Free-EvaRam
        Update-Ram
        $script:Status.Text = (Lf 'freed' $mb)
    } catch { $script:Status.Text = (L 'freeFail') + $_.Exception.Message }
})

# ----- run engine (hidden child process + log file)
$script:RunProc = $null; $script:RunLog = $null; $script:LogPos = 0
$script:RunTotal = 0; $script:RunDone = 0; $script:RunFail = 0
function Add-Log([string]$text) { $script:LogBox.AppendText($text + "`r`n"); $script:LogBox.ScrollToEnd() }
function Read-NewLog {
    if (-not (Test-Path -LiteralPath $script:RunLog)) { return @() }
    $txt = ''
    $fs = [IO.File]::Open($script:RunLog, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        [void]$fs.Seek($script:LogPos, [IO.SeekOrigin]::Begin)
        $sr = New-Object IO.StreamReader -ArgumentList $fs, ([Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $script:LogPos = $fs.Position
    } finally { $fs.Dispose() }
    @($txt -split "`r?`n" | Where-Object { $_ })
}
function Complete-Run {
    $script:RunTimer.Stop()
    $script:BtnRun.IsEnabled = $true
    $script:Prog.Value = $script:Prog.Maximum
    $script:Status.Text = (Lf 'finished' $script:RunDone $script:RunFail)
    Add-Log ''
    Add-Log $script:Status.Text
    try { Remove-Item -LiteralPath $script:RunLog -Force -ErrorAction SilentlyContinue } catch {}
}
function Start-Run {
    $sel = @($script:Tweaks | Where-Object { $_.Ctrl.IsChecked })
    if ($sel.Count -eq 0) { $script:Status.Text = (L 'nothingSel'); return }
    $nowHash = (Get-FileHash -LiteralPath $script:EvaFile -Algorithm SHA256).Hash
    if ($nowHash -ne $script:SelfHash) { $script:Status.Text = (L 'changed'); return }
    $undo = [bool]$script:RbUndo.IsChecked
    $restore = [bool]$script:ChkRestore.IsChecked
    $script:RunLog = Join-Path $env:TEMP ('EvaAsu-' + [guid]::NewGuid().ToString('N') + '.log')
    [IO.File]::WriteAllText($script:RunLog, '')
    $script:LogPos = 0; $script:RunDone = 0; $script:RunFail = 0; $script:RunTotal = $sel.Count
    foreach ($t in $sel) { $t.St.Text = '' }
    $script:Prog.Maximum = $sel.Count; $script:Prog.Value = 0
    $script:BtnRun.IsEnabled = $false
    $script:LogBox.Clear()
    $script:LogPanel.Visibility = 'Visible'
    $mode = if ($undo) { L 'modeUndo' } else { L 'modeApply' }
    Add-Log (Lf 'header' $mode $sel.Count)
    $script:Status.Text = (L 'running')
    $ids = ($sel | ForEach-Object { $_.Id }) -join ','
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$($script:EvaFile)`"", '-Worker', '-Ids', "`"$ids`"", '-LogFile', "`"$($script:RunLog)`"")
    if ($undo) { $argList += '-Undo' }
    if ($restore) { $argList += '-Restore' }
    $script:RunProc = Start-Process -FilePath powershell.exe -ArgumentList $argList -PassThru -WindowStyle Hidden
    $script:RunTimer.Start()
}
$script:RunTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:RunTimer.Interval = [TimeSpan]::FromMilliseconds(350)
$script:RunTimer.Add_Tick({
    $finished = $false
    foreach ($l in (Read-NewLog)) {
        if ($l.StartsWith('@@START|')) {
            $p = $l.Split('|', 3)
            $t = $script:Tweaks | Where-Object { $_.Id -eq $p[1] } | Select-Object -First 1
            $shown = if ($t) { Get-TName $t } else { $p[2] }
            Add-Log ('> ' + $shown)
            if ($t) { $t.St.Text = '...'; $t.St.Foreground = Br '#9C98B5' }
            $script:Status.Text = $shown
        } elseif ($l.StartsWith('@@OK|')) {
            $id = $l.Split('|')[1]
            $t = $script:Tweaks | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if ($t) { $t.St.Text = [string][char]0x2713; $t.St.Foreground = Br '#B66FFF' }
            Add-Log ('    ' + (L 'done'))
            $script:RunDone++; $script:Prog.Value = [math]::Min($script:Prog.Maximum, $script:RunDone + $script:RunFail)
        } elseif ($l.StartsWith('@@FAIL|')) {
            $p = $l.Split('|', 3)
            $t = $script:Tweaks | Where-Object { $_.Id -eq $p[1] } | Select-Object -First 1
            if ($t) { $t.St.Text = [string][char]0x2717; $t.St.Foreground = Br '#FF4D7D' }
            Add-Log ('    ' + (L 'failed') + $p[2])
            $script:RunFail++; $script:Prog.Value = [math]::Min($script:Prog.Maximum, $script:RunDone + $script:RunFail)
        } elseif ($l.StartsWith('@@INFO|')) {
            Add-Log ($l.Substring(7))
        } elseif ($l -eq '@@DONE') {
            $finished = $true
        } else {
            Add-Log ('    ' + $l)
        }
    }
    if (-not $finished -and $script:RunProc -and $script:RunProc.HasExited) {
        foreach ($l in (Read-NewLog)) { if ($l -eq '@@DONE') { $finished = $true } }
        if (-not $finished) { $finished = $true; Add-Log (L 'unexpected') }
    }
    if ($finished) { Complete-Run; Update-Ram }
})
$script:BtnRun.Add_Click({ Start-Run })

$script:Win.Add_Closed({
    try { $script:RamTimer.Stop(); $script:RunTimer.Stop() } catch {}
})

function Apply-Lang {
    $ar = ($script:Lang -eq 'ar')
    $script:Win.FlowDirection = if ($ar) { 'RightToLeft' } else { 'LeftToRight' }
    $script:LogBox.FlowDirection = 'LeftToRight'
    $script:BtnLang.Content = if ($ar) { 'English' } else { 'العربية' }
    foreach ($rb in $script:NavHost.Children) {
        $c = $script:Cats | Where-Object { $_.Id -eq $rb.Tag } | Select-Object -First 1
        $rb.Content = (Get-CatName $c)
    }
    foreach ($t in $script:Tweaks) {
        $t.NameTb.Text = (Get-TName $t)
        $t.DescTb.Text = (Get-TDesc $t)
        if ($t.ChipTb) { $t.ChipTb.Text = (L $t.ChipKind) }
    }
    foreach ($pc in $script:PresetCtrls) { $pc.Title.Text = (Get-PresetName $pc.Pr); $pc.Desc.Text = (Get-PresetDesc $pc.Pr) }
    $script:BtnAll.Content = (L 'selectRec')
    $script:BtnClear.Content = (L 'clear')
    $script:BtnFree.Content = (L 'freeRam')
    $script:MemLabel.Text = (L 'memory')
    $script:RbApply.Content = (L 'apply')
    $script:RbUndo.Content = (L 'undo')
    $script:ChkRestore.Content = (L 'restore')
    $script:BtnLog.Content = (L 'log')
    $clr.Content = (L 'clearAll')
    $cat = $script:Cats | Where-Object { $_.Id -eq $script:CurPage } | Select-Object -First 1
    $script:PageTitle.Text = (Get-CatName $cat)
    $script:PageSub.Text = (Get-CatSub $cat)
    $script:PresetInfo.Text = (Get-SysHint) + ' ' + (L 'presetPick')
    if ($script:BtnRun.IsEnabled) { $script:Status.Text = (L 'ready') }
    Update-Count
    Update-Ram
}
$script:BtnLang.Add_Click({
    $script:Lang = if ($script:Lang -eq 'ar') { 'en' } else { 'ar' }
    try { Set-Reg 'HKCU:\Software\EvaAsu' Lang $script:Lang 'String' } catch {}
    Apply-Lang
})
Apply-Lang
[void]$script:Win.ShowDialog()
