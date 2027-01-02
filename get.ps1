# Installs qc for Windows from GitHub. Run it in PowerShell:
#   irm https://raw.githubusercontent.com/Protto2010/QC/main/get.ps1 | iex
$ErrorActionPreference = 'Stop'
$repo = if ($env:QC_REPO) { $env:QC_REPO } else { 'Protto2010/QC' }
$branch = if ($env:QC_BRANCH) { $env:QC_BRANCH } else { 'main' }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('qc-get-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  Write-Host "Downloading qc from github.com/$repo ($branch)..."
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$repo/archive/refs/heads/$branch.zip" -OutFile (Join-Path $tmp 'qc.zip')
  Expand-Archive -LiteralPath (Join-Path $tmp 'qc.zip') -DestinationPath $tmp -Force
  $inst = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'install.ps1' | Where-Object { $_.Directory.Name -eq 'windows' } | Select-Object -First 1
  if (-not $inst) { throw "the download didn't have windows\install.ps1" }
  $ps = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
  & $ps -NoProfile -ExecutionPolicy Bypass -File $inst.FullName
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
