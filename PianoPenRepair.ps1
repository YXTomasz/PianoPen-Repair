#Requires -Version 5.1
<#
Xiaomi Focus Pen Pro repair helper for Xiaomi Pad 8 Pro (Piano, Windows 11 ARM64).

This script is independent from C:\Piano-Base-20261210 and never writes to it.
It only targets:
  * ACPI\CLFN0005\0  (Southchip SC96231 stylus wireless charger)
  * BTHLEDevice\...VID&010022_PID&5081... (Focus Pen Pro HID-over-GATT node)
  * The existing xiaomi_piano_sc96231_pairing scheduled task

Validated on Windows 11 Pro 26H1 build 28000.3620 ARM64, Xiaomi Pad 8 Pro,
xiaomi_focus_pen.inf 1.0.2.1, xiaomi_piano_sc96231.inf 1.0.0.16.
#>
[CmdletBinding()]
param(
    [ValidateSet('Diagnose','BackupBaseline','BindDriver','RepairPairing','FullRepair','ResetPairing')]
    [string]$Mode = 'Diagnose',
    [switch]$Force,
    [string]$BackupRoot
)

$ErrorActionPreference = 'Stop'
$Script:LogPath = $null
$Script:ChargerPath = 'SYSTEM\CurrentControlSet\Enum\ACPI\CLFN0005\0\Device Parameters'
$Script:PenName = 'Xiaomi Focus Pen Pro'

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $Message
    Write-Host $line
    if ($Script:LogPath) { Add-Content -LiteralPath $Script:LogPath -Value $line -Encoding UTF8 }
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Platform {
    $arch = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Architecture
    # Win32_Processor Architecture 12 = ARM64. PROCESSOR_ARCHITEW6432 also covers a WOW64 caller.
    if ($arch -ne 12 -and $env:PROCESSOR_ARCHITECTURE -ne 'ARM64' -and $env:PROCESSOR_ARCHITEW6432 -ne 'ARM64') {
        throw "This repair is only for ARM64 Windows. Win32_Processor.Architecture=$arch"
    }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    if ($cs.Model -notmatch 'Xiaomi Pad 8 Pro') { throw "Unexpected model: $($cs.Model). This script targets Xiaomi Pad 8 Pro only." }
    if (-not (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\CLFN0005\0')) { throw 'SC96231 charger ACPI device key not found.' }
}

function Get-DriverPackage {
    param([string]$OriginalLeaf)
    $all = @(Get-WindowsDriver -Online -ErrorAction Stop)
    $hits = @($all | Where-Object { [IO.Path]::GetFileName($_.OriginalFileName) -ieq $OriginalLeaf })
    if (-not $hits.Count) { return $null }
    return ($hits | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1)
}

function Get-HidNode {
    return (Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
        $_.InstanceId -match '^BTHLEDevice\\\{00001812-' -and $_.InstanceId -match 'PID&5081'
    } | Select-Object -First 1)
}

function Get-ChargerKey {
    param([bool]$Writable = $false)
    return [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($Script:ChargerPath, $Writable)
}

function Get-ChargerState {
    param($Key)
    $mac = $Key.GetValue('PenMac', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $isBytes = $mac -is [byte[]]
    $macValid = $isBytes -and $mac.Length -eq 6 -and (@($mac | Where-Object { $_ -ne 0 }).Count -gt 0)
    [pscustomobject]@{
        Hall = [int]$Key.GetValue('PenHall', -999)
        TxMode = [int]$Key.GetValue('TxMode', -999)
        Battery = [int]$Key.GetValue('PenBattery', -999)
        PenType = [int]$Key.GetValue('PenType', -999)
        MacValid = [bool]$macValid
        Vout = [int]$Key.GetValue('TxVoutMv', -999)
        Iout = [int]$Key.GetValue('TxIoutMa', -999)
        Power = [int]$Key.GetValue('TxPowerMw', -999)
    }
}

function Format-ChargerState {
    param($S)
    return ('Hall={0} TxMode=0x{1:X8} Battery={2} Type={3} MacValid={4} Vout={5} Iout={6} Power={7}' -f $S.Hall, $S.TxMode, $S.Battery, $S.PenType, $S.MacValid, $S.Vout, $S.Iout, $S.Power)
}

function Get-HelperProcess {
    return @(Get-Process -Name 'xiaomi_piano_sc96231_pairing' -ErrorAction SilentlyContinue)
}

function Invoke-HelperProbe {
    $task = Get-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing' -ErrorAction SilentlyContinue
    if (-not $task) { return '' }
    $exe = @($task.Actions)[0].Execute
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return '' }
    return ((& $exe --probe 2>&1 | Out-String).Trim() -replace '\s+', ' ')
}

function Show-Diagnosis {
    Assert-Platform
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Host ("OS: {0} {1} build {2}.{3} {4}" -f $os.Caption, $os.Version, $os.BuildNumber, (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR, $os.OSArchitecture)
    Write-Host ("Computer: {0}" -f (Get-CimInstance Win32_ComputerSystem).Model)
    Write-Host ("Power plan: {0}" -f ((powercfg /getactivescheme) -join ' '))
    foreach ($name in 'xiaomi_focus_pen.inf','xiaomi_piano_sc96231.inf','xiaomi_piano_sc96231_pairing.inf','xiaomi_piano_sc96231_pairing_ext.inf') {
        $d = Get-DriverPackage $name
        if ($d) { Write-Host ("Driver package: {0} -> {1}, version {2}" -f $name, $d.Driver, $d.Version) }
        else { Write-Host ("Driver package MISSING: {0}" -f $name) -ForegroundColor Red }
    }
    $hid = Get-HidNode
    if ($hid) {
        $p = Get-PnpDeviceProperty -InstanceId $hid.InstanceId -ErrorAction SilentlyContinue
        $inf = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_DriverInfPath').Data -join ','
        $ver = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_DriverVersion').Data -join ','
        $problem = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data -join ','
        Write-Host ("HID 1812: Present={0} Status={1} Problem={2} Inf={3} Version={4}" -f $hid.Present, $hid.Status, $problem, $inf, $ver)
        if ($problem -ne '0') {
            $ps = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemStatus').Data -join ','
            Write-Host ("ProblemStatus={0} (0xC00000B9 = cannot interpret HID report descriptor)" -f $ps)
        }
    } else {
        Write-Host 'HID 1812 node not found. Pen may be disconnected, asleep, or not yet enumerated.' -ForegroundColor Yellow
    }
    $key = Get-ChargerKey $false
    if ($key) { try { Write-Host ("SC96231: {0}" -f (Format-ChargerState (Get-ChargerState $key))) } finally { $key.Close() } }
    $helper = Get-HelperProcess
    Write-Host ("Pairing helper PIDs: {0}" -f (($helper | ForEach-Object { $_.Id }) -join ','))
    $task = Get-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing' -ErrorAction SilentlyContinue
    if ($task) { Write-Host ("Pairing task: {0}; action: {1}" -f $task.State, @($task.Actions)[0].Execute) }
    else { Write-Host 'Pairing scheduled task missing.' -ForegroundColor Yellow }
    $probe = Invoke-HelperProbe
    if ($probe) { Write-Host ("Probe: {0}" -f $probe) }
    $bt = Get-Service bthserv -ErrorAction SilentlyContinue
    if ($bt) { Write-Host ("Bluetooth service: {0}" -f $bt.Status) }
}

function Invoke-BindDriver {
    $node = Get-HidNode
    if (-not $node) {
        Write-Log 'HID 1812 node absent; requesting a PnP scan.' 'WARN'
        & pnputil.exe /scan-devices | Out-Host
        Start-Sleep -Seconds 3
        $node = Get-HidNode
    }
    if (-not $node) { throw 'HID 1812 node not found. Wake/connect the pen first, then retry BindDriver.' }
    $props = Get-PnpDeviceProperty -InstanceId $node.InstanceId -ErrorAction SilentlyContinue
    $infNow = @(($props | Where-Object KeyName -eq 'DEVPKEY_Device_DriverInfPath').Data)[0]
    $problemNow = @(($props | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data)[0]
    Write-Log ("HID before: Present={0} Status={1} Problem={2} Inf={3}" -f $node.Present, $node.Status, $problemNow, $infNow)
    $pkg = Get-DriverPackage 'xiaomi_focus_pen.inf'
    if (-not $pkg) { throw 'xiaomi_focus_pen.inf is not installed. Install the vendor driver package first (for example with the Piano base package Online-Repair.cmd), then retry.' }
    if ($infNow -ieq $pkg.Driver -and $problemNow -eq '0' -and $node.Status -eq 'OK' -and -not $Force) {
        Write-Log ("Already bound to {0}. Nothing to change." -f $pkg.Driver)
        return $true
    }
    $hwids = @(($props | Where-Object KeyName -eq 'DEVPKEY_Device_HardwareIds').Data)
    $hwid = $hwids | Where-Object { $_ -match '^BTHLEDevice\\\{00001812-.*VID&010022.*PID&5081' } | Select-Object -First 1
    if (-not $hwid) { throw 'HID node hardware IDs do not match Focus Pen Pro (VID 0022 / PID 5081). Refusing to bind.' }
    $infPath = Join-Path $env:windir ('INF\' + $pkg.Driver)
    if (-not (Test-Path -LiteralPath $infPath)) { throw "Published INF not found: $infPath" }
    if (-not ('DshPianoPnpBind' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DshPianoPnpBind {
    [DllImport("newdev.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool UpdateDriverForPlugAndPlayDevicesW(IntPtr hwndParent, string HardwareId, string FullInfPath, uint InstallFlags, [MarshalAs(UnmanagedType.Bool)] out bool bRebootRequired);
}
'@
    }
    $reboot = $false
    $ok = [DshPianoPnpBind]::UpdateDriverForPlugAndPlayDevicesW([IntPtr]::Zero, $hwid, $infPath, 5, [ref]$reboot)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok) { throw ("UpdateDriverForPlugAndPlayDevicesW failed, win32={0}" -f $err) }
    Write-Log ("Driver bind requested: {0} -> {1}; rebootRequired={2}" -f $pkg.Driver, $pkg.Version, $reboot)
    $good = $false
    for ($i = 0; $i -lt 50; $i++) {
        Start-Sleep -Milliseconds 400
        $now = Get-PnpDeviceProperty -InstanceId $node.InstanceId -ErrorAction SilentlyContinue
        $inf2 = @(($now | Where-Object KeyName -eq 'DEVPKEY_Device_DriverInfPath').Data)[0]
        $prob2 = @(($now | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data)[0]
        $present = @(($now | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data).Count -gt 0
        if ($inf2 -ieq $pkg.Driver -and $prob2 -eq '0') { $good = $true; break }
    }
    $d = Get-HidNode
    if ($good -and $d) { Write-Log ("HID after: Present={0} Status={1} Problem={2} Inf={3} Version={4}" -f $d.Present, $d.Status, $d.Problem, $pkg.Driver, $pkg.Version) }
    if (-not $good) { throw ("Bind did not reach Problem=0 with {0}. Check Device Manager and setupapi.dev.log." -f $pkg.Driver) }
    & pnputil.exe /scan-devices | Out-Null
    Start-Sleep -Seconds 3
    $children = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^HID\\\{00001812-' -and $_.InstanceId -match 'PID&5081' })
    Write-Log ("HID child collections found: {0}" -f $children.Count)
    foreach ($c in ($children | Sort-Object InstanceId)) {
        $tag = if ($c.InstanceId -match 'Col(\d+)') { 'COL' + $Matches[1] } else { 'HID' }
        Write-Log ("  {0}: Present={1} Status={2} Problem={3} Name={4}" -f $tag, $c.Present, $c.Status, $c.Problem, $c.FriendlyName)
    }
    return $true
}

function Invoke-RepairPairing {
    if (-not (Test-IsAdmin)) { throw 'RepairPairing requires an elevated Windows PowerShell window.' }
    Assert-Platform
    $pkg = Get-DriverPackage 'xiaomi_focus_pen.inf'
    if (-not $pkg) { throw 'xiaomi_focus_pen.inf is not installed. Install the vendor driver package first.' }
    $task = Get-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing' -ErrorAction SilentlyContinue
    if (-not $task) { throw 'Pairing scheduled task is missing. Re-register it with the matching Piano base package first.' }
    if ((Get-HelperProcess).Count -eq 0) {
        Write-Log 'Pairing helper is not running. Starting scheduled task.'
        Start-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing'
        Start-Sleep -Seconds 2
    }
    Write-Host ''
    Write-Host 'Attach the pen horizontally to the magnetic charging area on the long edge.' -ForegroundColor Cyan
    Write-Host 'Keep it attached and do not move it during the 15-25 second pairing window.' -ForegroundColor Cyan
    if (-not $Force) { Read-Host 'Press Enter after the pen is attached and held in place' | Out-Null }
    $key = Get-ChargerKey $true
    if (-not $key) { throw 'Cannot open SC96231 telemetry key for writing.' }
    $origHall = $key.GetValue('PenHall', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $origKind = [Microsoft.Win32.RegistryValueKind]$key.GetValueKind('PenHall')
    Write-Log ("Saved original PenHall={0} Kind={1}. This value is restored in finally." -f $origHall, $origKind)
    $paired = $false
    $windowSeen = $false
    try {
        Write-Log ("Probe before: {0}" -f (Invoke-HelperProbe))
        & pnputil.exe /restart-device 'ACPI\CLFN0005\0' | Out-Host
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { throw "SC96231 restart failed: $LASTEXITCODE" }
        $start = Get-Date
        $readClock = [Diagnostics.Stopwatch]::StartNew()
        $nextProbe = 0.0
        while ($readClock.Elapsed.TotalSeconds -lt 28) {
            $s = Get-ChargerState $key
            $valid = (($s.TxMode -band 0x8000) -ne 0) -and $s.MacValid
            if ($valid) {
                if (-not $windowSeen) { $windowSeen = $true; Write-Log ("Valid charging identity window: {0}" -f (Format-ChargerState $s)) }
                if ($s.Hall -ne 1) {
                    $key.SetValue('PenHall', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
                    Write-Log 'Temporary workaround applied: PenHall 255 -> 1 (only while TxMode/MAC are valid).'
                }
                if ($readClock.Elapsed.TotalSeconds -ge $nextProbe) {
                    $nextProbe = $readClock.Elapsed.TotalSeconds + 0.8
                    $probe = Invoke-HelperProbe
                    if ($probe -match 'Identified=True') { Write-Log ("Helper probe: {0}" -f $probe) }
                    if ($probe -match 'KnownPairing=True') { $paired = $true; Write-Log 'Pairing confirmed by helper probe: KnownPairing=True'; break }
                }
            } elseif ($windowSeen) {
                Write-Log ("Valid window ended: {0}" -f (Format-ChargerState $s))
                $probe = Invoke-HelperProbe
                if ($probe -match 'KnownPairing=True') { $paired = $true; Write-Log 'Pairing confirmed by helper probe: KnownPairing=True' }
                break
            }
            Start-Sleep -Milliseconds 100
        }
        if (-not $windowSeen) { throw 'No valid charging identity window observed. Check that the pen is correctly attached and battery is not empty, then retry.' }
        if (-not $paired) {
            Start-Sleep -Seconds 2
            $p = Invoke-HelperProbe
            Write-Log ("Final probe: {0}" -f $p)
            $events = @(Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='BthMini';StartTime=$start} -ErrorAction SilentlyContinue)
            foreach ($e in $events) { Write-Log ("Bluetooth log: {0}" -f (($e.Message -replace '\s+',' ').Trim())) }
            if ($p -notmatch 'KnownPairing=True') { throw 'Pairing was not confirmed. Old pairing/security state may be stale; use ResetPairing -Force, reboot, then retry FullRepair.' }
            $paired = $true
        }
    } finally {
        try {
            $key.SetValue('PenHall', $origHall, $origKind)
            Write-Log ("Restored PenHall={0}." -f $key.GetValue('PenHall'))
        } catch { Write-Log ("RESTORE FAILED: {0}" -f $_.Exception.Message) 'ERROR' }
        $key.Close()
    }
    Write-Log 'Waiting for the new HID node, then binding the vendor driver.'
    Start-Sleep -Seconds 3
    & pnputil.exe /scan-devices | Out-Host
    Start-Sleep -Seconds 4
    for ($try = 0; $try -lt 8; $try++) {
        if (Get-HidNode) { break }
        Start-Sleep -Seconds 1
    }
    [void](Invoke-BindDriver)
}

function Invoke-ResetPairing {
    if (-not $Force) { throw 'ResetPairing removes the Windows bond for this pen. Re-run with -Force only after reading README.' }
    if (-not (Test-IsAdmin)) { throw 'ResetPairing requires an elevated Windows PowerShell window.' }
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    function Await-WinRT($operation, [Type]$resultType) {
        $task = $asTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($operation))
        $task.Wait(15000) | Out-Null
        if (-not $task.IsCompleted) { throw 'WinRT operation timeout' }
        return $task.Result
    }
    [void][Windows.Devices.Bluetooth.BluetoothLEDevice, Windows.Devices.Bluetooth, ContentType=WindowsRuntime]
    [void][Windows.Devices.Enumeration.DeviceInformation, Windows.Devices.Enumeration, ContentType=WindowsRuntime]
    $selector = [Windows.Devices.Bluetooth.BluetoothLEDevice]::GetDeviceSelectorFromPairingState($true)
    $all = Await-WinRT ([Windows.Devices.Enumeration.DeviceInformation]::FindAllAsync($selector)) ([Windows.Devices.Enumeration.DeviceInformationCollection])
    $target = $null
    foreach ($d in $all) { if ($d.Name -eq $Script:PenName) { $target = $d } }
    if (-not $target) { Write-Log 'Pen not found in paired BLE list. Nothing to unpair.'; return }
    $result = Await-WinRT ($target.Pairing.UnpairAsync()) ([Windows.Devices.Enumeration.DeviceUnpairingResult])
    Write-Log ("Windows unpair result: {0}" -f $result.Status)
    if (@('Unpaired','AlreadyUnpaired') -notcontains [string]$result.Status) {
        throw ("Windows did not confirm the pen unpair operation. Status: {0}" -f $result.Status)
    }
    & pnputil.exe /scan-devices | Out-Null
    Write-Log 'If the bond is still unstable, reboot Windows once before running FullRepair.'
}

function Invoke-BackupBaseline {
    $desk = [Environment]::GetFolderPath('Desktop')
    if (-not $BackupRoot) { $BackupRoot = Join-Path $desk 'PianoPen-Baseline-Backup' }
    $dest = Join-Path $BackupRoot (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    $Script:LogPath = Join-Path $dest 'backup.log'
    Write-Log "Creating read-only baseline snapshot at $dest"
    $os = Get-CimInstance Win32_OperatingSystem
    $manifest = [ordered]@{
        Created = (Get-Date).ToString('o')
        Computer = (Get-CimInstance Win32_ComputerSystem).Model
        OS = "$($os.Caption) $($os.Version) $($os.BuildNumber).$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR) $($os.OSArchitecture)"
        PowerPlan = ((powercfg /getactivescheme) -join ' ')
        DriverPackages = @()
        Devices = @()
        BackupNote = 'Contains driver binaries and device metadata only. Bluetooth bond keys are NOT exported.'
    }
    $driverRoot = Join-Path $dest 'DriverStore'
    New-Item -ItemType Directory -Path $driverRoot -Force | Out-Null
    $patterns = 'xiaomi_focus_pen.inf_arm64_*','xiaomi_piano_sc96231*.inf_arm64_*','pianowcnbluetooth.inf_arm64_*'
    $repo = Join-Path $env:windir 'System32\DriverStore\FileRepository'
    foreach ($pat in $patterns) {
        foreach ($d in Get-ChildItem -LiteralPath $repo -Directory -Filter $pat -ErrorAction SilentlyContinue) {
            Copy-Item -LiteralPath $d.FullName -Destination (Join-Path $driverRoot $d.Name) -Recurse -Force
            $inf = Get-ChildItem -LiteralPath $d.FullName -Filter '*.inf' | Select-Object -First 1
            $ver = if ($inf) { $inf.VersionInfo.FileVersion } else { '' }
            $manifest.DriverPackages += [pscustomobject]@{ Folder = $d.Name; Inf = if ($inf) { $inf.Name } else { '' }; FileVersion = $ver }
            Write-Log ("Backed up driver folder: {0}" -f $d.Name)
        }
    }
    $targets = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'PID&5081|CLFN0005|CLFN0001|QCA_SHB' })
    foreach ($d in $targets) {
        $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -ErrorAction SilentlyContinue
        $manifest.Devices += [pscustomobject]@{
            FriendlyName = $d.FriendlyName
            InstanceId = $d.InstanceId
            Present = $d.Present
            Status = $d.Status
            Problem = $d.Problem
            Service = $d.Service
            Inf = @(($p | Where-Object KeyName -eq 'DEVPKEY_Device_DriverInfPath').Data) -join ','
            DriverVersion = @(($p | Where-Object KeyName -eq 'DEVPKEY_Device_DriverVersion').Data) -join ','
        }
    }
    $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $dest 'manifest.json') -Encoding UTF8
    $task = Get-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing' -ErrorAction SilentlyContinue
    if ($task) { Export-ScheduledTask -TaskName 'xiaomi_piano_sc96231_pairing' | Set-Content -LiteralPath (Join-Path $dest 'pairing-task.xml') -Encoding UTF8 }
    try {
        $base = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices'
        $names = foreach ($k in Get-ChildItem $base -ErrorAction SilentlyContinue) {
            $v = (Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).Name
            if ($v) { try { [Text.Encoding]::UTF8.GetString($v).Trim([char]0) } catch {} }
        }
        $names | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dest 'paired-device-names.json') -Encoding UTF8
    } catch { Write-Log 'Could not enumerate BTHPORT names (non-fatal).' 'WARN' }
    $zip = $dest + '.zip'
    Compress-Archive -Path (Join-Path $dest '*') -DestinationPath $zip -Force
    Write-Log ("Baseline snapshot complete: {0}" -f $zip)
    $Script:LogPath = $null
    Write-Host $zip
}

try {
    if ($Mode -eq 'Diagnose') { Show-Diagnosis }
    elseif ($Mode -eq 'BackupBaseline') { Invoke-BackupBaseline }
    elseif ($Mode -eq 'BindDriver') {
        if (-not (Test-IsAdmin)) { throw 'BindDriver requires an elevated Windows PowerShell window.' }
        Assert-Platform
        [void](Invoke-BindDriver)
    }
    elseif ($Mode -eq 'ResetPairing') { Invoke-ResetPairing }
    elseif ($Mode -eq 'RepairPairing') { Invoke-RepairPairing }
    elseif ($Mode -eq 'FullRepair') { Invoke-RepairPairing }
} catch {
    Write-Host ''
    Write-Host ("FAILED: {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ("At: {0}" -f $_.InvocationInfo.PositionMessage) -ForegroundColor DarkGray
    exit 1
}
