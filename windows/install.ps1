<#
  Installs qc for Windows (PowerShell) for the current user.
    powershell -ExecutionPolicy Bypass -File windows\install.ps1
  It copies qc.ps1 to %USERPROFILE%\.local\bin, adds a "qc" command to your
  PowerShell profile, and adds an example project if you have none yet.
  With WSL or Git Bash you can also use the full qc from install.sh instead.
#>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$bin = if ($env:QC_BIN) { $env:QC_BIN } else { Join-Path $HOME '.local\bin' }
$qcHome = if ($env:QC_HOME) { $env:QC_HOME } else { Join-Path $HOME '.config\qc' }
New-Item -ItemType Directory -Force -Path $bin, (Join-Path $qcHome 'projects') | Out-Null
Copy-Item (Join-Path $here 'qc.ps1') (Join-Path $bin 'qc.ps1') -Force
$guide = Join-Path (Split-Path -Parent $here) 'AI_GUIDE.md'
if (Test-Path $guide) { Copy-Item $guide (Join-Path $qcHome 'AI_GUIDE.md') -Force }
if (-not (Get-ChildItem (Join-Path $qcHome 'projects') -Filter '*.qc' -ErrorAction SilentlyContinue)) {
  $ex = Join-Path (Split-Path -Parent $here) 'examples\example.qc'
  if (Test-Path $ex) { Copy-Item $ex (Join-Path $qcHome 'projects\example.qc') }
}
$line = "function qc { & '$((Join-Path $bin 'qc.ps1'))' @args }  # added by qc installer"
if (-not (Test-Path $PROFILE)) { New-Item -ItemType File -Force -Path $PROFILE | Out-Null }
if (-not (Select-String -Path $PROFILE -SimpleMatch 'added by qc installer' -Quiet)) { Add-Content -Path $PROFILE -Value "`n$line" }
Write-Host "Installed qc to $bin\qc.ps1. Open a new PowerShell window and type: qc"
