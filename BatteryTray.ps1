#Requires -Version 5.1
<#
.SYNOPSIS
    BatteryTray - Mouse, oyun kolu ve diğer kablosuz cihazların şarj yüzdesini
    Windows görev çubuğunda, gizli simgeler (^) alanının yanında gösterir.

.DESCRIPTION
    Desteklenen kaynaklar:
      * Windows'un pil gösterdiği tüm Bluetooth cihazlar (kulaklık, BLE mouse/klavye...)
      * ATK / VXE / VGN 2.4 GHz alıcılı mouse'lar (VID 0x373B)
      * Sony DualShock 4 (PS4 kolu) - USB veya Bluetooth
      * Xbox kolları (XInput, yaklaşık değer)

    Her cihaz için ayrı bir tepsi simgesi oluşturur. Simgenin içinde yüzde yazılır,
    altında renkli bir seviye çubuğu bulunur (yeşil / sarı / kırmızı, şarjda mavi).

.PARAMETER IntervalSeconds
    Kaç saniyede bir yenileneceği (varsayılan 60).

.PARAMETER LowThreshold
    Bu yüzdenin altına düşünce uyarı balonu gösterilir (varsayılan 20).
#>
param(
    [int]$IntervalSeconds = 60,
    [int]$LowThreshold    = 20
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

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
Add-Type -Path (Join-Path $ScriptDir 'BatteryHid.cs')

# --- Tek kopya çalışsın ------------------------------------------------------
$script:mutex = New-Object System.Threading.Mutex($false, 'Local\BatteryTray_SingleInstance')
if (-not $script:mutex.WaitOne(0)) { exit }

[System.Windows.Forms.Application]::EnableVisualStyles()

# DEVPKEY_Bluetooth_Battery  -> Windows'un Ayarlar > Bluetooth ekranında gösterdiği yüzde
$BatteryKey   = '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2'
$LauncherPath = Join-Path $ScriptDir 'start.vbs'
$StartupLnk   = Join-Path ([Environment]::GetFolderPath('Startup')) 'BatteryTray.lnk'
$SettingsDir  = Join-Path $env:APPDATA 'BatteryTray'
$SettingsFile = Join-Path $SettingsDir 'settings.json'

$script:trayIcons = @{}   # cihaz adı -> NotifyIcon
$script:notified  = @{}   # düşük pil uyarısı verilen cihazlar
$script:menu      = New-Object System.Windows.Forms.ContextMenuStrip

# --- Ayarlar -----------------------------------------------------------------
$script:settings = [pscustomobject]@{ Ds4Extended = $false }
if (Test-Path $SettingsFile) {
    try { $s = Get-Content $SettingsFile -Raw | ConvertFrom-Json; if ($null -ne $s.Ds4Extended) { $script:settings.Ds4Extended = [bool]$s.Ds4Extended } } catch {}
}
function Save-Settings {
    if (-not (Test-Path $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir | Out-Null }
    $script:settings | ConvertTo-Json | Set-Content -Path $SettingsFile -Encoding UTF8
}

# --- Cihaz pil bilgilerini oku -----------------------------------------------
function New-Entry([int]$pct, [bool]$charging = $false, [string]$note = $null) {
    [pscustomobject]@{ Percent = $pct; Charging = $charging; Note = $note }
}

function Get-DeviceBatteries {
    $result = [ordered]@{}

    # 1) ATK / VXE mouse (2.4 GHz alıcı)
    try { foreach ($b in [BatteryHid]::ReadAtk()) { $result[$b.Name] = New-Entry $b.Percent $b.Charging $b.Note } } catch {}

    # 2) PS4 kolu
    try { foreach ($b in [BatteryHid]::ReadDualShock4([bool]$script:settings.Ds4Extended)) { $result[$b.Name] = New-Entry $b.Percent $b.Charging $b.Note } } catch {}

    # 3) Xbox kolları
    try { foreach ($b in [BatteryHid]::ReadXInput()) { $result[$b.Name] = New-Entry $b.Percent $b.Charging $b.Note } } catch {}

    # 4) Windows'un bildiği Bluetooth cihazlar
    $devices = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -match '^(BTHLE|BTHENUM|BTHLEDEVICE)\\' -and $_.Status -eq 'OK' }
    foreach ($d in $devices) {
        $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName $BatteryKey -ErrorAction SilentlyContinue
        if ($p -and $p.Type -ne 'Empty' -and $null -ne $p.Data) {
            $name = if ($d.FriendlyName) { $d.FriendlyName } else { $d.InstanceId }
            $val  = [int]$p.Data
            if ($val -ge 0 -and $val -le 100 -and -not $result.Contains($name)) { $result[$name] = New-Entry $val }
        }
    }

    # Mouse'lar en başta dursun
    $sorted = [ordered]@{}
    $result.Keys | Sort-Object { if ($_ -match 'mouse|fare|atk|mx |mx\d|g\d{3}') { 0 } elseif ($_ -match 'kol|controller|xbox') { 1 } else { 2 } }, { $_ } |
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
    param([Nullable[int]]$Percent, [bool]$Charging = $false, [string]$Text = $null)

    $size = 32
    $bmp  = New-Object System.Drawing.Bitmap $size, $size
    $g    = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::Transparent)

    $textColor = if (Test-LightTaskbar) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }

    if ($null -eq $Percent -or $Percent -lt 0) {
        if (-not $Text) { $Text = '--' }
        $barColor = [System.Drawing.Color]::Gray; $level = 0
    } else {
        $Text  = [string]$Percent
        $level = $Percent
        $barColor = if ($Charging)                  { [System.Drawing.Color]::FromArgb(60, 160, 255) }
                    elseif ($Percent -le $LowThreshold) { [System.Drawing.Color]::FromArgb(240, 70, 70) }
                    elseif ($Percent -le 50)        { [System.Drawing.Color]::FromArgb(250, 200, 30) }
                    else                            { [System.Drawing.Color]::FromArgb(70, 210, 110) }
    }

    $fontSize = if ($Text.Length -ge 3) { 13 } else { 19 }
    $font  = New-Object System.Drawing.Font('Segoe UI', $fontSize, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $brush = New-Object System.Drawing.SolidBrush $textColor
    $sf    = New-Object System.Drawing.StringFormat
    $sf.Alignment     = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString($Text, $font, $brush, (New-Object System.Drawing.RectangleF(-2, -1, ($size + 4), 26)), $sf)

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

# --- Simgeleri gizli simgeler menüsünden çıkarıp görev çubuğunda göster ---------
# Windows 11: HKCU\Control Panel\NotifyIconSettings\<id>\IsPromoted = 1
function Set-IconsPromoted {
    $root = 'HKCU:\Control Panel\NotifyIconSettings'
    if (-not (Test-Path $root)) { return }
    foreach ($k in Get-ChildItem $root -ErrorAction SilentlyContinue) {
        try {
            $v = Get-ItemProperty $k.PSPath -ErrorAction Stop
            if ($v.ExecutablePath -match '\\WindowsPowerShell\\v1\.0\\powershell\.exe$' -and $v.IsPromoted -ne 1) {
                Set-ItemProperty -Path $k.PSPath -Name IsPromoted -Value 1 -Type DWord
            }
        } catch {}
    }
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
            $e = $batteries[$k]
            $txt = if ($e.Percent -ge 0) { "{0}  -  %{1}{2}" -f $k, $e.Percent, $(if ($e.Charging) { ' (şarj oluyor)' } else { '' }) } else { "{0}  -  ?" -f $k }
            $i = $script:menu.Items.Add($txt); $i.Enabled = $false
        }
    }
    [void]$script:menu.Items.Add('-')

    $refresh = $script:menu.Items.Add('Şimdi yenile')
    $refresh.add_Click({ Update-Tray })

    $ds4 = New-Object System.Windows.Forms.ToolStripMenuItem 'PS4 kolu pilini oku (Bluetooth)'
    $ds4.Checked = [bool]$script:settings.Ds4Extended
    $ds4.add_Click({
        if (-not $script:settings.Ds4Extended) {
            $msg = "PS4 kolu Bluetooth ile bağlıyken pil bilgisini göndermesi için 'genişletilmiş moda' alınması gerekir.`n`n" +
                   "Steam veya DS4Windows ile oynuyorsan sorun yok. Bunlar olmadan oynadığın bazı eski oyunlar kolu görmeyebilir; " +
                   "kolu kapatıp açınca normale döner.`n`nEtkinleştirilsin mi?"
            $r = [System.Windows.Forms.MessageBox]::Show($msg, 'BatteryTray', 'YesNo', 'Question')
            if ($r -ne 'Yes') { return }
        }
        $script:settings.Ds4Extended = -not $script:settings.Ds4Extended
        Save-Settings
        Update-Tray
    })
    [void]$script:menu.Items.Add($ds4)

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

function Set-TrayIcon($ni, [Nullable[int]]$percent, [string]$tip, [bool]$charging = $false, [string]$text = $null) {
    $old = $ni.Icon
    $ni.Icon = New-BatteryIcon -Percent $percent -Charging $charging -Text $text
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
        Set-TrayIcon $script:trayIcons['__none__'] $null 'BatteryTray: pil bilgisi veren cihaz yok'
        Set-IconsPromoted
        return
    }

    foreach ($name in $batteries.Keys) {
        $e = $batteries[$name]
        if (-not $script:trayIcons.ContainsKey($name)) { $script:trayIcons[$name] = New-TrayIcon }
        $ni = $script:trayIcons[$name]

        if ($e.Percent -lt 0) {
            $tip = if ($e.Note -eq 'ds4-basic') { "{0}: pil için sağ tık > PS4 kolu pilini oku" -f $name } else { "{0}: pil bilinmiyor" -f $name }
            Set-TrayIcon $ni $null $tip $false '?'
            continue
        }

        $pct = $e.Percent
        $tip = "{0}: %{1}" -f $name, $pct
        if ($e.Charging) { $tip += ' (şarj)' }
        Set-TrayIcon $ni $pct $tip $e.Charging

        # Düşük pil uyarısı (bir kez)
        if (-not $e.Charging -and $pct -le $LowThreshold -and -not $script:notified.ContainsKey($name)) {
            $ni.ShowBalloonTip(5000, 'Pil zayıf', ("{0} - %{1} kaldı. Şarj etmeyi unutma!" -f $name, $pct), [System.Windows.Forms.ToolTipIcon]::Warning)
            $script:notified[$name] = $true
        } elseif ($pct -gt ($LowThreshold + 5) -and $script:notified.ContainsKey($name)) {
            $script:notified.Remove($name)
        }
    }

    Set-IconsPromoted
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
