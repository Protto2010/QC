# Tests for the Windows qc, with harmless commands in a temporary folder.
$ErrorActionPreference = 'Stop'
$qc = Join-Path $PSScriptRoot 'qc.ps1'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-test-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:QC_HOME = Join-Path $tmp 'home'
$work = Join-Path $tmp 'work'; New-Item -ItemType Directory -Path $work | Out-Null
$pass = 0; $fail = 0
function T([string]$name, [string]$want, [scriptblock]$run) {
  $got = (& $run 2>$null | Out-String).Trim()
  if ($got -eq $want) { $script:pass++; Write-Host "PASS $name" } else { $script:fail++; Write-Host "FAIL $name`n  want: $want`n  got:  $got" }
}
function Q { & pwsh -NoProfile -File $qc @args }
Q new srv 'My server' $work | Out-Null
Q add srv 'Where' '(Get-Location).Path' | Out-Null
Q add srv 'Greet' 'Write-Output "hello {{name}} from {{place:Istanbul}}"' | Out-Null
Q add srv 'Danger' 'Write-Output boom' -ask | Out-Null
T 'run by number in the project folder' $work { Q srv 1 }
T 'values from the command line and defaults' 'hello Demir from Istanbul' { Q srv greet name=Demir }
T 'asks-first command needs -y' 'boom' { Q -y srv danger }
T 'show prints the command' '(Get-Location).Path' { Q show srv 1 }
T 'list --json is valid' 'Where' { (Q list srv -json | ConvertFrom-Json).commands[0].label }
T 'version' 'qc 1.3.0 (Windows)' { Q version }
Remove-Item -Recurse -Force $tmp
Write-Host "`n$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
