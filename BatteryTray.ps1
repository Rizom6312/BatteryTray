#Requires -Version 5.1
<#
.SYNOPSIS
    BatteryTray - Bağlı Bluetooth cihazların (mouse, klavye, kulaklık...) şarj
    yüzdesini Windows görev çubuğunda, gizli simgeler alanının yanında gösterir.

.DESCRIPTION
    Her cihaz için ayrı bir tepsi simgesi oluşturur. Simgenin içinde yüzde yazılır,
    altında renkli bir seviye çubuğu bulunur (yeşil / sarı / kırmızı).
    Simgenin üzerine gelince cihaz adı ve tam yüzde görünür.

.PARAMETER IntervalSeconds
    Kaç saniyede bir yenileneceği (varsayılan 60).

.PARAMETER LowThreshold
    Bu yüzdenin altına düşünce uyarı balonu gösterilir (varsayılan 20).

.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File .\BatteryTray.ps1 -IntervalSeconds 30
#>
param(
    [int]$IntervalSeconds = 60,
    [int]$LowThreshold    = 20
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class BatteryTrayNative {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool DestroyIcon(IntPtr hIcon);
}
"@

# --- Tek kopya çalışsın ------------------------------------------------------
$script:mutex = New-Object System.Threading.Mutex($false, 'Local\BatteryTray_SingleInstance')
if (-not $script:mutex.WaitOne(0)) { exit }

[System.Windows.Forms.Application]::EnableVisualStyles()

# DEVPKEY_Bluetooth_Battery  -> Windows'un Ayarlar > Bluetooth ekranında gösterdiği yüzde
$BatteryKey   = '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2'
$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$LauncherPath = Join-Path $ScriptDir 'start.vbs'
$StartupLnk   = Join-Path ([Environment]::GetFolderPath('Startup')) 'BatteryTray.lnk'

$script:trayIcons = @{}   # cihaz adı -> NotifyIcon
$script:notified  = @{}   # düşük pil uyarısı verilen cihazlar
$script:menu      = New-Object System.Windows.Forms.ContextMenuStrip

# --- Cihaz pil bilgilerini oku -----------------------------------------------
function Get-DeviceBatteries {
    $result = [ordered]@{}
    $devices = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -match '^(BTHLE|BTHENUM|BTHLEDEVICE)\\' -and $_.Status -eq 'OK' }

    foreach ($d in $devices) {
        $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName $BatteryKey -ErrorAction SilentlyContinue
        if ($p -and $p.Type -ne 'Empty' -and $null -ne $p.Data) {
            $name = if ($d.FriendlyName) { $d.FriendlyName } else { $d.InstanceId }
            $val  = [int]$p.Data
            if ($val -ge 0 -and $val -le 100 -and -not $result.Contains($name)) {
                $result[$name] = $val
            }
        }
    }

    # Mouse'lar her zaman en başta (en sağda) dursun
    $sorted = [ordered]@{}
    $result.Keys | Sort-Object { if ($_ -match 'mouse|fare|mx |mx\d|g\d{3}') { 0 } else { 1 } }, { $_ } |
        ForEach-Object { $sorted[$_] = $result[$_] }
    return $sorted
}

# --- Tema (açık / koyu görev çubuğu) -----------------------------------------
function Test-LightTaskbar {
    try {
        $v = Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name SystemUsesLightTheme -ErrorAction Stop
        return ($v -eq 1)
    } catch { return $false }
}

# --- Yüzde yazılı simge çiz --------------------------------------------------
function New-BatteryIcon {
    param([Nullable[int]]$Percent)

    $size = 32
    $bmp  = New-Object System.Drawing.Bitmap $size, $size
    $g    = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::Transparent)

    $textColor = if (Test-LightTaskbar) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }

    if ($null -eq $Percent) {
        $text = '--'; $barColor = [System.Drawing.Color]::Gray; $level = 0
    } else {
        $text  = [string]$Percent
        $level = $Percent
        $barColor = if ($Percent -le $LowThreshold) { [System.Drawing.Color]::FromArgb(240, 70, 70) }
                    elseif ($Percent -le 50)        { [System.Drawing.Color]::FromArgb(250, 200, 30) }
                    else                            { [System.Drawing.Color]::FromArgb(70, 210, 110) }
    }

    $fontSize = if ($text.Length -ge 3) { 13 } else { 19 }
    $font  = New-Object System.Drawing.Font('Segoe UI', $fontSize, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $brush = New-Object System.Drawing.SolidBrush $textColor
    $sf    = New-Object System.Drawing.StringFormat
    $sf.Alignment     = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString($text, $font, $brush, (New-Object System.Drawing.RectangleF(-2, -1, ($size + 4), 26)), $sf)

    # Alt kısımda seviye çubuğu
    $bgBrush  = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(90, 128, 128, 128))
    $barBrush = New-Object System.Drawing.SolidBrush $barColor
    $g.FillRectangle($bgBrush, 2, 25, 28, 6)
    $w = [Math]::Max(1, [int](28 * $level / 100))
    if ($level -gt 0) { $g.FillRectangle($barBrush, 2, 25, $w, 6) }

    $hIcon = $bmp.GetHicon()
    $icon  = ([System.Drawing.Icon]::FromHandle($hIcon)).Clone()
    [void][BatteryTrayNative]::DestroyIcon($hIcon)

    $font.Dispose(); $brush.Dispose(); $bgBrush.Dispose(); $barBrush.Dispose(); $sf.Dispose(); $g.Dispose(); $bmp.Dispose()
    return $icon
}

function Limit-Text([string]$s, [int]$max = 63) {
    if ($s.Length -le $max) { return $s }
    return $s.Substring(0, $max - 1) + [char]0x2026
}

# --- Başlangıçta çalıştır -----------------------------------------------------
function Test-Autostart { Test-Path $StartupLnk }
function Set-Autostart([bool]$enable) {
    if ($enable) {
        $sh  = New-Object -ComObject WScript.Shell
        $lnk = $sh.CreateShortcut($StartupLnk)
        $lnk.TargetPath       = "$env:WINDIR\System32\wscript.exe"
        $lnk.Arguments        = "`"$LauncherPath`""
        $lnk.WorkingDirectory = $ScriptDir
        $lnk.Description      = 'BatteryTray - cihaz pil yüzdeleri'
        $lnk.Save()
    } elseif (Test-Path $StartupLnk) {
        Remove-Item $StartupLnk -Force
    }
}

# --- Sağ tık menüsü -----------------------------------------------------------
function Update-Menu($batteries) {
    $script:menu.Items.Clear()

    $title = $script:menu.Items.Add('BatteryTray')
    $title.Enabled = $false
    $title.Font = New-Object System.Drawing.Font($title.Font, [System.Drawing.FontStyle]::Bold)
    [void]$script:menu.Items.Add('-')

    if ($batteries.Count -eq 0) {
        $i = $script:menu.Items.Add('Pil bilgisi veren cihaz bulunamadı'); $i.Enabled = $false
    } else {
        foreach ($k in $batteries.Keys) {
            $i = $script:menu.Items.Add(("{0}  -  %{1}" -f $k, $batteries[$k])); $i.Enabled = $false
        }
    }
    [void]$script:menu.Items.Add('-')

    $refresh = $script:menu.Items.Add('Şimdi yenile')
    $refresh.add_Click({ Update-Tray })

    $auto = New-Object System.Windows.Forms.ToolStripMenuItem 'Windows ile başlat'
    $auto.Checked = Test-Autostart
    $auto.add_Click({ Set-Autostart (-not (Test-Autostart)); Update-Tray })
    [void]$script:menu.Items.Add($auto)

    $bt = $script:menu.Items.Add('Bluetooth ayarlarını aç')
    $bt.add_Click({ Start-Process 'ms-settings:bluetooth' })

    [void]$script:menu.Items.Add('-')
    $exit = $script:menu.Items.Add('Çıkış')
    $exit.add_Click({
        $script:timer.Stop()
        foreach ($ni in $script:trayIcons.Values) { $ni.Visible = $false; if ($ni.Icon) { $ni.Icon.Dispose() }; $ni.Dispose() }
        $script:trayIcons.Clear()
        [System.Windows.Forms.Application]::Exit()
    })
}

function New-TrayIcon {
    $ni = New-Object System.Windows.Forms.NotifyIcon
    $ni.ContextMenuStrip = $script:menu
    $ni.add_MouseDoubleClick({ Start-Process 'ms-settings:bluetooth' })
    $ni.Visible = $true
    return $ni
}

function Set-TrayIcon($ni, [Nullable[int]]$percent, [string]$tip) {
    $old = $ni.Icon
    $ni.Icon = New-BatteryIcon -Percent $percent
    $ni.Text = Limit-Text $tip
    if ($old) { $old.Dispose() }
}

# --- Ana yenileme -------------------------------------------------------------
function Update-Tray {
    $batteries = Get-DeviceBatteries
    Update-Menu $batteries

    $wanted = @($batteries.Keys)
    if ($wanted.Count -eq 0) { $wanted = @('__none__') }

    # Artık bağlı olmayanları kaldır
    foreach ($k in @($script:trayIcons.Keys)) {
        if ($wanted -notcontains $k) {
            $ni = $script:trayIcons[$k]
            $ni.Visible = $false; if ($ni.Icon) { $ni.Icon.Dispose() }; $ni.Dispose()
            $script:trayIcons.Remove($k)
        }
    }

    if ($batteries.Count -eq 0) {
        if (-not $script:trayIcons.ContainsKey('__none__')) { $script:trayIcons['__none__'] = New-TrayIcon }
        Set-TrayIcon $script:trayIcons['__none__'] $null 'BatteryTray: pil bilgisi veren Bluetooth cihazı yok'
        return
    }

    foreach ($name in $batteries.Keys) {
        $pct = $batteries[$name]
        if (-not $script:trayIcons.ContainsKey($name)) { $script:trayIcons[$name] = New-TrayIcon }
        $ni = $script:trayIcons[$name]
        Set-TrayIcon $ni $pct ("{0}: %{1}" -f $name, $pct)

        # Düşük pil uyarısı (bir kez)
        if ($pct -le $LowThreshold -and -not $script:notified.ContainsKey($name)) {
            $ni.ShowBalloonTip(5000, 'Pil zayıf', ("{0} - %{1} kaldı. Şarj etmeyi unutma!" -f $name, $pct), [System.Windows.Forms.ToolTipIcon]::Warning)
            $script:notified[$name] = $true
        } elseif ($pct -gt ($LowThreshold + 5) -and $script:notified.ContainsKey($name)) {
            $script:notified.Remove($name)
        }
    }
}

# --- Başlat -------------------------------------------------------------------
$script:timer = New-Object System.Windows.Forms.Timer
$script:timer.Interval = [Math]::Max(5, $IntervalSeconds) * 1000
$script:timer.add_Tick({ Update-Tray })

Update-Tray
$script:timer.Start()

[System.Windows.Forms.Application]::Run()

$script:mutex.ReleaseMutex()
$script:mutex.Dispose()
