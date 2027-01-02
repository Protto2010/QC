<#
  qc for Windows (PowerShell): quick commands.
  Pick a project, then a numbered command, and it runs. It reads the same
  project files as qc on macOS and Linux (~\.config\qc\projects\*.qc).

  This is the smaller Windows version: the menu, running by number or label,
  {{values}}, commands that ask first, folders, sections and notes, plus
  list, show, add, new, path and guide. Commands run in PowerShell, unless a
  project says "shell = bash" (Git Bash or WSL) or "shell = cmd".

  qc                       open the menu
  qc <project> [n|label] [name=value ...]
  qc -n <project> <n>      dry run: show what would run
  qc list [project] [-json]
  qc show <project> <n>
  qc new <name> ["Title"] [folder]
  qc add <project> "Label" "command" [-ask]
  qc path [project]        qc guide        qc version
#>
$Rest = @($args)

$QcVersion = '1.3.0'
$QcHome = if ($env:QC_HOME) { $env:QC_HOME } else { Join-Path $HOME '.config\qc' }
$QcProjects = Join-Path $QcHome 'projects'
$Yes = $false; $DryRun = $false; $Json = $false; $Ask = $false
$Words = @()
foreach ($w in $Rest) {
  switch -Regex ($w) {
    '^(-y|--yes)$' { $Yes = $true; continue }
    '^(-n|--dry-run)$' { $DryRun = $true; continue }
    '^(-json|--json)$' { $Json = $true; continue }
    '^(-ask|--ask)$' { $Ask = $true; continue }
    default { $Words += $w }
  }
}

function Die([string]$msg) { Write-Host "qc: $msg" -ForegroundColor Red; exit 1 }

function Get-Projects {
  $list = @()
  if (Test-Path $QcProjects) {
    foreach ($f in Get-ChildItem -Path $QcProjects -Filter '*.qc' | Sort-Object Name) {
      $p = Read-Project $f.FullName
      $p.Slug = [IO.Path]::GetFileNameWithoutExtension($f.Name)
      if (-not $p.Title) { $p.Title = $p.Slug }
      $list += $p
    }
  }
  $local = Join-Path (Get-Location) '.qc'
  if (Test-Path $local) {
    $p = Read-Project $local; $p.Slug = '.'
    if (-not $p.Title) { $p.Title = Split-Path -Leaf (Get-Location) }
    $p.Title += ' (this folder)'
    if (-not $p.Dir) { $p.Dir = (Get-Location).Path }
    $list += $p
  }
  return ,$list
}

function Read-Project([string]$file) {
  $p = [ordered]@{ File = $file; Slug = ''; Title = ''; Dir = ''; Desc = ''; Shell = ''; Env = [ordered]@{}; Commands = @() }
  $cmd = $null; $section = ''
  foreach ($raw in Get-Content -LiteralPath $file -Encoding UTF8) {
    $line = $raw.Trim()
    if ($line.StartsWith('#')) { continue }
    if ($line -match '^\[([^\]\[\s].*)\]$') {
      if ($cmd) { $p.Commands += $cmd }
      $label = $Matches[1].Trim()
      if ($label -match '^=+\s*(.*[^=\s])\s*=*$') { $section = $Matches[1]; $cmd = $null; continue }
      $askFirst = $label.StartsWith('!')
      $cmd = [ordered]@{ Label = $label.TrimStart('!').Trim(); Ask = $askFirst; Body = @(); Desc = ''; Dir = ''; Section = $section }
      continue
    }
    if (-not $cmd) {
      if ($line -match '^([^=]+?)\s*=\s*(.*)$') {
        $k = $Matches[1].Trim().ToLower(); $v = $Matches[2].Trim()
        switch -Regex ($k) {
          '^title$' { $p.Title = $v }
          '^(dir|directory|folder)$' { $p.Dir = $v }
          '^(description|desc)$' { $p.Desc = $v }
          '^shell$' { $p.Shell = $v }
          '^env\s+(.+)$' { $p.Env[$Matches[1].Trim()] = $v }
        }
      }
      continue
    }
    if ($cmd.Body.Count -eq 0) {
      if ($line -eq '') { continue }
      if ($line -match '^(@\S+)\s*(.*)$') {
        switch ($Matches[1].ToLower()) {
          '@desc' { $cmd.Desc = $Matches[2] }
          '@ask' { $cmd.Ask = $true }
          '@confirm' { $cmd.Ask = $true }
          '@dir' { $cmd.Dir = $Matches[2] }
        }
        continue
      }
    }
    $cmd.Body += $raw
  }
  if ($cmd) { $p.Commands += $cmd }
  $p.Commands = @($p.Commands | Where-Object { ($_.Body -join '').Trim() -ne '' })
  return $p
}

function Expand-Dir([string]$d) {
  if (-not $d) { return '' }
  if ($d -eq '~') { return $HOME }
  if ($d.StartsWith('~/') -or $d.StartsWith('~\')) { return Join-Path $HOME $d.Substring(2) }
  return $d
}

function Find-Project($projects, [string]$arg) {
  if ($projects.Count -eq 0) { Die 'no projects yet. Make one with: qc new <name> "Title" [folder]' }
  if ($arg -match '^\d+$') {
    $n = [int]$arg
    if ($n -lt 1 -or $n -gt $projects.Count) { Die "there is no project $arg (there are $($projects.Count))" }
    return $projects[$n - 1]
  }
  $exact = @($projects | Where-Object { $_.Slug -ieq $arg })
  if ($exact.Count -eq 1) { return $exact[0] }
  $pre = @($projects | Where-Object { $_.Slug.ToLower().StartsWith($arg.ToLower()) })
  if ($pre.Count -eq 1) { return $pre[0] }
  if ($pre.Count -gt 1) { Die "'$arg' matches more than one project" }
  Die "no project called '$arg'. Try: qc list"
}

function Find-Command($p, [string]$arg) {
  $c = $p.Commands
  if ($c.Count -eq 0) { Die "project '$($p.Slug)' has no commands yet" }
  if ($arg -match '^\d+$') {
    $n = [int]$arg
    if ($n -lt 1 -or $n -gt $c.Count) { Die "project '$($p.Slug)' has no command $arg (it has $($c.Count))" }
    return $c[$n - 1]
  }
  $exact = @($c | Where-Object { $_.Label -ieq $arg })
  if ($exact.Count -ge 1) { return $exact[0] }
  $pre = @($c | Where-Object { $_.Label.ToLower().StartsWith($arg.ToLower()) })
  if ($pre.Count -eq 1) { return $pre[0] }
  if ($pre.Count -gt 1) { Die "'$arg' matches more than one command" }
  Die "project '$($p.Slug)' has no command called '$arg'"
}

function Fill-Values([string]$text, $values) {
  $rx = [regex]'\{\{([A-Za-z_][A-Za-z0-9_]*)(:([^}]*))?\}\}'
  $out = New-Object System.Text.StringBuilder
  $pos = 0
  foreach ($m in $rx.Matches($text)) {
    [void]$out.Append($text.Substring($pos, $m.Index - $pos))
    $pos = $m.Index + $m.Length
    $name = $m.Groups[1].Value; $def = $m.Groups[3].Value
    if ($name -eq 'secret') { Die '{{secret:...}} needs the macOS/Linux qc for now' }
    if ($def.StartsWith('pick:')) { $def = '' }
    if (-not $values.Contains($name)) {
      if ($DryRun) { [void]$out.Append($m.Value); continue }
      if (-not [Console]::IsInputRedirected) {
        $prompt = if ($def) { "$name [$def]" } else { $name }
        $ans = Read-Host $prompt
        if (-not $ans) { $ans = $def }
        if (-not $ans) { Die "'$name' needs a value. Nothing ran." }
      } else {
        if (-not $def) { Die "this command needs a value for '$name'. Pass it like: $name=something" }
        $ans = $def
      }
      $values[$name] = $ans
    }
    [void]$out.Append([string]$values[$name])
  }
  [void]$out.Append($text.Substring($pos))
  return $out.ToString()
}

function Invoke-QcCommand($p, $c, $values) {
  $body = Fill-Values (($c.Body -join "`n")) $values
  if ($c.Ask -and -not $Yes -and -not $DryRun) {
    if ([Console]::IsInputRedirected) { Write-Host "qc: `"$($c.Label)`" is marked to be confirmed. Run again with -y to confirm."; exit 1 }
    $ans = Read-Host "$($c.Label) asks to be confirmed. Run it? [y/N]"
    if ($ans -notmatch '^(y|yes)$') { Write-Host 'Cancelled.'; exit 1 }
  }
  $dir = Expand-Dir $p.Dir
  if ($c.Dir) { $dir = if ([IO.Path]::IsPathRooted((Expand-Dir $c.Dir))) { Expand-Dir $c.Dir } else { Join-Path $dir $c.Dir } }
  $shell = if ($p.Shell) { $p.Shell.ToLower() } else { 'powershell' }
  if ($DryRun) {
    Write-Host "(dry run, nothing ran) $($c.Label)" -ForegroundColor Yellow
    if ($dir) { Write-Host "  in folder: $dir" }
    Write-Host "  with: $shell"
    $body -split "`n" | ForEach-Object { Write-Host "  $_" }
    exit 0
  }
  if ($dir -and -not (Test-Path $dir)) { Die "folder not found: $dir" }
  Write-Host "> $($c.Label) ($($p.Title))" -ForegroundColor Green
  $body -split "`n" | ForEach-Object { Write-Host "  `$ $_" -ForegroundColor DarkGray }
  foreach ($k in $p.Env.Keys) { Set-Item -Path "env:$k" -Value $p.Env[$k] }
  $env:QC_PROJECT = $p.Slug
  $here = Get-Location
  if ($dir) { Set-Location $dir }
  $env:QC_PROJECT_DIR = (Get-Location).Path
  $rc = 0
  try {
    switch ($shell) {
      'bash' { & bash -c $body; $rc = $LASTEXITCODE }
      'cmd' { $tmp = [IO.Path]::GetTempFileName() + '.cmd'; Set-Content -LiteralPath $tmp -Value $body; & cmd /c $tmp; $rc = $LASTEXITCODE; Remove-Item $tmp }
      default {
        $global:LASTEXITCODE = 0
        try { Invoke-Expression $body; if (-not $?) { $rc = 1 }; if ($LASTEXITCODE) { $rc = $LASTEXITCODE } }
        catch { Write-Host $_ -ForegroundColor Red; $rc = 1 }
      }
    }
  } finally { Set-Location $here }
  if ($rc -ne 0) { Write-Host "x exited with code $rc" -ForegroundColor Red }
  exit $rc
}

function Show-Menu([string]$title, [string]$sub, [string[]]$items, [string[]]$sections, [string[]]$previews) {
  $sel = 0; $buf = ''
  while ($true) {
    Clear-Host
    Write-Host " qc " -NoNewline -ForegroundColor Cyan; Write-Host $title
    if ($sub) { Write-Host " $sub" -ForegroundColor DarkGray }
    Write-Host ''
    $prev = ''
    for ($i = 0; $i -lt $items.Count; $i++) {
      if ($sections -and $sections[$i] -and $sections[$i] -ne $prev) { Write-Host "  -- $($sections[$i])" -ForegroundColor Cyan }
      if ($sections) { $prev = $sections[$i] }
      $line = '{0,3}  {1}' -f ($i + 1), $items[$i]
      if ($i -eq $sel) { Write-Host " $line " -BackgroundColor Gray -ForegroundColor Black } else { Write-Host " $line" }
    }
    Write-Host ''
    if ($previews -and $previews[$sel]) { Write-Host " `$ $(($previews[$sel] -split "`n")[0])" -ForegroundColor DarkGray; Write-Host '' }
    Write-Host ' type a number - Up/Down Enter - b back - q quit' -ForegroundColor DarkGray
    if ($buf) { Write-Host " > $buf (Enter to run)" -ForegroundColor Yellow }
    $k = [Console]::ReadKey($true)
    switch ($k.Key) {
      'UpArrow' { $buf = ''; $sel = ($sel - 1 + $items.Count) % $items.Count; continue }
      'DownArrow' { $buf = ''; $sel = ($sel + 1) % $items.Count; continue }
      'Enter' { if ($buf) { return [int]$buf } ; return $sel + 1 }
      'Escape' { return 'b' }
      'LeftArrow' { return 'b' }
      'Backspace' { if ($buf) { $buf = $buf.Substring(0, $buf.Length - 1) } else { return 'b' }; continue }
    }
    $ch = [string]$k.KeyChar
    if ($ch -match '^[0-9]$') {
      if (-not $buf -and $ch -eq '0') { return 'b' }
      $buf += $ch; $n = [int]$buf
      if ($n -lt 1 -or $n -gt $items.Count) { $buf = ''; continue }
      $sel = $n - 1
      if ($n * 10 -gt $items.Count) { return $n }
    } elseif ($ch -eq 'q') { return 'q' } elseif ($ch -eq 'b') { return 'b' }
  }
}

function Start-Interactive([string]$want) {
  $projects = Get-Projects
  if ($projects.Count -eq 0) { Write-Host "qc has no projects yet. Make one with: qc new myserver `"My server`" C:\servers\my"; exit 0 }
  $p = $null
  if ($want) { $p = Find-Project $projects $want } elseif ($projects.Count -eq 1) { $p = $projects[0] }
  while ($true) {
    if (-not $p) {
      $r = Show-Menu 'Projects' 'Pick a project' @($projects | ForEach-Object { $_.Title }) $null $null
      if ($r -eq 'q' -or $r -eq 'b') { Clear-Host; exit 0 }
      $p = $projects[$r - 1]
    }
    $sub = if ($p.Desc) { $p.Desc } elseif ($p.Dir) { $p.Dir } else { 'runs in the current folder' }
    $labels = @($p.Commands | ForEach-Object { if ($_.Ask) { "$($_.Label)  (asks first)" } else { $_.Label } })
    if ($labels.Count -eq 0) { Write-Host "'$($p.Slug)' has no commands yet. Add one with: qc add $($p.Slug) `"Label`" `"command`""; exit 0 }
    $r = Show-Menu $p.Title $sub $labels @($p.Commands | ForEach-Object { $_.Section }) @($p.Commands | ForEach-Object { $_.Body -join "`n" })
    if ($r -eq 'q') { Clear-Host; exit 0 }
    if ($r -eq 'b') { if ($projects.Count -gt 1) { $p = $null }; continue }
    Clear-Host
    Invoke-QcCommand $p $p.Commands[$r - 1] ([ordered]@{})
  }
}

function Show-List([string]$which) {
  $projects = Get-Projects
  if ($which) {
    $p = Find-Project $projects $which
    if ($Json) {
      [ordered]@{ name = $p.Slug; title = $p.Title; dir = (Expand-Dir $p.Dir); file = $p.File; commands = @(for ($i = 0; $i -lt $p.Commands.Count; $i++) { $c = $p.Commands[$i]; [ordered]@{ number = $i + 1; label = $c.Label; command = ($c.Body -join "`n"); description = $c.Desc; section = $c.Section; asks_first = $c.Ask } }) } | ConvertTo-Json -Depth 5 -Compress
      return
    }
    Write-Host "$($p.Title)  ($($p.Slug))"
    Write-Host "  folder: $(if ($p.Dir) { Expand-Dir $p.Dir } else { '(wherever qc is run)' })" -ForegroundColor DarkGray
    for ($i = 0; $i -lt $p.Commands.Count; $i++) {
      $c = $p.Commands[$i]
      Write-Host ('{0,4}  {1}{2}' -f ($i + 1), $c.Label, $(if ($c.Ask) { '  (asks first)' } else { '' }))
      $c.Body | ForEach-Object { Write-Host "        `$ $_" -ForegroundColor DarkGray }
    }
    return
  }
  if ($Json) {
    [ordered]@{ version = $QcVersion; projects = @($projects | ForEach-Object { [ordered]@{ name = $_.Slug; title = $_.Title; commands = @($_.Commands | ForEach-Object { $_.Label }) } }) } | ConvertTo-Json -Depth 5 -Compress
    return
  }
  if ($projects.Count -eq 0) { Write-Host "No projects yet. Make one with: qc new <name> `"Title`" [folder]"; return }
  for ($i = 0; $i -lt $projects.Count; $i++) {
    Write-Host ('{0,4}  {1}  ({2})' -f ($i + 1), $projects[$i].Title, $projects[$i].Slug)
    for ($j = 0; $j -lt $projects[$i].Commands.Count; $j++) { Write-Host ('        {0}. {1}' -f ($j + 1), $projects[$i].Commands[$j].Label) }
  }
}

function New-QcProject([string]$slug, [string]$title, [string]$dir) {
  if (-not $slug) { Die 'usage: qc new <name> ["Title"] [folder]' }
  if ($slug -notmatch '^[A-Za-z0-9_][A-Za-z0-9._-]*$' -or $slug -match '^\d+$') { Die "'$slug' can't be a project name" }
  New-Item -ItemType Directory -Force -Path $QcProjects | Out-Null
  $f = Join-Path $QcProjects "$slug.qc"
  if (Test-Path $f) { Die "project '$slug' already exists: $f" }
  $lines = @("# qc project file. Format: run 'qc guide'.", "title = $(if ($title) { $title } else { $slug })")
  if ($dir) { $lines += "dir = $dir" }
  Set-Content -LiteralPath $f -Value $lines -Encoding UTF8
  Write-Host "qc: made project '$slug' at $f"
}

function Add-QcCommand([string]$proj, [string]$label, [string]$cmd) {
  if (-not $proj -or -not $label -or -not $cmd) { Die 'usage: qc add <project> "Label" "command" [-ask]' }
  $projects = Get-Projects; $p = Find-Project $projects $proj
  if (@($p.Commands | Where-Object { $_.Label -ieq $label.TrimStart('!') }).Count) { Die "'$($p.Slug)' already has a command called `"$label`"" }
  foreach ($l in $cmd -split "`n") { if ($l.Trim().StartsWith('#')) { Die "a command line can't start with #" } }
  if ($Ask -and -not $label.StartsWith('!')) { $label = "!$label" }
  $who = if ($env:QC_BY) { $env:QC_BY } else { $env:USERNAME }
  Add-Content -LiteralPath $p.File -Value @('', "# added by $who on $(Get-Date -Format 'yyyy-MM-dd')", "[$label]", $cmd) -Encoding UTF8
  Write-Host "qc: added `"$($label.TrimStart('!'))`" to '$($p.Slug)' as number $($p.Commands.Count + 1)"
}

$first = if ($Words.Count -gt 0) { $Words[0] } else { '' }
switch -Regex ($first) {
  '^$' { if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { Show-List '' } else { Start-Interactive '' } }
  '^(help|-h|--help)$' { Get-Help $PSCommandPath; break }
  '^(version|-v|--version)$' { "qc $QcVersion (Windows)"; break }
  '^(list|ls)$' { Show-List ($(if ($Words.Count -gt 1) { $Words[1] } else { '' })); break }
  '^show$' { $p = Find-Project (Get-Projects) $Words[1]; $c = Find-Command $p $Words[2]; $c.Body -join "`n"; break }
  '^new$' { New-QcProject $Words[1] $(if ($Words.Count -gt 2) { $Words[2] }) $(if ($Words.Count -gt 3) { $Words[3] }); break }
  '^add$' { Add-QcCommand $Words[1] $Words[2] $(if ($Words.Count -gt 3) { $Words[3] } else { [Console]::In.ReadToEnd() }); break }
  '^path$' { if ($Words.Count -gt 1) { (Find-Project (Get-Projects) $Words[1]).File } else { $QcProjects }; break }
  '^guide$' { $g = Join-Path $QcHome 'AI_GUIDE.md'; if (Test-Path $g) { Get-Content $g } else { 'See AI_GUIDE.md in https://github.com/Protto2010/QC' }; break }
  default {
    $projects = Get-Projects
    if ($Words.Count -ge 2) {
      $p = Find-Project $projects $Words[0]; $c = Find-Command $p $Words[1]
      $vals = [ordered]@{}
      foreach ($w in $Words | Select-Object -Skip 2) { if ($w -match '^([^=]+)=(.*)$') { $vals[$Matches[1]] = $Matches[2] } else { Die "extra word '$w'. Values go like name=value" } }
      Invoke-QcCommand $p $c $vals
    } elseif ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { Show-List $Words[0] }
    else { Start-Interactive $Words[0] }
  }
}
