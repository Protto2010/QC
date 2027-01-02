# Example qc project for Windows. Delete this file once you have your own:
#   Remove-Item ~\.config\qc\projects\example.qc
# Format: run "qc guide". Commands run in PowerShell.
format = 1
title = Example: this computer
description = Safe demo commands. Make your own with qc new, or run a command and then qc save.

[Disk space]
@table
Get-PSDrive -PSProvider FileSystem | Where-Object Used | ForEach-Object { [pscustomobject]@{ Drive = $_.Name; 'Used GB' = [math]::Round($_.Used / 1GB, 1); 'Free GB' = [math]::Round($_.Free / 1GB, 1) } } | ConvertTo-Json

[Busiest programs]
@table --sort "CPU s" -r
Get-Process | Sort-Object CPU -Descending | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; 'CPU s' = [math]::Round($_.CPU, 1); 'RAM MB' = [math]::Round($_.WorkingSet64 / 1MB) } } | ConvertTo-Json

[Memory]
$os = Get-CimInstance Win32_OperatingSystem; "{0:N1} GB free of {1:N1} GB" -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB)

[Uptime]
(Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime | Select-Object Days, Hours, Minutes
