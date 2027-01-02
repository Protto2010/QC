# Tests for qc for Windows. Harmless commands in a temporary folder.
# Runs on Windows (PowerShell 5.1 and 7) and on Linux or macOS with pwsh.
#   pwsh -File windows/test.ps1            powershell -File windows\test.ps1
$ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1 would stop on a program's stderr
$qc = Join-Path $PSScriptRoot 'qc.ps1'
$repo = Split-Path -Parent $PSScriptRoot
$isWin = ($env:OS -eq 'Windows_NT')
$ps = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:QC_HOME = Join-Path $tmp 'home'
$env:QC_STATE = Join-Path $tmp 'state'
$env:POWERSHELL_TELEMETRY_OPTOUT = '1'; $env:QC_NO_UPDATE_CHECK = '1'; $env:QC_NO_NOTIFY = '1'; $env:NO_COLOR = '1'; $env:QC_BY = 'tester'
Remove-Item env:QC_LAST_CMD, env:QC_DD, env:QC_SHELL, env:QC_HISTFILE -ErrorAction SilentlyContinue
$work = Join-Path $tmp 'work'; New-Item -ItemType Directory -Path $work | Out-Null
$pass = 0; $fail = 0; $skip = 0
$python = $null
foreach ($c in @('python3', 'python')) { $g = Get-Command $c -ErrorAction SilentlyContinue; if ($g -and $g.Source -notmatch 'WindowsApps') { $python = $g.Source; break } }

function Q {   # run qc as its own program, like the qc command does -> stdout; stderr in $Err, exit code in $Rc
  $errf = Join-Path $tmp 'stderr.txt'
  $in = $script:Stdin; $script:Stdin = $null
  $ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1 turns a program's stderr into errors
  # the words go in QC_ARGV, as the qc helper in the PowerShell profile sends them
  # (Windows PowerShell 5.1 would change a " inside a word on the command line)
  $env:QC_ARGV = 'v1:' + $args.Count + ':' + ((@($args) | ForEach-Object { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$_)) }) -join ',')
  try {
    if ($null -ne $in) { $out = $in | & $ps -NoProfile -ExecutionPolicy Bypass -File $qc 2>$errf }
    else { $out = & $ps -NoProfile -ExecutionPolicy Bypass -File $qc 2>$errf }
  } finally { Remove-Item env:QC_ARGV -ErrorAction SilentlyContinue }
  $script:Rc = $LASTEXITCODE
  $script:Err = if (Test-Path $errf) { [IO.File]::ReadAllText($errf) } else { '' }
  return (($out | Out-String) -replace "`r", '').TrimEnd()
}
function T([string]$name, [scriptblock]$check) {
  $ok = $false; $why = ''
  try { $ok = [bool](& $check) } catch { $why = $_.Exception.Message }
  if ($ok) { $script:pass++; Write-Host "PASS $name" }
  else { $script:fail++; Write-Host "FAIL $name $why"; Write-Host "  last stdout: $($script:Last)"; Write-Host "  last stderr: $($script:Err)"; Write-Host "  last rc: $($script:Rc)" }
}
function S([string]$name, [string]$why) { $script:skip++; Write-Host "SKIP $name ($why)" }
function Run { $script:Last = Q @args; return $script:Last }
function Has([string]$s, [string]$want) { return $s.Contains($want) }
function ReadShared([string]$f) {   # read a file another program still has open
  if (-not (Test-Path -LiteralPath $f)) { return '' }
  $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite'); try { return (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() }
}
function JL([string]$s) { $o = ConvertFrom-Json $s; return ,@($o) }   # a JSON list (Windows PowerShell 5.1 keeps it as one item)
function PF([string]$slug) { return (Join-Path (Join-Path $env:QC_HOME 'projects') "$slug.qc") }
function Put([string]$slug, [string]$text) { $d = Split-Path -Parent (PF $slug); if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }; [IO.File]::WriteAllText((PF $slug), $text.Replace("`r", '')) }
$V = [string][char]0x2502   # the table's | line

# ---------------------------------------------------------------- basics
T 'version' { (Run version) -match '^qc \d+\.\d+\.\d+ \(Windows\)$' }
T 'words on the command line work too' { $o = (& $ps -NoProfile -ExecutionPolicy Bypass -File $qc version 2>$null | Out-String).Trim(); $o -match '^qc \d' }
T 'help lists the commands' { Has (Run help) 'qc schedule <project>' }
T 'no projects: list says how to start' { Has (Run list) 'No projects yet' }
[void](Run new srv 'My server' $work)
T 'new makes a project file with a format line' { (Get-Content (PF srv)) -contains 'format = 1' }
T 'new refuses a qc word as a name' { [void](Run new list); $Rc -ne 0 -and (Has $Err "can't be a project name") }
[void](Run add srv 'Where' '(Get-Location).Path')
[void](Run add srv 'Greet' 'Write-Output "hello {{name}} from {{place:Istanbul}}"')
[void](Run add srv 'Danger' 'Write-Output boom' --ask)
[void](Run add srv 'Fail' 'exit 3')
[void](Run add srv 'Quote' 'Write-Output "v={{v}}"')
T 'add says which number it got' { (Run add srv 'Args' 'Write-Output "got: $args"') -eq '' -and (Has $Err 'as number 6') }
T 'add refuses a second command with the same label' { [void](Run add srv 'where' 'x'); $Rc -ne 0 -and (Has $Err 'already has') }
T 'add refuses a line that looks like a label' { [void](Run add srv 'Bad' "echo hi`n[Other]"); $Rc -ne 0 }
T 'run by number in the project folder' { (Run srv 1) -eq $work }
T 'run by label, any case' { (Run srv WHERE) -eq $work }
T 'run by the start of a label' { (Run srv gre name=A) -eq 'hello A from Istanbul' }
T 'values from the command line and defaults' { (Run srv greet name=Demir) -eq 'hello Demir from Istanbul' }
T 'a value with quotes and $() stays text' { (Run srv quote 'v=a"b $(exit 9) ''c''') -eq 'v=a"b $(exit 9) ''c''' }
[void](Run add srv 'Single' "Write-Output 'in {{v}} it''s'; Write-Output ('a' + '-{{v}}')")
T 'a value inside single quotes is filled in' { (Run srv single 'v=x$y') -eq "in x`$y it's`na-x`$y" }
T 'a missing value without a terminal stops with a hint' { [void](Run srv greet); $Rc -ne 0 -and (Has $Err 'name=something') }
T 'asks-first command needs -y' { [void](Run srv danger); $Rc -ne 0 -and (Has $Err 'confirmed') }
T 'asks-first command runs with -y' { (Run -y srv danger) -eq 'boom' }
T 'the exit code comes through' { [void](Run srv fail); $Rc -eq 3 }
T 'extra words after --' { (Run srv args '--' a 'b c') -eq 'got: a b c' }
T 'extra words after --- too' { (Run srv args --- x) -eq 'got: x' }
T 'qc -- project n -- words, the way programs call qc' { (Run '--' srv args '--' y z) -eq 'got: y z' }
T 'extra words without -- are refused' { [void](Run srv args x); $Rc -ne 0 -and (Has $Err 'extra word') }
T 'dry run shows and runs nothing' { $o = Run -n srv greet name=Z; (Has $o 'dry run') -and (Has $o "QC_VAL_name = 'Z'") -and -not (Has $o 'hello Z') }
T 'show prints the command' { (Run show srv 1) -eq '(Get-Location).Path' }
T 'list shows numbers and asks-first' { $o = Run list; (Has $o '1. Where') -and (Has $o '3. Danger  (asks first)') }
T 'list --json is valid and has values' { $j = (Run list srv --json) | ConvertFrom-Json; $j.commands[1].values[1].default -eq 'Istanbul' -and $j.commands[2].asks_first }
T 'list --json for all projects' { $j = (Run list --json) | ConvertFrom-Json; $j.projects[0].name -eq 'srv' -and $j.version }
T 'path prints the project file' { (Run path srv) -eq (PF srv) }
T 'a project by number' { (Run 1 1) -eq $work }
T 'an unknown project is a clear error' { [void](Run nope 1); $Rc -ne 0 -and (Has $Err "no project called 'nope'") }
T 'an unknown command number is a clear error' { [void](Run srv 99); $Rc -ne 0 -and (Has $Err 'has no command 99') }

# ---------------------------------------------------------------- history, again, last, fav, rm, undo, log
T 'history lists runs with results' { $o = Run history; (Has $o 'srv > Where') -and (Has $o '(code 3)') }
T 'history --json' { $j = (JL (Run history 5 --json)); $j.Count -eq 5 -and $j[0].project -eq 'srv' }
[void](Run srv greet name=Again)
T 'again runs the last command with its values' { (Run again) -eq 'hello Again from Istanbul' }
T 'last shows what the last command printed' { (Run last) -eq 'hello Again from Istanbul' }
T 'last for a project and command' { (Run last srv where) -eq $work }
T 'fav marks a favorite' { [void](Run fav srv greet); Has $Err 'favorite now' }
T 'recent lists favorites first' { (Run recent) -match '^\* srv > Greet' }
[void](Run add srv 'Temp' 'Write-Output temp')
T 'rm removes a command and keeps the others' { [void](Run rm srv temp); (Run list srv --json | ConvertFrom-Json).commands.Count -eq 7 -and -not ([IO.File]::ReadAllText((PF srv)).Contains('[Temp]')) }
T 'undo puts the last version back' { [void](Run undo srv); [IO.File]::ReadAllText((PF srv)).Contains('[Temp]') }
[void](Run rm srv temp)
T 'log shows who changed what' { $o = Run log; (Has $o 'tester') -and (Has $o 'add') }

# ---------------------------------------------------------------- options: chains, time limits, retries, tables, logs, sections, keys
[void](Run add srv 'Chain' --then 'where, greet')
T 'a chain runs its commands in order' { (Run srv chain name=C) -eq "$work`nhello C from Istanbul" }
[void](Run add srv 'Chain fail' --then 'fail, where')
T 'a chain stops when a step fails' { $o = Run srv 'chain fail'; $Rc -eq 3 -and -not (Has $o $work) -and (Has $Err 'stopped the chain') }
[void](Run add srv 'Slow' 'Start-Sleep 20; "done"' --timeout 1s)
T 'a time limit stops a command (code 124)' { $s = Get-Date; [void](Run srv slow); $Rc -eq 124 -and ((Get-Date) - $s).TotalSeconds -lt 15 }
[void](Run add srv 'Flaky' 'if (Test-Path flag) { "ok now" } else { New-Item flag | Out-Null; exit 2 }' --retry 1)
T 'a retry runs it again after a failure' { (Run srv flaky) -eq 'ok now' -and $Rc -eq 0 }
[void](Run add srv 'Usage' 'Write-Output "name,cpu"; Write-Output "a,5"; Write-Output "b,50"' --table --section 'Tables' --key u --desc 'CPU by name')
T 'a @table command shows a table' { Has (Run srv usage) "$V name $V cpu $V" }
T '-t shows any command as a table' { Has (Run -t srv 1) ([string][char]0x250C) }
T 'sections, keys and notes show in the list' { $o = Run list srv; (Has $o '-- Tables') -and (Has $o '[key u]') -and (Has $o 'CPU by name') }
[void](Run add srv 'Logs' 'Write-Output "ERROR bad"; Write-Output "all fine"' --log)
T 'a @log command prints its output' { (Run srv logs) -eq "ERROR bad`nall fine" }
T 'check finds nothing wrong' { $o = Run check; $Rc -eq 0 -and (Has $o 'look right') }
$keepSrv = [IO.File]::ReadAllText((PF srv))
[IO.File]::AppendAllText((PF srv), "`n[Twice]`nWrite-Output 1`n`n[twice]`n@key q`n@bogus`nWrite-Output 2`n")
T 'check finds duplicate labels, menu keys and unknown options' { $o = Run check; $Rc -ne 0 -and (Has $o 'two commands are called') -and (Has $o 'already used by the menu') -and (Has $o "unknown option '@bogus'") }
[IO.File]::WriteAllText((PF srv), $keepSrv)

# ---------------------------------------------------------------- tables
$csv = "NAME,CPU %,RAM`npelican,12.5,2.1G`n`"mc, skybound`",87,6.0G`nwings,3,512M"
T 'table reads CSV with quotes' { $script:Stdin = $csv; Has (Run table --plain) 'mc, skybound' }
T 'table sorts numbers with units' { $script:Stdin = $csv; (Run table --sort RAM --out csv) -eq "NAME,`"CPU %`",RAM`nwings,3,512M`npelican,12.5,2.1G`n`"mc, skybound`",87,6.0G" }
T 'table sorts in reverse' { $script:Stdin = $csv; ((Run table --sort 'CPU %' -r --out tsv) -split "`n")[1].StartsWith('mc, skybound') }
T 'table --where keeps matching rows' { $script:Stdin = $csv; (Run table --where 'CPU %>10' --cols NAME --out tsv) -eq "NAME`npelican`nmc, skybound" }
T 'table --total adds a totals row' { $script:Stdin = "a,b`nx,1`ny,2"; Has (Run table --total --plain) 'total  3' }
T 'table --bars draws bars' { $script:Stdin = "n,cpu`na,50%`nb,100%"; Has (Run table --bars cpu) ([string][char]0x2588) }
T 'table reads JSON lists of objects' { $script:Stdin = '[{"a":1,"b":"x"},{"a":2,"b":true}]'; (Run table --out csv) -eq "a,b`n1,x`n2,yes" }
T 'table reads column output like docker ps' { $script:Stdin = "CONTAINER ID   IMAGE     STATUS`nabc123         nginx     Up 2 hours`ndef456         redis     Exited (0)"; (Run table --where 'status~up' --out tsv) -eq "CONTAINER ID`tIMAGE`tSTATUS`nabc123`tnginx`tUp 2 hours" }
T 'table reads markdown' { $script:Stdin = "| a | b |`n|---|---|`n| 1 | 2 |"; (Run table --out json) -eq '[{"a":"1","b":"2"}]' }
T 'table takes rows as arguments' { (Run table 'Name|Port' 'mc|25565' --out md) -eq "| Name | Port |`n|---|---|`n| mc | 25565 |" }
T 'table --json' { $script:Stdin = "a,b`n1,2"; (Run table --json) -eq '[{"a":"1","b":"2"}]' }
T 'table --save writes a file' { $script:Stdin = "a,b`n1,2"; $f = Join-Path $tmp 't.csv'; [void](Run table --save $f); ([IO.File]::ReadAllText($f)).Trim() -eq "a,b`n1,2" }
T 'table with a bad column is a clear error' { $script:Stdin = "a,b`n1,2`n3,4"; [void](Run table --sort nope); $Rc -ne 0 -and (Has $Err "no column called 'nope'") }
T 'Turkish letters and emoji line up' { $script:Stdin = "ad,not`n$([char]0xC7)a$([char]0x11F)r$([char]0x131),$([char]::ConvertFromUtf32(0x1F44D))`nx,y"; $l = @((Run table --ascii) -split "`n"); $l[0].Length -eq $l[3].Length }

# ---------------------------------------------------------------- .qc files in folders, import, templates, notes, share, get, plugins
$proj2 = Join-Path $tmp 'proj2'; New-Item -ItemType Directory -Path $proj2 | Out-Null
[IO.File]::WriteAllText((Join-Path $proj2 '.qc'), "title = Folder project`n`n[Here]`n(Get-Location).Path`n")
Push-Location $proj2
T 'a new .qc file is not run until trusted' { [void](Run . 1); $Rc -ne 0 -and (Has $Err "won't run it yet") }
T 'trust -y, then it runs in its folder' { [void](Run -y trust); (Run . 1) -eq $proj2 }
[IO.File]::AppendAllText((Join-Path $proj2 '.qc'), "`n[More]`nWrite-Output more`n")
T 'a changed .qc needs trust again' { [void](Run . 1); $Rc -ne 0 }
Pop-Location
$app = Join-Path $tmp 'app'; New-Item -ItemType Directory -Path $app | Out-Null
[IO.File]::WriteAllText((Join-Path $app 'package.json'), '{"scripts":{"dev":"vite","test":"vitest"}}')
[IO.File]::WriteAllText((Join-Path $app 'Makefile'), "build:`n`techo b`nclean:`n`techo c`n")
[IO.File]::WriteAllText((Join-Path $app 'compose.yaml'), "services: {}`n")
T 'import dry run lists what it would add' { $o = Run -n import $app; (Has $o 'npm run dev') -and (Has $o 'make build') -and (Has $o 'docker compose up -d') }
T 'import makes a project with sections' { [void](Run import webapp $app); $j = (Run list webapp --json) | ConvertFrom-Json; $j.commands.Count -eq 9 -and $j.commands[0].section -eq 'From package.json' }
T 'import again skips what is there' { [void](Run import webapp $app); Has $Err 'skipped 9' }
T 'templates lists Windows and Linux ones' { $o = Run templates; (Has $o 'minecraft-windows') -and (Has $o 'proxmox') }
T 'new --template fills it in' { [void](Run new mc 'My MC' $work --template minecraft-windows); $j = (Run list mc --json) | ConvertFrom-Json; $j.title -eq 'My MC' -and $j.commands[1].rcon }
T 'a Linux template without a host warns' { [void](Run new px 'PVE' --template proxmox); Has $Err '--host' }
T 'new --host puts the host in' { [void](Run new vm 'VM' --template systemd --host demir@mcclaude); (Get-Content (PF vm)) -contains 'host = demir@mcclaude' }
T 'note adds and lists notes' { [void](Run note srv 'world is on disk 2'); $j = (JL (Run note srv --json)); $j[0].text -eq 'world is on disk 2' -and $j[0].by -eq 'tester' }
T 'notes show in list --json' { ((Run list srv --json) | ConvertFrom-Json).notes[0].text -eq 'world is on disk 2' }
T 'note --rm removes a note' { [void](Run note srv --rm 1); (Run note srv) -match 'No notes' }
T 'share saves a copy' { $f = Join-Path $tmp 'shared.qc'; [void](Run share srv $f); Test-Path $f }
T 'get needs -y --trust without a terminal' { [void](Run get (Join-Path $tmp 'shared.qc') srv2); $Rc -ne 0 }
T 'get -y --trust adds it' { [void](Run -y --trust get (Join-Path $tmp 'shared.qc') srv2); (Run srv2 where) -eq $work }
Put leak "title = Leak`npassword = hunter2`n`n[X]`nWrite-Output x`n"
T 'share warns about passwords' { [void](Run share leak (Join-Path $tmp 'leak.qc')); $Rc -ne 0 -and (Has $Err 'password or token') }
Remove-Item (PF leak)
T 'plugins new makes a plugin that runs as qc <name>' { [void](Run plugins new hello); (Run hello a b) -eq 'Hello from a qc plugin. You passed: a b' }

# ---------------------------------------------------------------- qc save, qc learn
T 'save with -- saves that command' { [void](Run save srv 'Saved one' '--' Write-Output saved); (Run srv 'saved one') -eq 'saved' }
$env:QC_LAST_CMD = 'Write-Output from-hook'
T 'save takes the command the profile helper passes' { [void](Run save srv 'From hook'); (Run srv 'from hook') -eq 'from-hook' }
$env:QC_LAST_CMD = 'Remove-Item junk.txt'
T 'save asks first for a command that deletes' { [void](Run save srv 'Clean up'); @((Run list srv --json | ConvertFrom-Json).commands)[-1].asks_first }
Remove-Item env:QC_LAST_CMD
$hist = Join-Path $tmp 'hist.txt'
[IO.File]::WriteAllText($hist, ((@('docker compose logs -f web') * 4 + @('git status') * 9 + @('curl -H "Authorization: Bearer x" https://a') * 5 + @('Write-Output saved') * 5) -join "`n") + "`n")
$env:QC_HISTFILE = $hist
T 'learn --json finds often-typed commands and skips secrets and saved ones' { $j = (JL (Run learn --json)); $j.Count -eq 1 -and $j[0].command -eq 'docker compose logs -f web' -and $j[0].times -eq 4 -and $j[0].label -eq 'Docker compose logs' }
Remove-Item env:QC_HISTFILE

# ---------------------------------------------------------------- hosts and other computers (without a real network)
T 'hosts add and list' { [void](Run hosts add pc demir@192.168.1.20 -p 2222); $o = Run hosts; (Has $o 'pc') -and (Has $o '-p 2222') }
Put remote "title = Remote`nhost = pc`ndir = ~/servers/sky`n`n[Status]`nsystemctl status sky`n"
T 'a project with a saved host uses its address and options' { $o = Run -n remote 1; (Has $o 'ssh -p 2222 demir@192.168.1.20') -and (Has $o 'cd "$HOME"/''servers/sky''') }
T 'push dry run uses scp with -P' { $o = Run -n push remote (Join-Path $tmp 'shared.qc'); (Has $o 'scp -r -P 2222') -and (Has $o 'demir@192.168.1.20:~/servers/sky') }
T 'hosts rm removes it' { [void](Run hosts rm pc); Has (Run hosts) 'No saved hosts' }
if (-not $isWin -and (Get-Command bash -ErrorAction SilentlyContinue)) {
  # a fake ssh that runs the command here with sh, like a real login would
  $fake = Join-Path $tmp 'fakes'; New-Item -ItemType Directory -Path $fake | Out-Null
  Copy-Item (Join-Path $repo 'tests/fakes/ssh') (Join-Path $fake 'ssh'); & chmod +x (Join-Path $fake 'ssh')
  $oldPath = $env:PATH; $env:PATH = "$fake$([IO.Path]::PathSeparator)$env:PATH"
  Put lin "title = Linux box`nhost = box`n`n[Kernel]`necho `"remote {{who:me}} `$(uname -s)`"`n`n[Rows]`n@table`nprintf 'a,b\n1,2\n'`n"
  T 'a remote command runs with bash over ssh' { (Run lin kernel who=demir) -match '^remote demir \w+$' }
  T 'a remote @table command shows a table' { Has (Run lin rows) "$V a $V b $V" }
  Put multi "title = Two`nhosts = one, two`n`n[Who]`n@table`nprintf 'n\n1\n'`n`n[Plain]`necho hi`n"
  T 'hosts = a, b runs on each and joins the tables' { $o = Run multi who; (Has $o 'host') -and (Has $o 'one') -and (Has $o 'two') }
  T 'hosts = a, b runs plain commands on each' { $o = Run multi plain; (Has $o 'one ok') -and (Has $o 'two ok') }
  Put upbox "title = Up box`nhost = box`nstatus = true`n`n[X]`ntrue`n"
  T 'status works over ssh' { (Run status upbox) -match 'up$' }
  $env:PATH = $oldPath
} else { S 'remote runs over a fake ssh' 'needs Linux or macOS' }

# ---------------------------------------------------------------- status, uptime, backups, metrics, dashboard
Put up "title = Up one`nstatus = exit 0`nbackups = $work/*.bak`nbackup_days = 1`nmetric players = Write-Output 'players: 7'`n`n[Say]`n@dash`nWrite-Output dashboard-line`n"
Put down "title = Down one`nstatus = exit 1`n`n[X]`nWrite-Output x`n"
Put hang "title = Hangs`nstatus = Start-Sleep 30`n`n[X]`nWrite-Output x`n"
T 'status: up, down, and a hanging check counts as down' { $s = Get-Date; $o = Run status; (Has $o 'Up one  (up) up') -and (Has $o 'Down one  (down) down') -and (Has $o 'Hangs  (hang) down') -and ((Get-Date) - $s).TotalSeconds -lt 25 }
T 'status --json' { $j = (JL (Run status up --json)); $j[0].status -eq 'up' }
T 'uptime shows how long each has been up or down' { $o = Run uptime; (Has $o 'up') -and (Has $o 'down') }
T 'backups: missing backups are reported' { [void](Run backups up); $Rc -eq 1 }
[IO.File]::WriteAllText((Join-Path $work 'w.bak'), 'x')
T 'backups: a fresh backup is ok' { $o = Run backups up; $Rc -eq 0 -and (Has $o 'ok') }
T 'sample records metrics' { (Run sample up) -eq 'up players 7' }
[void](Run sample up)
T 'chart draws the samples' { Has (Run chart up) 'players' }
T 'dash --once shows a project with its @dash commands' { $o = Run dash up --once; (Has $o 'dashboard-line') -and (Has $o 'players') }
T 'dash --once shows all projects' { $o = Run dash --once; (Has $o 'qc dashboard') -and (Has $o 'down') }
Remove-Item (PF hang), (PF down)

# ---------------------------------------------------------------- secrets, RCON, background, pick lists, shells
$script:Stdin = 's3cret value'
T 'secret set saves it' { [void](Run secret set token); Has $Err "saved secret 'token'" }
[void](Run add srv 'Use secret' 'Write-Output "t={{secret:token}}"')
T 'a secret reaches the command' { (Run srv 'use secret') -eq 't=s3cret value' }
T 'a secret is hidden in a dry run' { $o = Run -n srv 'use secret'; (Has $o '(hidden)') -and -not (Has $o 's3cret') }
T 'a secret never goes into history' { -not ([IO.File]::ReadAllText((Join-Path $env:QC_STATE 'history')).Contains('s3cret')) }
T 'secret list and rm' { $a = Has (Run secret list) 'token'; [void](Run secret rm token); $a -and -not (Has (Run secret list) 'token') }
[void](Run add srv 'Pick' 'Write-Output "picked {{vm:pick:Write-Output ''VMID NAME''; Write-Output ''101 web''; Write-Output ''102 db''}}"')
T 'a pick list without a terminal names the choices' { [void](Run srv pick); $Rc -ne 0 -and (Has $Err 'The choices are: 101 102') }
T 'a pick value can be passed by name' { (Run srv pick vm=102) -eq 'picked 102' }
if ($python) {
  $pf = Join-Path $tmp 'rcon.port'
  $srvp = Start-Process -FilePath $python -ArgumentList @("`"$(Join-Path $repo 'tests/fakes/rcon_server.py')`"", "`"$pf`"", 'pw') -PassThru
  for ($k = 0; $k -lt 300 -and -not ((Test-Path $pf) -and ([IO.File]::ReadAllText($pf).Trim() -match '^\d+$')); $k++) { Start-Sleep -Milliseconds 100 }
  Start-Sleep -Milliseconds 300
  $mcdir = Join-Path $tmp 'mc'; New-Item -ItemType Directory -Path $mcdir | Out-Null
  $port = ([IO.File]::ReadAllText($pf)).Trim()
  [IO.File]::WriteAllText((Join-Path $mcdir 'server.properties'), "enable-rcon=true`nrcon.port=$port`nrcon.password=pw`n")
  Put mcs "title = MC`ndir = $mcdir`n`n[Say]`n@rcon`nsay {{msg:hi}}`nlist`n"
  T 'RCON commands reach the server' { (Run mcs say msg=hello) -eq "ran: say hello`nran: list" }
  T 'qc rcon sends one command' { (Run rcon mcs save-all) -eq 'ran: save-all' }
  [IO.File]::WriteAllText((Join-Path $mcdir 'server.properties'), "enable-rcon=true`nrcon.port=$port`nrcon.password=wrong`n")
  T 'a wrong RCON password is a clear error' { [void](Run rcon mcs list); $Rc -ne 0 -and (Has $Err 'refused') }
  Stop-Process -Id $srvp.Id -Force -ErrorAction SilentlyContinue
} else { S 'RCON' 'needs python for the fake server' }
[void](Run add srv 'In background' 'Write-Output bg-output; Start-Sleep 1' --background)
T 'a background command starts and writes a log' {
  $o = Run srv 'in background'
  $log = Join-Path (Join-Path $env:QC_STATE 'logs') 'qc-srv-in-background.log'
  for ($k = 0; $k -lt 150 -and -not ((ReadShared $log) -match 'bg-output'); $k++) { Start-Sleep -Milliseconds 100 }
  (Has $o 'started') -and ((ReadShared $log) -match 'bg-output')
}
$bash = Get-Command bash -ErrorAction SilentlyContinue
if ($isWin -and (Test-Path "$env:ProgramFiles\Git\bin\bash.exe")) { $bash = $true }
if ($bash) {
  Put bashy "title = Bashy`nshell = bash`ndir = $work`n`n[Here]`necho `"bash {{x:1}} `$((1+1))`"`n"
  T 'shell = bash runs commands with bash' { (Run bashy here x=5) -eq 'bash 5 2' }
} else { S 'shell = bash' 'no bash here' }
if ($isWin) {
  Put cmdy "title = Cmd`nshell = cmd`n`n[Hi]`necho hi {{who:there}}`n"
  T 'shell = cmd runs commands with cmd' { (Run cmdy hi who=you) -eq 'hi you' }
  $qcmd = Join-Path $PSScriptRoot 'qc.cmd'
  T 'qc.cmd runs qc from cmd, with -- kept' { $o = (& cmd.exe /d /c "`"$qcmd`" srv args -- one two" 2>$null | Out-String).Trim(); $o -eq 'got: one two' }
} else { S 'shell = cmd and qc.cmd' 'needs Windows' }

# ---------------------------------------------------------------- schedules (Task Scheduler, Windows only)
if ($isWin -and (Get-Command schtasks.exe -ErrorAction SilentlyContinue)) {
  T 'schedule adds a task' { [void](Run schedule srv where 'daily 04:00'); $Rc -eq 0 -and (Has (Run schedule list) 'srv > Where') }
  T 'the task is in Task Scheduler' { & schtasks.exe /Query /TN '\qc\srv-where' *> $null; $LASTEXITCODE -eq 0 }
  T 'cron times turn into Task Scheduler times' { [void](Run schedule srv fail '*/15 * * * *'); $Rc -eq 0 }
  T 'a command that needs a value is refused for a schedule' { [void](Run schedule srv greet 'daily 05:00'); $Rc -ne 0 -and (Has $Err 'needs a default') }
  T 'a time Windows cannot follow is a clear error' { [void](Run schedule srv where '0 4 1 6 *'); $Rc -ne 0 }
  T 'unschedule removes them' { [void](Run unschedule 1); [void](Run unschedule 1); (Run schedule list) -match 'Nothing scheduled' }
} else { S 'schedules' 'needs Windows' }

# ---------------------------------------------------------------- tab completion, MCP, doctor
T 'completion prints a helper with a completer' { $o = Run completion powershell; (Has $o 'Register-ArgumentCompleter') -and (Has $o 'QC_LAST_CMD') }
T '__complete lists projects and commands' { ((Run __complete projects) -split "`n") -contains "srv`tMy server" -and ((Run __complete commands srv) -split "`n")[0] -eq "1`tWhere" }
$h = Join-Path $tmp 'comp.ps1'; [IO.File]::WriteAllText($h, (Run completion powershell))
T 'Tab completion works in PowerShell' {
  $o = & $ps -NoProfile -ExecutionPolicy Bypass -Command ". '$h'; (TabExpansion2 -inputScript 'qc srv ' -cursorColumn 7).CompletionMatches[0].CompletionText"
  ($o | Out-String).Trim() -eq '1'
}
T 'the helper keeps -- for the command' {
  $o = & $ps -NoProfile -ExecutionPolicy Bypass -Command ". '$h'; qc srv args -- keep me"
  ($o | Out-String).Trim() -eq 'got: keep me'
}
T 'the helper lets qc output be piped' {
  $o = & $ps -NoProfile -ExecutionPolicy Bypass -Command ". '$h'; (qc list srv --json | ConvertFrom-Json).title"
  ($o | Out-String).Trim() -eq 'My server'
}
if ($python) {
  T 'qc mcp answers as an MCP server' {
    $script:Stdin = @('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}', '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"qc_run","arguments":{"project":"srv","command":"greet","values":{"name":"MCP"}}}}')
    $o = Run mcp
    (Has $o 'protocolVersion') -and (Has $o 'hello MCP from Istanbul')
  }
} else { S 'qc mcp' 'needs python' }
T 'doctor runs and checks the projects' { $o = Run doctor; (Has $o 'PowerShell:') -and (Has $o 'projects:') }
T 'guide prints the format and the Windows notes' { Has (Run guide) 'On Windows' }

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "`n$pass passed, $fail failed, $skip skipped"
if ($fail -gt 0) { exit 1 }
