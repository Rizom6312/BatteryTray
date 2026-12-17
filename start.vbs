' BatteryTray'i konsol penceresi açmadan başlatır.
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & dir & "\BatteryTray.ps1"""
CreateObject("WScript.Shell").Run cmd, 0, False
