<#
  Installs qc for Windows for the current user. No admin rights needed.

    powershell -ExecutionPolicy Bypass -File windows\install.ps1
  or, from anywhere:
    irm https://raw.githubusercontent.com/Protto2010/QC/main/get.ps1 | iex

  It copies qc.ps1 and qc.cmd to %USERPROFILE%\.local\bin and puts that folder
  on your PATH (so qc works in cmd and other programs too), adds qc's helper
  to your PowerShell profile (Tab completion, qc save, and words after --),
  copies the MCP server and the guide, and adds an example project if you
  have none yet.

  -Update     replace the files only (qc update uses this)
  -NoPath     don't change PATH
  -NoProfile  don't change your PowerShell profile
#>
param([switch]$Update, [switch]$NoPath, [switch]$NoProfile)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent $here
$bin = if ($env:QC_BIN) { $env:QC_BIN } else { Join-Path $HOME '.local\bin' }
$qcHome = if ($env:QC_HOME) { $env:QC_HOME } else { Join-Path $HOME '.config\qc' }
New-Item -ItemType Directory -Force -Path $bin, (Join-Path $qcHome 'projects'), (Join-Path $bin 'mcp') | Out-Null

Copy-Item (Join-Path $here 'qc.ps1') (Join-Path $bin 'qc.ps1') -Force
Copy-Item (Join-Path $here 'qc.cmd') (Join-Path $bin 'qc.cmd') -Force
$mcp = Join-Path $repo 'mcp\qc_mcp.py'
if (Test-Path $mcp) { Copy-Item $mcp (Join-Path $bin 'mcp\qc_mcp.py') -Force }
$guide = Join-Path $repo 'AI_GUIDE.md'
if (Test-Path $guide) { Copy-Item $guide (Join-Path $qcHome 'AI_GUIDE.md') -Force }
# PowerShell marks downloaded files as "from the internet"; these are qc's own
if ($env:OS -eq 'Windows_NT' -and (Get-Command Unblock-File -ErrorAction SilentlyContinue)) { Get-ChildItem -LiteralPath $bin -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue }
$qcps = Join-Path $bin 'qc.ps1'
$ps = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$version = & $ps -NoProfile -ExecutionPolicy Bypass -File $qcps version

if (-not $Update -and -not (Get-ChildItem (Join-Path $qcHome 'projects') -Filter '*.qc' -ErrorAction SilentlyContinue)) {
  $ex = Join-Path $repo 'examples\example-windows.qc'
  if (Test-Path $ex) { Copy-Item $ex (Join-Path $qcHome 'projects\example.qc'); Write-Host "Added an example project: $qcHome\projects\example.qc" }
}

# PATH (for this user), so cmd, Task Scheduler and AI tools find qc.cmd
if (-not $NoPath -and $env:OS -eq 'Windows_NT') {
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not (($userPath -split ';') -contains $bin)) {
    [Environment]::SetEnvironmentVariable('Path', ($(if ($userPath) { "$userPath;" } else { '' }) + $bin), 'User')
    Write-Host "  added $bin to your PATH"
  }
}

# The PowerShell helper: one file, loaded by both PowerShell 7 and Windows PowerShell
$helper = Join-Path $qcHome 'qc-profile.ps1'
& $ps -NoProfile -ExecutionPolicy Bypass -File $qcps completion powershell | Set-Content -LiteralPath $helper -Encoding UTF8
if (-not $NoProfile) {
  $docs = [Environment]::GetFolderPath('MyDocuments')
  if (-not $docs) { $docs = Join-Path $HOME 'Documents' }
  $mark = '# added by qc installer'
  $line = "if (Test-Path '$helper') { . '$helper' }  $mark"
  foreach ($prof in @((Join-Path $docs 'PowerShell\profile.ps1'), (Join-Path $docs 'WindowsPowerShell\profile.ps1'))) {
    if (-not (Test-Path $prof)) { New-Item -ItemType File -Force -Path $prof | Out-Null }
    $old = @(Get-Content -LiteralPath $prof -ErrorAction SilentlyContinue)
    $keep = @($old | Where-Object { $_ -notmatch [regex]::Escape($mark) })
    Set-Content -LiteralPath $prof -Value (@($keep) + $line) -Encoding UTF8
  }
  # The older qc put a "function qc" line in this host's own profile; the helper replaces it
  if ($PROFILE -and (Test-Path $PROFILE)) {
    $old = @(Get-Content -LiteralPath $PROFILE)
    $keep = @($old | Where-Object { $_ -notmatch 'function qc \{.*added by qc installer' })
    if ($keep.Count -ne $old.Count) { Set-Content -LiteralPath $PROFILE -Value $keep -Encoding UTF8 }
  }
  $pol = Get-ExecutionPolicy
  if (-not $Update -and $pol -in 'Restricted', 'AllSigned' -and (Get-ExecutionPolicy -Scope CurrentUser) -eq 'Undefined' -and -not [Console]::IsInputRedirected) {
    Write-Host ''
    Write-Host "PowerShell on this computer doesn't load profile scripts (the setting is $pol)."
    Write-Host 'qc still works without it, but Tab completion and "qc save" need the profile.'
    $a = Read-Host 'Let PowerShell load your own scripts (sets RemoteSigned for your user only)? [y/N]'
    if ($a -match '^(y|yes)$') { Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force; Write-Host '  done' }
  }
}
Write-Host "Installed $version to $bin"
if (-not $Update) { Write-Host 'Open a new PowerShell (or cmd) window and type: qc' }
