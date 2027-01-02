<#
  qc for Windows (PowerShell): quick commands.

  Pick a project, then a numbered command, and it runs. This is the full qc
  for Windows. It reads the same project files as qc on macOS and Linux
  (%USERPROFILE%\.config\qc\projects\*.qc) and keeps its history, favorites
  and saved output in %LOCALAPPDATA%\qc.

  On this computer commands run in PowerShell, unless a project says
  "shell = bash" (Git Bash or WSL) or "shell = cmd". A project with
  "host = ..." runs its commands on that computer over SSH, with bash,
  exactly like qc on a Mac does.

  Works with Windows PowerShell 5.1 and PowerShell 7. Run "qc help" for
  everything it can do.
#>
$Rest = @($args)

$ProgressPreference = 'SilentlyContinue'   # no progress bars from Copy-Item or downloads
$QcVersion = '1.5.0'
$QcRepo = if ($env:QC_REPO) { $env:QC_REPO } else { 'Protto2010/QC' }
$QcFormat = 1
$IsWin = ($env:OS -eq 'Windows_NT')
$QcHome = if ($env:QC_HOME) { $env:QC_HOME } else { Join-Path $HOME '.config/qc' }
$QcProjects = Join-Path $QcHome 'projects'
$QcState = if ($env:QC_STATE) { $env:QC_STATE } elseif ($IsWin -and $env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'qc' } else { Join-Path $HOME '.local/state/qc' }
$QcHostsFile = Join-Path $QcHome 'hosts'
$QcPlugins = Join-Path $QcHome 'plugins'
$QcSelf = $PSCommandPath
$QcSelfDir = Split-Path -Parent $PSCommandPath
$QcNotifyAfter = if ($env:QC_NOTIFY_AFTER -match '^\d+$') { [int]$env:QC_NOTIFY_AFTER } else { 20 }
$PsExe = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
if ($PsExe -notmatch '(pwsh|powershell)(\.exe)?$') { $PsExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME ($(if ($IsWin) { 'pwsh.exe' } else { 'pwsh' })) } else { Join-Path $PSHOME 'powershell.exe' } }
$TAB = "`t"; $NL = "`n"; $US = [string][char]0x1f
$Reserved = ' list ls new add rm remove show edit path guide help version run run-file here history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table save learn hosts host push pull ping dash dashboard chart charts sample alerts uptime backups last secret secrets note notes undo share export get plugins plugin colorlog logcolor colors '
$MenuKeys = 'abejkqt'   # letters the command menu uses itself

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$OutputEncoding = [Text.Encoding]::UTF8

# ---------------------------------------------------------------- colours
$UseColor = (-not [Console]::IsOutputRedirected) -and (-not $env:NO_COLOR)
$ESC = [string][char]27
function Set-Colors([bool]$on) {
  if ($on) {
    $script:CB = "$ESC[1m"; $script:CDim = "$ESC[2m"; $script:CR = "$ESC[0m"; $script:CRev = "$ESC[7m"
    $script:CGrn = "$ESC[32m"; $script:CRed = "$ESC[31m"; $script:CYel = "$ESC[33m"; $script:CCyn = "$ESC[36m"
  } else { $script:CB = ''; $script:CDim = ''; $script:CR = ''; $script:CRev = ''; $script:CGrn = ''; $script:CRed = ''; $script:CYel = ''; $script:CCyn = '' }
}
Set-Colors $UseColor

function Die([string]$msg) { [Console]::Error.WriteLine("$($CRed)qc:$($CR) $msg"); exit 1 }
function Say([string]$msg) { [Console]::Error.WriteLine($msg) }   # messages go to stderr, command output to stdout
function Note([string]$msg) { [Console]::Error.WriteLine("$($CCyn)qc:$($CR) $msg") }
function Warn([string]$msg) { [Console]::Error.WriteLine("$($CYel)qc:$($CR) $msg") }
function Out-Line([string]$s) { [Console]::Out.WriteLine($s) }
function IsNumber([string]$s) { return ($s -match '^\d+$') }
function Now { return (Get-Date -Format 'yyyy-MM-dd HH:mm') }
function Epoch { return [int64]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) }
function Who { if ($env:QC_BY) { return $env:QC_BY } elseif ($env:USERNAME) { return $env:USERNAME } elseif ($env:USER) { return $env:USER } else { return 'you' } }
function Interactive { return (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected) }
function State-Init { if (-not (Test-Path -LiteralPath $QcState)) { New-Item -ItemType Directory -Force -Path $QcState | Out-Null } }
function Slugify([string]$s) {
  $t = ($s.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
  if ($t.Length -gt 40) { $t = $t.Substring(0, 40) }
  return $t
}
function Read-Lines([string]$f) {
  if (-not (Test-Path -LiteralPath $f)) { return @() }
  return @([IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8))
}
function Append-Line([string]$f, [string]$line) {
  $d = Split-Path -Parent $f; if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  [IO.File]::AppendAllText($f, $line + "`n", (New-Object Text.UTF8Encoding $false))
}
function Write-Lines([string]$f, $lines) {
  $d = Split-Path -Parent $f; if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  $text = ''
  foreach ($l in @($lines)) { $text += [string]$l + "`n" }
  [IO.File]::WriteAllText($f, $text, (New-Object Text.UTF8Encoding $false))
}
function File-Hash([string]$f) { return (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() }
function Log-Change([string]$action, [string]$proj, [string]$label) {
  State-Init
  Append-Line (Join-Path $QcState 'changes.log') ((Now), (Who), $action, $proj, ($label -replace "[`t`r`n]", ' ') -join $TAB)
}
function Parse-Duration([string]$v) {   # "30s|5m|1h|90" -> seconds, or $null
  $v = $v.Trim().ToLowerInvariant()
  if ($v -notmatch '^(\d+)\s*([a-z]*)$') { return $null }
  $n = [int]$Matches[1]; $u = $Matches[2]
  switch -Regex ($u) {
    '^(|s|sec|secs|second|seconds)$' { return $n }
    '^(m|min|mins|minute|minutes)$' { return $n * 60 }
    '^(h|hour|hours)$' { return $n * 3600 }
  }
  return $null
}
function Human-Age([int64]$s) {
  if ($s -lt 60) { return "$s s" }
  if ($s -lt 3600) { return "$([math]::Floor($s / 60)) min" }
  if ($s -lt 86400) { return "$([math]::Floor($s / 3600)) h $([math]::Floor(($s % 3600) / 60)) min" }
  return "$([math]::Floor($s / 86400)) days $([math]::Floor(($s % 86400) / 3600)) h"
}
function Ver-Gt([string]$a, [string]$b) {   # is version a newer than b
  $x = @($a.Split('.')); $y = @($b.Split('.'))
  for ($i = 0; $i -lt 3; $i++) {
    $p = 0; $q = 0
    if ($i -lt $x.Count) { [void][int]::TryParse($x[$i], [ref]$p) }
    if ($i -lt $y.Count) { [void][int]::TryParse($y[$i], [ref]$q) }
    if ($p -gt $q) { return $true }; if ($p -lt $q) { return $false }
  }
  return $false
}
function Sq([string]$s) { return "'" + $s.Replace("'", "'\''") + "'" }        # single quotes for bash
function PsQ([string]$s) { return "'" + $s.Replace("'", "''") + "'" }         # single quotes for PowerShell
function B64([string]$s) { return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
function Expand-Dir([string]$d, [string]$base) {   # ~ and relative folders -> full path on this computer
  if (-not $d) { return '' }
  if ($d -eq '~') { return $HOME }
  if ($d.StartsWith('~/') -or $d.StartsWith('~\')) { return (Join-Path $HOME $d.Substring(2)) }
  if ($d -match '%[A-Za-z_]+%') { $d = [Environment]::ExpandEnvironmentVariables($d) }
  if ($d.StartsWith('$env:')) { $n = ($d.Substring(5) -split '[\\/]', 2); $v = [Environment]::GetEnvironmentVariable($n[0]); if ($v) { $d = if ($n.Count -gt 1) { Join-Path $v $n[1] } else { $v } } }
  if ($base -and -not [IO.Path]::IsPathRooted($d)) { return (Join-Path $base $d) }
  return $d
}

# Display width: letters count 1, emoji and wide (CJK) characters count 2.
function Str-Width([string]$s) {
  $w = 0
  for ($i = 0; $i -lt $s.Length; $i++) {
    $c = [int][char]$s[$i]
    if ([char]::IsHighSurrogate($s[$i])) { $w += 2; $i++; continue }
    if ($c -lt 32) { continue }
    $cat = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($s[$i])
    if ($cat -eq 'NonSpacingMark' -or $cat -eq 'EnclosingMark' -or $c -eq 0x200D -or ($c -ge 0xFE00 -and $c -le 0xFE0F)) { continue }
    if (($c -ge 0x1100 -and $c -le 0x115F) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $w += 2 } else { $w += 1 }
  }
  return $w
}
function Clip([string]$s, [int]$w) {   # one line, cut to fit w columns
  $s = ($s -split "`n")[0] -replace "`t", ' '
  if ((Str-Width $s) -le $w) { return $s }
  if ($w -le 1) { return '' }
  $out = ''; $cw = 0
  for ($i = 0; $i -lt $s.Length; $i++) {
    $ch = [string]$s[$i]
    if ([char]::IsHighSurrogate($s[$i]) -and $i + 1 -lt $s.Length) { $ch += $s[$i + 1]; $i++ }
    $x = Str-Width $ch
    if ($cw + $x -gt $w - 1) { break }
    $out += $ch; $cw += $x
  }
  return $out + [char]0x2026
}
function Pad([string]$s, [int]$w) { $n = $w - (Str-Width $s); if ($n -gt 0) { return $s + (' ' * $n) } else { return $s } }
function Strip-Ansi([string]$s) { return ($s -replace "$ESC\[[0-9;?]*[A-Za-z]", '' -replace "$ESC\][^\a]*\a", '') }

# ---------------------------------------------------------------- the runner
# A small C# helper that starts a program, copies what it prints to the screen
# and to a file (for qc last), stops it at a time limit, and keeps Ctrl-C from
# closing qc itself. It's built once and kept in the state folder.
$RunnerSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;

public static class QcRunner {
    static object gate = new object();
    public static bool Interrupted;

    public static string Quote(string a) {
        if (a.Length > 0 && a.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return a;
        StringBuilder b = new StringBuilder("\"");
        int slashes = 0;
        foreach (char c in a) {
            if (c == '\\') { slashes++; continue; }
            if (c == '"') { b.Append('\\', slashes * 2 + 1); b.Append('"'); slashes = 0; continue; }
            b.Append('\\', slashes); slashes = 0; b.Append(c);
        }
        b.Append('\\', slashes * 2); b.Append('"');
        return b.ToString();
    }

    public static string Join(string[] args) {
        StringBuilder b = new StringBuilder();
        foreach (string a in args) { if (b.Length > 0) b.Append(' '); b.Append(Quote(a)); }
        return b.ToString();
    }

    static void Pump(StreamReader from, TextWriter to, TextWriter file) {
        char[] buf = new char[4096];
        int n;
        try {
            while ((n = from.Read(buf, 0, buf.Length)) > 0) {
                lock (gate) {
                    if (to != null) { to.Write(buf, 0, n); to.Flush(); }
                    if (file != null) { file.Write(buf, 0, n); file.Flush(); }
                }
            }
        } catch (Exception) { }
    }

    static void KillTree(Process p) {
        try {
            if (Environment.OSVersion.Platform == PlatformID.Win32NT) {
                Process k = Process.Start(new ProcessStartInfo("taskkill", "/T /F /PID " + p.Id) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true });
                k.WaitForExit(5000);
            } else {
                Process k = Process.Start(new ProcessStartInfo("pkill", "-TERM -P " + p.Id) { UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true });
                k.WaitForExit(2000);
            }
        } catch (Exception) { }
        try { if (!p.HasExited) p.Kill(); } catch (Exception) { }
    }

    static void OnCancel(object sender, ConsoleCancelEventArgs e) { e.Cancel = true; Interrupted = true; }

    // Run a program. record: a file for what it prints ("" for none).
    // capture: false lets it use the terminal directly (nothing is saved).
    // quiet: print nothing (only save). Returns the exit code, 124 after the time limit.
    public static int Run(string file, string[] args, string workdir, string record, int timeoutSec, bool capture, bool quiet) {
        ProcessStartInfo si = new ProcessStartInfo(file, Join(args));
        si.UseShellExecute = false;
        if (!string.IsNullOrEmpty(workdir)) si.WorkingDirectory = workdir;
        if (capture) {
            si.RedirectStandardOutput = true; si.RedirectStandardError = true;
            si.StandardOutputEncoding = new UTF8Encoding(false); si.StandardErrorEncoding = new UTF8Encoding(false);
        }
        Interrupted = false;
        ConsoleCancelEventHandler h = new ConsoleCancelEventHandler(OnCancel);
        try { Console.CancelKeyPress += h; } catch (Exception) { }
        StreamWriter rec = null;
        try {
            if (capture && !string.IsNullOrEmpty(record)) rec = new StreamWriter(record, false, new UTF8Encoding(false));
            Process p = Process.Start(si);
            Thread t1 = null, t2 = null;
            if (capture) {
                TextWriter o = quiet ? null : Console.Out, er = quiet ? null : Console.Error;
                t1 = new Thread(() => Pump(p.StandardOutput, o, rec)); t1.IsBackground = true; t1.Start();
                t2 = new Thread(() => Pump(p.StandardError, er, rec)); t2.IsBackground = true; t2.Start();
            }
            bool done;
            if (timeoutSec > 0) done = p.WaitForExit(timeoutSec * 1000); else { p.WaitForExit(); done = true; }
            int rc;
            if (!done) { KillTree(p); p.WaitForExit(5000); rc = 124; }
            else { rc = p.ExitCode; }
            if (t1 != null) t1.Join(3000);
            if (t2 != null) t2.Join(3000);
            return rc;
        } finally {
            if (rec != null) rec.Close();
            try { Console.CancelKeyPress -= h; } catch (Exception) { }
        }
    }

    // Start a program with nothing shown; the caller waits for it.
    public static Process StartQuiet(string file, string[] args, string workdir) {
        ProcessStartInfo si = new ProcessStartInfo(file, Join(args));
        si.UseShellExecute = false; si.CreateNoWindow = true;
        si.RedirectStandardOutput = true; si.RedirectStandardError = true; si.RedirectStandardInput = true;
        if (!string.IsNullOrEmpty(workdir)) si.WorkingDirectory = workdir;
        Process p = Process.Start(si);
        p.OutputDataReceived += (s, e) => { }; p.ErrorDataReceived += (s, e) => { };
        p.BeginOutputReadLine(); p.BeginErrorReadLine();
        try { p.StandardInput.Close(); } catch (Exception) { }
        return p;
    }

    // Start a program and collect what it prints (for pick lists and checks).
    public static string Capture(string file, string[] args, string workdir, int timeoutSec, out int rc) {
        ProcessStartInfo si = new ProcessStartInfo(file, Join(args));
        si.UseShellExecute = false; si.CreateNoWindow = true;
        si.RedirectStandardOutput = true; si.RedirectStandardError = true; si.RedirectStandardInput = true;
        si.StandardOutputEncoding = new UTF8Encoding(false);
        if (!string.IsNullOrEmpty(workdir)) si.WorkingDirectory = workdir;
        Process p = Process.Start(si);
        StringBuilder sb = new StringBuilder();
        p.OutputDataReceived += (s, e) => { if (e.Data != null) lock (sb) sb.Append(e.Data).Append('\n'); };
        p.ErrorDataReceived += (s, e) => { };
        p.BeginOutputReadLine(); p.BeginErrorReadLine();
        try { p.StandardInput.Close(); } catch (Exception) { }
        if (!p.WaitForExit(timeoutSec > 0 ? timeoutSec * 1000 : int.MaxValue)) { KillTree(p); rc = 124; }
        else { p.WaitForExit(); rc = p.ExitCode; }
        lock (sb) return sb.ToString();
    }

    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetConsoleMode(IntPtr h, uint m);
    public static void EnableColors() {   // let old Windows consoles understand colour codes
        try {
            if (Environment.OSVersion.Platform != PlatformID.Win32NT) return;
            IntPtr h = GetStdHandle(-11); uint m;
            if (GetConsoleMode(h, out m)) SetConsoleMode(h, m | 0x0004);
        } catch (Exception) { }
    }
}
'@

function Load-Runner {
  if ('QcRunner' -as [type]) { return }
  $ed = $PSVersionTable.PSEdition; if (-not $ed) { $ed = 'Desktop' }
  $dll = Join-Path $QcState "runner-$QcVersion-$ed-$($PSVersionTable.PSVersion.Major).dll"
  if (Test-Path -LiteralPath $dll) {
    try { Add-Type -Path $dll -ErrorAction Stop; return } catch { }
  }
  State-Init
  try { Add-Type -TypeDefinition $RunnerSource -OutputAssembly $dll -ErrorAction Stop; Add-Type -Path $dll -ErrorAction Stop }
  catch { Add-Type -TypeDefinition $RunnerSource -ErrorAction Stop }
}

# ---------------------------------------------------------------- projects
function New-Cmd([string]$raw, [string]$section, [int]$line) {
  return [pscustomobject]@{ Raw = $raw; Label = $raw.TrimStart('!').Trim(); Body = ''; Lines = (New-Object Collections.Generic.List[string]); Desc = ''; Bg = $false; Ask = $raw.StartsWith('!')
    Dir = ''; Sect = $section; Rcon = $false; Notify = $false; Line = $line; Table = $null; Then = ''; Key = ''; Timeout = $null; Retry = 0; Log = $false; Dash = $false; Watch = $null }
}

function Read-Project([string]$file) {
  $p = [pscustomobject]@{ File = $file; Slug = ''; Title = ''; Dir = ''; DirX = ''; Desc = ''; Stay = ''; Host = ''; HostName = ''; Ssh = ''; Status = ''; EnvFile = ''
    Env = [ordered]@{}; Hosts = ''; Shell = ''; Backups = ''; BackupDays = ''; Metrics = [ordered]@{}; Format = 1; Warn = (New-Object Collections.Generic.List[string])
    Cmds = (New-Object Collections.Generic.List[object]); Trusted = $true }
  $cmd = $null; $section = ''; $inCmd = $false; $n = 0
  $reHead = '^\[([^\]\[\s].*)\]$'; $reSect = '^=+\s*(.*[^=\s])\s*=*$'
  foreach ($raw0 in (Read-Lines $file)) {
    $n++
    $raw = $raw0.TrimEnd("`r")
    $line = $raw.Trim()
    if ($line.StartsWith('#')) { continue }
    if ($line -match $reHead) {
      if ($cmd) { Flush-Cmd $p $cmd }
      $label = $Matches[1].Trim(); $inCmd = $true; $cmd = $null
      if ($label -match $reSect) { $section = $Matches[1]; continue }
      $cmd = New-Cmd $label $section $n
      continue
    }
    if (-not $inCmd) {
      if ($line -eq '') { continue }
      if ($line -notmatch '^([^=]+?)\s*=\s*(.*)$') { $p.Warn.Add("line ${n}: '$line' isn't a 'key = value' setting"); continue }
      $k = $Matches[1].Trim(); $kl = $k.ToLowerInvariant(); $v = $Matches[2].Trim()
      switch -Regex ($kl) {
        '^title$' { $p.Title = $v; break }
        '^(dir|directory|folder)$' { $p.Dir = $v; break }
        '^(description|desc)$' { $p.Desc = $v; break }
        '^stay$' { $p.Stay = $v; break }
        '^host$' { $p.Host = $v; break }
        '^ssh$' { $p.Ssh = $v; break }
        '^status$' { $p.Status = $v; break }
        '^(envfile|env_file)$' { $p.EnvFile = $v; break }
        '^hosts$' { $p.Hosts = $v; break }
        '^(format|qc_format)$' { if (IsNumber $v) { $p.Format = [int]$v } else { $p.Warn.Add("line ${n}: format must be a number") }; break }
        '^shell$' { $p.Shell = $v; break }
        '^(backups|backup)$' { $p.Backups = $v; break }
        '^(backup_days|backup-days)$' { if (IsNumber $v) { $p.BackupDays = $v } else { $p.Warn.Add("line ${n}: backup_days must be a number of days") }; break }
        '^metric\s+' { $mn = $k.Substring(6).Trim(); if ($mn -match '^[A-Za-z0-9_-]+$') { $p.Metrics[$mn] = $v } else { $p.Warn.Add("line ${n}: a metric name can use letters, digits, - and _") }; break }
        '^env\s+' { $en = $k.Substring(3).Trim(); if ($en -match '^[A-Za-z_][A-Za-z0-9_]*$') { $p.Env[$en] = $v } else { $p.Warn.Add("line ${n}: '$en' can't be an environment variable name") }; break }
        default { $p.Warn.Add("line ${n}: unknown setting '$kl'") }
      }
      continue
    }
    if (-not $cmd) { if ($line) { $p.Warn.Add("line ${n}: text after a section line belongs to no command") }; continue }
    if ($cmd.Lines.Count -eq 0) {
      if ($line -eq '') { continue }
      if ($line.StartsWith('@')) {
        $parts = $line -split '\s+', 2; $o = $parts[0].ToLowerInvariant(); $v = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
        switch ($o) {
          { $_ -in '@desc', '@description', '@note' } { $cmd.Desc = $v; break }
          { $_ -in '@background', '@bg' } { $cmd.Bg = $true; break }
          { $_ -in '@confirm', '@ask' } { $cmd.Ask = $true; break }
          '@dir' { $cmd.Dir = $v; break }
          '@rcon' { $cmd.Rcon = $true; break }
          '@notify' { $cmd.Notify = $true; break }
          '@table' { $cmd.Table = if ($v) { $v } else { ' ' }; break }
          { $_ -in '@then', '@chain' } { $cmd.Then = $v; break }
          '@key' { $kk = $v.ToLowerInvariant(); if ($kk -match '^[a-z]$') { $cmd.Key = $kk } else { $p.Warn.Add("line ${n}: @key takes one letter") }; break }
          '@timeout' { $t = Parse-Duration $v; if ($null -ne $t) { $cmd.Timeout = $t } else { $p.Warn.Add("line ${n}: @timeout takes a time like 30s, 5m or 1h") }; break }
          '@retry' { if (IsNumber $v) { $cmd.Retry = [int]$v } else { $p.Warn.Add("line ${n}: @retry takes a number") }; break }
          { $_ -in '@log', '@colors', '@colours' } { $cmd.Log = $true; break }
          '@dash' { $cmd.Dash = $true; break }
          '@watch' { $wv = if ($v) { $v } else { '2' }; $t = Parse-Duration $wv; if ($null -ne $t) { $cmd.Watch = $t } else { $p.Warn.Add("line ${n}: @watch takes seconds") }; break }
          default { $p.Warn.Add("line ${n}: unknown option '$o'") }
        }
        continue
      }
    }
    $cmd.Lines.Add($raw)
  }
  if ($cmd) { Flush-Cmd $p $cmd }
  if ($p.Host -match '\s') { $p.Warn.Add("host '$($p.Host)' has a space in it") }
  if ($p.Format -gt $QcFormat) { $p.Warn.Add("this file is for a newer qc (format $($p.Format)). Update qc with: qc update") }
  if ($p.Host) {
    $p.HostName = $p.Host
    $h = Resolve-QcHost $p.Host
    if ($h) { $p.Host = $h.Target; $p.Ssh = (@($h.Ssh, $p.Ssh) | Where-Object { $_ }) -join ' ' }
  }
  $fdir = Split-Path -Parent $file
  if (-not $p.Host) {
    $base = if ((Split-Path -Leaf $file) -eq '.qc') { $fdir } else { '' }
    if ((Split-Path -Leaf $file) -eq '.qc' -and -not $p.Dir) { $p.DirX = $fdir } else { $p.DirX = Expand-Dir $p.Dir $base }
  }
  return $p
}

function Flush-Cmd($p, $cmd) {
  while ($cmd.Lines.Count -gt 0 -and $cmd.Lines[$cmd.Lines.Count - 1].Trim() -eq '') { $cmd.Lines.RemoveAt($cmd.Lines.Count - 1) }
  $cmd.Body = ($cmd.Lines -join "`n")
  if (-not $cmd.Body.Trim() -and -not $cmd.Then) { $p.Warn.Add("line $($cmd.Line): [$($cmd.Raw)] has no command under it"); return }
  $p.Cmds.Add($cmd)
}

function Project-Title([string]$file, [string]$fallback) {
  foreach ($l in (Read-Lines $file)) {
    $t = $l.Trim()
    if ($t.StartsWith('[')) { break }
    if ($t -match '^title\s*=\s*(.+)$') { return $Matches[1].Trim() }
  }
  return $fallback
}

# Get-Projects -> a list of @{ File; Slug; Title; Trusted } (fast: titles only)
function Get-Projects {
  $list = New-Object Collections.Generic.List[object]
  if (Test-Path -LiteralPath $QcProjects) {
    foreach ($f in (Get-ChildItem -LiteralPath $QcProjects -Filter '*.qc' -File | Sort-Object Name)) {
      if ($f.Extension -ne '.qc') { continue }
      $slug = [IO.Path]::GetFileNameWithoutExtension($f.Name)
      $list.Add([pscustomobject]@{ File = $f.FullName; Slug = $slug; Title = (Project-Title $f.FullName $slug); Trusted = $true })
    }
  }
  $local = Join-Path (Get-Location).Path '.qc'
  if (Test-Path -LiteralPath $local -PathType Leaf) {
    $tr = Is-Trusted $local
    $t = Project-Title $local (Split-Path -Leaf (Get-Location).Path)
    $list.Add([pscustomobject]@{ File = $local; Slug = '.'; Title = $(if ($tr) { "$t (this folder)" } else { "$t (this folder, not trusted yet)" }); Trusted = $tr })
  }
  return ,$list
}

function Find-ProjectIndex($projects, [string]$arg) {
  if ($projects.Count -eq 0) { Die 'no projects yet. Make one with: qc new <name> "Title" [folder]' }
  if (IsNumber $arg) {
    $n = [int]$arg
    if ($n -lt 1 -or $n -gt $projects.Count) { Die "there is no project $arg (there are $($projects.Count))" }
    return $n - 1
  }
  $a = $arg.ToLowerInvariant()
  for ($i = 0; $i -lt $projects.Count; $i++) { if ($projects[$i].Slug.ToLowerInvariant() -eq $a) { return $i } }
  $hits = @(); for ($i = 0; $i -lt $projects.Count; $i++) { if ($projects[$i].Slug.ToLowerInvariant().StartsWith($a)) { $hits += $i } }
  if ($hits.Count -eq 1) { return $hits[0] }
  if ($hits.Count -gt 1) { Die "'$arg' matches more than one project: $((@($hits | ForEach-Object { $projects[$_].Slug })) -join ', ')" }
  $hits = @(); for ($i = 0; $i -lt $projects.Count; $i++) { if ($projects[$i].Title.ToLowerInvariant().Contains($a)) { $hits += $i } }
  if ($hits.Count -eq 1) { return $hits[0] }
  Die "no project called '$arg'. See them with: qc list"
}

# Open-Project ARG -> the loaded project (asks before using a new or changed .qc)
function Open-Project([string]$arg) {
  $projects = Get-Projects
  $i = Find-ProjectIndex $projects $arg
  return (Open-ProjectEntry $projects[$i])
}
function Open-ProjectEntry($e) {
  if (-not $e.Trusted) { if (-not (Ensure-Trusted $e.File)) { exit 1 } }
  $p = Read-Project $e.File; $p.Slug = $e.Slug
  if (-not $p.Title) { $p.Title = $e.Slug }
  return $p
}
function Open-ProjectFile([string]$file) {
  if (-not (Test-Path -LiteralPath $file)) { Die "the project file $file is gone" }
  $slug = if ((Split-Path -Leaf $file) -eq '.qc') { '.' } else { [IO.Path]::GetFileNameWithoutExtension($file) }
  $tr = if ($slug -eq '.') { Is-Trusted $file } else { $true }
  return (Open-ProjectEntry ([pscustomobject]@{ File = $file; Slug = $slug; Title = $slug; Trusted = $tr }))
}

function Find-CmdIndex($p, [string]$arg) {
  $c = $p.Cmds
  if ($c.Count -eq 0) { Die "project '$($p.Slug)' has no commands yet. Add one with: qc add $($p.Slug) `"Label`" `"command`"" }
  if (IsNumber $arg) {
    $n = [int]$arg
    if ($n -lt 1 -or $n -gt $c.Count) { Die "project '$($p.Slug)' has no command $arg (it has $($c.Count))" }
    return $n - 1
  }
  $a = $arg.ToLowerInvariant()
  for ($i = 0; $i -lt $c.Count; $i++) { if ($c[$i].Label.ToLowerInvariant() -eq $a) { return $i } }
  $hits = @(); for ($i = 0; $i -lt $c.Count; $i++) { if ($c[$i].Label.ToLowerInvariant().StartsWith($a)) { $hits += $i } }
  if ($hits.Count -eq 1) { return $hits[0] }
  if ($hits.Count -gt 1) { Die "'$arg' matches more than one command: $((@($hits | ForEach-Object { $c[$_].Label })) -join ', ')" }
  $hits = @(); for ($i = 0; $i -lt $c.Count; $i++) { if ($c[$i].Label.ToLowerInvariant().Contains($a)) { $hits += $i } }
  if ($hits.Count -eq 1) { return $hits[0] }
  Die "project '$($p.Slug)' has no command called '$arg'. See them with: qc list $($p.Slug)"
}

# ---------------------------------------------------------------- trust (.qc files in folders)
function Is-Trusted([string]$f) {
  $t = Join-Path $QcState 'trusted'
  if (-not (Test-Path -LiteralPath $t)) { return $false }
  $want = (File-Hash $f) + $TAB + $f
  foreach ($l in (Read-Lines $t)) { if ($l -eq $want) { return $true } }
  return $false
}
function Trust-File([string]$f) {
  State-Init
  $t = Join-Path $QcState 'trusted'
  $keep = @(Read-Lines $t | Where-Object { -not $_.EndsWith($TAB + $f) })
  Write-Lines $t ($keep + @((File-Hash $f) + $TAB + $f))
}
function Ensure-Trusted([string]$f) {
  if ($Yes -and $TrustFlag) { Trust-File $f; return $true }
  if (Interactive) {
    Out-Line "$CYel$($CB)This folder has a .qc file that qc hasn't seen before, or it changed:$CR"
    Out-Line "  $f"; Out-Line ''
    foreach ($l in (Read-Lines $f)) { Out-Line "  | $l" }
    Out-Line ''; Out-Line 'Whoever made this folder could have written these commands.'
    $ans = Read-Host 'Trust them and continue? [y/N]'
    if ($ans -match '^(y|yes)$') { Trust-File $f; return $true }
    Out-Line 'Not trusted. Nothing ran.'
    return $false
  }
  Say "qc: the .qc file in this folder is new or changed, so qc won't run it yet.`n    Read it first (Get-Content $f), then trust it with: qc trust"
  return $false
}

# ---------------------------------------------------------------- favorites, history
function Favorites { return @(Read-Lines (Join-Path $QcState 'favorites')) }
function Is-Fav([string]$file, [string]$label) { return ((Favorites) -contains ($file + $TAB + $label)) }
function Toggle-Fav([string]$file, [string]$label) {
  State-Init
  $f = Join-Path $QcState 'favorites'; $k = $file + $TAB + $label
  $all = @(Favorites)
  if ($all -contains $k) { Write-Lines $f @($all | Where-Object { $_ -ne $k }); return $false }
  Append-Line $f $k; return $true
}
function History-Add($p, $c, [string]$result, $vals) {
  State-Init
  $v = ''
  foreach ($k in $vals.Keys) { $v += "$k=$($vals[$k])" + $US }
  $v = $v -replace "[`t`r`n]", ' '
  Append-Line (Join-Path $QcState 'history') ((Now), $p.Slug, $c.Label, $result, $p.File, $v -join $TAB)
}
function History-Entries {   # oldest first
  $out = New-Object Collections.Generic.List[object]
  foreach ($l in (Read-Lines (Join-Path $QcState 'history'))) {
    $x = $l.Split("`t")
    if ($x.Count -lt 5) { continue }
    $out.Add([pscustomobject]@{ Time = $x[0]; Slug = $x[1]; Label = $x[2]; Result = $x[3]; File = $x[4]; Vals = $(if ($x.Count -gt 5) { $x[5] } else { '' }) })
  }
  return ,$out
}

# ---------------------------------------------------------------- host list: $QC_HOME/hosts ("name = user@address [ssh options]")
function Host-Entries {
  $out = New-Object Collections.Generic.List[object]
  foreach ($l in (Read-Lines $QcHostsFile)) {
    $t = $l.Trim()
    if (-not $t -or $t.StartsWith('#') -or $t -notmatch '^([^=]+?)\s*=\s*(\S+)\s*(.*)$') { continue }
    $out.Add([pscustomobject]@{ Name = $Matches[1].Trim(); Target = $Matches[2]; Ssh = $Matches[3].Trim() })
  }
  return ,$out
}
function Resolve-QcHost([string]$name) {
  foreach ($h in (Host-Entries)) { if ($h.Name.ToLowerInvariant() -eq $name.ToLowerInvariant()) { return $h } }
  return $null
}
function Ssh-ConfigNames {
  $f = Join-Path $HOME '.ssh/config'
  $out = @()
  foreach ($l in (Read-Lines $f)) { if ($l.Trim() -match '^(?i)host\s+(.+)$') { foreach ($n in ($Matches[1] -split '\s+')) { if ($n -notmatch '[*?!]') { $out += $n } } } }
  return $out
}
function Split-Words([string]$s) {   # ssh options -> words (no quoting needed for the usual -p 2222 -i key)
  if (-not $s) { return @() }
  return @($s.Trim() -split '\s+' | Where-Object { $_ })
}

# ---------------------------------------------------------------- how a project's commands run
# 'powershell' here by default, 'bash' or 'cmd' when the project says so,
# and always bash on another computer (host = ...).
function Run-Kind($p) {
  if ($p.Host) { return 'ssh' }
  $s = if ($env:QC_SHELL) { $env:QC_SHELL } elseif ($p.Shell) { $p.Shell } else { 'powershell' }
  switch -Regex ($s.ToLowerInvariant()) {
    '^(bash|sh|git-bash|gitbash)$' { return 'bash' }
    '^wsl$' { return 'wsl' }
    '^(cmd|bat|batch)$' { return 'cmd' }
    default { return 'powershell' }
  }
}
function Find-Bash {
  if (-not $IsWin) { return 'bash' }
  foreach ($c in @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
  $b = Get-Command bash -ErrorAction SilentlyContinue
  if ($b) { return $b.Source }
  Die "this project uses bash, and neither Git Bash nor WSL's bash was found. Install Git for Windows, or use shell = powershell"
}
function Find-Ssh {   # the ssh program ('ssh' if none is found: running it then says what to install)
  $s = Get-Command ssh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($s) { return $s.Source }
  if ($IsWin -and (Test-Path "$env:WINDIR\System32\OpenSSH\ssh.exe")) { return "$env:WINDIR\System32\OpenSSH\ssh.exe" }
  return 'ssh'
}
function Need-Ssh { if ((Find-Ssh) -eq 'ssh' -and -not (Get-Command ssh -CommandType Application -ErrorAction SilentlyContinue)) { Die "ssh isn't installed. On Windows 10 and 11: Settings > System > Optional features > OpenSSH Client" } }

# ---------------------------------------------------------------- {{values}} and {{secret:name}}
$RePh = '\{\{([A-Za-z_][A-Za-z0-9_]*)(:([^}]*))?\}\}'
function Placeholders([string]$cmd) {
  $out = New-Object Collections.Generic.List[object]; $seen = @{}
  foreach ($m in [regex]::Matches($cmd, $RePh)) {
    $n = $m.Groups[1].Value
    if ($n -eq 'secret' -or $seen.ContainsKey($n)) { continue }
    $seen[$n] = 1; $out.Add([pscustomobject]@{ Name = $n; Default = $m.Groups[3].Value })
  }
  return $out.ToArray()
}
# Fill the values into a command. kind: how the value is written, so it reaches
# the command as a variable and quotes or $() in a value can't change the command.
# PowerShell doesn't fill variables into 'single quotes', so a 'text with {{name}}' string
# is turned into the same text in "double quotes" first (with its $, ` and " escaped).
function Dq-Escape([string]$t) { return $t.Replace('`', '``').Replace('$', '`$').Replace('"', '`"') }
function Requote-Values([string]$text) {
  if ($text -notmatch $RePh -or $text -notmatch "['\u2018\u2019\u201A\u201B]") { return $text }
  $tokens = $null; $errs = $null
  try { [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errs) } catch { return $text }
  $sb = New-Object Text.StringBuilder; $pos = 0
  foreach ($t in $tokens) {
    if ($t.Kind -ne 'StringLiteral' -and $t.Kind -ne 'HereStringLiteral') { continue }
    $raw = $t.Extent.Text
    if ($raw -notmatch $RePh) { continue }
    $start = $t.Extent.StartOffset; $end = $t.Extent.EndOffset
    if ($start -lt $pos) { continue }
    if ($t.Kind -eq 'HereStringLiteral') {
      $m = [regex]::Match($raw, "^@['\u2018\u2019\u201A\u201B](\r?\n)([\s\S]*?)(\r?\n)['\u2018\u2019\u201A\u201B]@$")
      if (-not $m.Success) { continue }
      $body = $m.Groups[2].Value; $open = '@"' + $m.Groups[1].Value; $close = $m.Groups[3].Value + '"@'; $esc = { param($x) $x.Replace('`', '``').Replace('$', '`$') }
    } else {
      $body = $raw.Substring(1, $raw.Length - 2) -replace "['\u2018\u2019\u201A\u201B]{2}", "'"; $open = '"'; $close = '"'; $esc = { param($x) Dq-Escape $x }
    }
    $nb = New-Object Text.StringBuilder; $bp = 0
    foreach ($m2 in [regex]::Matches($body, $RePh)) {
      [void]$nb.Append((& $esc $body.Substring($bp, $m2.Index - $bp))); [void]$nb.Append($m2.Value); $bp = $m2.Index + $m2.Length
    }
    [void]$nb.Append((& $esc $body.Substring($bp)))
    [void]$sb.Append($text.Substring($pos, $start - $pos)); [void]$sb.Append($open + $nb.ToString() + $close); $pos = $end
  }
  [void]$sb.Append($text.Substring($pos))
  return $sb.ToString()
}
function Fill-Values([string]$text, $vals, $secrets, [string]$kind, $p) {
  if ($kind -eq 'powershell') { $text = Requote-Values $text }
  $sb = New-Object Text.StringBuilder; $pos = 0
  foreach ($m in [regex]::Matches($text, $RePh)) {
    [void]$sb.Append($text.Substring($pos, $m.Index - $pos)); $pos = $m.Index + $m.Length
    $name = $m.Groups[1].Value; $def = $m.Groups[3].Value
    if ($name -eq 'secret') {
      if ($def -notmatch '^[A-Za-z0-9_]+$') { Die 'write a secret as {{secret:name}} (letters, digits and _)' }
      if (-not $secrets.Contains($def)) {
        if ($DryRun) { $secrets[$def] = '(hidden)' }
        else { $v = Secret-Get $def; if (-not $v) { Die "there's no secret called '$def' yet. Save it with: qc secret set $def" }; $secrets[$def] = $v }
      }
      [void]$sb.Append((Var-Ref "QC_SECRET_$def" $kind $secrets[$def] (In-SingleQuotes $kind $sb))); continue
    }
    if (-not $vals.Contains($name)) {
      if ($def.StartsWith('pick:')) {
        if ($DryRun) { [void]$sb.Append($m.Value); continue }
        $vals[$name] = Pick-Value $name $def.Substring(5) $p
      } elseif ($DryRun -and -not $def) { [void]$sb.Append($m.Value); continue }
      elseif ((Interactive) -and -not $DryRun) {
        $prompt = if ($def) { "$name [$def]" } else { $name }
        $ans = Read-Host $prompt
        if (-not $ans) { $ans = $def }
        if (-not $ans) { Die "'$name' needs a value. Nothing ran." }
        $vals[$name] = $ans
      } else {
        if (-not $def) { Die "this command needs a value for '$name'. Pass it like: $name=something" }
        $vals[$name] = $def
      }
    }
    [void]$sb.Append((Var-Ref "QC_VAL_$name" $kind $vals[$name] (In-SingleQuotes $kind $sb)))
  }
  [void]$sb.Append($text.Substring($pos))
  return $sb.ToString()
}
function Show-Filled([string]$text, $vals) {   # for showing only: values filled in, secrets hidden
  return [regex]::Replace($text, $RePh, { param($m) if ($m.Groups[1].Value -eq 'secret') { '(secret)' } elseif ($vals.Contains($m.Groups[1].Value)) { [string]$vals[$m.Groups[1].Value] } else { $m.Value } })
}
function In-SingleQuotes([string]$kind, $sb) {   # for bash: is the text so far inside '...'?
  if ($kind -ne 'bash') { return $false }
  $st = 0; $t = $sb.ToString()
  for ($i = 0; $i -lt $t.Length; $i++) {
    $c = $t[$i]
    if ($st -eq 1) { if ($c -eq "'") { $st = 0 }; continue }
    if ($c -eq '\') { $i++; continue }
    if ($st -eq 2) { if ($c -eq '"') { $st = 0 }; continue }
    if ($c -eq "'") { $st = 1 } elseif ($c -eq '"') { $st = 2 }
  }
  return ($st -eq 1)
}
function Var-Ref([string]$var, [string]$kind, [string]$value, [bool]$sq = $false) {
  switch ($kind) {
    'powershell' { return '${env:' + $var + '}' }
    'cmd' { return "%$var%" }
    'raw' { return $value }
    default { if ($sq) { return "'`"`${$var}`"'" }; return '${' + $var + '}' }
  }
}

function Pick-Value([string]$name, [string]$pcmd, $p) {
  $out = Capture-Script $p $pcmd 30
  $lines = @($out -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  if ($lines.Count -eq 0) { Die "'$name' picks from `"$pcmd`", which printed nothing" }
  $hdr = ''
  $w0 = ($lines[0] -split '\s+')[0]
  if ($w0 -cnotmatch '[a-z0-9]') { $hdr = $lines[0]; $lines = @($lines | Select-Object -Skip 1) }
  if ($lines.Count -eq 0) { Die "'$name' has nothing to pick from" }
  if (-not (Interactive)) { Die "'$name' needs a value. Pass one like $name=<value>. The choices are: $((@($lines | ForEach-Object { ($_ -split '\s+')[0] })) -join ' ')" }
  $r = Show-Menu -Title "Pick $name" -Sub $(if ($hdr) { $hdr } else { "from: $pcmd" }) -Items $lines -Keys 'q=cancel'
  if ($r -notmatch '^\d+$') { Die 'nothing picked. Nothing ran.' }
  return ($lines[[int]$r - 1] -split '\s+')[0]
}

# ---------------------------------------------------------------- building what runs
# Build-Run -> @{ Exe; Args; Dir; Script; Show } for a command text, ready for the runner.
function Build-Run($p, [string]$body, [string]$dir, [bool]$rcon, $vals, $secrets, $extra) {
  $kind = Run-Kind $p
  $penv = [ordered]@{}
  foreach ($k in $p.Env.Keys) { $penv[$k] = $p.Env[$k] }
  $penv['QC_PROJECT'] = $p.Slug
  if ($kind -eq 'ssh' -or $kind -eq 'bash' -or $kind -eq 'wsl') {
    $s = Build-BashScript $p $body $dir $rcon $vals $secrets $extra $penv
    if ($kind -eq 'ssh') {
      $b = B64 $s
      $remote = "bash -c `"`$(printf %s $b | (base64 -d 2>/dev/null || base64 -D))`""
      $tty = (Interactive)
      $a = @(Split-Words $p.Ssh) + $(if ($tty) { @('-t') } else { @('-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=5') }) + @($p.Host, $remote)
      return [pscustomobject]@{ Exe = (Find-Ssh); Args = $a; Dir = ''; Script = $s; Kind = $kind; Tmp = $null }
    }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-" + [guid]::NewGuid().ToString('N') + '.sh')
    [IO.File]::WriteAllText($tmp, $s.Replace("`r", ''), (New-Object Text.UTF8Encoding $false))
    if ($kind -eq 'wsl') { $wp = (& wsl.exe wslpath -a ($tmp -replace '\\', '/') 2>$null); return [pscustomobject]@{ Exe = 'wsl.exe'; Args = @('bash', $wp); Dir = ''; Script = $s; Kind = $kind; Tmp = $tmp } }
    return [pscustomobject]@{ Exe = (Find-Bash); Args = @($tmp); Dir = ''; Script = $s; Kind = $kind; Tmp = $tmp }
  }
  if ($rcon) {   # @rcon on this computer: qc talks RCON itself
    $s = "rcon> " + ($body -replace "`n", "`nrcon> ")
    return [pscustomobject]@{ Exe = ''; Args = @(); Dir = $dir; Script = $s; Kind = 'rcon'; Tmp = $null; Lines = @($body -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
  }
  if ($kind -eq 'cmd') {
    $s = "@echo off`r`n"
    foreach ($k in $penv.Keys) { $s += "set `"$k=$($penv[$k])`"`r`n" }
    foreach ($k in $vals.Keys) { $s += "set `"QC_VAL_$k=$($vals[$k])`"`r`n" }
    foreach ($k in $secrets.Keys) { $s += "set `"QC_SECRET_$k=$($secrets[$k])`"`r`n" }
    if ($p.EnvFile) { $ef = Expand-Dir $p.EnvFile $p.DirX; foreach ($kv in (Read-EnvFile $ef).GetEnumerator()) { $s += "set `"$($kv.Key)=$($kv.Value)`"`r`n" } }
    $s += "set `"QC_PROJECT_DIR=%CD%`"`r`n"
    $line = $body -replace "`r?`n", "`r`n"
    if ($extra.Count -gt 0) { $line += ' ' + ((@($extra | ForEach-Object { if ($_ -match '[\s&|<>^"]') { '"' + $_.Replace('"', '""') + '"' } else { $_ } })) -join ' ') }
    $s += $line + "`r`n"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-" + [guid]::NewGuid().ToString('N') + '.cmd')
    [IO.File]::WriteAllText($tmp, $s, (New-Object Text.UTF8Encoding $false))
    return [pscustomobject]@{ Exe = $(if ($IsWin) { "$env:ComSpec" } else { 'cmd' }); Args = @('/d', '/c', $tmp); Dir = $dir; Script = $s; Kind = $kind; Tmp = $tmp }
  }
  # PowerShell
  $s = "`$ErrorActionPreference = 'Continue'`n"
  $s += "try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }`n`$OutputEncoding = [Text.Encoding]::UTF8`n"
  foreach ($k in $penv.Keys) { $s += "`$env:$k = $(PsQ $penv[$k])`n" }
  if ($p.EnvFile) { $s += "foreach (`$l in @(Get-Content -LiteralPath $(PsQ (Expand-Dir $p.EnvFile $p.DirX)) -ErrorAction SilentlyContinue)) { if (`$l -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') { `$v = `$Matches[2].Trim(); if (`$v -match '^([`"''])(.*)\1$') { `$v = `$Matches[2] }; [Environment]::SetEnvironmentVariable(`$Matches[1], `$v) } }`n" }
  $s += "`$env:QC_PROJECT_DIR = (Get-Location).Path`n"
  foreach ($k in $vals.Keys) { $s += "`$env:QC_VAL_$k = $(PsQ $vals[$k])`n" }
  foreach ($k in $secrets.Keys) { $s += "`$env:QC_SECRET_$k = $(PsQ $secrets[$k])`n" }
  $b = $body
  if ($extra.Count -gt 0 -and $b -notmatch '\$args') { $b += ' @args' }
  $s += "`$global:LASTEXITCODE = 0`n"
  $s += "try {`n$b`n} catch { [Console]::Error.WriteLine(`$_.ToString()); exit 1 }`n"
  $s += "if (-not `$?) { if (`$LASTEXITCODE) { exit `$LASTEXITCODE }; exit 1 }`nif (`$LASTEXITCODE) { exit `$LASTEXITCODE }`nexit 0`n"
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-" + [guid]::NewGuid().ToString('N') + '.ps1')
  [IO.File]::WriteAllText($tmp, $s, (New-Object Text.UTF8Encoding $true))
  $a = @('-NoProfile', '-NoLogo', '-ExecutionPolicy', 'Bypass', '-File', $tmp) + @($extra)
  if (-not $IsWin -or $PSVersionTable.PSEdition -eq 'Core') { $a = @('-NoProfile', '-NoLogo', '-File', $tmp) + @($extra) }
  return [pscustomobject]@{ Exe = $PsExe; Args = $a; Dir = $dir; Script = $b; Kind = 'powershell'; Tmp = $tmp }
}

function Project-Env($p) { $h = [ordered]@{}; foreach ($k in $p.Env.Keys) { $h[$k] = $p.Env[$k] }; return $h }
function Read-EnvFile([string]$f) {
  $h = [ordered]@{}
  foreach ($l in (Read-Lines $f)) { if ($l -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') { $v = $Matches[2].Trim(); if ($v -match '^(["''])(.*)\1$') { $v = $Matches[2] }; $h[$Matches[1]] = $v } }
  return $h
}

$RconPy = @'
import os,socket,struct,sys
props=sys.argv[1]; cmds=sys.argv[2:]; cfg={}
try:
    for line in open(props):
        line=line.strip()
        if line and not line.startswith("#") and "=" in line:
            k,v=line.split("=",1); cfg[k.strip()]=v.strip()
except OSError:
    pass
host=os.environ.get("QC_RCON_HOST") or "127.0.0.1"
port=int(os.environ.get("QC_RCON_PORT") or cfg.get("rcon.port") or 25575)
pw=os.environ.get("QC_RCON_PASSWORD") or cfg.get("rcon.password","")
if not pw:
    sys.exit("qc: no RCON password. Set enable-rcon=true and rcon.password in server.properties, or QC_RCON_PASSWORD.")
try:
    s=socket.create_connection((host,port),5)
except OSError as e:
    sys.exit("qc: can not reach RCON on %s:%s (%s). Is the server running with enable-rcon=true?" % (host,port,e))
def send(i,t,b):
    d=struct.pack("<ii",i,t)+b.encode("utf-8")+b"\x00\x00"
    s.sendall(struct.pack("<i",len(d))+d)
def readn(n):
    b=b""
    while len(b)<n:
        c=s.recv(n-len(b))
        if not c: raise SystemExit("qc: the server closed the RCON connection")
        b+=c
    return b
def recv():
    n=struct.unpack("<i",readn(4))[0]; d=readn(n)
    i,t=struct.unpack("<ii",d[:8]); return i,t,d[8:-2].decode("utf-8","replace")
send(1,3,pw)
i,t,_=recv()
if t==0: i,t,_=recv()
if i==-1: sys.exit("qc: the RCON password was refused")
for c in cmds:
    send(2,2,c); _,_,body=recv()
    if body: print(body)
'@

function Build-BashScript($p, [string]$body, [string]$dir, [bool]$rcon, $vals, $secrets, $extra, $penv) {
  $s = ''
  if ($dir) {
    if ($dir -eq '~') { $s += "cd `"`$HOME`" || exit 1`n" }
    elseif ($dir.StartsWith('~/')) { $s += "cd `"`$HOME`"/$(Sq $dir.Substring(2)) || exit 1`n" }
    else { $d = $dir; if (-not $p.Host -and $IsWin -and $d -match '^[A-Za-z]:\\') { $d = '/' + $d.Substring(0, 1).ToLowerInvariant() + ($d.Substring(2) -replace '\\', '/') }; $s += "cd $(Sq $d) || exit 1`n" }
  }
  foreach ($k in $penv.Keys) { if ($k -ne 'QC_PROJECT') { $s += "export $k=$(Sq $penv[$k])`n" } }
  if ($p.EnvFile) {
    $ef = $p.EnvFile
    $w = if ($ef -eq '~') { '"$HOME"' } elseif ($ef.StartsWith('~/')) { "`"`$HOME`"/$(Sq $ef.Substring(2))" } else { Sq $ef }
    $s += "if [ -f $w ]; then set -a; . $w; set +a; fi`n"
  }
  $s += "export QC_PROJECT=$(Sq $p.Slug) QC_PROJECT_DIR=`"`$PWD`"`n"
  if (-not $rcon) {
    foreach ($k in $vals.Keys) { $s += "QC_VAL_$k=$(Sq $vals[$k])`n" }
    foreach ($k in $secrets.Keys) { $s += "QC_SECRET_$k=$(Sq $secrets[$k])`n" }
  }
  $cmd = $body
  if ($extra.Count -gt 0) {
    $ex = ((@($extra | ForEach-Object { Sq $_ })) -join ' ')
    if ($rcon) { $cmd += ' ' + ($extra -join ' ') }
    else {
      $s += "set -- $ex`n"
      if ($cmd -notmatch '\$@|\$\*|\$1|\$\{1') { $cmd += ' "$@"' }
    }
  }
  if ($rcon) {
    $a = ((@($cmd -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object { Sq $_ })) -join ' ')
    $s += "python3 -c $(Sq $RconPy) server.properties $a`n"
  } else { $s += $cmd + "`n" }
  return $s
}

# The folder a command runs in ('' = wherever qc is run)
function Cmd-Dir($p, $c) {
  if ($p.Host) {
    $d = $p.Dir
    if ($c -and $c.Dir) { if ($c.Dir.StartsWith('/') -or $c.Dir.StartsWith('~')) { $d = $c.Dir } else { $d = $(if ($p.Dir) { "$($p.Dir)/$($c.Dir)" } else { $c.Dir }) } }
    return $d
  }
  $d = $p.DirX
  if ($c -and $c.Dir) { $d = Expand-Dir $c.Dir $p.DirX }
  return $d
}

function Remove-Tmp($r) { if ($r -and $r.Tmp -and (Test-Path -LiteralPath $r.Tmp)) { Remove-Item -LiteralPath $r.Tmp -Force -ErrorAction SilentlyContinue } }

# Run a built command. record: file for qc last ('' = none). Returns the exit code.
function Invoke-Built($r, [string]$record, [int]$timeout, [bool]$quiet) {
  Load-Runner
  if ($r.Kind -eq 'rcon') { return (Invoke-Rcon $r.Dir $r.Lines $quiet $record) }
  $capture = ($env:QC_RECORD -ne '0') -or $quiet -or [bool]$record
  if ($env:QC_RECORD -eq '0' -and -not $quiet) { $capture = $false; $record = '' }
  $dir = $r.Dir
  if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { Die "folder not found: $dir" }
  if ($r.Kind -eq 'ssh') { Need-Ssh }
  try { return [QcRunner]::Run($r.Exe, [string[]]$r.Args, $dir, $record, $timeout, $capture, $quiet) }
  finally { Remove-Tmp $r }
}

# Run a short command of the project and collect what it prints (pick lists, status, metrics)
function Capture-Script($p, [string]$text, [int]$timeout) {
  Load-Runner
  $r = Build-Run $p $text (Cmd-Dir $p $null) $false ([ordered]@{}) ([ordered]@{}) @()
  if ($r.Kind -eq 'ssh') { $r.Args = @(Split-Words $p.Ssh) + @('-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=5', $p.Host, $r.Args[-1]) }
  $rc = 0
  try {
    $d = $r.Dir; if ($d -and -not (Test-Path -LiteralPath $d)) { return '' }
    $o = [QcRunner]::Capture($r.Exe, [string[]]$r.Args, $d, $timeout, [ref]$rc)
    $script:LastCaptureRc = $rc
    return $o
  } finally { Remove-Tmp $r }
}

# ---------------------------------------------------------------- RCON (Minecraft), spoken by qc itself
function Invoke-Rcon([string]$dir, $lines, [bool]$quiet, [string]$record) {
  $cfg = @{}
  $props = if ($dir) { Join-Path $dir 'server.properties' } else { 'server.properties' }
  foreach ($l in (Read-Lines $props)) { $t = $l.Trim(); if ($t -and -not $t.StartsWith('#') -and $t.Contains('=')) { $kv = $t.Split('=', 2); $cfg[$kv[0].Trim()] = $kv[1].Trim() } }
  $h = if ($env:QC_RCON_HOST) { $env:QC_RCON_HOST } else { '127.0.0.1' }
  $port = if ($env:QC_RCON_PORT) { [int]$env:QC_RCON_PORT } elseif ($cfg['rcon.port']) { [int]$cfg['rcon.port'] } else { 25575 }
  $pw = if ($env:QC_RCON_PASSWORD) { $env:QC_RCON_PASSWORD } else { $cfg['rcon.password'] }
  if (-not $pw) { Say 'qc: no RCON password. Set enable-rcon=true and rcon.password in server.properties, or QC_RCON_PASSWORD.'; return 1 }
  $client = New-Object Net.Sockets.TcpClient
  try {
    $ar = $client.BeginConnect($h, $port, $null, $null)
    if (-not $ar.AsyncWaitHandle.WaitOne(5000) -or -not $client.Connected) { Say "qc: can not reach RCON on ${h}:$port. Is the server running with enable-rcon=true?"; return 1 }
    $client.EndConnect($ar)
    $st = $client.GetStream(); $st.ReadTimeout = 10000
    $send = {
      param([int]$id, [int]$type, [string]$text)
      $b = [Text.Encoding]::UTF8.GetBytes($text)
      $ms = New-Object IO.MemoryStream
      $w = New-Object IO.BinaryWriter $ms
      $w.Write([int](10 + $b.Length)); $w.Write($id); $w.Write($type); $w.Write($b); $w.Write([byte]0); $w.Write([byte]0); $w.Flush()
      $a = $ms.ToArray(); $st.Write($a, 0, $a.Length)
    }
    $readn = { param([int]$n) $buf = New-Object byte[] $n; $got = 0; while ($got -lt $n) { $k = $st.Read($buf, $got, $n - $got); if ($k -le 0) { throw 'qc: the server closed the RCON connection' }; $got += $k }; return ,$buf }
    $recv = {
      $len = [BitConverter]::ToInt32((& $readn 4), 0); $d = & $readn $len
      return @([BitConverter]::ToInt32($d, 0), [BitConverter]::ToInt32($d, 4), [Text.Encoding]::UTF8.GetString($d, 8, [Math]::Max(0, $len - 10)))
    }
    & $send 1 3 $pw
    $res = & $recv
    if ($res[1] -eq 0) { $res = & $recv }
    if ($res[0] -eq -1) { Say 'qc: the RCON password was refused'; return 1 }
    $all = ''
    foreach ($c in $lines) { & $send 2 2 $c; $res = & $recv; if ($res[2]) { $all += $res[2] + "`n"; if (-not $quiet) { Out-Line $res[2] } } }
    if ($record) { [IO.File]::WriteAllText($record, $all, (New-Object Text.UTF8Encoding $false)) }
    return 0
  } catch { Say "qc: RCON failed: $($_.Exception.Message)"; return 1 }
  finally { $client.Close() }
}

# ---------------------------------------------------------------- running a command
function Last-Dir { return (Join-Path $QcState 'last') }
function Record-Path($p, [string]$label) { $a = Slugify $p.Slug; if (-not $a) { $a = 'here' }; return (Join-Path (Last-Dir) "$a--$(Slugify $label).out") }
function Record-Finish($p, [string]$label, [string]$rec) {
  if (Test-Path -LiteralPath $rec) { Copy-Item -LiteralPath $rec (Join-Path (Last-Dir) 'last.out') -Force -ErrorAction SilentlyContinue }
  [IO.File]::WriteAllText((Join-Path (Last-Dir) 'last.info'), ((Now), $p.Slug, $label -join $TAB) + "`n")
}

function Notify-User([string]$title, [string]$msg) {
  if ($env:QC_NO_NOTIFY -eq '1') { return }
  $title = $title -replace '["''`$]', ''; $msg = $msg -replace '["''`$]', ''
  if ($IsWin) {
    $ps = "Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing; `$n = New-Object System.Windows.Forms.NotifyIcon; `$n.Icon = [System.Drawing.SystemIcons]::Information; `$n.Visible = `$true; `$n.ShowBalloonTip(8000, '$title', '$msg', 'Info'); Start-Sleep -Seconds 9; `$n.Dispose()"
    $exe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'; if (-not (Test-Path $exe)) { $exe = $PsExe }
    try { Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-Command', $ps) -WindowStyle Hidden | Out-Null } catch { }
  } elseif (Get-Command notify-send -ErrorAction SilentlyContinue) { try { & notify-send $title $msg 2>$null } catch { } }
  elseif (Get-Command osascript -ErrorAction SilentlyContinue) { try { & osascript -e "display notification `"$msg`" with title `"$title`"" 2>$null } catch { } }
}

$script:ChainDepth = 0
function Run-Command($p, [int]$i, $vals, $extra) {
  $c = $p.Cmds[$i]; $label = $c.Label
  if (-not $vals) { $vals = [ordered]@{} }
  if (-not $extra) { $extra = @() }
  $secrets = [ordered]@{}
  $kind = Run-Kind $p
  $vk = if ($c.Rcon) { 'raw' } else { $kind }
  $body = Fill-Values $c.Body $vals $secrets $vk $p
  if ($c.Ask -and -not $Yes -and -not $DryRun) {
    if (Interactive) {
      $ans = Read-Host "$CYel$label$CR asks to be confirmed. Run it? [y/N]"
      if ($ans -notmatch '^(y|yes)$') { Out-Line 'Cancelled.'; return 1 }
    } else { Say "qc: `"$label`" is marked to be confirmed. Run again with -y to confirm."; return 1 }
  }
  $dir = Cmd-Dir $p $c
  if (-not $p.Host -and $dir -and -not (Test-Path -LiteralPath $dir -PathType Container) -and -not $DryRun) { Say "$($CRed)qc:$CR folder not found: $dir"; return 1 }
  $where = ''
  if ($p.Host) { $where = " on $($p.Host)" }
  if ($p.Hosts -or $OptHosts) { $where = " on $(if ($OptHosts) { $OptHosts } else { $p.Hosts })" }
  elseif ($p.HostName -and $p.HostName -ne $p.Host) { $where = " on $($p.HostName)" }

  if ($DryRun) {
    $r = Build-Run $p $body $dir $c.Rcon $vals $secrets $extra
    Out-Line "$($CYel)(dry run, nothing ran)$CR $label$where"
    if ($c.Bg) { Out-Line "It would start in the background as session $(Session-Name $p $label)." }
    switch ($r.Kind) {
      'ssh' { Out-Line "It would connect with: ssh $((@(Split-Words $p.Ssh) + $p.Host) -join ' '), then run this script there:"; foreach ($l in ($r.Script.TrimEnd("`n") -split "`n")) { Out-Line "  $l" } }
      'rcon' { Out-Line "It would send over RCON:"; foreach ($l in $r.Lines) { Out-Line "  rcon> $l" } }
      'powershell' { if ($dir) { Out-Line "In folder: $dir" }; Out-Line 'This PowerShell would run:'; foreach ($k in $vals.Keys) { Out-Line "  `$env:QC_VAL_$k = $(PsQ $vals[$k])" }; foreach ($k in $secrets.Keys) { Out-Line "  `$env:QC_SECRET_$k = '(hidden)'" }; foreach ($l in ($r.Script -split "`n")) { Out-Line "  $l" } }
      default { if ($dir) { Out-Line "In folder: $dir" }; Out-Line "This script would run ($($r.Kind)):"; foreach ($l in ($r.Script.TrimEnd("`n") -split "`r?`n")) { Out-Line "  $l" } }
    }
    Remove-Tmp $r
    if ($c.Then) { Out-Line "Then: $($c.Then)" }
    return 0
  }

  $shown = Show-Filled $c.Body $vals
  if ($c.Rcon) { $shown = ($shown -split "`n" | ForEach-Object { "rcon> $_" }) -join "`n" }
  Say "$CGrn$CB> $label$CR $CDim($($p.Title)$where)$CR"
  if ($body) { Say ($CDim + (($shown -split "`n" | ForEach-Object { "  `$ $_" }) -join "`n") + $CR) }
  $start = Get-Date
  $watch = if ($null -ne $c.Watch) { $c.Watch } else { $OptWatch }
  $rc = 0
  if (-not $body) { $rc = 0 }
  elseif ($c.Bg) { $rc = Start-Background $p $c $body $dir $vals $secrets $extra; History-Add $p $c "bg:$rc" $vals }
  elseif ($watch -and (Interactive)) { Run-Watch $p $c $body $dir $vals $secrets $extra $watch; History-Add $p $c '0' $vals }
  else {
    $tries = $c.Retry + 1; $try = 1
    $tmo = if ($null -ne $c.Timeout) { $c.Timeout } elseif ($OptTimeout) { $OptTimeout } else { 0 }
    while ($true) {
      $rc = Run-Once $p $c $body $dir $vals $secrets $extra $tmo
      if ($rc -eq 0 -or $try -ge $tries) { break }
      $try++
      Say "$($CYel)qc:$CR it failed (code $rc). Trying again, $try of $tries, in 2 s"
      Start-Sleep -Seconds 2
    }
    History-Add $p $c ([string]$rc) $vals
  }
  $took = [int]((Get-Date) - $start).TotalSeconds
  if ($rc -ne 0) {
    if ('QcRunner' -as [type] -and [QcRunner]::Interrupted) { Say "$($CYel)x stopped with Ctrl-C$CR" }
    elseif ($rc -eq 124) { Say "$($CYel)qc:$CR stopped after $tmo s (the time limit)" }
    else { Say "$($CRed)x exited with code $rc$CR" }
  }
  if (-not $c.Bg -and -not $watch) {
    if ($c.Notify -or ($took -ge $QcNotifyAfter -and -not [Console]::IsOutputRedirected)) {
      $m = if ($rc -eq 0) { "$label finished" } else { "$label failed (code $rc)" }
      Notify-User 'qc' "$m after $took s"
    }
  }
  if ($rc -eq 0 -and $c.Then) {
    $script:ChainDepth++
    if ($script:ChainDepth -gt 8) { Die '@then goes too deep (a command that runs itself?)' }
    foreach ($item in ($c.Then -split ',')) {
      $t = $item.Trim(); if (-not $t) { continue }
      $ci = Find-CmdIndex $p $t
      $rc = Run-Command $p $ci $vals @()
      if ($rc -ne 0) { Say "$($CRed)qc:$CR stopped the chain because `"$($p.Cmds[$ci].Label)`" failed"; break }
    }
    $script:ChainDepth--
  }
  return $rc
}

function Run-Once($p, $c, [string]$body, [string]$dir, $vals, $secrets, $extra, [int]$tmo) {
  $hosts = if ($OptHosts) { $OptHosts } else { $p.Hosts }
  if ($hosts) { return (Run-Multi $p $c $body $dir $vals $secrets $extra $hosts) }
  if (-not (Test-Path -LiteralPath (Last-Dir))) { New-Item -ItemType Directory -Force -Path (Last-Dir) | Out-Null }
  $rec = Record-Path $p $c.Label
  $r = Build-Run $p $body $dir $c.Rcon $vals $secrets $extra
  $table = ($null -ne $c.Table) -or $OptTable
  if ($table -or $c.Log) {
    $rc = Invoke-Built $r $rec $tmo $true
    $text = if (Test-Path -LiteralPath $rec) { [IO.File]::ReadAllText($rec) -replace "`r`n", "`n" } else { '' }
    if ($table) {
      $topts = if ($c.Table -and $c.Table.Trim()) { @(Split-TableOpts $c.Table) } else { @() }
      $save = $script:Json; $script:Json = $false
      try { Show-Table -Text $text -Opts $topts } catch { Out-Line $text }
      $script:Json = $save
    } else { ColorLog-Text $text }
    Record-Finish $p $c.Label $rec
    return $rc
  }
  $rc = Invoke-Built $r $rec $tmo $false
  Record-Finish $p $c.Label $rec
  return $rc
}

function Split-TableOpts([string]$s) {   # '--sort cpu -r --title "My title"' -> words
  $out = @(); foreach ($m in [regex]::Matches($s, '"([^"]*)"|''([^'']*)''|(\S+)')) { if ($m.Groups[1].Success) { $out += $m.Groups[1].Value } elseif ($m.Groups[2].Success) { $out += $m.Groups[2].Value } else { $out += $m.Groups[3].Value } }
  return $out
}

function Run-Watch($p, $c, [string]$body, [string]$dir, $vals, $secrets, $extra, [int]$every) {
  [Console]::Write("$ESC[?1049h")
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-watch-" + [guid]::NewGuid().ToString('N') + '.out')
  try {
    while ($true) {
      $r = Build-Run $p $body $dir $c.Rcon $vals $secrets $extra
      if ($r.Kind -eq 'ssh') { $r.Args = @(Split-Words $p.Ssh) + @('-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=5', $p.Host, $r.Args[-1]) }
      [void](Invoke-Built $r $tmp 0 $true)
      $text = if (Test-Path -LiteralPath $tmp) { [IO.File]::ReadAllText($tmp) -replace "`r`n", "`n" } else { '' }
      $outText = $text
      if (($null -ne $c.Table) -or $OptTable) {
        $topts = if ($c.Table -and $c.Table.Trim()) { @(Split-TableOpts $c.Table) } else { @() }
        $outText = (Show-Table -Text $text -Opts $topts -AsString)
      }
      [Console]::Write("$ESC[H$ESC[2J$CB$($c.Label)$CR  $($CDim)every $every s - $(Get-Date -Format 'HH:mm:ss') - q to stop$CR`n`n$outText")
      $until = (Get-Date).AddSeconds($every); $stop = $false
      while ((Get-Date) -lt $until) {
        if ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.KeyChar -eq 'q' -or $k.KeyChar -eq 'Q' -or $k.Key -eq 'Escape') { $stop = $true; break } }
        Start-Sleep -Milliseconds 50
      }
      if ($stop) { break }
    }
  } finally { [Console]::Write("$ESC[?1049l"); Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Session-Name($p, [string]$label) { $a = Slugify $p.Slug; if (-not $a) { $a = 'here' }; return "qc-$a-$(Slugify $label)" }

function Start-Background($p, $c, [string]$body, [string]$dir, $vals, $secrets, $extra) {
  $n = Session-Name $p $c.Label
  if ($p.Host) {   # on the other computer: tmux, else screen, else nohup (like qc on a Mac)
    $bs = Build-BashScript $p $body $dir $c.Rcon $vals $secrets $extra (Project-Env $p)
    $b = B64 $bs
    $run = "bash -c \`"\`$(printf %s $b | (base64 -d 2>/dev/null || base64 -D))\`""
    $w = @"
n=$(Sq $n)
run="$run"
if command -v tmux >/dev/null 2>&1; then
  if tmux has-session -t "=`$n" 2>/dev/null; then
    if [ "`$(tmux list-panes -t "=`$n" -F '#{pane_dead}' 2>/dev/null | head -n 1)" = 1 ]; then tmux kill-session -t "=`$n"
    else echo "qc: already running in tmux session `$n. Watch it with: tmux attach -t `$n"; exit 3; fi
  fi
  tmux new-session -d -s "`$n" "`$run" || exit 1
  tmux set-option -w -t "`$n" remain-on-exit on >/dev/null 2>&1 || tmux set-option -t "`$n" remain-on-exit on >/dev/null 2>&1
  echo "qc: started in tmux session `$n. Watch it with: tmux attach -t `$n  (leave again with Ctrl-b then d)"
elif command -v screen >/dev/null 2>&1; then
  screen -dmS "`$n" bash -c "`$run" || exit 1
  echo "qc: started in screen session `$n. Watch it with: screen -r `$n  (leave again with Ctrl-a then d)"
else
  d="`${XDG_STATE_HOME:-`$HOME/.local/state}/qc/logs"; mkdir -p "`$d"; log="`$d/`$n.log"
  nohup bash -c "`$run" >"`$log" 2>&1 </dev/null &
  echo "qc: started in the background (process `$!). Its output goes to `$log"
fi
"@
    Load-Runner; Need-Ssh
    $wb = B64 $w
    $a = @(Split-Words $p.Ssh) + @('-T', '-o', 'ConnectTimeout=10', $p.Host, "bash -c `"`$(printf %s $wb | (base64 -d 2>/dev/null || base64 -D))`"")
    return [QcRunner]::Run((Find-Ssh), [string[]]$a, '', '', 0, $false, $false)
  }
  # on this computer: its own minimized window, with the output in a log file
  $logd = Join-Path $QcState 'logs'; if (-not (Test-Path $logd)) { New-Item -ItemType Directory -Force -Path $logd | Out-Null }
  $log = Join-Path $logd "$n.log"; $pidf = Join-Path $logd "$n.pid"
  if (Test-Path -LiteralPath $pidf) {
    $old = (Get-Content -LiteralPath $pidf -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($old -match '^\d+$' -and (Get-Process -Id ([int]$old) -ErrorAction SilentlyContinue)) { Out-Line "qc: already running (process $old). Its output goes to $log"; return 3 }
  }
  $r = Build-Run $p $body $dir $c.Rcon $vals $secrets $extra
  $wrap = Join-Path $logd "$n.ps1"
  $inner = ((@($r.Exe) + @($r.Args)) | ForEach-Object { PsQ $_ }) -join ' '
  $wtext = "`$host.UI.RawUI.WindowTitle = $(PsQ "qc: $($c.Label)")`n"
  if ($dir) { $wtext += "Set-Location -LiteralPath $(PsQ $dir)`n" }
  $wtext += "& $inner *>&1 | ForEach-Object { `$_ } | Tee-Object -FilePath $(PsQ $log)`n"
  $wtext += "Remove-Item -LiteralPath $(PsQ $pidf) -ErrorAction SilentlyContinue`n"
  if ($r.Tmp) { $wtext += "Remove-Item -LiteralPath $(PsQ $r.Tmp) -ErrorAction SilentlyContinue`n" }
  [IO.File]::WriteAllText($wrap, $wtext, (New-Object Text.UTF8Encoding $true))
  $sp = @{ FilePath = $PsExe; ArgumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$wrap`""); PassThru = $true }
  if ($IsWin) { $sp['WindowStyle'] = 'Minimized' } else { $sp['RedirectStandardOutput'] = ($log + '.console'); $sp['ArgumentList'] = @('-NoProfile', '-File', $wrap) }
  try { $proc = Start-Process @sp } catch { Say "qc: couldn't start it in the background: $($_.Exception.Message)"; return 1 }
  [IO.File]::WriteAllText($pidf, [string]$proc.Id)
  Out-Line "qc: started in its own minimized window (process $($proc.Id)). Its output goes to $log"
  return 0
}

function Run-Multi($p, $c, [string]$body, [string]$dir, $vals, $secrets, $extra, [string]$list) {
  Load-Runner
  $names = @($list -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  $bs = Build-BashScript $p $body $dir $c.Rcon $vals $secrets $extra (Project-Env $p)
  $b = B64 $bs
  $remote = "bash -c `"`$(printf %s $b | (base64 -d 2>/dev/null || base64 -D))`""
  $procs = @(); $files = @()
  Need-Ssh; $ssh = Find-Ssh
  for ($k = 0; $k -lt $names.Count; $k++) {
    $target = $names[$k]; $opts = $p.Ssh
    $h = Resolve-QcHost $names[$k]
    if ($h) { $target = $h.Target; $opts = (@($h.Ssh, $p.Ssh) | Where-Object { $_ }) -join ' ' }
    $a = @(Split-Words $opts) + @('-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=5', $target, $remote)
    $f = Join-Path ([IO.Path]::GetTempPath()) ("qc-multi-" + [guid]::NewGuid().ToString('N'))
    $files += $f
    $procs += [pscustomobject]@{ Ps = [PowerShell]::Create(); Handle = $null }
    $procs[$k].Ps.AddScript({ param($exe, $a, $f) $rc = 0; $o = [QcRunner]::Capture($exe, [string[]]$a, '', 0, [ref]$rc); [IO.File]::WriteAllText($f, $o); [IO.File]::WriteAllText("$f.rc", [string]$rc) }).AddArgument($ssh).AddArgument($a).AddArgument($f) | Out-Null
    $procs[$k].Handle = $procs[$k].Ps.BeginInvoke()
  }
  foreach ($x in $procs) { [void]$x.Ps.EndInvoke($x.Handle); $x.Ps.Dispose() }
  $rcAll = 0; $ok = 0
  if (($null -ne $c.Table) -or $OptTable) {
    $rows = New-Object Collections.Generic.List[string]; $first = $true
    for ($k = 0; $k -lt $names.Count; $k++) {
      $rc = [int](Get-Content -LiteralPath "$($files[$k]).rc" -ErrorAction SilentlyContinue | Select-Object -First 1); if ($rc -ne 0) { $rcAll = $rc }
      $text = [IO.File]::ReadAllText($files[$k]) -replace "`r`n", "`n"
      if (-not $text.Trim()) { continue }
      $tsv = Show-Table -Text $text -Opts @('--out', 'tsv') -AsString
      $tl = @($tsv -split "`n" | Where-Object { $_ })
      if ($tl.Count -eq 0) { continue }
      if ($first) { $rows.Add("host$TAB$($tl[0])"); $first = $false }
      foreach ($l in ($tl | Select-Object -Skip 1)) { $rows.Add("$($names[$k])$TAB$l") }
    }
    $topts = @('--sep', 'tab') + $(if ($c.Table -and $c.Table.Trim()) { @(Split-TableOpts $c.Table) } else { @() })
    Show-Table -Text ($rows -join "`n") -Opts $topts
  } else {
    for ($k = 0; $k -lt $names.Count; $k++) {
      $rc = [int](Get-Content -LiteralPath "$($files[$k]).rc" -ErrorAction SilentlyContinue | Select-Object -First 1)
      if ($rc -eq 0) { Out-Line "$CGrn-- $($names[$k]) ok$CR"; $ok++ } else { Out-Line "$CRed-- $($names[$k]) x (code $rc)$CR"; $rcAll = $rc }
      [Console]::Out.Write([IO.File]::ReadAllText($files[$k]))
    }
    Say "$CDim$ok of $($names.Count) hosts worked$CR"
  }
  foreach ($f in $files) { Remove-Item -LiteralPath $f, "$f.rc" -Force -ErrorAction SilentlyContinue }
  return $rcAll
}

# ---------------------------------------------------------------- status lights
# Refresh-Status projects -> hashtable index -> 'up' / 'down' (only projects with a status check)
function Refresh-Status($projects, [bool]$alert) {
  Load-Runner
  $res = @{}; $running = @()
  for ($i = 0; $i -lt $projects.Count; $i++) {
    if (-not $projects[$i].Trusted) { continue }
    $raw = [IO.File]::ReadAllText($projects[$i].File)
    if ($raw -notmatch '(?im)^\s*status\s*=') { continue }
    $p = Read-Project $projects[$i].File; $p.Slug = $projects[$i].Slug
    if (-not $p.Status) { continue }
    $r = Build-Run $p $p.Status $(if ($p.Host) { $p.Dir } else { $p.DirX }) $false ([ordered]@{}) ([ordered]@{}) @()
    if ($r.Kind -eq 'ssh') { $r.Args = @(Split-Words $p.Ssh) + @('-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=4', $p.Host, $r.Args[-1]) }
    $d = $r.Dir; if ($d -and -not (Test-Path -LiteralPath $d)) { $res[$i] = 'down'; Remove-Tmp $r; continue }
    try { $proc = [QcRunner]::StartQuiet($r.Exe, [string[]]$r.Args, $d); $running += [pscustomobject]@{ I = $i; P = $proc; R = $r } } catch { $res[$i] = 'down'; Remove-Tmp $r }
  }
  $deadline = (Get-Date).AddSeconds(4)   # a check that hangs counts as down after about 4 seconds
  foreach ($x in $running) {
    $left = [int](($deadline - (Get-Date)).TotalMilliseconds); if ($left -lt 0) { $left = 0 }
    if ($x.P.WaitForExit($left)) { $x.P.WaitForExit(); $res[$x.I] = $(if ($x.P.ExitCode -eq 0) { 'up' } else { 'down' }) }
    else { $res[$x.I] = 'down'; try { $x.P.Kill() } catch { } }
    Remove-Tmp $x.R
  }
  foreach ($i in @($res.Keys)) {
    $chg = Record-Status $projects[$i].Slug $res[$i]
    if ($chg -and $chg.Old -and $alert) {
      Notify-User 'qc' "$($projects[$i].Title) is $($res[$i]) (was $($chg.Old))"
      Out-Line "$(Now) $($projects[$i].Slug) is $($res[$i]) (was $($chg.Old))"
    }
  }
  return $res
}
function Record-Status([string]$slug, [string]$st) {   # -> @{ Old } when it changed, else $null
  State-Init
  $f = Join-Path $QcState 'status-now'; $old = ''; $keep = @()
  foreach ($l in (Read-Lines $f)) { $x = $l.Split("`t"); if ($x[0] -eq $slug) { $old = $x[1] } else { $keep += $l } }
  if ($old -eq $st) { return $null }
  $now = Epoch
  Write-Lines $f ($keep + @("$slug$TAB$st$TAB$now"))
  Append-Line (Join-Path $QcState 'status-log') "$now$TAB$slug$TAB$st"
  return [pscustomobject]@{ Old = $old }
}

# ---------------------------------------------------------------- tables
# qc table draws rows of data as a table. Rows come from the arguments, a file
# or the pipeline. It reads CSV, tab-separated text, rows split with |, Markdown
# tables, JSON (a list of objects or of lists), and column output like
# "docker ps" or "Get-Process | Format-Table".

function To-Num([string]$v) {   # "12.5%" / "2.1G" / "1,024" -> [double], or $null
  $t = $v.Replace(',', '').Trim().TrimEnd('%')
  if ($t -notmatch '^([+-]?\d*\.?\d+)\s*([A-Za-z]*)$') { return $null }
  $n = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
  switch -Regex ($Matches[2].ToLowerInvariant()) {
    '^(|b)$' { return $n }
    '^(k|kb|kib)$' { return $n * 1024 }
    '^(m|mb|mib)$' { return $n * 1048576 }
    '^(g|gb|gib)$' { return $n * 1073741824 }
    '^(t|tb|tib)$' { return $n * 1099511627776 }
  }
  return $null
}
function Is-NumCell([string]$s) { return ($s -match '^[0-9.,%+-]+$' -and $s -match '[0-9]') }
function Rule-Parse([string]$r) {
  foreach ($op in @('>=', '<=', '!=', '>', '<', '=', '~')) {
    $k = $r.IndexOf($op)
    if ($k -gt 0) { return [pscustomobject]@{ Col = $r.Substring(0, $k).Trim(); Op = $op; Val = $r.Substring($k + $op.Length).Trim() } }
  }
  return $null
}
function Rule-Test([string]$a, [string]$op, [string]$b) {
  if ($op -eq '~') { return $a.ToLowerInvariant().Contains($b.ToLowerInvariant()) }
  $na = To-Num $a; $nb = To-Num $b
  if ($null -ne $na -and $null -ne $nb) {
    switch ($op) { '>=' { return $na -ge $nb } '<=' { return $na -le $nb } '!=' { return $na -ne $nb } '>' { return $na -gt $nb } '<' { return $na -lt $nb } '=' { return $na -eq $nb } }
  }
  switch ($op) { '=' { return $a.ToLowerInvariant() -eq $b.ToLowerInvariant() } '!=' { return $a.ToLowerInvariant() -ne $b.ToLowerInvariant() } }
  return $false
}
function Bar-Of([double]$v, [double]$max, [int]$w) {
  if ($max -le 0) { $max = 1 }
  $f = [int][math]::Floor($v / $max * $w + 0.5); if ($f -lt 0) { $f = 0 }; if ($f -gt $w) { $f = $w }
  return ([string][char]0x2588 * $f) + ([string][char]0x2591 * ($w - $f))
}
function Split-Csv([string]$s) {
  $cells = New-Object Collections.Generic.List[string]
  if (-not $s.Contains('"')) { foreach ($x in $s.Split(',')) { $cells.Add($x) }; return ,$cells }
  $cell = New-Object Text.StringBuilder; $inq = $false
  for ($i = 0; $i -lt $s.Length; $i++) {
    $c = $s[$i]
    if ($inq) {
      if ($c -eq '"') { if ($i + 1 -lt $s.Length -and $s[$i + 1] -eq '"') { [void]$cell.Append('"'); $i++ } else { $inq = $false } }
      else { [void]$cell.Append($c) }
    } elseif ($c -eq '"') { $inq = $true }
    elseif ($c -eq ',') { $cells.Add($cell.ToString()); [void]$cell.Clear() }
    else { [void]$cell.Append($c) }
  }
  $cells.Add($cell.ToString())
  return ,$cells
}
function Table-Gaps($lines) {   # start of each column in aligned output, or $null
  $maxl = 0; foreach ($l in $lines) { if ($l.Length -gt $maxl) { $maxl = $l.Length } }
  $sp = New-Object bool[] $maxl
  for ($p = 0; $p -lt $maxl; $p++) { $sp[$p] = $true }
  foreach ($l in $lines) { for ($p = 0; $p -lt $l.Length; $p++) { if ($l[$p] -ne ' ') { $sp[$p] = $false } } }
  $starts = @()
  for ($p = 0; $p -lt $maxl; $p++) { if (-not $sp[$p] -and ($p -eq 0 -or $sp[$p - 1])) { $starts += $p } }
  if ($starts.Count -lt 2) { return $null }
  $keep = @($starts[0])
  for ($k = 1; $k -lt $starts.Count; $k++) {
    $s = $starts[$k]; $e = if ($k + 1 -lt $starts.Count) { $starts[$k + 1] } else { $maxl }
    $has = $false
    foreach ($b in ($lines | Select-Object -Skip 1)) { if ($b.Length -gt $s) { $piece = $b.Substring($s, [math]::Min($e, $b.Length) - $s); if ($piece.Trim()) { $has = $true; break } } }
    if ($has) { $keep += $s }
  }
  if ($keep.Count -lt 2) { return $null }
  return ,$keep
}
function Split-Cuts([string]$l, $cuts) {
  $cells = New-Object Collections.Generic.List[string]
  for ($k = 0; $k -lt $cuts.Count; $k++) {
    $s = $cuts[$k]
    if ($s -ge $l.Length) { $cells.Add(''); continue }
    if ($k + 1 -lt $cuts.Count) { $e = [math]::Min($cuts[$k + 1], $l.Length); $cells.Add($l.Substring($s, $e - $s).Trim()) } else { $cells.Add($l.Substring($s).Trim()) }
  }
  return ,$cells
}
function Json-ToTsv([string]$text) {
  try { $d = $text | ConvertFrom-Json -ErrorAction Stop } catch { Die "that JSON could not be read ($($_.Exception.Message))" }
  $isObj = { param($v) return ($v -is [Management.Automation.PSCustomObject]) -and -not ($v -is [string]) }
  if ((& $isObj $d) -and -not ($d -is [array])) {
    $found = $null
    foreach ($k in @('items', 'data', 'rows', 'results', 'projects')) { if ($d.PSObject.Properties[$k] -and $d.$k -is [array]) { $found = $d.$k; break } }
    if ($found) { $d = $found } else { $d = @($d) }
  }
  $d = @($d)
  $cell = { param($v) if ($null -eq $v) { '' } elseif ($v -is [string]) { $v } elseif ($v -is [bool]) { if ($v) { 'yes' } else { 'no' } } elseif ((& $isObj $v) -or $v -is [array]) { (ConvertTo-Json -InputObject $v -Compress -Depth 5) } else { [string]$v } }
  $clean = { param($v) ((& $cell $v) -replace "[`t`r`n]", ' ') }
  $out = New-Object Collections.Generic.List[string]
  if ($d.Count -gt 0 -and @($d | Where-Object { -not (& $isObj $_) }).Count -eq 0) {
    $keys = New-Object Collections.Generic.List[string]
    foreach ($r in $d) { foreach ($pp in $r.PSObject.Properties) { if (-not $keys.Contains($pp.Name)) { $keys.Add($pp.Name) } } }
    $out.Add(($keys | ForEach-Object { & $clean $_ }) -join $TAB)
    foreach ($r in $d) { $out.Add((@($keys | ForEach-Object { & $clean $r.$_ })) -join $TAB) }
  } else {
    foreach ($r in $d) { if ($r -is [array]) { $out.Add((@($r | ForEach-Object { & $clean $_ })) -join $TAB) } else { $out.Add((& $clean $r)) } }
  }
  return ,$out
}

function Show-Table {
  param([string]$Text = $null, [string[]]$Opts = @(), [switch]$AsString)
  $sep = ''; $header = $true; $sort = ''; $rev = $false; $cols = ''; $fmt = ''; $style = ''; $src = ''; $title = ''
  $bars = ''; $totals = $false; $save = ''; $copy = $false
  $rowsIn = @(); $warnR = @(); $goodR = @(); $whereR = @()
  for ($i = 0; $i -lt $Opts.Count; $i++) {
    $o = $Opts[$i]
    switch -Regex ($o) {
      '^(--sep|-s)$' { $i++; $sep = $Opts[$i]; continue }
      '^--csv$' { $sep = ','; continue }
      '^(--tsv|--tabs)$' { $sep = "`t"; continue }
      '^--no-header$' { $header = $false; continue }
      '^--sort$' { $i++; $sort = $Opts[$i]; continue }
      '^(--reverse|-r)$' { $rev = $true; continue }
      '^(--cols|--columns)$' { $i++; $cols = $Opts[$i]; continue }
      '^--title$' { $i++; $title = $Opts[$i]; continue }
      '^--ascii$' { $style = 'ascii'; continue }
      '^--plain$' { $style = 'plain'; continue }
      '^--out$' { $i++; $fmt = $Opts[$i]; continue }
      '^(--file|-f)$' { $i++; $src = $Opts[$i]; continue }
      '^--warn$' { $i++; $warnR += $Opts[$i]; continue }
      '^(--good|--ok)$' { $i++; $goodR += $Opts[$i]; continue }
      '^(--where|--filter)$' { $i++; $whereR += $Opts[$i]; continue }
      '^(--bars|--bar)$' { $i++; $bars = $Opts[$i]; continue }
      '^(--total|--totals)$' { $totals = $true; continue }
      '^--save$' { $i++; $save = $Opts[$i]; continue }
      '^--copy$' { $copy = $true; continue }
      '^(--json|-json)$' { $fmt = 'json'; continue }
      default { $rowsIn += $o }
    }
  }
  if ($script:Json) { $fmt = 'json' }
  if (-not $src -and $rowsIn.Count -eq 1 -and $null -eq $Text -and (Test-Path -LiteralPath $rowsIn[0] -PathType Leaf)) { $src = $rowsIn[0]; $rowsIn = @() }
  if ($src -and -not (Test-Path -LiteralPath $src)) { Die "no file $src" }
  $lines = New-Object Collections.Generic.List[string]
  if ($rowsIn.Count -gt 0) { foreach ($r in $rowsIn) { $lines.Add($r) } }
  elseif ($src) { foreach ($l in (Read-Lines $src)) { $lines.Add($l.TrimEnd("`r")) } }
  elseif ($null -ne $Text) { foreach ($l in ($Text -split "`n")) { $lines.Add($l.TrimEnd("`r")) } }
  while ($lines.Count -gt 0 -and -not $lines[0].Trim()) { $lines.RemoveAt(0) }
  while ($lines.Count -gt 0 -and -not $lines[$lines.Count - 1].Trim()) { $lines.RemoveAt($lines.Count - 1) }
  if ($lines.Count -eq 0) { if ($fmt -eq 'json') { if ($AsString) { return '[]' }; Out-Line '[]' }; if ($AsString) { return '' }; return }
  # cleaned-up text from programs: no colour codes
  for ($i = 0; $i -lt $lines.Count; $i++) { $lines[$i] = Strip-Ansi $lines[$i] }

  $first = $lines[0].Trim()
  if (-not $sep -and ($first.StartsWith('[') -or $first.StartsWith('{'))) { $lines = Json-ToTsv ($lines -join "`n"); $sep = "`t"; $first = $lines[0].Trim() }
  $md = $false
  if (-not $sep) {
    if ($first.Contains("`t")) { $sep = "`t" }
    elseif ($first.StartsWith('|') -and $first.EndsWith('|')) { $sep = '|'; $md = $true }
    elseif ($first.Contains('|')) { $sep = '|' }
    elseif ($first.Contains(',')) { $sep = ',' }
    elseif ($first.Contains('  ')) { $sep = '  ' }
    else { $sep = ' ' }
  } else {
    switch ($sep) { 'tab' { $sep = "`t" } '\t' { $sep = "`t" } 'space' { $sep = ' ' } 'comma' { $sep = ',' } }
  }
  if ($first.StartsWith('|') -and $first.EndsWith('|') -and $sep -eq '|') { $md = $true }
  $cuts = $null
  if (($sep -eq '  ' -or $sep -eq ' ') -and $lines.Count -ge 2) { $cuts = Table-Gaps $lines; if ($cuts) { $sep = 'cuts' } }

  $RowsR = New-Object Collections.Generic.List[object]; $ncol = 0
  foreach ($line in $lines) {
    $t = $line.Trim(); if (-not $t) { continue }
    $l = $line
    if ($md) { $l = $t.Trim('|'); if (-not ($l -replace '[ :|-]', '')) { continue } }
    if ($sep -eq ',') { $cells = Split-Csv $l }
    elseif ($sep -eq 'cuts') { $cells = Split-Cuts $l $cuts }
    elseif ($sep -eq ' ') { $cells = New-Object Collections.Generic.List[string]; foreach ($x in ($t -split '\s+')) { $cells.Add([string]$x) } }
    elseif ($sep -eq '  ') { $cells = New-Object Collections.Generic.List[string]; foreach ($x in ($t -split '\s{2,}')) { $cells.Add(([string]$x).Trim()) } }
    else { $cells = New-Object Collections.Generic.List[string]; foreach ($x in $l.Split([string[]]@($sep), [StringSplitOptions]::None)) { $cells.Add(([string]$x).Trim()) } }
    if ($cells.Count -gt $ncol) { $ncol = $cells.Count }
    $RowsR.Add(@($cells | ForEach-Object { ([string]$_) -replace "[`t$US]", ' ' }))
  }
  $n = $RowsR.Count
  if ($n -eq 0) { if ($AsString) { return '' }; return }
  $G = New-Object 'string[,]' ($n + 1), $ncol
  for ($r = 0; $r -lt $n; $r++) { for ($c = 0; $c -lt $ncol; $c++) { $G[$r, $c] = if ($c -lt @($RowsR[$r]).Count) { [string](@($RowsR[$r])[$c]) } else { '' } } }
  $H = New-Object 'string[]' $ncol
  for ($c = 0; $c -lt $ncol; $c++) { if ($header) { $H[$c] = $G[0, $c]; if (-not $H[$c]) { $H[$c] = "col$($c + 1)" } } else { $H[$c] = [string]($c + 1) } }
  $colOf = { param([string]$w) if ($w -match '^\d+$' -and [int]$w -ge 1 -and [int]$w -le $ncol) { return [int]$w - 1 }; for ($k = 0; $k -lt $ncol; $k++) { if ($H[$k].ToLowerInvariant() -eq $w.ToLowerInvariant()) { return $k } }; return -1 }
  $allCols = ($H -join ',')
  $order = New-Object Collections.Generic.List[int]
  for ($r = $(if ($header) { 1 } else { 0 }); $r -lt $n; $r++) { $order.Add($r) }

  foreach ($wr in $whereR) {
    $rp = Rule-Parse $wr; if (-not $rp) { Die "'$wr' isn't a rule. Write it like cpu>80, status=up or name~sky" }
    $tc = & $colOf $rp.Col; if ($tc -lt 0) { Die "no column called '$($rp.Col)'. The columns are: $allCols" }
    $keep = New-Object Collections.Generic.List[int]
    foreach ($r in $order) { if (Rule-Test $G[$r, $tc] $rp.Op $rp.Val) { $keep.Add([int]$r) } }
    $order = $keep
  }
  $CI = @()
  if ($cols) { foreach ($w in ($cols -split ',')) { $k = & $colOf $w.Trim(); if ($k -lt 0) { Die "no column called '$($w.Trim())'. The columns are: $allCols" }; $CI += $k } }
  else { for ($c = 0; $c -lt $ncol; $c++) { $CI += $c } }

  if ($sort -and $order.Count -gt 1) {
    $sc = & $colOf $sort; if ($sc -lt 0) { Die "no column called '$sort' to sort by. The columns are: $allCols" }
    $numeric = $true
    foreach ($r in $order) { $v = $G[$r, $sc]; if ($v -and $null -eq (To-Num $v)) { $numeric = $false } }
    $keyed = @($order | ForEach-Object { $v = $G[$_, $sc]; [pscustomobject]@{ R = $_; K = $(if ($numeric) { if ($v) { To-Num $v } else { [double]0 } } else { $v.ToLowerInvariant() }) } })
    # sort by the key, and by position for equal keys, so equal rows keep their order
    $sorted = @($keyed | Sort-Object -Property @{ Expression = 'K'; Descending = $rev }, @{ Expression = 'R'; Descending = $false })
    $order = New-Object Collections.Generic.List[int]
    foreach ($x in $sorted) { $order.Add([int]$x.R) }
  } elseif ($rev) { $order.Reverse() }

  $totalRow = -1
  if ($totals -and $order.Count -gt 0) {
    $totalRow = $n; $labelSet = $false
    for ($c = 0; $c -lt $ncol; $c++) {
      $isnum = $true; $pct = $false; $sum = 0.0; $cnt = 0
      foreach ($r in $order) { $v = $G[$r, $c]; if (-not $v) { continue }; if (-not (Is-NumCell $v)) { $isnum = $false; break }; if ($v.EndsWith('%')) { $pct = $true }; $sum += [double]::Parse(($v -replace '[,%]', ''), [Globalization.CultureInfo]::InvariantCulture); $cnt++ }
      if ($isnum -and $cnt -gt 0) { $val = if ($pct) { $sum / $cnt } else { $sum }; $G[$n, $c] = $(if ($val -eq [math]::Floor($val)) { [string][int64]$val } else { $val.ToString('0.00', [Globalization.CultureInfo]::InvariantCulture) }) + $(if ($pct) { '%' } else { '' }) }
      elseif (-not $labelSet) { $G[$n, $c] = 'total'; $labelSet = $true } else { $G[$n, $c] = '' }
    }
    $order.Add($n)
  }

  $render = {
    param([string]$f, [bool]$color)
    $sb = New-Object Text.StringBuilder
    $emit = { param([string]$l) [void]$sb.Append($l).Append("`n") }
    if ($f -eq 'json') {
      $rowsOut = @(); foreach ($r in $order) { $o = [ordered]@{}; foreach ($c in $CI) { $o[$H[$c]] = $G[$r, $c] }; $rowsOut += $o }
      if ($rowsOut.Count -eq 0) { & $emit '[]' } else { & $emit (ConvertTo-Json -InputObject @($rowsOut) -Compress -Depth 3) }
      return $sb.ToString()
    }
    if ($f -in 'csv', 'tsv', 'md') {
      $row = {
        param($vals)
        switch ($f) {
          'csv' { return ((@($vals | ForEach-Object { $v = [string]$_; if ($v -match '[,"\s]') { '"' + $v.Replace('"', '""') + '"' } else { $v } })) -join ',') }
          'tsv' { return (@($vals) -join "`t") }
          'md' { return '| ' + ((@($vals | ForEach-Object { ([string]$_).Replace('|', '\|') })) -join ' | ') + ' |' }
        }
      }
      if ($header -or $f -eq 'md') { & $emit (& $row @($CI | ForEach-Object { $H[$_] })) }
      if ($f -eq 'md') { & $emit ('|' + ('---|' * $CI.Count)) }
      foreach ($r in $order) { & $emit (& $row @($CI | ForEach-Object { $G[$r, $_] })) }
      return $sb.ToString()
    }
    if ($f -and $f -ne 'table') { Die '--out can be csv, tsv, md or json' }
    $xb = ''; $xr = ''; $xred = ''; $xgrn = ''; $xcyn = ''
    if ($color) { $xb = $CB; $xr = $CR; $xred = $CRed; $xgrn = $CGrn; $xcyn = $CCyn }
    $Wd = @(); $NUM = @(); $BARC = @(); $BMAX = @()
    for ($k = 0; $k -lt $CI.Count; $k++) {
      $c = $CI[$k]; $w = Str-Width $H[$c]; $isn = $true; $any = $false
      foreach ($r in $order) { $v = $G[$r, $c]; $x = Str-Width $v; if ($x -gt $w) { $w = $x }; if ($v) { $any = $true; if (-not (Is-NumCell $v)) { $isn = $false } } }
      $Wd += $w; $NUM += ($isn -and $any); $BARC += $false; $BMAX += 0.0
    }
    if ($bars) {
      foreach ($bw in ($bars -split ',')) {
        $tc = & $colOf $bw.Trim(); if ($tc -lt 0) { Die "no column called '$($bw.Trim())' for --bars" }
        for ($k = 0; $k -lt $CI.Count; $k++) {
          if ($CI[$k] -ne $tc) { continue }
          $BARC[$k] = $true; $mx = 0.0; $pc = $false
          foreach ($r in $order) { if ($r -eq $totalRow) { continue }; $v = $G[$r, $tc]; if ($v.EndsWith('%')) { $pc = $true }; $nv = To-Num $v; if ($null -ne $nv -and $nv -gt $mx) { $mx = $nv } }
          $BMAX[$k] = if ($pc) { 100.0 } else { $mx }
          $Wd[$k] = $Wd[$k] + 11
        }
      }
    }
    $rules = @()
    foreach ($rl in $warnR) { foreach ($rr in ($rl -split ',')) { $rp = Rule-Parse $rr; if (-not $rp) { Die "'$rr' isn't a rule, like cpu>80" }; $tc = & $colOf $rp.Col; if ($tc -lt 0) { Die "no column called '$($rp.Col)' for --warn" }; $rules += [pscustomobject]@{ C = $tc; Op = $rp.Op; V = $rp.Val; K = 'warn' } } }
    foreach ($rl in $goodR) { foreach ($rr in ($rl -split ',')) { $rp = Rule-Parse $rr; if (-not $rp) { Die "'$rr' isn't a rule, like status=up" }; $tc = & $colOf $rp.Col; if ($tc -lt 0) { Die "no column called '$($rp.Col)' for --good" }; $rules += [pscustomobject]@{ C = $tc; Op = $rp.Op; V = $rp.Val; K = 'good' } } }
    $cols_now = 0
    if ($color) { try { $cols_now = [Console]::WindowWidth } catch { $cols_now = 0 } }
    if (-not $cols_now -and $env:COLUMNS -match '^\d+$') { $cols_now = [int]$env:COLUMNS }
    if ($cols_now -gt 20) {
      while ($true) {
        $total = 1; $widest = 0; $maxw = 0
        for ($k = 0; $k -lt $Wd.Count; $k++) { $total += $Wd[$k] + 3; if ($Wd[$k] -gt $maxw) { $maxw = $Wd[$k]; $widest = $k } }
        if ($total -le $cols_now -or $maxw -le 4) { break }
        $Wd[$widest]--
      }
    }
    $st = $style
    if (-not $st) { $st = 'box' }
    if ($st -eq 'box') { $tl = [string][char]0x250C; $tm = [string][char]0x252C; $tr = [string][char]0x2510; $ml = [string][char]0x251C; $mm = [string][char]0x253C; $mr = [string][char]0x2524; $bl = [string][char]0x2514; $bm = [string][char]0x2534; $br = [string][char]0x2518; $hz = [string][char]0x2500; $vt = [string][char]0x2502 }
    else { $tl = '+'; $tm = '+'; $tr = '+'; $ml = '+'; $mm = '+'; $mr = '+'; $bl = '+'; $bm = '+'; $br = '+'; $hz = '-'; $vt = '|' }
    $rule = { param($a, $m, $z) $o = $a; for ($k = 0; $k -lt $Wd.Count; $k++) { $o += ($hz * ($Wd[$k] + 2)); if ($k -lt $Wd.Count - 1) { $o += $m } }; & $emit ($o + $z) }
    $cells = {
      param([bool]$bold, [int]$row, $vals)
      $o = if ($st -eq 'plain') { '' } else { $vt }
      for ($k = 0; $k -lt $vals.Count; $k++) {
        $raw = [string]$vals[$k]; $cw = $Wd[$k]; if ($BARC[$k]) { $cw -= 11 }
        $v = Clip $raw $cw; $pad = ' ' * [math]::Max(0, $cw - (Str-Width $v))
        $paint = ''
        if (-not $bold -and $rules.Count -gt 0 -and $row -ne $totalRow) {
          foreach ($q in $rules) { if ($q.C -eq $CI[$k] -and (Rule-Test $raw $q.Op $q.V)) { if ($q.K -eq 'warn') { $paint = $xred } elseif (-not $paint) { $paint = $xgrn } } }
        }
        if ($bold) { $v = "$xb$v$xr" } elseif ($paint) { $v = "$paint$v$xr" }
        if ($NUM[$k] -and -not $bold) { $v = $pad + $v } else { $v = $v + $pad }
        if ($BARC[$k]) {
          $nv = To-Num $raw
          if ($bold -or $row -eq $totalRow -or $null -eq $nv) { $v += ' ' * 11 } else { $v += ' ' + $(if ($paint) { $paint } else { $xcyn }) + (Bar-Of $nv $BMAX[$k] 10) + $xr }
        }
        if ($st -eq 'plain') { $o += "$v  " } else { $o += " $v $vt" }
      }
      if ($st -eq 'plain') { $o = $o.TrimEnd() }
      & $emit $o
    }
    if ($title) { & $emit "$xb$title$xr" }
    if ($st -ne 'plain') { & $rule $tl $tm $tr }
    if ($header) { & $cells $true -1 @($CI | ForEach-Object { $H[$_] }); if ($st -ne 'plain') { & $rule $ml $mm $mr } }
    foreach ($r in $order) {
      $vals = @($CI | ForEach-Object { $G[$r, $_] })
      if ($r -eq $totalRow) { if ($st -ne 'plain') { & $rule $ml $mm $mr }; & $cells $true $r $vals } else { & $cells $false $r $vals }
    }
    if ($st -ne 'plain') { & $rule $bl $bm $br }
    return $sb.ToString()
  }

  if ($save) {
    $sf = 'table'
    switch -Regex ($save.ToLowerInvariant()) { '\.csv$' { $sf = 'csv' } '\.tsv$' { $sf = 'tsv' } '\.md$' { $sf = 'md' } '\.json$' { $sf = 'json' } }
    [IO.File]::WriteAllText($save, (& $render $sf $false), (New-Object Text.UTF8Encoding $false))
    Note "saved the table to $save"
  }
  if ($copy) {
    $t = & $render $fmt $false
    try { if (Get-Command Set-Clipboard -ErrorAction SilentlyContinue) { Set-Clipboard -Value $t } elseif (Get-Command clip.exe -ErrorAction SilentlyContinue) { $t | clip.exe } else { throw 'none' }; Note 'copied the table' } catch { Warn 'no clipboard found' }
  }
  $out = & $render $fmt ($UseColor -and -not $AsString)
  if ($AsString) { return $out }
  [Console]::Out.Write($out)
}

function ColorLog-Text([string]$text) {
  foreach ($l in (($text -replace "`r`n", "`n").TrimEnd("`n") -split "`n")) {
    if ($l -eq '' ) { Out-Line ''; continue }
    if (-not $UseColor) { Out-Line $l; continue }
    $x = $l.ToLowerInvariant()
    if ($x -match '(error|fatal|fail|exception|panic|critical|denied|traceback|refused)') { Out-Line "$CRed$l$CR" }
    elseif ($x -match '(warn|deprecated|timeout|timed out|retry)') { Out-Line "$CYel$l$CR" }
    elseif ($x -match '(success|succeeded|started|ready|listening|done|passed|connected| ok)') { Out-Line "$CGrn$l$CR" }
    elseif ($x -match '(debug|trace)') { Out-Line "$CDim$l$CR" }
    else { Out-Line $l }
  }
}

# ---------------------------------------------------------------- the menu
$script:TuiOn = $false
function Tui-Start { if (-not $script:TuiOn) { Load-Runner; [QcRunner]::EnableColors(); [Console]::Write("$ESC[?1049h$ESC[?25l"); $script:TuiOn = $true } }
function Tui-End { if ($script:TuiOn) { [Console]::Write("$ESC[?25h$ESC[?1049l"); $script:TuiOn = $false } }
function Term-Size { $w = 80; $h = 24; try { $w = [Console]::WindowWidth; $h = [Console]::WindowHeight } catch { }; if ($w -lt 20) { $w = 80 }; if ($h -lt 6) { $h = 24 }; return @($w, $h) }

# Show-Menu -> a number (1-based), a key from -Keys, 'key:x' for a command's own key, 'q' or 'b'
function Show-Menu {
  param([string]$Title, [string]$Sub = '', [string[]]$Items = @(), [string[]]$Sect = @(), [string[]]$Desc = @(), [string[]]$Preview = @(),
        [string[]]$Mark = @(), [string[]]$MarkColor = @(), [string]$Keys = 'q=quit', [int]$Start = 0, [string]$ExtraKeys = '')
  $n = $Items.Count; $sel = [math]::Min([math]::Max($Start, 0), [math]::Max($n - 1, 0)); $buf = ''; $msg = ''; $filter = ''; $fmode = $false; $off = 0
  $lc = @(for ($i = 0; $i -lt $n; $i++) { ("$($Items[$i]) $(if ($i -lt $Sect.Count) { $Sect[$i] })").ToLowerInvariant() })
  $keyMap = @{}
  foreach ($kv in ($Keys -split ' ')) { if ($kv -match '^(.)=(.+)$') { $keyMap[$Matches[1]] = $Matches[2] } }
  Tui-Start
  while ($true) {
    $vis = @(for ($i = 0; $i -lt $n; $i++) { if (-not $filter -or $lc[$i].Contains($filter.ToLowerInvariant())) { $i } })
    $nv = $vis.Count; $pos = [array]::IndexOf($vis, $sel)
    if ($pos -lt 0 -and $nv -gt 0) { $pos = 0; $sel = $vis[0] }
    $script:MenuSel = $sel
    # ---- draw
    $sz = Term-Size; $cols = $sz[0]; $rows = $sz[1]
    $w = $cols - 9; if ($w -lt 10) { $w = 10 }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("$ESC[H$ESC[2J")
    $line = { param($t) [void]$sb.Append($t).Append("$ESC[K`n") }
    & $line " $CB$CCyn qc $CR $CB$(Clip $Title ($cols - 6))$CR"
    if ($Sub) { & $line " $CDim$(Clip $Sub ($cols - 2))$CR" }
    & $line ''
    $head = if ($Sub) { 3 } else { 2 }
    $showPv = ($Preview.Count -gt 0)
    $foot = 2 + $(if ($showPv) { 2 } else { 0 }) + $(if ($filter -or $fmode) { 1 } else { 0 })
    $avail = $rows - $head - $foot - 1; if ($avail -lt 3) { $avail = 3; $showPv = $false }
    # lines: section headings take a line too
    $entries = New-Object Collections.Generic.List[object]; $prev = ''
    foreach ($idx in $vis) {
      $s = if ($idx -lt $Sect.Count) { $Sect[$idx] } else { '' }
      if ($s -and $s -ne $prev -and -not $filter) { $entries.Add([pscustomobject]@{ Kind = 's'; Text = $s; Idx = -1 }) }
      $prev = $s
      $entries.Add([pscustomobject]@{ Kind = 'i'; Text = ''; Idx = $idx })
    }
    $selRow = 0; for ($k = 0; $k -lt $entries.Count; $k++) { if ($entries[$k].Idx -eq $sel) { $selRow = $k } }
    if ($selRow -lt $off) { $off = $selRow }
    if ($selRow -ge $off + $avail) { $off = $selRow - $avail + 1 }
    if ($off -gt 0 -and $entries[$off].Kind -eq 'i' -and $off -ge 1 -and $entries[$off - 1].Kind -eq 's' -and $selRow - $off + 1 -lt $avail) { $off-- }
    $script:MenuPage = [math]::Max(1, $avail - 1)
    $numw = ([string]$n).Length
    for ($k = $off; $k -lt [math]::Min($entries.Count, $off + $avail); $k++) {
      $e = $entries[$k]
      if ($e.Kind -eq 's') { & $line "  $CCyn-- $(Clip $e.Text ($cols - 8))$CR"; continue }
      $idx = $e.Idx
      $mk = if ($idx -lt $Mark.Count -and $Mark[$idx]) { $Mark[$idx] } else { ' ' }
      $mc = if ($idx -lt $MarkColor.Count) { $MarkColor[$idx] } else { '' }
      $num = ([string]($idx + 1)).PadLeft($numw)
      $lab = Clip $Items[$idx] $w
      $d = if ($idx -lt $Desc.Count -and $Desc[$idx]) { $Desc[$idx] } else { '' }
      $room = $w - (Str-Width $lab) - 3
      $dtxt = if ($d -and $room -gt 8) { "  $CDim$(Clip $d $room)$CR" } else { '' }
      if ($idx -eq $sel) { & $line " $mc$mk$CR $CRev $num  $(Pad $lab ([math]::Max((Str-Width $lab), 1))) $CR$dtxt" }
      else { & $line " $mc$mk$CR  $CDim$num$CR  $lab$dtxt" }
    }
    if ($entries.Count -eq 0) { & $line "  $($CDim)(nothing matches)$CR" }
    if ($entries.Count -gt $avail) { & $line "  $CDim$($off + 1)-$([math]::Min($entries.Count, $off + $avail)) of $($entries.Count)  (PgUp/PgDn)$CR" } else { & $line '' }
    if ($showPv) {
      $pv = if ($sel -lt $Preview.Count) { $Preview[$sel] } else { '' }
      $first = ($pv -split "`n")[0]; $more = if (($pv -split "`n").Count -gt 1) { " $CDim(+$((($pv -split "`n").Count) - 1) lines)$CR" } else { '' }
      if ($pv) { & $line " $CDim`$ $(Clip $first ($cols - 14))$CR$more" } else { & $line '' }
      & $line ''
    }
    if ($fmode -or $filter) { & $line " $CYel/$filter$CR$(if ($fmode) { '_' })  $($CDim)type to search, Enter runs, Esc clears$CR" }
    $hint = ' type a number'
    foreach ($kk in $keyMap.Keys) { }
    $hint += ' - Up/Down Enter - / search'
    foreach ($kv in ($Keys -split ' ')) { if ($kv -match '^(.)=(.+)$') { $hint += " - $($Matches[1]) $($Matches[2])" } }
    if ($buf) { $hint = " $CYel> $buf$CR (Enter to run)" + $hint }
    if ($msg) { $hint = " $CYel$msg$CR " + $hint; $msg = '' }
    [void]$sb.Append("$CDim$(Clip $hint ($cols - 1))$CR$ESC[K$ESC[J")
    [Console]::Write($sb.ToString())
    # ---- read a key
    $k = [Console]::ReadKey($true)
    $ch = [string]$k.KeyChar
    if ($fmode) {
      switch ($k.Key) {
        'Enter' { if ($nv -gt 0) { return [string]($sel + 1) }; $fmode = $false; continue }
        'Backspace' { if ($filter.Length) { $filter = $filter.Substring(0, $filter.Length - 1) }; if (-not $filter) { $fmode = $false }; continue }
        'Escape' { $filter = ''; $fmode = $false; continue }
        'UpArrow' { if ($pos -gt 0) { $sel = $vis[$pos - 1] }; continue }
        'DownArrow' { if ($pos -ge 0 -and $pos + 1 -lt $nv) { $sel = $vis[$pos + 1] }; continue }
      }
      if ($ch -and [int][char]$ch -ge 32) { $filter += $ch }
      continue
    }
    switch ($k.Key) {
      'Enter' { if ($buf) { return $buf }; if ($nv -gt 0) { return [string]($sel + 1) }; continue }
      'Backspace' { if ($buf) { $buf = $buf.Substring(0, $buf.Length - 1) } elseif ($filter) { $filter = '' } else { return 'b' }; continue }
      'UpArrow' { $buf = ''; if ($nv -gt 0) { $sel = $vis[($pos - 1 + $nv) % $nv] }; continue }
      'DownArrow' { $buf = ''; if ($nv -gt 0) { $sel = $vis[($pos + 1) % $nv] }; continue }
      'PageUp' { $buf = ''; $x = [math]::Max(0, $pos - $script:MenuPage); if ($nv -gt 0) { $sel = $vis[$x] }; continue }
      'PageDown' { $buf = ''; $x = [math]::Min($nv - 1, $pos + $script:MenuPage); if ($x -ge 0) { $sel = $vis[$x] }; continue }
      'Home' { if ($nv -gt 0) { $sel = $vis[0] }; continue }
      'End' { if ($nv -gt 0) { $sel = $vis[$nv - 1] }; continue }
      'Escape' { if ($filter) { $filter = '' } else { return 'b' }; continue }
      'LeftArrow' { if ($filter) { $filter = '' } else { return 'b' }; continue }
      'RightArrow' { if ($nv -gt 0) { return [string]($sel + 1) }; continue }
    }
    if ($ch -match '^[0-9]$') {
      if (-not $buf -and $ch -eq '0') { return 'b' }
      $buf += $ch; $num = [int]$buf
      if ($num -lt 1 -or $num -gt $n) { $msg = "There is no $buf."; $buf = ''; continue }
      $sel = $num - 1
      if ($num * 10 -gt $n) { return $buf }   # run now unless a longer number could still follow
      continue
    }
    if ($ch -eq '/') { $fmode = $true; $buf = ''; continue }
    if ($ch -eq 'k') { $buf = ''; if ($nv -gt 0) { $sel = $vis[($pos - 1 + $nv) % $nv] }; continue }
    if ($ch -eq 'j') { $buf = ''; if ($nv -gt 0) { $sel = $vis[($pos + 1) % $nv] }; continue }
    if ($ch -ceq 'q' -or $ch -ceq 'Q') { return 'q' }
    if ($ch -eq 'b') { if ($filter) { $filter = '' } else { return 'b' }; continue }
    if ($ch -and $keyMap.ContainsKey($ch)) { return $ch }
    if ($ch -match '^[a-zA-Z]$' -and $ExtraKeys.Contains($ch.ToLowerInvariant())) { return "key:$($ch.ToLowerInvariant())" }
  }
}

function Prompt-Line([string]$q) { Tui-End; return (Read-Host $q) }

function After-Run($p, [int]$rc) {   # after a command from the menu
  $stay = ($env:QC_STAY -eq '1') -or ($p -and $p.Stay -match '^(1|yes|true|on)$')
  if (-not $stay) { exit $rc }
  $ans = Read-Host "`nPress Enter for the menu, or q to quit"
  if ($ans -eq 'q') { exit $rc }
}

function Start-Interactive([string]$want) {
  $projects = Get-Projects
  if ($projects.Count -eq 0 -and -not $want) { Welcome-FirstRun; exit 0 }
  $pi = -1
  if ($want) { $pi = Find-ProjectIndex $projects $want } elseif ($projects.Count -eq 1) { $pi = 0 }
  $status = $null; $lastPi = 0; $cmdStart = 0
  Update-CheckBg
  while ($true) {
    if ($pi -lt 0) {
      $projects = Get-Projects
      if ($null -eq $status) { $status = Refresh-Status $projects $false }
      $sub = Update-Notice; if (-not $sub) { $sub = 'Pick a project' }
      $marks = @(); $mcol = @()
      for ($i = 0; $i -lt $projects.Count; $i++) {
        $st = $status[$i]
        if ($st -eq 'up') { $marks += [string][char]0x25CF; $mcol += $CGrn } elseif ($st -eq 'down') { $marks += [string][char]0x25CF; $mcol += $CRed } else { $marks += ' '; $mcol += '' }
      }
      $r = Show-Menu -Title 'Projects' -Sub $sub -Items @($projects | ForEach-Object { $_.Title }) -Mark $marks -MarkColor $mcol -Keys 'r=recent n=new s=status q=quit' -Start $lastPi
      switch ($r) {
        'q' { Tui-End; exit 0 }
        'b' { Tui-End; exit 0 }
        'n' { New-ProjectPrompt; continue }
        's' { $status = $null; continue }
        'r' { Recent-Menu; continue }
      }
      if ($r -notmatch '^\d+$') { continue }
      $pi = [int]$r - 1
    }
    $lastPi = $pi
    $e = $projects[$pi]
    if (-not $e.Trusted) { Tui-End; if (-not (Ensure-Trusted $e.File)) { [void](Read-Host 'Press Enter to go back'); $pi = -1; continue }; $e.Trusted = $true }
    $p = Read-Project $e.File; $p.Slug = $e.Slug; if (-not $p.Title) { $p.Title = $p.Slug }
    $sub = if ($p.Desc) { $p.Desc } elseif ($p.Host) { "on $($p.HostName)$(if ($p.Dir) { ", in $($p.Dir)" })" } elseif ($p.DirX) { $p.DirX } else { 'runs in the current folder' }
    if ($p.Cmds.Count -eq 0) { Tui-End; Out-Line "'$($p.Slug)' has no commands yet. Add one with: qc add $($p.Slug) `"Label`" `"command`"  (or run it, then: qc save)"; exit 0 }
    $items = @(); $prev = @(); $marks = @(); $mcol = @(); $extraKeys = ''
    $favs = @(Favorites)
    foreach ($c in $p.Cmds) {
      $lab = $c.Label
      if ($c.Key -and -not $MenuKeys.Contains($c.Key)) { $extraKeys += $c.Key; $lab = "$lab  [$($c.Key)]" }
      if ($c.Ask) { $lab += '  (asks first)' }
      $items += $lab
      $prev += $(if (-not $c.Body) { "then: $($c.Then)" } elseif ($c.Rcon) { "rcon> $(($c.Body -split "`n")[0])" } else { $c.Body })
      if ($favs -contains ($p.File + $TAB + $c.Label)) { $marks += [string][char]0x2605; $mcol += $CYel } elseif ($c.Bg) { $marks += '&'; $mcol += $CDim } else { $marks += ' '; $mcol += '' }
    }
    $tk = if ($script:OptTable) { 't=table:on' } else { 't=table' }
    $r = Show-Menu -Title $p.Title -Sub $sub -Items $items -Sect @($p.Cmds | ForEach-Object { $_.Sect }) -Desc @($p.Cmds | ForEach-Object { $_.Desc }) -Preview $prev -Mark $marks -MarkColor $mcol -Keys "b=back a=add *=favorite $tk e=edit q=quit" -Start $cmdStart -ExtraKeys $extraKeys
    $cmdStart = 0
    switch -Regex ($r) {
      '^q$' { Tui-End; exit 0 }
      '^b$' { if ($projects.Count -gt 1 -or $want) { $pi = -1; $want = '' } else { Tui-End; exit 0 }; continue }
      '^a$' { Add-CommandPrompt $p; continue }
      '^e$' { Tui-End; Edit-File $p.File; continue }
      '^\*$' { [void](Toggle-Fav $p.File $p.Cmds[$script:MenuSel].Label); $cmdStart = $script:MenuSel; continue }
      '^t$' { $script:OptTable = -not $script:OptTable; $cmdStart = $script:MenuSel; continue }
      '^key:(.)$' {
        $want2 = $Matches[1]; $ix = -1
        for ($j = 0; $j -lt $p.Cmds.Count; $j++) { if ($p.Cmds[$j].Key -eq $want2) { $ix = $j; break } }
        if ($ix -ge 0) { Tui-End; $rc = Run-Command $p $ix ([ordered]@{}) @(); After-Run $p $rc; $cmdStart = $ix }
        continue
      }
      '^\d+$' { $ix = [int]$r - 1; Tui-End; $rc = Run-Command $p $ix ([ordered]@{}) @(); After-Run $p $rc; $cmdStart = $ix; continue }
    }
  }
}

function Welcome-FirstRun {
  Out-Line "$($CB)Welcome to qc.$CR You have no projects yet. How do you want to start?"
  Out-Line ''
  Out-Line '  l  find commands you type often, and save the ones you pick (qc learn)'
  Out-Line "  n  make an empty project for this folder ($((Get-Location).Path))"
  Out-Line '  t  start from a template (Minecraft, Docker, Windows services, Node...)'
  Out-Line '  q  not now'
  [Console]::Write("`nPress a letter: ")
  $k = [string][Console]::ReadKey($true).KeyChar; Out-Line ''
  switch ($k.ToLowerInvariant()) {
    'l' { Cmd-Learn @() }
    'n' { $here = Split-Path -Leaf (Get-Location).Path; $s = Slugify $here; if (-not $s) { $s = 'myproject' }
          $a = Read-Host "Short name for it [$s]"; if (-not $a) { $a = $s }
          New-QcProject $a $here (Get-Location).Path; Out-Line 'Now run a command you use here, then type: qc save' }
    't' { Cmd-Templates }
    default { Out-Line "Later, then. Projects live in $QcProjects, and qc save keeps the command you just ran." }
  }
}

function Recent-List {   # favorites first, then what ran lately
  $out = New-Object Collections.Generic.List[object]
  foreach ($l in (Favorites)) {
    $x = $l.Split("`t"); if ($x.Count -lt 2 -or -not (Test-Path -LiteralPath $x[0])) { continue }
    $t = [IO.Path]::GetFileNameWithoutExtension($x[0]); if (-not $t) { $t = '.' }
    $out.Add([pscustomobject]@{ File = $x[0]; Label = $x[1]; Fav = $true; Title = "$t > $($x[1])" })
  }
  $h = History-Entries
  for ($k = $h.Count - 1; $k -ge 0 -and $k -ge $h.Count - 300; $k--) {
    $e = $h[$k]
    if (-not $e.File -or -not (Test-Path -LiteralPath $e.File)) { continue }
    if (@($out | Where-Object { $_.File -eq $e.File -and $_.Label -eq $e.Label }).Count) { continue }
    $out.Add([pscustomobject]@{ File = $e.File; Label = $e.Label; Fav = $false; Title = "$($e.Slug) > $($e.Label)" })
    if ($out.Count -ge 20) { break }
  }
  return ,$out
}
function Recent-Menu {
  $list = Recent-List
  if ($list.Count -eq 0) { return }
  $r = Show-Menu -Title 'Favorites and recent' -Sub 'favorites (mark one with * inside a project), then what ran lately' -Items @($list | ForEach-Object { $_.Title }) `
    -Sect @($list | ForEach-Object { if ($_.Fav) { 'Favorites' } else { 'Recent' } }) -Mark @($list | ForEach-Object { if ($_.Fav) { [string][char]0x2605 } else { ' ' } }) -MarkColor @($list | ForEach-Object { if ($_.Fav) { $CYel } else { '' } }) -Keys 'b=back q=quit'
  if ($r -eq 'q') { Tui-End; exit 0 }
  if ($r -notmatch '^\d+$') { return }
  $e = $list[[int]$r - 1]
  Tui-End
  $p = Open-ProjectFile $e.File
  $rc = Run-Label $p $e.Label ([ordered]@{})
  After-Run $p $rc
}
function Run-Label($p, [string]$label, $vals) {
  for ($i = 0; $i -lt $p.Cmds.Count; $i++) { if ($p.Cmds[$i].Label -eq $label) { return (Run-Command $p $i $vals @()) } }
  Die "`"$label`" is no longer in $($p.Title)"
}
function New-ProjectPrompt {
  Tui-End
  Out-Line "$($CB)New project$CR (leave the name empty to cancel)"
  $slug = Read-Host 'Short name (letters, digits, - or _)'
  if (-not $slug) { return }
  $title = Read-Host 'Title shown in the menu'
  $dir = Read-Host 'Folder the commands run in (empty = wherever you are)'
  try { New-QcProject $slug $title $dir } catch { [void](Read-Host 'Press Enter to go on') }
}
function Add-CommandPrompt($p) {
  Tui-End
  Out-Line "$($CB)Add a command to $($p.Title)$CR (leave empty to cancel)"
  $label = Read-Host 'Label shown in the menu'
  if (-not $label) { return }
  $cmd = Read-Host 'Command to run'
  if (-not $cmd) { return }
  & $QcSelf add $p.Slug $label $cmd
  if ($LASTEXITCODE) { [void](Read-Host 'Press Enter to go on') }
}
function Edit-File([string]$f) {
  $ed = if ($env:VISUAL) { $env:VISUAL } elseif ($env:EDITOR) { $env:EDITOR } else { '' }
  if ($ed) { & $ed $f; return }
  if ($IsWin) {
    $code = Get-Command code -ErrorAction SilentlyContinue
    if ($code) { & $code.Source --wait $f; return }
    Start-Process -FilePath notepad.exe -ArgumentList "`"$f`"" -Wait
    return
  }
  if (Get-Command nano -ErrorAction SilentlyContinue) { & nano $f } else { & vi $f }
}

# ---------------------------------------------------------------- list, show, new, add, rm
function Json-Project($p, $extra) {
  $o = [ordered]@{}
  if ($extra) { foreach ($k in $extra.Keys) { $o[$k] = $extra[$k] } }
  $o.name = $p.Slug; $o.title = $p.Title; $o.dir = $(if ($p.DirX) { $p.DirX } else { $p.Dir }); $o.host = $p.Host; $o.description = $p.Desc; $o.file = $p.File; $o.hosts = $p.Hosts
  $o.notes = @(Notes-Of $p.File | ForEach-Object { [ordered]@{ text = $_.Text; by = $_.By; date = $_.Date } })
  $o.commands = @(for ($i = 0; $i -lt $p.Cmds.Count; $i++) {
    $c = $p.Cmds[$i]
    [ordered]@{ number = $i + 1; label = $c.Label; command = $c.Body; description = $c.Desc; section = $c.Sect; asks_first = [bool]$c.Ask; background = [bool]$c.Bg; rcon = [bool]$c.Rcon; table = ($null -ne $c.Table); key = $c.Key; then = $c.Then
      values = @(@(Placeholders $c.Body) | ForEach-Object { [ordered]@{ name = $_.Name; default = $_.Default } }) }
  })
  return $o
}
function To-Json($o) { return (ConvertTo-Json -InputObject $o -Depth 8 -Compress) }

function Cmd-List([string]$which) {
  $projects = Get-Projects
  if ($which) {
    $p = Open-Project $which
    if ($Json) { Out-Line (To-Json (Json-Project $p $null)); return }
    Out-Line "$CB$($p.Title)$CR  ($($p.Slug))"
    if ($p.Desc) { Out-Line "  $($p.Desc)" }
    if ($p.Host) { Out-Line "  $($CDim)host:   $($p.Host)$CR" }
    Out-Line "  $($CDim)folder: $(if ($p.DirX) { $p.DirX } elseif ($p.Dir) { $p.Dir } else { '(wherever qc is run)' })$CR"
    Out-Line "  $($CDim)file:   $($p.File)$CR"
    $notes = @(Notes-Of $p.File)
    if ($notes.Count) { Out-Line "  $($CDim)notes:$CR"; foreach ($x in $notes) { Out-Line "    - $($x.Text) ($($x.By), $($x.Date))" } }
    if ($p.Cmds.Count -eq 0) { Out-Line '  (no commands yet)' }
    $sect = ''
    for ($i = 0; $i -lt $p.Cmds.Count; $i++) {
      $c = $p.Cmds[$i]
      if ($c.Sect -and $c.Sect -ne $sect) { Out-Line "  $CCyn-- $($c.Sect)$CR" }
      $sect = $c.Sect
      $x = ('{0,4}  {1}' -f ($i + 1), $c.Label)
      if ($c.Ask) { $x += "  $($CYel)(asks first)$CR" }
      if ($c.Bg) { $x += "  $($CDim)(background)$CR" }
      if ($null -ne $c.Table) { $x += "  $($CDim)(shows a table)$CR" }
      if ($c.Key) { $x += "  $CDim[key $($c.Key)]$CR" }
      if ($c.Then) { $x += "  $($CDim)(then: $($c.Then))$CR" }
      Out-Line $x
      if ($c.Desc) { Out-Line "        $CCyn$($c.Desc)$CR" }
      $pre = if ($c.Rcon) { 'rcon> ' } else { '$ ' }
      foreach ($l in ($c.Body -split "`n")) { if ($c.Body) { Out-Line "        $CDim$pre$l$CR" } }
    }
    return
  }
  if ($Json) {
    $all = @(for ($i = 0; $i -lt $projects.Count; $i++) {
      $e = $projects[$i]
      if ($e.Trusted) { $p = Read-Project $e.File; $p.Slug = $e.Slug; if (-not $p.Title) { $p.Title = $p.Slug }; Json-Project $p ([ordered]@{ number = $i + 1; trusted = $true }) }
      else { [ordered]@{ number = $i + 1; trusted = $false; name = $e.Slug; file = $e.File; commands = @() } }
    })
    Out-Line (To-Json ([ordered]@{ version = $QcVersion; projects = $all }))
    return
  }
  if ($projects.Count -eq 0) { Out-Line "No projects yet. Make one with: qc new <name> `"Title`" [folder]"; Out-Line "Projects live in: $QcProjects"; return }
  for ($i = 0; $i -lt $projects.Count; $i++) {
    Out-Line ('{0,4}  {1}{2}{3}  ({4})' -f ($i + 1), $CB, $projects[$i].Title, $CR, $projects[$i].Slug)
    if (-not $projects[$i].Trusted) { Out-Line '        (not trusted yet: read the file, then run qc trust)'; continue }
    $p = Read-Project $projects[$i].File
    if ($p.Cmds.Count -eq 0) { Out-Line '        (no commands yet)' }
    for ($j = 0; $j -lt $p.Cmds.Count; $j++) { Out-Line ('        {0}. {1}{2}' -f ($j + 1), $p.Cmds[$j].Label, $(if ($p.Cmds[$j].Ask) { "  $($CYel)(asks first)$CR" } else { '' })) }
  }
  Out-Line "`n$($CDim)Run one with: qc <project> <number>, e.g. qc $($projects[0].Slug) 1$CR"
}

function Valid-Slug([string]$s) {
  if (-not $s -or $s.StartsWith('.') -or $s.StartsWith('-') -or $s -notmatch '^[A-Za-z0-9._-]+$' -or $s -match '^\d+$') { return $false }
  if ($Reserved.Contains(" $s ")) { return $false }
  return $true
}

function New-QcProject([string]$slug, [string]$title, [string]$dir) {
  if (-not $slug) { Die 'usage: qc new <name> ["Title"] [folder] [--template T] [--host user@pc]' }
  if (-not (Valid-Slug $slug)) { Die "'$slug' can't be a project name. Use letters, digits, - or _, not only digits, and not a qc word like list or add." }
  if (-not (Test-Path -LiteralPath $QcProjects)) { New-Item -ItemType Directory -Force -Path $QcProjects | Out-Null }
  $f = Join-Path $QcProjects "$slug.qc"
  if (Test-Path -LiteralPath $f) { Die "project '$slug' already exists: $f" }
  if ("$title$dir$OptHost".Contains("`n")) { Die 'title, folder and host must be one line' }
  if ($OptTemplate) {
    $t = Template-Text $OptTemplate
    if (-not $t) { Die "no template called '$OptTemplate'. See: qc templates" }
    if ($t.Linux -and -not $OptHost) { Warn "the $OptTemplate template has Linux commands. Give it the computer they run on with --host user@address (or host = ... in the file)." }
    $text = $t.Text.Replace('%TITLE%', $(if ($title) { $title } else { $slug })).Replace('%SLUG%', $slug)
    $lines = @($text -split "`n")
    if ($dir) { $lines = @($lines | ForEach-Object { $_.Replace('%DIR%', $dir) }) } else { $lines = @($lines | Where-Object { $_ -ne 'dir = %DIR%' }) }
    $out = @(); $done = $false
    foreach ($l in $lines) {
      if (-not $done -and $l.StartsWith('title = ')) { $out += "format = $QcFormat"; $out += $l; if ($OptHost) { $out += "host = $OptHost" }; $done = $true; continue }
      $out += $l
    }
    Write-Lines $f $out
  } else {
    $out = @("# qc project file. Format: run 'qc guide'.", "format = $QcFormat", "title = $(if ($title) { $title } else { $slug })")
    if ($dir) { $out += "dir = $dir" }
    if ($OptHost) { $out += "host = $OptHost" }
    if ($IsWin -and -not $OptHost -and -not $OptTemplate) { $out += '# Commands run in PowerShell. For Git Bash or WSL, add: shell = bash' }
    Write-Lines $f $out
  }
  Log-Change 'new' $slug $(if ($title) { $title } else { $slug })
  Note "made project '$slug' at $f"
}

function Check-CommandText([string]$cmd) {
  foreach ($l in ($cmd -split "`n")) {
    $t = $l.Trim()
    if ($t.StartsWith('#')) { Die "a command line can't start with # (it would be read as a comment)" }
    if ($t -match '^\[([^\]\[\s].*)\]$') { Die "a command line can't look like [Label] (it would start a new command)" }
  }
  if (($cmd -split "`n")[0].Trim().StartsWith('@')) { Die "a command can't start with @ (that's how options are written)" }
}

function Backup-File([string]$f) {
  if (-not (Test-Path -LiteralPath $f)) { return }
  $d = Join-Path $QcState 'undo'; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  $name = Split-Path -Leaf $f
  if ($name -eq '.qc') { $name = ((Split-Path -Parent $f) -replace '[\\/:]', '_') + '.qc' }
  $seqf = Join-Path $d '.seq'; $n = 0
  if (Test-Path $seqf) { [void][int]::TryParse(((Get-Content $seqf | Select-Object -First 1) -as [string]), [ref]$n) }
  $n++; [IO.File]::WriteAllText($seqf, [string]$n)
  $id = '{0:D8}' -f $n
  Copy-Item -LiteralPath $f (Join-Path $d "$id.$name") -Force
  [IO.File]::WriteAllText((Join-Path $d "$id.$name.path"), $f)
  $all = @(Get-ChildItem -LiteralPath $d -File | Where-Object { $_.Name -notlike '*.path' -and $_.Name -ne '.seq' } | Sort-Object Name)
  if ($all.Count -gt 30) { foreach ($x in ($all | Select-Object -First ($all.Count - 30))) { Remove-Item -LiteralPath $x.FullName, ($x.FullName + '.path') -Force -ErrorAction SilentlyContinue } }
}

function With-Lock([string]$f, [scriptblock]$do) {
  $lock = "$f.lock"; $i = 0
  while ($true) {
    try { [void](New-Item -ItemType Directory -Path $lock -ErrorAction Stop); break }
    catch {
      $i++
      if ($i -gt 50) {
        $age = ((Get-Date) - (Get-Item -LiteralPath $lock).CreationTime).TotalSeconds
        if ($age -gt 60) { Remove-Item -LiteralPath $lock -Force -Recurse -ErrorAction SilentlyContinue; $i = 0; continue }
        Die "$f is being changed by someone else right now. Try again in a moment."
      }
      Start-Sleep -Milliseconds 100
    }
  }
  try { & $do } finally { Remove-Item -LiteralPath $lock -Force -Recurse -ErrorAction SilentlyContinue }
}

function Append-Command([string]$f, [string]$label, [string]$cmd, [string]$section) {
  $existing = if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } else { '' }
  $add = New-Object Collections.Generic.List[string]
  if ($existing.Length -gt 0 -and -not $existing.EndsWith("`n")) { $add.Add('') }
  if ($section) {
    $last = ''
    foreach ($l in ($existing -split "`n")) { if ($l.Trim() -match '^\[=+\s*(.*?)\s*=*\]$') { $last = $Matches[1] } }
    if ($last -ne $section) { $add.Add(''); $add.Add("[== $section ==]") }
  }
  $add.Add(''); $add.Add("# added by $(Who) on $(Get-Date -Format 'yyyy-MM-dd')"); $add.Add("[$label]")
  if ($OptDesc) { $add.Add("@desc $OptDesc") }
  if ($OptTable) { $add.Add('@table') }
  if ($OptBg) { $add.Add('@background') }
  if ($OptRcon) { $add.Add('@rcon') }
  if ($OptKey) { $add.Add("@key $OptKey") }
  if ($OptThen) { $add.Add("@then $OptThen") }
  if ($OptTimeout) { $add.Add("@timeout $($OptTimeout)s") }
  if ($OptRetry) { $add.Add("@retry $OptRetry") }
  if ($OptLog) { $add.Add('@log') }
  if ($OptDash) { $add.Add('@dash') }
  if ($OptWatch) { $add.Add("@watch $OptWatch") }
  if ($cmd) { foreach ($l in ($cmd -split "`r?`n")) { $add.Add($l) } }
  $text = ($add -join "`n") + "`n"
  [IO.File]::AppendAllText($f, $text, (New-Object Text.UTF8Encoding $false))
}

function Cmd-Add([string]$proj, [string]$label, [string]$cmd) {
  if (-not $proj -or -not $label) { Die 'usage: qc add <project> "Label" "command"   (use - as the command to read it from the pipeline)' }
  if ($cmd -eq '-' -or (-not $cmd -and [Console]::IsInputRedirected -and -not $OptThen)) { $cmd = [Console]::In.ReadToEnd().TrimEnd("`r", "`n") }
  if (-not $cmd.Trim() -and -not $OptThen) { Die 'the command is empty' }
  if ($OptKey -and $OptKey -notmatch '^[a-z]$') { Die '--key takes one small letter' }
  if ($OptKey -and $MenuKeys.Contains($OptKey)) { Die "the letter $OptKey is already used in the menu. Pick another" }
  if ("$label$OptDesc$OptSection".Contains("`n")) { Die 'the label, description and section must be one line' }
  $label = $label.Trim()
  if ($Ask -and -not $label.StartsWith('!')) { $label = "!$label" }
  if ($label.StartsWith('[') -or $label.EndsWith(']') -or $label.StartsWith('=')) { Die "the label can't start with [ or =, or end with ]" }
  Check-CommandText $cmd
  $projects = Get-Projects
  $i = Find-ProjectIndex $projects $proj
  $e = $projects[$i]; $f = $e.File
  $p = Read-Project $f; $p.Slug = $e.Slug
  $bare = $label.TrimStart('!').Trim()
  for ($k = 0; $k -lt $p.Cmds.Count; $k++) { if ($p.Cmds[$k].Label.ToLowerInvariant() -eq $bare.ToLowerInvariant()) { Die "'$($p.Slug)' already has a command called `"$bare`" (number $($k + 1))" } }
  Backup-File $f
  With-Lock $f { Append-Command $f $label $cmd $OptSection }
  $p = Read-Project $f
  if ($e.Slug -eq '.' -and $e.Trusted) { Trust-File $f }
  Log-Change 'add' $e.Slug $bare
  Note "added `"$bare`" to '$($e.Slug)' as number $($p.Cmds.Count)"
}

function Cmd-Rm([string]$proj, [string]$which) {
  if (-not $proj -or -not $which) { Die 'usage: qc rm <project> <number|label>' }
  $p = Open-Project $proj; $i = Find-CmdIndex $p $which; $c = $p.Cmds[$i]
  $lines = @(Read-Lines $p.File)
  $from = $c.Line; $to = $lines.Count; $com = 0
  for ($k = $from; $k -lt $lines.Count; $k++) {   # $k is 0-based, line numbers are 1-based
    $t = $lines[$k].Trim()
    if ($t -match '^\[[^\]\s\[]' -and $t.EndsWith(']')) { $to = $(if ($com) { $com - 1 } else { $k }); break }
    if ($t.StartsWith('#')) { if (-not $com) { $com = $k + 1 } } elseif ($t) { $com = 0 }
  }
  if ($from -ge 2 -and $lines[$from - 2].StartsWith('# added by ')) { $from-- }
  Backup-File $p.File
  With-Lock $p.File { Write-Lines $p.File @(for ($k = 0; $k -lt $lines.Count; $k++) { if ($k + 1 -lt $from -or $k + 1 -gt $to) { $lines[$k] } }) }
  if ($p.Slug -eq '.') { Trust-File $p.File }
  Log-Change 'rm' $p.Slug $c.Label
  Note "removed `"$($c.Label)`" from '$($p.Slug)'"
}

# ---------------------------------------------------------------- history, again, recent, fav, last, log
function Cmd-History([string]$n) {
  $k = if (IsNumber $n) { [int]$n } else { 20 }
  $h = History-Entries
  if ($h.Count -eq 0) { if ($Json) { Out-Line '[]' } else { Out-Line 'Nothing has run yet.' }; return }
  $tail = @($h | Select-Object -Last $k)
  if ($Json) { Out-Line (To-Json @($tail | ForEach-Object { [ordered]@{ time = $_.Time; project = $_.Slug; label = $_.Label; result = $_.Result } })); return }
  foreach ($e in $tail) {
    switch -Regex ($e.Result) {
      '^0$' { Out-Line "$($CGrn)ok$CR $($e.Time)  $($e.Slug) > $($e.Label)" }
      '^bg:0$' { Out-Line "$CCyn&$CR  $($e.Time)  $($e.Slug) > $($e.Label)  $($CDim)(started in the background)$CR" }
      default { Out-Line "$($CRed)x$CR  $($e.Time)  $($e.Slug) > $($e.Label)  $($CDim)(code $($e.Result -replace '^bg:', ''))$CR" }
    }
  }
}
function Cmd-Again {
  $h = History-Entries
  if ($h.Count -eq 0) { Die 'nothing has run yet' }
  $e = $h[$h.Count - 1]
  $p = Open-ProjectFile $e.File
  $vals = [ordered]@{}
  foreach ($pair in ($e.Vals -split [regex]::Escape($US))) { if ($pair -match '^([^=]+)=(.*)$') { $vals[$Matches[1]] = $Matches[2] } }
  exit (Run-Label $p $e.Label $vals)
}
function Cmd-Recent {
  $l = Recent-List
  if ($l.Count -eq 0) { Out-Line 'No favorites or recent commands yet.'; return }
  foreach ($x in $l) { if ($x.Fav) { Out-Line "$CYel*$CR $($x.Title)" } else { Out-Line "  $($x.Title)" } }
}
function Cmd-Fav([string]$proj, [string]$which) {
  if (-not $proj -or -not $which) { Die 'usage: qc fav <project> <number|label>   (adds or removes a favorite)' }
  $p = Open-Project $proj; $c = $p.Cmds[(Find-CmdIndex $p $which)]
  if (Toggle-Fav $p.File $c.Label) { Note "`"$($c.Label)`" is a favorite now" } else { Note "`"$($c.Label)`" is no longer a favorite" }
}
function Cmd-Last([string]$proj, [string]$which) {
  $f = ''
  if ($proj -and $proj -ne '--plain') {
    $p = Open-Project $proj
    if ($which) { $f = Record-Path $p $p.Cmds[(Find-CmdIndex $p $which)].Label }
    else {
      $a = Slugify $p.Slug; if (-not $a) { $a = 'here' }
      $x = Get-ChildItem -LiteralPath (Last-Dir) -Filter "$a--*.out" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($x) { $f = $x.FullName }
    }
  } else {
    $f = Join-Path (Last-Dir) 'last.out'
    $info = Join-Path (Last-Dir) 'last.info'
    if (Test-Path -LiteralPath $info) { $x = ([IO.File]::ReadAllText($info).Trim()).Split("`t"); if ($x.Count -ge 3) { Note "output of $($x[1]) > $($x[2]) from $($x[0])" } }
  }
  if (-not $f -or -not (Test-Path -LiteralPath $f)) { Die 'no saved output yet. qc saves what each command prints, so run one first' }
  $t = [IO.File]::ReadAllText($f)
  if ($UseColor -and $proj -ne '--plain') { [Console]::Out.Write($t) } else { [Console]::Out.Write((Strip-Ansi $t)) }
}
function Cmd-Log([string]$n) {
  $k = if (IsNumber $n) { [int]$n } else { 30 }
  $f = Join-Path $QcState 'changes.log'
  if (-not (Test-Path -LiteralPath $f)) { Out-Line 'No changes logged yet.'; return }
  foreach ($l in (Read-Lines $f | Select-Object -Last $k)) { $x = $l.Split("`t"); if ($x.Count -ge 5) { Out-Line ('{0}  {1,-12} {2,-9} {3} > {4}' -f $x[0], $x[1], $x[2], $x[3], $x[4]) } }
}

# ---------------------------------------------------------------- check, trust, show, path
function Cmd-Check {
  $projects = Get-Projects
  if ($projects.Count -eq 0) { Out-Line 'No projects to check.'; return 0 }
  $problems = 0; $total = 0
  foreach ($e in $projects) {
    if (-not $e.Trusted) { Out-Line "$CYel?$CR $($e.Slug)  not trusted yet, so not checked"; continue }
    $p = Read-Project $e.File; $p.Slug = $e.Slug
    $issues = New-Object Collections.Generic.List[string]
    foreach ($w in $p.Warn) { $issues.Add($w) }
    for ($j = 0; $j -lt $p.Cmds.Count; $j++) {
      $c = $p.Cmds[$j]
      for ($k = $j + 1; $k -lt $p.Cmds.Count; $k++) { if ($c.Label.ToLowerInvariant() -eq $p.Cmds[$k].Label.ToLowerInvariant()) { $issues.Add("two commands are called `"$($c.Label)`" (numbers $($j + 1) and $($k + 1)); only the first can be run by name") } }
      if ($c.Body.Contains('{{')) { $rest = [regex]::Replace($c.Body, $RePh, ''); if ($rest -match '\{\{[A-Za-z_]') { $issues.Add("`"$($c.Label)`": a {{...}} value has a mistake (write {{name}} or {{name:default}})") } }
      if ($c.Key) {
        if ($MenuKeys.Contains($c.Key)) { $issues.Add("`"$($c.Label)`": the key $($c.Key) is already used by the menu") }
        for ($k = $j + 1; $k -lt $p.Cmds.Count; $k++) { if ($p.Cmds[$k].Key -eq $c.Key) { $issues.Add("two commands use the key $($c.Key)") } }
      }
      if ($c.Then) {
        foreach ($item in ($c.Then -split ',')) {
          $t = $item.Trim(); if (-not $t) { continue }
          $hit = @($p.Cmds | Where-Object { $_.Label.ToLowerInvariant() -eq $t.ToLowerInvariant() -or $_.Label.ToLowerInvariant().StartsWith($t.ToLowerInvariant()) }).Count
          if (-not $hit -and -not ((IsNumber $t) -and [int]$t -ge 1 -and [int]$t -le $p.Cmds.Count)) { $issues.Add("`"$($c.Label)`": @then names `"$t`", which isn't a command here") }
        }
      }
    }
    if (-not $p.Host -and $p.DirX -and -not (Test-Path -LiteralPath $p.DirX)) { $issues.Add("folder not found: $($p.DirX)") }
    if (($p.Host -or $p.Hosts) -and -not (Get-Command ssh -ErrorAction SilentlyContinue)) { $issues.Add("host is set but ssh isn't installed (Settings > System > Optional features > OpenSSH Client)") }
    if (-not $p.Host -and (Run-Kind $p) -eq 'bash' -and $IsWin -and -not (Get-Command bash -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramFiles\Git\bin\bash.exe")) { $issues.Add('shell = bash, but neither Git Bash nor WSL is installed') }
    $total++
    if ($issues.Count -eq 0) { Out-Line "$($CGrn)ok$CR $($e.Slug)  ($($p.Cmds.Count) commands)" }
    else { Out-Line "$($CRed)x$CR  $($e.Slug)  $($e.File)"; foreach ($d in $issues) { Out-Line "    - $d"; $problems++ } }
  }
  Out-Line ''
  if ($problems -eq 0) { Out-Line "All $total project files look right."; return 0 }
  Out-Line "$problems problem(s) found."; return 1
}
function Cmd-Trust([string]$f) {
  if (-not $f) { $f = Join-Path (Get-Location).Path '.qc' }
  if (-not [IO.Path]::IsPathRooted($f)) { $f = Join-Path (Get-Location).Path $f }
  if (-not (Test-Path -LiteralPath $f)) { Die "no .qc file at $f" }
  if (-not $Yes) {
    if ([Console]::IsInputRedirected) { Die 'read the file first, then run: qc trust -y' }
    foreach ($l in (Read-Lines $f)) { Out-Line "  | $l" }
    $a = Read-Host "`nTrust these commands? [y/N]"
    if ($a -notmatch '^(y|yes)$') { Out-Line 'Not trusted.'; return }
  }
  Trust-File $f
  Note "trusted $f (qc asks again if it changes)"
}

# ---------------------------------------------------------------- import
function Cmd-Import($words) {
  $proj = ''; $dir = ''
  foreach ($a in $words) { if (-not $dir -and (Test-Path -LiteralPath $a -PathType Container)) { $dir = $a } elseif (-not $proj) { $proj = $a } else { $dir = $a } }
  if (-not $dir) { $dir = '.' }
  if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Die "no folder $dir" }
  $abs = (Resolve-Path -LiteralPath $dir).Path
  $imp = New-Object Collections.Generic.List[object]
  $add = { param($l, $c, $s) $imp.Add([pscustomobject]@{ L = $l; C = $c; S = $s }) }
  $pj = Join-Path $abs 'package.json'
  if (Test-Path -LiteralPath $pj) {
    $pm = 'npm'
    if (Test-Path (Join-Path $abs 'pnpm-lock.yaml')) { $pm = 'pnpm' }
    if (Test-Path (Join-Path $abs 'yarn.lock')) { $pm = 'yarn' }
    if ((Test-Path (Join-Path $abs 'bun.lockb')) -or (Test-Path (Join-Path $abs 'bun.lock'))) { $pm = 'bun' }
    try { $j = [IO.File]::ReadAllText($pj) | ConvertFrom-Json; if ($j.scripts) { foreach ($s in $j.scripts.PSObject.Properties) { & $add "${pm}: $($s.Name)" "$pm run $($s.Name)" 'From package.json' } } } catch { }
  }
  foreach ($mf in @('Makefile', 'makefile', 'GNUmakefile')) {
    $f = Join-Path $abs $mf; if (-not (Test-Path -LiteralPath $f)) { continue }
    $seen = @{}
    foreach ($l in (Read-Lines $f)) { if ($l -match '^([A-Za-z0-9][A-Za-z0-9_./-]*):([^=]|$)' -and $Matches[1] -notmatch '%' -and -not $seen.ContainsKey($Matches[1])) { $seen[$Matches[1]] = 1; & $add "make $($Matches[1])" "make $($Matches[1])" 'From the Makefile' } }
    break
  }
  foreach ($cf in @('compose.yaml', 'compose.yml', 'docker-compose.yml', 'docker-compose.yaml')) {
    if (-not (Test-Path -LiteralPath (Join-Path $abs $cf))) { continue }
    & $add 'Compose: start' 'docker compose up -d' "From $cf"; & $add 'Compose: status' 'docker compose ps' "From $cf"; & $add 'Compose: logs' 'docker compose logs -f --tail=100' "From $cf"
    & $add 'Compose: restart' 'docker compose restart' "From $cf"; & $add '!Compose: stop' 'docker compose down' "From $cf"
    break
  }
  foreach ($jf in @('justfile', 'Justfile')) {
    $f = Join-Path $abs $jf; if (-not (Test-Path -LiteralPath $f)) { continue }
    $seen = @{}
    foreach ($l in (Read-Lines $f)) { if ($l -match '^([A-Za-z][A-Za-z0-9_-]*)(\s[^:=]*)?:([^=]|$)' -and -not $seen.ContainsKey($Matches[1])) { $seen[$Matches[1]] = 1; & $add "just $($Matches[1])" "just $($Matches[1])" 'From the justfile' } }
    break
  }
  if (Test-Path (Join-Path $abs 'Cargo.toml')) { foreach ($x in 'build', 'test', 'run') { & $add "cargo $x" "cargo $x" 'From Cargo.toml' } }
  if (Test-Path (Join-Path $abs 'go.mod')) { & $add 'go build' 'go build ./...' 'From go.mod'; & $add 'go test' 'go test ./...' 'From go.mod' }
  $sln = @(Get-ChildItem -LiteralPath $abs -Filter '*.sln' -File -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath $abs -Filter '*.csproj' -File -ErrorAction SilentlyContinue)
  if ($sln.Count) { & $add 'dotnet build' 'dotnet build' "From $($sln[0].Name)"; & $add 'dotnet test' 'dotnet test' "From $($sln[0].Name)"; & $add 'dotnet run' 'dotnet run' "From $($sln[0].Name)" }
  if ($imp.Count -eq 0) { Die "found nothing to import in $abs (looked for package.json, Makefile, compose files, justfile, Cargo.toml, go.mod, .sln and .csproj)" }
  if (-not $proj) { $proj = Slugify (Split-Path -Leaf $abs); if (-not $proj) { $proj = 'imported' } }
  $projects = Get-Projects
  $exists = @($projects | Where-Object { $_.Slug -eq $proj }).Count -gt 0
  if ($DryRun) {
    if ($exists) { Out-Line "(dry run) Would add to project '$proj':" } else { Out-Line "(dry run) Would make project '$proj' (folder $abs) with:" }
    foreach ($x in $imp) { Out-Line ('  {0,-28} $ {1}' -f $x.L.TrimStart('!'), $x.C) }
    return
  }
  if (-not $exists) { New-QcProject $proj (Split-Path -Leaf $abs) $abs }
  $projects = Get-Projects; $e = $projects[(Find-ProjectIndex $projects $proj)]
  $p = Read-Project $e.File
  Backup-File $e.File
  $added = 0; $skipped = 0
  foreach ($x in $imp) {
    $have = @($p.Cmds | Where-Object { $_.Body -eq $x.C -or $_.Label -eq $x.L.TrimStart('!') }).Count -gt 0
    if ($have) { $skipped++; continue }
    With-Lock $e.File { Append-Command $e.File $x.L $x.C $x.S }
    $added++
  }
  Log-Change 'import' $proj "$added commands from $abs"
  if ($skipped) { Note "imported $added command(s) into '$proj' and skipped $skipped already there. See: qc list $proj" } else { Note "imported $added command(s) into '$proj'. See: qc list $proj" }
}

# ---------------------------------------------------------------- templates
function Template-Text([string]$name) {
  $t = @{
    'minecraft-windows' = @{ Linux = $false; Text = @'
# A Minecraft server on this Windows computer. qc starts it in its own window
# and talks to it with RCON (enable-rcon=true and rcon.password=... in server.properties).
title = %TITLE%
dir = %DIR%
status = $c = New-Object Net.Sockets.TcpClient; try { $c.Connect('127.0.0.1', 25565) } catch { exit 1 } finally { $c.Close() }
backups = backups\*.zip
backup_days = 2

[== Server ==]

[Start server]
@desc Opens the server in its own window. Close that window or use Stop server.
Start-Process -FilePath java -ArgumentList '-Xmx{{ram:6G}}', '-jar', 'server.jar', 'nogui'

[!Stop server]
@rcon
stop

[Say something in chat]
@rcon
say {{message}}

[Save the world now]
@rcon
save-all

[Who is online]
@rcon
list

[== Backups ==]

[Back up the world]
@notify
New-Item -ItemType Directory -Force backups | Out-Null; Compress-Archive -Path world -DestinationPath "backups\world-$(Get-Date -Format yyyyMMdd-HHmm).zip"

[List backups]
Get-ChildItem backups | Sort-Object LastWriteTime -Descending | Select-Object Name, @{ n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }, LastWriteTime
'@ }
    'windows-service' = @{ Linux = $false; Text = @'
# Any Windows service (name: %SLUG%). Restarting needs an admin window.
title = %TITLE%
status = if ((Get-Service %SLUG%).Status -ne 'Running') { exit 1 }

[Restart]
Restart-Service %SLUG%

[Status]
Get-Service %SLUG% | Format-List Name, DisplayName, Status, StartType

[Start]
Start-Service %SLUG%

[!Stop]
Stop-Service %SLUG%

[Recent events]
Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddHours(-24) } -MaxEvents 30 | Where-Object Message -match '%SLUG%' | Format-Table TimeCreated, LevelDisplayName, Message -AutoSize
'@ }
    'this-pc' = @{ Linux = $false; Text = @'
# Everyday checks on this Windows computer.
title = %TITLE%

[Disk space]
@table
Get-PSDrive -PSProvider FileSystem | Where-Object Used | ForEach-Object { [pscustomobject]@{ Drive = $_.Name; 'Used GB' = [math]::Round($_.Used / 1GB, 1); 'Free GB' = [math]::Round($_.Free / 1GB, 1) } } | ConvertTo-Json

[Busiest programs]
@table --sort "CPU s" -r
Get-Process | Sort-Object CPU -Descending | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; 'CPU s' = [math]::Round($_.CPU, 1); 'RAM MB' = [math]::Round($_.WorkingSet64 / 1MB) } } | ConvertTo-Json

[Network addresses]
Get-NetIPAddress -AddressFamily IPv4 | Where-Object IPAddress -ne '127.0.0.1' | Format-Table InterfaceAlias, IPAddress -AutoSize

[!Restart this computer]
Restart-Computer
'@ }
    'docker-compose' = @{ Linux = $false; Text = @'
# A Docker Compose app (works in PowerShell, Git Bash and on Linux).
title = %TITLE%
dir = %DIR%

[Start]
docker compose up -d

[Status]
docker compose ps

[Follow the logs]
docker compose logs -f --tail=100

[Restart]
docker compose restart

[Update and restart]
docker compose pull; if ($?) { docker compose up -d }

[!Stop]
docker compose down
'@ }
    'node' = @{ Linux = $false; Text = @'
# A Node.js project.
title = %TITLE%
dir = %DIR%

[Install packages]
npm install

[Start dev server]
npm run dev

[Run tests]
npm test

[Build]
npm run build
'@ }
    'minecraft-java' = @{ Linux = $true; Text = @'
# A Minecraft server on a Linux computer, started in tmux and controlled with RCON.
# RCON needs enable-rcon=true and rcon.password=... in server.properties.
title = %TITLE%
dir = %DIR%
status = nc -z 127.0.0.1 25565
backups = backups/*.tar.gz
backup_days = 2

[== Server ==]

[Start server]
@background
@desc Starts the server in the background. Watch it with "Open the console".
if [ -x ./run.sh ]; then ./run.sh nogui; else java -Xmx{{ram:6G}} -jar server.jar nogui; fi

[Open the console]
@desc Leave the console with Ctrl-b then d. The server keeps running.
tmux attach -t qc-%SLUG%-start-server

[!Stop server]
@rcon
stop

[Say something in chat]
@rcon
say {{message}}

[Save the world now]
@rcon
save-all

[Who is online]
@rcon
list

[== Backups ==]

[Back up the world]
@notify
mkdir -p backups && tar -czf "backups/world-$(date +%Y%m%d-%H%M).tar.gz" world

[List backups]
ls -lh backups
'@ }
    'minecraft-systemd' = @{ Linux = $true; Text = @'
# A Minecraft server run by systemd on a Linux computer (service name: %SLUG%).
title = %TITLE%
dir = %DIR%
status = systemctl is-active --quiet %SLUG%
backups = backups/*.tar.gz
backup_days = 2

[== Server ==]

[Restart server]
sudo systemctl restart %SLUG%

[Server status]
systemctl status %SLUG% --no-pager

[Follow the log]
journalctl -u %SLUG% -f

[!Stop server]
sudo systemctl stop %SLUG%

[== Backups ==]

[Back up the world]
@notify
mkdir -p backups && tar -czf "backups/world-$(date +%Y%m%d-%H%M).tar.gz" world
'@ }
    'systemd' = @{ Linux = $true; Text = @'
# Any systemd service on a Linux computer (name: %SLUG%).
title = %TITLE%
status = systemctl is-active --quiet %SLUG%

[Restart]
sudo systemctl restart %SLUG%

[Status]
systemctl status %SLUG% --no-pager

[Follow the log]
journalctl -u %SLUG% -f

[Start]
sudo systemctl start %SLUG%

[!Stop]
sudo systemctl stop %SLUG%
'@ }
    'proxmox' = @{ Linux = $true; Text = @'
# Proxmox VMs. Use it with --host root@<your Proxmox host>.
title = %TITLE%

[List VMs]
qm list

[Start a VM]
qm start {{vmid:pick:qm list}}

[Shut down a VM]
qm shutdown {{vmid:pick:qm list}}

[VM status]
qm status {{vmid:pick:qm list}}

[!Force stop a VM]
qm stop {{vmid:pick:qm list}}

[Memory on the host]
free -h
'@ }
  }
  if ($t.ContainsKey($name)) { return [pscustomobject]@{ Linux = $t[$name].Linux; Text = $t[$name].Text.Replace("`r", '') } }
  return $null
}
function Cmd-Templates {
  Out-Line 'Templates. Use one with: qc new <name> "Title" [folder] --template <template>'
  Out-Line '  For this Windows computer:'
  Out-Line '    minecraft-windows   a Minecraft server in its own window, with RCON commands'
  Out-Line '    windows-service     restart, status and events of any Windows service'
  Out-Line '    this-pc             disk space, busiest programs, network addresses'
  Out-Line '    docker-compose      start, stop, logs and update a Compose app'
  Out-Line '    node                npm install, dev, test, build'
  Out-Line '  For a Linux computer (add --host user@address):'
  Out-Line '    minecraft-java      a Minecraft server in tmux, with RCON commands'
  Out-Line '    minecraft-systemd   a Minecraft server run as a systemd service'
  Out-Line '    systemd             restart, status and logs of any service'
  Out-Line '    proxmox             list, start and stop VMs (asks for the VM id)'
}

# ---------------------------------------------------------------- qc save / qc learn
# PowerShell keeps its history in PSReadLine's file, written as you go, so
# qc can read the command you just ran. The qc function in your profile also
# passes it in QC_LAST_CMD.
function History-Files {
  $out = @()
  foreach ($f in @($env:QC_HISTFILE)) { if ($f -and (Test-Path -LiteralPath $f)) { $out += $f } }
  $ps = ''
  try { $o = Get-PSReadLineOption -ErrorAction Stop; $ps = $o.HistorySavePath } catch { }
  if (-not $ps -and $env:APPDATA) { $ps = Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt' }
  if (-not $env:QC_HISTFILE) {
    foreach ($f in @($ps, (Join-Path $HOME '.bash_history'), (Join-Path $HOME '.zsh_history'))) { if ($f -and (Test-Path -LiteralPath $f) -and $out -notcontains $f) { $out += $f } }
  }
  return $out
}
function History-Commands {   # oldest first
  $out = New-Object Collections.Generic.List[string]
  foreach ($f in (History-Files)) {
    $cont = ''
    foreach ($l in (Read-Lines $f)) {
      if ($l -match '^#\d+$') { continue }
      $l = $l -replace '^: \d+:\d+;', ''
      if ($l.EndsWith('`') -or $l.EndsWith('\')) { $cont += $l.Substring(0, $l.Length - 1) + ' '; continue }
      $out.Add($cont + $l); $cont = ''
    }
  }
  return ,$out
}
function Skip-ForLearning([string]$c) {
  $c = $c.Trim()
  if ($c.Length -lt 8) { return $true }
  $w = ($c -split '\s+')[0].ToLowerInvariant()
  if ($w -in 'qc', 'cd', 'ls', 'dir', 'll', 'la', 'l', 'pwd', 'clear', 'cls', 'exit', 'history', 'h', 'man', 'help', 'which', 'where', 'type', 'echo', 'cat', 'gc', 'less', 'more', 'head', 'tail', 'vi', 'vim', 'nano', 'notepad', 'code', 'open', 'start', 'ii', 'z', 'j', 'fg', 'bg', 'jobs', 'top', 'htop', 'kill', 'source', '.', 'export', 'set', 'unset', 'alias', 'brew', 'winget', 'choco', 'scoop', 'get-help', 'get-command', 'set-location', 'get-childitem', 'get-content', 'clear-host', 'exit') { return $true }
  $x = $c.ToLowerInvariant()
  if ($x -match 'password|passwd|token|secret|api_key|apikey|bearer|authorization:|-p [a-z0-9]|convertto-securestring') { return $true }
  if ($c -in 'git status', 'git diff', 'git log', 'git pull', 'git push', 'git add .') { return $true }
  return $false
}
function Suggest-Label([string]$c) {
  $c = $c.Trim() -replace '^sudo\s+', ''
  $w = @($c -split '\s+')
  $w1 = ($w[0] -split '[\\/]')[-1] -replace '\.exe$', ''
  $w2 = if ($w.Count -gt 1 -and $w[1] -notmatch '^-|[\\/=]') { $w[1] } else { '' }
  $w3 = if ($w.Count -gt 2 -and $w2 -and $w[2] -notmatch '^-|[\\/=$"'']') { $w[2] } else { '' }
  $l = (@($w1, $w2, $w3) | Where-Object { $_ }) -join ' '
  if (-not $l) { return 'Command' }
  return $l.Substring(0, 1).ToUpperInvariant() + $l.Substring(1)
}
function Risky-Command([string]$c) {
  return (" $($c.ToLowerInvariant()) " -match ' (rm|rmdir|del|erase|remove-item|rd) | stop| kill| shutdown| reboot| restart-computer| stop-computer| poweroff| halt| drop | delete| destroy| down| prune| wipe| format| mkfs| dd | truncate| reset --hard| --force| -force| -f ')
}
function Choose-Project([string]$why) {
  $projects = Get-Projects
  $here = Split-Path -Leaf (Get-Location).Path
  if ($projects.Count -eq 0) {
    $s = Read-Host 'You have no projects yet. Short name for a new one (like myserver)'
    if (-not $s) { Die 'nothing saved' }
    New-QcProject $s $s (Get-Location).Path
    return $s
  }
  Out-Line "$why $($CB)Save to which project?$CR"
  for ($i = 0; $i -lt $projects.Count; $i++) { Out-Line ('  {0,2}. {1}  {2}({3}){4}' -f ($i + 1), $projects[$i].Title, $CDim, $projects[$i].Slug, $CR) }
  Out-Line "   n. a new project, in this folder ($((Get-Location).Path))"
  $a = Read-Host 'Number, or n'
  if ($a -eq 'n' -or $a -eq 'N') {
    $s = Slugify $here; $x = Read-Host "Short name for the new project [$s]"; if (-not $x) { $x = $s }
    New-QcProject $x $here (Get-Location).Path
    return $x
  }
  if (-not (IsNumber $a) -or [int]$a -lt 1 -or [int]$a -gt $projects.Count) { Die "there is no project $a. Nothing saved." }
  return $projects[[int]$a - 1].Slug
}
function Save-One([string]$proj, [string]$c, [string]$label) {
  $tty = Interactive
  $sug = Suggest-Label $c
  if (-not $label) { if ($tty) { $label = Read-Host "Label for it [$sug]"; if (-not $label) { $label = $sug } } else { $label = $sug } }
  $saveAsk = $script:Ask
  if ((Risky-Command $c) -and -not $script:Ask) {
    if ($tty) { $a = Read-Host 'It looks like it stops or deletes something. Ask before it runs? [Y/n]'; if ($a -notmatch '^(n|no)$') { $script:Ask = $true } }
    else { $script:Ask = $true }
  }
  Cmd-Add $proj $label $c
  $script:Ask = $saveAsk
}
function Cmd-Save($words) {
  $proj = ''; $label = ''
  foreach ($a in $words) { if (-not $proj) { $proj = $a } elseif (-not $label) { $label = $a } }
  $c = ''
  if ($Extra.Count -gt 0) { $c = ($Extra -join ' ') }
  elseif ($env:QC_LAST_CMD) { $c = $env:QC_LAST_CMD }
  else {
    $h = @(@(History-Commands) | Where-Object { $_.Trim() -and ($_.Trim() -split '\s+')[0] -ne 'qc' })
    if ($h.Count) { $c = $h[-1] }
  }
  $c = $c.Trim()
  if ($c -eq 'qc' -or $c.StartsWith('qc ')) { $c = '' }
  if (-not $c) { Die "qc couldn't find the command you just ran. Pass it like: qc save <project> `"Label`" -- <command>" }
  if (Interactive) {
    Out-Line "$($CB)Save this command?$CR"; Out-Line "  `$ $c"
    if (-not $proj) { $proj = Choose-Project '' }
  } elseif (-not $proj) { Die 'usage: qc save <project> ["Label"] [-- command]' }
  Save-One $proj $c $label
}
function Cmd-Learn($words) {
  $min = 3; $top = 15; $proj = ''
  for ($i = 0; $i -lt $words.Count; $i++) {
    if ($words[$i] -eq '--min') { $i++; if (IsNumber $words[$i]) { $min = [int]$words[$i] } }
    elseif ($words[$i] -eq '--top') { $i++; if (IsNumber $words[$i]) { $top = [int]$words[$i] } }
    else { $proj = $words[$i] }
  }
  if ((History-Files).Count -eq 0) { Die "qc couldn't find a command history (looked for PowerShell's PSReadLine history, ~\.bash_history and ~\.zsh_history)" }
  $projects = Get-Projects
  $saved = @{}
  foreach ($e in $projects) { if ($e.Trusted) { foreach ($l in (Read-Lines $e.File)) { $saved[$l.Trim()] = 1 } } }
  $count = @{}; $firstSeen = @{}; $k = 0
  foreach ($c in (History-Commands)) { $t = $c.Trim(); if (-not $t) { continue }; if ($count.ContainsKey($t)) { $count[$t]++ } else { $count[$t] = 1; $firstSeen[$t] = $k++ } }
  $list = @($count.Keys | Where-Object { $count[$_] -ge $min -and -not (Skip-ForLearning $_) -and -not $saved.ContainsKey($_) } | Sort-Object @{ Expression = { $count[$_] }; Descending = $true }, @{ Expression = { $_ } } | Select-Object -First $top)
  if ($list.Count -eq 0) { if ($Json) { Out-Line '[]' } else { Out-Line "Nothing new to learn: no command shows up $min or more times that isn't saved already." }; return }
  if ($Json) { Out-Line (To-Json @($list | ForEach-Object { [ordered]@{ times = $count[$_]; command = $_; label = (Suggest-Label $_) } })); return }
  $rows = @("nr$($TAB)times$($TAB)command")
  for ($i = 0; $i -lt $list.Count; $i++) { $rows += "$($i + 1)$TAB$($count[$list[$i]])$TAB$($list[$i])" }
  Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab', '--title', "Commands you type often that aren't saved yet")
  if (-not (Interactive)) { Out-Line 'Save one with: qc add <project> "Label" "command"   (qc learn --json gives this list to programs)'; return }
  $picks = Read-Host "`nWhich ones should qc save? Numbers with spaces (like 1 3 4), a for all, or Enter for none"
  if (-not $picks) { Out-Line 'Nothing saved.'; return }
  if ($picks -eq 'a') { $picks = (1..$list.Count) -join ' ' }
  if (-not $proj) { $proj = Choose-Project '' }
  foreach ($t in ($picks -split '\s+' | Where-Object { $_ })) {
    if (-not (IsNumber $t) -or [int]$t -lt 1 -or [int]$t -gt $list.Count) { Warn "skipped '$t' (not on the list)"; continue }
    Out-Line "`n  `$ $($list[[int]$t - 1])"
    Save-One $proj $list[[int]$t - 1] ''
  }
}

# ---------------------------------------------------------------- hosts, push, pull, ping
function Cmd-Hosts($words) {
  $sub = if ($words.Count) { $words[0] } else { '' }
  switch -Regex ($sub) {
    '^add$' {
      if ($words.Count -lt 3) { Die 'usage: qc hosts add <name> <user@address> [ssh options]   e.g. qc hosts add pc demir@192.168.1.20 -p 2222' }
      $name = $words[1]; $addr = ($words | Select-Object -Skip 2) -join ' '
      if ($name -notmatch '^[A-Za-z0-9._-]+$') { Die 'a host name can use letters, digits, . - and _' }
      if (-not (Test-Path $QcHome)) { New-Item -ItemType Directory -Force -Path $QcHome | Out-Null }
      $keep = @(Read-Lines $QcHostsFile | Where-Object { -not ($_ -match '^\s*([^=]+?)\s*=' -and $Matches[1].ToLowerInvariant() -eq $name.ToLowerInvariant()) })
      Write-Lines $QcHostsFile ($keep + @("$name = $addr"))
      Log-Change 'host' $name $addr
      Note "saved host '$name' ($addr). Use it in a project as: host = $name"
      return
    }
    '^(rm|remove)$' {
      if ($words.Count -lt 2) { Die 'usage: qc hosts rm <name>' }
      $name = $words[1]
      if (-not (Resolve-QcHost $name)) { Die "no host called '$name'. See: qc hosts" }
      Write-Lines $QcHostsFile @(Read-Lines $QcHostsFile | Where-Object { -not ($_ -match '^\s*([^=]+?)\s*=' -and $Matches[1].ToLowerInvariant() -eq $name.ToLowerInvariant()) })
      Note "removed host '$name'"
      return
    }
    '^(|list)$' {
      $h = Host-Entries
      if ($h.Count -eq 0) { if ($Json) { Out-Line '[]' } else { Out-Line 'No saved hosts yet. Add one with: qc hosts add pc demir@192.168.1.20' }; return }
      Show-Table -Text ((@("name$($TAB)address$($TAB)ssh options") + @($h | ForEach-Object { "$($_.Name)$TAB$($_.Target)$TAB$($_.Ssh)" })) -join "`n") -Opts @('--sep', 'tab')
      return
    }
  }
  Die 'usage: qc hosts [add <name> <user@address> [ssh options] | rm <name>]'
}
function Copy-Target([string]$name) {
  $projects = Get-Projects
  foreach ($e in $projects) {
    if ($e.Slug.ToLowerInvariant() -eq $name.ToLowerInvariant()) {
      $p = Open-ProjectEntry $e
      if (-not $p.Host) { Die "project '$($p.Slug)' runs on this computer (it has no host), so there's nothing to copy to" }
      return [pscustomobject]@{ Host = $p.Host; Ssh = $p.Ssh; Dir = $p.Dir }
    }
  }
  $h = Resolve-QcHost $name
  if ($h) { return [pscustomobject]@{ Host = $h.Target; Ssh = $h.Ssh; Dir = '' } }
  if ($name -match '[@.]' -or (Ssh-ConfigNames) -contains $name) { return [pscustomobject]@{ Host = $name; Ssh = ''; Dir = '' } }
  Die "'$name' isn't a project with a host, a saved host (qc hosts) or user@address"
}
function Remote-Path($t, [string]$p) {
  if ($p.StartsWith('/') -or $p.StartsWith('~')) { return $p }
  if (-not $p) { if ($t.Dir) { return $t.Dir } else { return '.' } }
  if ($t.Dir) { return "$($t.Dir)/$p" }
  return $p
}
function Scp-Opts([string]$o) { $w = @(Split-Words $o); $out = @(); for ($i = 0; $i -lt $w.Count; $i++) { if ($w[$i] -eq '-p' -and $i + 1 -lt $w.Count) { $out += '-P'; $out += $w[$i + 1]; $i++ } else { $out += $w[$i] } }; return $out }
function Find-Scp { $s = Get-Command scp -ErrorAction SilentlyContinue; if ($s) { return $s.Source }; Die 'qc push and pull need scp, which comes with the OpenSSH Client (Settings > System > Optional features)' }
function Cmd-Push($words) {
  if ($words.Count -lt 2) { Die 'usage: qc push <project|host> <file or folder here> [path there]' }
  $src = $words[1]; if (-not (Test-Path -LiteralPath $src)) { Die "no file or folder $src here" }
  $t = Copy-Target $words[0]; $rp = Remote-Path $t $(if ($words.Count -gt 2) { $words[2] } else { '' })
  $a = @('-r') + @(Scp-Opts $t.Ssh) + @($src, "$($t.Host):$rp")
  if ($DryRun) { Out-Line "(dry run) would run: scp $($a -join ' ')"; return }
  & (Find-Scp) @a
  if ($LASTEXITCODE -eq 0) { Note "copied $src to $($t.Host):$rp" } else { exit $LASTEXITCODE }
}
function Cmd-Pull($words) {
  if ($words.Count -lt 2) { Die 'usage: qc pull <project|host> <file or folder there> [path here]' }
  $t = Copy-Target $words[0]; $rp = Remote-Path $t $words[1]
  $dst = if ($words.Count -gt 2) { $words[2] } else { '.' }
  $a = @('-r') + @(Scp-Opts $t.Ssh) + @("$($t.Host):$rp", $dst)
  if ($DryRun) { Out-Line "(dry run) would run: scp $($a -join ' ')"; return }
  & (Find-Scp) @a
  if ($LASTEXITCODE -eq 0) { Note "copied $($t.Host):$rp to $dst" } else { exit $LASTEXITCODE }
}
function Cmd-Ping([string]$one) {
  Need-Ssh; $ssh = Find-Ssh; Load-Runner
  $targets = New-Object Collections.Generic.List[object]
  if ($one) { $t = Copy-Target $one; $targets.Add([pscustomobject]@{ Name = $one; Addr = $t.Host; Ssh = $t.Ssh }) }
  else {
    foreach ($h in (Host-Entries)) { $targets.Add([pscustomobject]@{ Name = $h.Name; Addr = $h.Target; Ssh = $h.Ssh }) }
    foreach ($e in (Get-Projects)) {
      if (-not $e.Trusted) { continue }
      $p = Read-Project $e.File
      if (-not $p.Host -or @($targets | Where-Object { $_.Addr -eq $p.Host }).Count) { continue }
      $targets.Add([pscustomobject]@{ Name = $(if ($p.HostName) { $p.HostName } else { $p.Host }); Addr = $p.Host; Ssh = $p.Ssh })
    }
  }
  if ($targets.Count -eq 0) { Out-Line 'No hosts to check. Save one with: qc hosts add pc demir@192.168.1.20'; return }
  $running = @()
  foreach ($t in $targets) { $a = @(Split-Words $t.Ssh) + @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=4', '-T', $t.Addr, 'true'); $running += [pscustomobject]@{ T = $t; P = [QcRunner]::StartQuiet($ssh, [string[]]$a, ''); S = (Get-Date) } }
  $rows = @("host$($TAB)address$($TAB)answer$($TAB)time")
  foreach ($x in $running) {
    $ok = $x.P.WaitForExit(8000) -and $x.P.ExitCode -eq 0
    if (-not $x.P.HasExited) { try { $x.P.Kill() } catch { } }
    $rows += "$($x.T.Name)$TAB$($x.T.Addr)$TAB$(if ($ok) { 'answered' } else { 'no answer' })$TAB$(if ($ok) { "$([int]((Get-Date) - $x.S).TotalSeconds) s" } else { '-' })"
  }
  Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab', '--good', 'answer=answered', '--warn', 'answer=no answer')
}

# ---------------------------------------------------------------- status, uptime, alerts
function Cmd-Status([string]$one) {
  $projects = Get-Projects
  $only = if ($one) { Find-ProjectIndex $projects $one } else { -1 }
  $st = Refresh-Status $projects $OptAlert
  if ($OptAlert) { return }
  if ($Json) { Out-Line (To-Json @(for ($i = 0; $i -lt $projects.Count; $i++) { if (($only -lt 0 -or $i -eq $only) -and $st.ContainsKey($i)) { [ordered]@{ name = $projects[$i].Slug; status = $st[$i] } } })); return }
  for ($i = 0; $i -lt $projects.Count; $i++) {
    if ($only -ge 0 -and $i -ne $only) { continue }
    $dot = [string][char]0x25CF
    if ($st[$i] -eq 'up') { Out-Line "$CGrn$dot$CR $($projects[$i].Title)  ($($projects[$i].Slug)) up" }
    elseif ($st[$i] -eq 'down') { Out-Line "$CRed$dot$CR $($projects[$i].Title)  ($($projects[$i].Slug)) down" }
    else { Out-Line "$CDim$([char]0x25CB)$CR $($projects[$i].Title)  ($($projects[$i].Slug)) no status check (add: status = <command>)" }
  }
}
function Cmd-Uptime {
  $projects = Get-Projects; [void](Refresh-Status $projects $false)
  $f = Join-Path $QcState 'status-now'
  $lines = @(Read-Lines $f | Where-Object { $_ })
  if ($lines.Count -eq 0) { Out-Line "No status checks yet. Add 'status = <command>' to a project."; return }
  $now = Epoch
  $rows = @("project$($TAB)state$($TAB)for$($TAB)since")
  foreach ($l in $lines) { $x = $l.Split("`t"); if ($x.Count -lt 3) { continue }; $since = [int64]$x[2]; $rows += "$($x[0])$TAB$($x[1])$TAB$(Human-Age ($now - $since))$TAB$([DateTimeOffset]::FromUnixTimeSeconds($since).ToLocalTime().ToString('yyyy-MM-dd HH:mm'))" }
  Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab', '--good', 'state=up', '--warn', 'state=down')
}
function Cmd-Alerts($words) {
  switch ($(if ($words.Count) { $words[0] } else { '' })) {
    'on' { Schedule-Internal 'alerts' $(if ($words.Count -gt 1) { $words[1] } else { '*/5 * * * *' }) @('status', '--alert'); return }
    'off' { Unschedule-Tag '@alerts'; Note 'down alerts are off'; return }
  }
  Die 'usage: qc alerts on ["*/5 * * * *"]   or   qc alerts off'
}

# ---------------------------------------------------------------- metrics, charts, backups, dashboard
function Metric-File([string]$slug, [string]$name) { $a = Slugify $slug; if (-not $a) { $a = 'here' }; return (Join-Path (Join-Path $QcState 'metrics') "$a.$(Slugify $name)") }
function Sample-Project($p) {   # -> lines "name value"
  $out = @()
  foreach ($k in $p.Metrics.Keys) {
    $o = Capture-Script $p $p.Metrics[$k] 20
    $m = [regex]::Match($o, '-?\d+(\.\d+)?')
    if (-not $m.Success) { continue }
    $f = Metric-File $p.Slug $k
    Append-Line $f "$(Epoch) $($m.Value)"
    $all = @(Read-Lines $f); if ($all.Count -gt 500) { Write-Lines $f ($all | Select-Object -Last 500) }
    $out += "$k $($m.Value)"
  }
  return $out
}
function Cmd-Sample([string]$one) {
  foreach ($e in (Get-Projects)) {
    if ($one -and $e.Slug.ToLowerInvariant() -ne $one.ToLowerInvariant()) { continue }
    if (-not $e.Trusted) { continue }
    $p = Read-Project $e.File; $p.Slug = $e.Slug
    foreach ($l in (Sample-Project $p)) { Out-Line "$($p.Slug) $l" }
  }
}
function Sparkline($vals) {
  $c = @([char]0x2581, [char]0x2582, [char]0x2583, [char]0x2584, [char]0x2585, [char]0x2586, [char]0x2587, [char]0x2588)
  $lo = ($vals | Measure-Object -Minimum).Minimum; $hi = ($vals | Measure-Object -Maximum).Maximum
  $s = ''
  foreach ($v in $vals) { $k = if ($hi -eq $lo) { 4 } else { [int][math]::Floor(($v - $lo) / ($hi - $lo) * 7 + 1.5) }; if ($k -lt 1) { $k = 1 }; if ($k -gt 8) { $k = 8 }; $s += $c[$k - 1] }
  return $s
}
function Chart-Rows($p) {   # -> TSV rows "metric now chart low high"
  $rows = @()
  foreach ($k in $p.Metrics.Keys) {
    $f = Metric-File $p.Slug $k
    $vals = @(Read-Lines $f | Select-Object -Last 30 | ForEach-Object { ($_ -split ' ')[1] } | Where-Object { $_ } | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
    if ($vals.Count -eq 0) { $rows += "$k$TAB-$TAB(no samples yet)$TAB$TAB"; continue }
    $rows += "$k$TAB$($vals[-1])$TAB$(Sparkline $vals)$TAB$(($vals | Measure-Object -Minimum).Minimum)$TAB$(($vals | Measure-Object -Maximum).Maximum)"
  }
  return $rows
}
function Cmd-Chart([string]$one) {
  $rows = @("project$($TAB)metric$($TAB)now$($TAB)last 30$($TAB)low$($TAB)high")
  foreach ($e in (Get-Projects)) {
    if ($one -and $e.Slug.ToLowerInvariant() -ne $one.ToLowerInvariant()) { continue }
    if (-not $e.Trusted) { continue }
    $p = Read-Project $e.File; $p.Slug = $e.Slug
    foreach ($r in (Chart-Rows $p)) { $rows += "$($e.Slug)$TAB$r" }
  }
  if ($rows.Count -le 1) { Out-Line 'No metrics yet. Add lines like this to a project, then run qc sample:'; Out-Line '  metric cpu = (Get-CimInstance Win32_Processor).LoadPercentage'; return }
  Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab')
}
function Backup-Age($p) {   # -> @{ Age; File } or $null
  if (-not $p.Backups) { return $null }
  if ($p.Host -or (Run-Kind $p) -eq 'bash') {
    $s = "f=`$(ls -1td $($p.Backups) 2>/dev/null | head -n 1); [ -n `"`$f`" ] || exit 3`nm=`$(stat -c %Y `"`$f`" 2>/dev/null || stat -f %m `"`$f`"); echo `"`$((`$(date +%s) - m)) `$f`""
    $p2 = $p; $o = (Capture-Script $p2 $s 20).Trim()
    if ($o -notmatch '^(\d+) (.+)$') { return $null }
    return [pscustomobject]@{ Age = [int64]$Matches[1]; File = $Matches[2] }
  }
  $pattern = Expand-Dir $p.Backups $p.DirX
  $f = Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $f) { return $null }
  return [pscustomobject]@{ Age = [int64]((Get-Date) - $f.LastWriteTime).TotalSeconds; File = $f.FullName }
}
function Cmd-Backups([string]$one) {
  $rows = @("project$($TAB)newest backup$($TAB)age$($TAB)state"); $bad = $false
  foreach ($e in (Get-Projects)) {
    if ($one -and $e.Slug.ToLowerInvariant() -ne $one.ToLowerInvariant()) { continue }
    if (-not $e.Trusted) { continue }
    $p = Read-Project $e.File; $p.Slug = $e.Slug
    if (-not $p.Backups) { continue }
    $days = if ($p.BackupDays) { [int]$p.BackupDays } else { 2 }
    $b = Backup-Age $p
    if ($b) {
      $leaf = ($b.File -split '[\\/]')[-1]
      if ($b.Age -gt $days * 86400) { $rows += "$($e.Slug)$TAB$leaf$TAB$(Human-Age $b.Age)$($TAB)too old (over $days days)"; $bad = $true } else { $rows += "$($e.Slug)$TAB$leaf$TAB$(Human-Age $b.Age)$($TAB)ok" }
    } else { $rows += "$($e.Slug)$TAB(none found)$TAB-$TAB" + 'missing'; $bad = $true }
  }
  if ($rows.Count -le 1) { Out-Line 'No backups set up. Add to a project: backups = backups\*.zip  (and backup_days = 2)'; return 0 }
  Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab', '--good', 'state=ok', '--warn', 'state~old', '--warn', 'state=missing')
  if ($bad) { return 1 } else { return 0 }
}
function Dash-Frame([string]$one) {
  $sb = New-Object Text.StringBuilder
  $w = { param($t) [void]$sb.Append($t).Append("`n") }
  if (-not $one) {
    $projects = Get-Projects; $st = Refresh-Status $projects $false
    & $w "$CB$($CCyn)qc dashboard$CR  $CDim$(Get-Date -Format 'HH:mm:ss')$CR"; & $w ''
    $rows = @("project$($TAB)status$($TAB)backup$($TAB)metrics")
    for ($i = 0; $i -lt $projects.Count; $i++) {
      if (-not $projects[$i].Trusted) { continue }
      $p = Read-Project $projects[$i].File; $p.Slug = $projects[$i].Slug
      $s = if ($st.ContainsKey($i)) { $st[$i] } else { '-' }
      $bk = '-'
      if ($p.Backups) { $b = Backup-Age $p; if ($b) { $bk = Human-Age $b.Age; if ($b.Age -gt ($(if ($p.BackupDays) { [int]$p.BackupDays } else { 2 }) * 86400)) { $bk += ' (old)' } } else { $bk = 'missing' } }
      $mt = ''
      if ($p.Metrics.Count) { [void](Sample-Project $p); $mt = ((Chart-Rows $p) | ForEach-Object { $x = $_.Split("`t"); "$($x[0]) $($x[1]) $($x[2])" }) -join '  ' }
      $rows += "$($projects[$i].Slug)$TAB$s$TAB$bk$TAB$mt"
    }
    & $w (Show-Table -Text ($rows -join "`n") -Opts @('--sep', 'tab', '--good', 'status=up', '--warn', 'status=down', '--warn', 'backup~old', '--warn', 'backup=missing') -AsString)
    return $sb.ToString()
  }
  $p = Open-Project $one
  & $w "$CB$CCyn$($p.Title)$CR  $CDim$(Get-Date -Format 'HH:mm:ss')$CR"
  if ($p.Status) {
    [void](Capture-Script $p $p.Status 10)
    if ($script:LastCaptureRc -eq 0) { & $w "$CGrn$([char]0x25CF) up$CR"; [void](Record-Status $p.Slug 'up') } else { & $w "$CRed$([char]0x25CF) down$CR"; [void](Record-Status $p.Slug 'down') }
  }
  if ($p.Metrics.Count) { [void](Sample-Project $p); & $w (Show-Table -Text ((@("metric$($TAB)now$($TAB)last 30$($TAB)low$($TAB)high") + @(Chart-Rows $p)) -join "`n") -Opts @('--sep', 'tab') -AsString) }
  if ($p.Backups) { $b = Backup-Age $p; if ($b) { & $w "newest backup: $(($b.File -split '[\\/]')[-1]), $(Human-Age $b.Age) old" } else { & $w "$($CRed)newest backup: none found$CR" } }
  $picked = @($p.Cmds | Where-Object { $_.Dash }).Count -gt 0
  foreach ($c in $p.Cmds) {
    if ($picked) { if (-not $c.Dash) { continue } } elseif ($null -eq $c.Table) { continue }
    & $w ''; & $w "$CCyn-- $($c.Label)$CR"
    $o = Capture-Script $p $c.Body 30
    if ($null -ne $c.Table) { $topts = if ($c.Table.Trim()) { @(Split-TableOpts $c.Table) } else { @() }; & $w (Show-Table -Text $o -Opts $topts -AsString) }
    else { & $w ((@($o -split "`n") | Select-Object -Last 15) -join "`n") }
  }
  return $sb.ToString()
}
function Cmd-Dash($words) {
  $proj = ''; $every = 5; $once = $false
  for ($i = 0; $i -lt $words.Count; $i++) {
    if ($words[$i] -eq '--every') { $i++; $every = Parse-Duration $words[$i]; if (-not $every) { Die '--every takes seconds' } }
    elseif ($words[$i] -eq '--once') { $once = $true } else { $proj = $words[$i] }
  }
  if ($once -or -not (Interactive)) { [Console]::Out.Write((Dash-Frame $proj)); return }
  Tui-Start
  try {
    while ($true) {
      $frame = Dash-Frame $proj
      [Console]::Write("$ESC[H$ESC[2J$frame`n$($CDim)q quit - r refresh now - updates every $every s$CR")
      $until = (Get-Date).AddSeconds($every); $stop = $false
      while ((Get-Date) -lt $until) {
        if ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.KeyChar -eq 'q' -or $k.Key -eq 'Escape') { $stop = $true; break }; if ($k.KeyChar -eq 'r') { break } }
        Start-Sleep -Milliseconds 50
      }
      if ($stop) { break }
    }
  } finally { Tui-End }
}

# ---------------------------------------------------------------- secrets: {{secret:name}}
# On Windows, secrets are encrypted with your Windows login (DPAPI), so only
# you, on this computer, can read them.
function Secret-File { return (Join-Path $QcHome 'secrets.dpapi') }
function Secret-Get([string]$n) {
  foreach ($l in (Read-Lines (Secret-File))) {
    $x = $l.Split("`t", 2)
    if ($x.Count -eq 2 -and $x[0] -eq $n) {
      if ($x[1].StartsWith('b64:')) { return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($x[1].Substring(4))) }
      try { $ss = ConvertTo-SecureString -String $x[1] -ErrorAction Stop; return [Runtime.InteropServices.Marshal]::PtrToStringUni([Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)) } catch { return '' }
    }
  }
  return ''
}
function Cmd-Secret($words) {
  $sub = if ($words.Count) { $words[0] } else { '' }; $n = if ($words.Count -gt 1) { $words[1] } else { '' }
  $names = Join-Path $QcHome 'secrets.names'
  switch -Regex ($sub) {
    '^set$' {
      if (-not $n) { Die 'usage: qc secret set <name>   (qc asks for the value, or reads it from the pipeline)' }
      if ($n -notmatch '^[A-Za-z0-9_]+$') { Die 'a secret name can use letters, digits and _' }
      if ([Console]::IsInputRedirected) { $v = [Console]::In.ReadLine() }
      else { $ss = Read-Host "Value for $n (not shown)" -AsSecureString; $v = [Runtime.InteropServices.Marshal]::PtrToStringUni([Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)) }
      if (-not $v) { Die 'the value is empty' }
      if ($IsWin) { $enc = ConvertTo-SecureString -String $v -AsPlainText -Force | ConvertFrom-SecureString }
      else { $enc = 'b64:' + (B64 $v); Warn "saved in $(Secret-File) (only readable by you, but not encrypted on this system)" }
      if (-not (Test-Path $QcHome)) { New-Item -ItemType Directory -Force -Path $QcHome | Out-Null }
      Write-Lines (Secret-File) (@(Read-Lines (Secret-File) | Where-Object { -not $_.StartsWith("$n$TAB") }) + @("$n$TAB$enc"))
      if (@(Read-Lines $names) -notcontains $n) { Append-Line $names $n }
      Note "saved secret '$n'$(if ($IsWin) { ' (encrypted with your Windows login)' }). Use it in a command as {{secret:$n}}"
      return
    }
    '^(rm|remove)$' {
      if (-not $n) { Die 'usage: qc secret rm <name>' }
      Write-Lines (Secret-File) @(Read-Lines (Secret-File) | Where-Object { -not $_.StartsWith("$n$TAB") })
      Write-Lines $names @(Read-Lines $names | Where-Object { $_ -ne $n })
      Note "removed secret '$n'"; return
    }
    '^(|list)$' {
      Out-Line "Secrets are kept in: $(Secret-File)$(if ($IsWin) { ' (encrypted with your Windows login)' })"
      $l = @(Read-Lines $names | Where-Object { $_ })
      if ($l.Count) { foreach ($x in $l) { Out-Line "  $x" } } else { Out-Line '  (none yet. Add one with: qc secret set <name>)' }
      return
    }
  }
  Die 'usage: qc secret set|rm|list [name]'
}

# ---------------------------------------------------------------- notes, undo, share, get, plugins
function Notes-File([string]$f) { if ((Split-Path -Leaf $f) -eq '.qc') { return "$f.notes" }; return ($f -replace '\.qc$', '') + '.notes' }
function Notes-Of([string]$f) { return @(Read-Lines (Notes-File $f) | Where-Object { $_ } | ForEach-Object { $x = $_.Split("`t", 3); [pscustomobject]@{ Date = $x[0]; By = $(if ($x.Count -gt 1) { $x[1] }); Text = $(if ($x.Count -gt 2) { $x[2] }) } }) }
function Cmd-Note($words) {
  if ($words.Count -lt 1) { Die 'usage: qc note <project> ["text"] [--rm <n>]' }
  $p = Open-Project $words[0]; $nf = Notes-File $p.File
  $rest = @($words | Select-Object -Skip 1)
  if ($rest.Count -ge 1 -and $rest[0] -eq '--rm') {
    if ($rest.Count -lt 2 -or -not (IsNumber $rest[1])) { Die 'usage: qc note <project> --rm <number>' }
    $all = @(Read-Lines $nf | Where-Object { $_ }); $k = [int]$rest[1]
    if ($k -lt 1 -or $k -gt $all.Count) { Die "'$($p.Slug)' has no note $k" }
    Write-Lines $nf @(for ($i = 0; $i -lt $all.Count; $i++) { if ($i -ne $k - 1) { $all[$i] } })
    Log-Change 'note-rm' $p.Slug "note $k"; Note "removed note $k from '$($p.Slug)'"; return
  }
  if ($rest.Count) {
    $t = ($rest -join ' ') -replace "[`t`r`n]", ' '
    Append-Line $nf "$(Get-Date -Format 'yyyy-MM-dd')$TAB$(Who)$TAB$t"
    Log-Change 'note' $p.Slug $t; Note "added a note to '$($p.Slug)'"; return
  }
  $notes = @(Notes-Of $p.File)
  if ($Json) { Out-Line (To-Json @($notes | ForEach-Object { [ordered]@{ text = $_.Text; by = $_.By; date = $_.Date } })); return }
  if ($notes.Count -eq 0) { Out-Line "No notes on '$($p.Slug)' yet. Add one with: qc note $($p.Slug) `"text`""; return }
  for ($i = 0; $i -lt $notes.Count; $i++) { Out-Line ('{0,3}. {1} {2}({3}, {4}){5}' -f ($i + 1), $notes[$i].Text, $CDim, $notes[$i].By, $notes[$i].Date, $CR) }
}
function Cmd-Undo([string]$one) {
  $d = Join-Path $QcState 'undo'
  if (-not (Test-Path $d)) { Die "there's nothing to undo" }
  $want = ''
  if ($one) { $projects = Get-Projects; $want = $projects[(Find-ProjectIndex $projects $one)].File }
  $last = $null; $target = ''
  foreach ($x in (Get-ChildItem -LiteralPath $d -File | Where-Object { $_.Name -notlike '*.path' -and $_.Name -ne '.seq' } | Sort-Object Name -Descending)) {
    $t = if (Test-Path -LiteralPath ($x.FullName + '.path')) { ([IO.File]::ReadAllText($x.FullName + '.path')).Trim() } else { '' }
    if (-not $t) { continue }
    if (-not $want -or $t -eq $want) { $last = $x; $target = $t; break }
  }
  if (-not $last) { Die "there's nothing to undo$(if ($want) { ' for that project' })" }
  if ($DryRun) { Out-Line "(dry run) would put back $target as it was before the last change"; Compare-Object (Read-Lines $target) (Read-Lines $last.FullName) | ForEach-Object { Out-Line "  $($_.SideIndicator) $($_.InputObject)" }; return }
  Copy-Item -LiteralPath $last.FullName $target -Force
  Remove-Item -LiteralPath $last.FullName, ($last.FullName + '.path') -Force
  if ((Split-Path -Leaf $target) -eq '.qc') { Trust-File $target }
  Log-Change 'undo' (Split-Path -Leaf $target) 'put back the earlier version'
  Note "put back the earlier version of $target"
}
function Cmd-Share($words) {
  if ($words.Count -lt 1) { Die 'usage: qc share <project> [file]   or   qc share <project> --gist' }
  $p = Open-Project $words[0]
  $out = if ($words.Count -gt 1) { $words[1] } else { '' }
  $raw = [regex]::Replace([IO.File]::ReadAllText($p.File), '\{\{secret:[^}]*\}\}', '')
  if ($raw -match '(?i)(password|passwd|token|secret|api[_-]?key)\s*[=:]') {
    Warn 'this project file looks like it has a password or token in it. Move it to a secret (qc secret set) before sharing.'
    if (-not $Yes) { Die 'not shared. Run again with -y to share it anyway.' }
  }
  if ($out -eq '--gist' -or $OptGist) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { Die 'sharing as a link needs the GitHub CLI (gh)' }
    & gh gist create --filename "$($p.Slug).qc" -d "qc project: $($p.Title)" $p.File
    if ($LASTEXITCODE) { Die "gh couldn't make the gist" }
    Note 'made a secret gist. Anyone with the link can read it. Others add it with: qc get <link>'; return
  }
  if (-not $out) { $out = Join-Path (Get-Location).Path "$($p.Slug).qc" }
  if ((Test-Path -LiteralPath $out) -and -not $Yes) { Die "$out already exists (add -y to replace it)" }
  Copy-Item -LiteralPath $p.File $out -Force
  Note "saved '$($p.Slug)' to $out. Others add it with: qc get $out"
}
function Cmd-Get($words) {
  if ($words.Count -lt 1) { Die 'usage: qc get <file|https link> [name]' }
  $src = $words[0]; $name = if ($words.Count -gt 1) { $words[1] } else { '' }
  $tmp = [IO.Path]::GetTempFileName()
  try {
    if ($src -match '^https?://') {
      $u = $src; if ($u -match '^https://gist\.github\.com/') { $u = $u.TrimEnd('/') + '/raw' }
      try { Invoke-WebRequest -Uri $u -OutFile $tmp -UseBasicParsing -ErrorAction Stop } catch { Die "couldn't download $src" }
    } else { if (-not (Test-Path -LiteralPath $src)) { Die "no file $src" }; Copy-Item -LiteralPath $src $tmp -Force }
    if (-not (@(Read-Lines $tmp) | Where-Object { $_.Trim().StartsWith('[') })) { Die "that doesn't look like a qc project file" }
    if (-not $name) { $t = Project-Title $tmp ''; $name = Slugify $(if ($t) { $t } else { [IO.Path]::GetFileNameWithoutExtension($src) }) }
    if (-not (Valid-Slug $name)) { Die "'$name' can't be a project name. Pass another: qc get $src <name>" }
    $dest = Join-Path $QcProjects "$name.qc"
    if (Test-Path -LiteralPath $dest) { Die "project '$name' already exists. Pass another name: qc get $src <name>" }
    if ($Yes -and $TrustFlag) { }
    elseif (Interactive) {
      Out-Line "$CYel$($CB)These commands come from ${src}:$CR"; Out-Line ''
      foreach ($l in (Read-Lines $tmp)) { Out-Line "  | $l" }
      $a = Read-Host "`nSomeone else wrote them. Add them as project `"$name`"? [y/N]"
      if ($a -notmatch '^(y|yes)$') { Out-Line 'Not added.'; return }
    } else { Die "read the file first, then add it with: qc get -y --trust $src" }
    if (-not (Test-Path $QcProjects)) { New-Item -ItemType Directory -Force -Path $QcProjects | Out-Null }
    Copy-Item -LiteralPath $tmp $dest
    Log-Change 'get' $name "from $src"
    Note "added project '$name'. See: qc list $name"
  } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
function Plugin-Path([string]$n) {
  foreach ($x in @("$n.ps1", "$n.cmd", "$n.bat", $n)) { $f = Join-Path $QcPlugins $x; if (Test-Path -LiteralPath $f -PathType Leaf) { return $f } }
  return ''
}
function Cmd-Plugins($words) {
  if ($words.Count -ge 1 -and $words[0] -eq 'new') {
    $n = if ($words.Count -gt 1) { $words[1] } else { '' }
    if (-not $n) { Die 'usage: qc plugins new <name>' }
    if (-not (Valid-Slug $n)) { Die "'$n' can't be a plugin name (it must not be a qc word)" }
    if (-not (Test-Path $QcPlugins)) { New-Item -ItemType Directory -Force -Path $QcPlugins | Out-Null }
    $f = Join-Path $QcPlugins "$n.ps1"
    if (Test-Path -LiteralPath $f) { Die "plugin '$n' already exists: $f" }
    Write-Lines $f @("# A qc plugin. Runs as: qc $n [words...]", '# qc sets QC_BIN (qc itself), QC_HOME, QC_STATE and QC_VERSION for you.', "Write-Output `"Hello from a qc plugin. You passed: `$args`"")
    Note "made $f. Edit it, then run: qc $n"; return
  }
  $all = @(Get-ChildItem -LiteralPath $QcPlugins -File -ErrorAction SilentlyContinue)
  if ($all.Count -eq 0) { Out-Line "No plugins yet. Make one with: qc plugins new <name>  (they live in $QcPlugins)"; return }
  foreach ($f in $all) { Out-Line "  qc $([IO.Path]::GetFileNameWithoutExtension($f.Name))" }
}
function Run-Plugin([string]$f, $words) {
  $env:QC_BIN = Qc-Cmd; $env:QC_HOME = $QcHome; $env:QC_STATE = $QcState; $env:QC_VERSION = $QcVersion
  if ($f.EndsWith('.ps1')) { & $f @words } elseif ($f -match '\.(cmd|bat)$') { & cmd.exe /d /c $f @words } else { & (Find-Bash) $f @words }
  exit $LASTEXITCODE
}
function Qc-Cmd {   # how other programs start qc (schedules, the MCP server, plugins)
  $c = Join-Path $QcSelfDir 'qc.cmd'
  if ($IsWin -and (Test-Path -LiteralPath $c)) { return $c }
  return $QcSelf
}

# ---------------------------------------------------------------- schedules (Windows Task Scheduler)
# Each schedule is a task in the Task Scheduler folder "qc". It runs a small
# script, hidden, that runs qc and adds what it prints to schedule.log.
function Schedule-Index { return (Join-Path $QcState 'schedules.tsv') }
function Cron-ToTrigger([string]$when) {   # cron time, @daily, or plain words -> schtasks words
  $w = $when.Trim().ToLowerInvariant()
  $dayNames = @('SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN')
  $hhmm = { param($h, $m) return ('{0:D2}:{1:D2}' -f [int]$h, [int]$m) }
  switch -Regex ($w) {
    '^@hourly$|^hourly$' { return @('/SC', 'HOURLY', '/ST', '00:00') }
    '^(@daily|@midnight|daily)$' { return @('/SC', 'DAILY', '/ST', '00:00') }
    '^@weekly$|^weekly$' { return @('/SC', 'WEEKLY', '/D', 'SUN', '/ST', '00:00') }
    '^@monthly$|^monthly$' { return @('/SC', 'MONTHLY', '/D', '1', '/ST', '00:00') }
    '^(@reboot|@logon|at logon|on logon|at login)$' { return @('/SC', 'ONLOGON') }
    '^daily (\d{1,2}):(\d{2})$' { return @('/SC', 'DAILY', '/ST', (& $hhmm $Matches[1] $Matches[2])) }
    '^every (\d+) ?(m|min|mins|minutes?)$' { return @('/SC', 'MINUTE', '/MO', $Matches[1]) }
    '^every (\d+) ?(h|hours?)$' { return @('/SC', 'HOURLY', '/MO', $Matches[1]) }
    '^weekly ([a-z,]+) (\d{1,2}):(\d{2})$' { return @('/SC', 'WEEKLY', '/D', ($Matches[1].ToUpperInvariant() -replace '([A-Z]{3})[A-Z]*', '$1'), '/ST', (& $hhmm $Matches[2] $Matches[3])) }
  }
  $f = @($w -split '\s+')
  if ($f.Count -ne 5) { Die "`"$when`" isn't a time qc understands. Use cron like `"0 4 * * *`" (minute hour day month weekday), @daily, @hourly, @logon, `"daily 04:00`", `"every 5 min`" or `"weekly mon,thu 04:00`"" }
  $m = $f[0]; $h = $f[1]; $dom = $f[2]; $mon = $f[3]; $dow = $f[4]
  if ($mon -ne '*') { Die "schedules for certain months aren't supported on Windows. Use a day of the month or week instead" }
  if ($m -match '^\*/(\d+)$' -and $h -eq '*' -and $dom -eq '*' -and $dow -eq '*') { return @('/SC', 'MINUTE', '/MO', $Matches[1]) }
  if ($m -eq '*' -and $h -eq '*' -and $dom -eq '*' -and $dow -eq '*') { return @('/SC', 'MINUTE', '/MO', '1') }
  if ($m -match '^\d+$' -and $h -eq '*' -and $dom -eq '*' -and $dow -eq '*') { return @('/SC', 'HOURLY', '/ST', (& $hhmm 0 $m)) }
  if ($m -match '^\d+$' -and $h -match '^\*/(\d+)$' -and $dom -eq '*' -and $dow -eq '*') { return @('/SC', 'HOURLY', '/MO', $Matches[1], '/ST', (& $hhmm 0 $m)) }
  if ($m -match '^\d+$' -and $h -match '^\d+$') {
    if ($dom -eq '*' -and $dow -eq '*') { return @('/SC', 'DAILY', '/ST', (& $hhmm $h $m)) }
    if ($dom -eq '*') {
      $days = @()
      foreach ($part in ($dow -split ',')) {
        if ($part -match '^(\d)-(\d)$') { for ($d = [int]$Matches[1]; $d -le [int]$Matches[2]; $d++) { $days += $dayNames[$d] } }
        elseif ($part -match '^\d$') { $days += $dayNames[[int]$part] }
        elseif ($part -match '^[a-z]{3}') { $days += $part.Substring(0, 3).ToUpperInvariant() }
        else { Die "`"$dow`" isn't a day of the week qc understands" }
      }
      return @('/SC', 'WEEKLY', '/D', (($days | Select-Object -Unique) -join ','), '/ST', (& $hhmm $h $m))
    }
    if ($dow -eq '*' -and $dom -match '^[\d,]+$') { return @('/SC', 'MONTHLY', '/D', $dom, '/ST', (& $hhmm $h $m)) }
  }
  Die "`"$when`" is a cron time Windows' Task Scheduler can't follow exactly. Try `"daily 04:00`", `"every 15 min`" or `"weekly mon 04:00`""
}
function Schtasks($a) {
  Load-Runner; $rc = 0
  $o = [QcRunner]::Capture('schtasks.exe', [string[]]$a, '', 30, [ref]$rc)
  return [pscustomobject]@{ Rc = $rc; Out = $o }
}
function Add-Schedule([string]$tag, [string]$when, $qcWords, [string]$desc) {
  if (-not $IsWin) { Die 'schedules on this computer need Windows (qc on a Mac or Linux uses cron)' }
  $trigger = Cron-ToTrigger $when
  State-Init
  $d = Join-Path $QcState 'schedules'; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  $logd = Join-Path $QcState 'logs'; if (-not (Test-Path $logd)) { New-Item -ItemType Directory -Force -Path $logd | Out-Null }
  $id = Slugify $tag; if (-not $id) { $id = 'job' }
  $tn = "\qc\$id"
  $cmdf = Join-Path $d "$id.cmd"; $vbs = Join-Path $d "$id.vbs"; $log = Join-Path $logd 'schedule.log'
  $q = Qc-Cmd
  $line = if ($q.EndsWith('.cmd')) { "call `"$q`"" } else { "`"$PsExe`" -NoProfile -ExecutionPolicy Bypass -File `"$q`"" }
  $words = (@($qcWords | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' })) -join ' '
  [IO.File]::WriteAllText($cmdf, "@echo off`r`nchcp 65001 >nul`r`nset QC_NO_NOTIFY=1`r`necho [%date% %time%] $desc >> `"$log`"`r`n$line $words >> `"$log`" 2>&1`r`n", (New-Object Text.UTF8Encoding $false))
  [IO.File]::WriteAllText($vbs, "CreateObject(`"WScript.Shell`").Run `"cmd /c `"`"$cmdf`"`"`", 0, True`r`n", [Text.Encoding]::ASCII)
  $a = @('/Create', '/F', '/TN', $tn, '/TR', "wscript.exe //B //Nologo `"$vbs`"") + $trigger
  $r = Schtasks $a
  if ($r.Rc -ne 0) { Die "Windows' Task Scheduler didn't take it: $($r.Out.Trim())" }
  $keep = @(Read-Lines (Schedule-Index) | Where-Object { -not $_.StartsWith("$id$TAB") })
  Write-Lines (Schedule-Index) ($keep + @("$id$TAB$when$TAB$desc"))
  return $tn
}
function Schedule-Internal([string]$tag, [string]$when, $words) {
  [void](Add-Schedule "@$tag" $when $words "qc $($words -join ' ')")
  Note "qc will run 'qc $($words -join ' ')' at `"$when`". See: qc schedule list"
}
function Unschedule-Tag([string]$tag) {
  $id = Slugify $tag; if (-not $id) { $id = 'job' }
  if ($IsWin) { [void](Schtasks @('/Delete', '/F', '/TN', "\qc\$id")) }
  $d = Join-Path $QcState 'schedules'
  Remove-Item -LiteralPath (Join-Path $d "$id.cmd"), (Join-Path $d "$id.vbs") -Force -ErrorAction SilentlyContinue
  Write-Lines (Schedule-Index) @(Read-Lines (Schedule-Index) | Where-Object { -not $_.StartsWith("$id$TAB") })
}
function Cmd-Schedule($words) {
  $proj = if ($words.Count) { $words[0] } else { '' }
  if ($proj -eq 'sample') { Schedule-Internal 'sample' $(if ($words.Count -gt 1) { $words[1] } else { '*/5 * * * *' }) @('sample'); return }
  if (-not $proj -or $proj -eq 'list') {
    $all = @(Read-Lines (Schedule-Index) | Where-Object { $_ })
    if ($all.Count -eq 0) { Out-Line 'Nothing scheduled. Add one with: qc schedule <project> <number> "0 4 * * *"   (or "daily 04:00")'; return }
    for ($i = 0; $i -lt $all.Count; $i++) { $x = $all[$i].Split("`t"); Out-Line ('{0,3}  {1,-16} {2}' -f ($i + 1), $x[1], $x[2]) }
    Out-Line "$($CDim)Output goes to $(Join-Path (Join-Path $QcState 'logs') 'schedule.log'). The tasks are in Task Scheduler, in the folder qc.$CR"
    return
  }
  if ($words.Count -lt 3) { Die 'usage: qc schedule <project> <number|label> "<when>"   e.g. "0 4 * * *" or "daily 04:00" = every day at 04:00, "every 15 min", @hourly, @logon' }
  $p = Open-Project $proj; $c = $p.Cmds[(Find-CmdIndex $p $words[1])]
  foreach ($ph in (Placeholders $c.Body)) { if (-not $ph.Default -or $ph.Default.StartsWith('pick:')) { Die "`"$($c.Label)`" asks for {{$($ph.Name)}}, which needs a default ({{$($ph.Name):value}}) to run on a schedule" } }
  $tn = Add-Schedule "$($p.Slug)-$($c.Label)" $words[2] @('-y', 'run-file', $p.File, $c.Label) "$($p.Slug) > $($c.Label)"
  Log-Change 'schedule' $p.Slug "$($c.Label) ($($words[2]))"
  Note "scheduled `"$($c.Label)`" ($($words[2])). Output goes to $(Join-Path (Join-Path $QcState 'logs') 'schedule.log'). See all with: qc schedule list"
}
function Cmd-Unschedule([string]$n) {
  if (-not (IsNumber $n)) { Die 'usage: qc unschedule <number from qc schedule list>' }
  $all = @(Read-Lines (Schedule-Index) | Where-Object { $_ })
  if ([int]$n -lt 1 -or [int]$n -gt $all.Count) { Die "there's no schedule number $n. See: qc schedule list" }
  $id = $all[[int]$n - 1].Split("`t")[0]
  if ($IsWin) { [void](Schtasks @('/Delete', '/F', '/TN', "\qc\$id")) }
  $d = Join-Path $QcState 'schedules'
  Remove-Item -LiteralPath (Join-Path $d "$id.cmd"), (Join-Path $d "$id.vbs") -Force -ErrorAction SilentlyContinue
  Write-Lines (Schedule-Index) @(for ($i = 0; $i -lt $all.Count; $i++) { if ($i -ne [int]$n - 1) { $all[$i] } })
  Note "removed schedule $n"
}

# ---------------------------------------------------------------- sync, mcp, rcon, doctor, update
function Git { & git -C $QcProjects @args; return $LASTEXITCODE }
function Cmd-Sync($words) {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'qc sync needs git (winget install Git.Git)' }
  if (-not (Test-Path $QcProjects)) { New-Item -ItemType Directory -Force -Path $QcProjects | Out-Null }
  $me = Who; $host2 = [Environment]::MachineName
  if ($words.Count -ge 1 -and $words[0] -eq 'init') {
    if ($words.Count -lt 2) { Die 'usage: qc sync init <git repository address>   (make an empty private repository first)' }
    if (-not (Test-Path (Join-Path $QcProjects '.git'))) { [void](Git init -q); [void](Git checkout -q -b main 2>$null) }
    [void](Git remote remove origin 2>$null)
    if ((Git remote add origin $words[1]) -ne 0) { Die "couldn't add the repository" }
    [void](Git add -A); [void](Git -c "user.name=$me" -c 'user.email=qc@localhost' commit -qm "qc projects from $host2" 2>$null)
    if ((Git ls-remote --exit-code origin main 2>$null) -eq 0) {
      if ((Git -c "user.name=$me" -c 'user.email=qc@localhost' pull -q --rebase origin main 2>$null) -ne 0) {
        if ((Git -c "user.name=$me" -c 'user.email=qc@localhost' pull -q --no-rebase --allow-unrelated-histories origin main) -ne 0) { Die "couldn't merge with the repository. Fix it in $QcProjects, then run qc sync" }
      }
    }
    if ((Git push -q -u origin main) -ne 0) { Die "couldn't push to $($words[1])" }
    Note "projects are synced with $($words[1]). Run qc sync on each computer to stay up to date."
    return
  }
  if (-not (Test-Path (Join-Path $QcProjects '.git'))) { Die "sync isn't set up yet. Run: qc sync init <git repository address>" }
  [void](Git add -A)
  if ((Git diff --cached --quiet) -ne 0) { [void](Git -c "user.name=$me" -c 'user.email=qc@localhost' commit -qm "qc projects from $host2") }
  if ((Git -c "user.name=$me" -c 'user.email=qc@localhost' pull -q --rebase) -ne 0) { Die "couldn't get changes from your other computers. Fix it in $QcProjects" }
  if ((Git push -q) -ne 0) { Die "couldn't send your changes" }
  Note 'projects synced'
}
function Find-Python {
  foreach ($c in @('py', 'python3', 'python')) {
    $g = Get-Command $c -ErrorAction SilentlyContinue
    if ($g -and $g.Source -notmatch 'WindowsApps\\python') { if ($c -eq 'py') { return ,@($g.Source, '-3') } else { return ,@($g.Source) } }
  }
  return $null
}
function Cmd-Mcp {
  $f = ''
  foreach ($x in @((Join-Path $QcSelfDir 'mcp/qc_mcp.py'), (Join-Path (Split-Path -Parent $QcSelfDir) 'mcp/qc_mcp.py'), (Join-Path $QcHome 'mcp/qc_mcp.py'))) { if (Test-Path -LiteralPath $x) { $f = $x; break } }
  if (-not $f) { Die "can't find qc_mcp.py. Reinstall qc with windows\install.ps1." }
  $py = Find-Python
  if (-not $py) { Die 'the MCP server needs Python 3 (winget install Python.Python.3.12)' }
  $env:QC_CMD = (ConvertTo-Json -InputObject @($PsExe, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $QcSelf) -Compress)
  $env:PYTHONUTF8 = '1'
  & $py[0] @($py | Select-Object -Skip 1) $f
  exit $LASTEXITCODE
}
function Cmd-Rcon($words) {
  if ($words.Count -lt 2) { Die 'usage: qc rcon <project> <minecraft command>   e.g. qc rcon skybound say hello' }
  $p = Open-Project $words[0]
  $text = ($words | Select-Object -Skip 1) -join ' '
  if ($DryRun) { Out-Line "(dry run, nothing sent) would send over RCON to $($p.Title): $text"; return }
  $r = Build-Run $p $text (Cmd-Dir $p $null) $true ([ordered]@{}) ([ordered]@{}) @()
  exit (Invoke-Built $r '' 0 $false)
}
function Cmd-Doctor {
  Out-Line "$($CB)qc $QcVersion for Windows$CR  ($QcSelf)"
  Out-Line "PowerShell: $($PSVersionTable.PSVersion) ($(if ($PSVersionTable.PSEdition) { $PSVersionTable.PSEdition } else { 'Desktop' }))  $PsExe"
  Out-Line "system:     $([Environment]::OSVersion.VersionString)"
  Out-Line "terminal:   $(if ($env:WT_SESSION) { 'Windows Terminal' } elseif ($env:TERM_PROGRAM) { $env:TERM_PROGRAM } else { 'console' })  (clicks in the menu work on Mac and Linux; here use numbers or arrows)"
  $ok = "$($CGrn)ok$CR"; $no = "$($CYel)--$CR"
  Out-Line 'tools:'
  $tools = [ordered]@{ ssh = 'needed for host = ... (Settings > System > Optional features > OpenSSH Client)'; scp = 'needed for qc push and pull'; git = 'needed for qc sync (winget install Git.Git)'; bash = 'needed for shell = bash (Git for Windows or WSL)'; python = 'needed for the MCP server (qc mcp)'; wsl = 'optional: the full Linux qc'; winget = 'optional: installs the tools above' }
  foreach ($t in $tools.Keys) {
    $found = if ($t -eq 'python') { [bool](Find-Python) } elseif ($t -eq 'bash') { [bool](Get-Command bash -ErrorAction SilentlyContinue) -or ($IsWin -and (Test-Path "$env:ProgramFiles\Git\bin\bash.exe")) } else { [bool](Get-Command $t -ErrorAction SilentlyContinue) }
    if ($found) { Out-Line "  $ok $t" } else { Out-Line "  $no $t ($($tools[$t]))" }
  }
  $onPath = ($env:PATH -split [IO.Path]::PathSeparator) -contains $QcSelfDir
  if ($onPath) { Out-Line "PATH:       $ok $QcSelfDir is on your PATH (qc works in cmd too)" } else { Out-Line "PATH:       $no $QcSelfDir isn't on your PATH, so only PowerShell knows qc" }
  Out-Line "projects:   $QcProjects"
  Out-Line "state:      $QcState"
  Out-Line ''
  [void](Cmd-Check)
}
function Update-CheckBg {
  if ($env:QC_NO_UPDATE_CHECK -eq '1') { return }
  State-Init
  $f = Join-Path $QcState 'update-check'
  if ((Test-Path -LiteralPath $f) -and ((Get-Date) - (Get-Item -LiteralPath $f).LastWriteTime).TotalHours -lt 24) { return }
  [IO.File]::WriteAllText($f, (Now))
  $latest = Join-Path $QcState 'latest'
  $ps = "try { `$t = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 8 -Uri 'https://raw.githubusercontent.com/$QcRepo/main/windows/qc.ps1').Content; if (`$t -match `"\`$QcVersion = '([0-9.]+)'`") { [IO.File]::WriteAllText('$latest', `$Matches[1]) } } catch { }"
  $sp = @{ FilePath = $PsExe; ArgumentList = @('-NoProfile', '-NonInteractive', '-Command', $ps) }
  if ($IsWin) { $sp['WindowStyle'] = 'Hidden' }
  try { Start-Process @sp | Out-Null } catch { }
}
function Update-Notice {
  $f = Join-Path $QcState 'latest'
  if (-not (Test-Path -LiteralPath $f)) { return '' }
  $v = ([IO.File]::ReadAllText($f)).Trim()
  if (Ver-Gt $v $QcVersion) { return "qc $v is out (you have $QcVersion). Update with: qc update" }
  return ''
}
function Changes-Since([string]$text, [string]$old) {
  $out = @(); $show = $false
  foreach ($l in ($text -split "`n")) { if ($l -match '^## ([0-9.]+)') { $show = Ver-Gt $Matches[1] $old }; if ($show) { $out += $l.TrimEnd("`r") } }
  return $out
}
function Cmd-Update {
  $raw = "https://raw.githubusercontent.com/$QcRepo/main"
  try { $t = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 15 -Uri "$raw/windows/qc.ps1" -ErrorAction Stop).Content } catch { Die "couldn't reach github.com/$QcRepo to look for a newer qc" }
  if ($t -notmatch "\`$QcVersion = '([0-9.]+)'") { Die "couldn't read the newest version number" }
  $latest = $Matches[1]
  State-Init; [IO.File]::WriteAllText((Join-Path $QcState 'latest'), $latest); [IO.File]::WriteAllText((Join-Path $QcState 'update-check'), (Now))
  if (-not (Ver-Gt $latest $QcVersion)) { Out-Line "You have the newest qc ($QcVersion)."; return }
  Out-Line "qc $latest is out. You have $QcVersion. What changed:"
  try { $cl = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 15 -Uri "$raw/CHANGELOG.md").Content; foreach ($l in (Changes-Since $cl $QcVersion | Select-Object -First 40)) { Out-Line "  $l" } } catch { }
  if ($OptCheck) { Out-Line 'Update with: qc update'; return }
  if ((Interactive) -and -not $Yes) { $a = Read-Host "Install qc $latest now? [y/N]"; if ($a -notmatch '^(y|yes)$') { Out-Line 'Cancelled.'; return } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("qc-update-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$QcRepo/archive/refs/heads/main.zip" -OutFile (Join-Path $tmp 'qc.zip') -ErrorAction Stop
    Expand-Archive -LiteralPath (Join-Path $tmp 'qc.zip') -DestinationPath $tmp -Force
    $inst = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'install.ps1' | Where-Object { $_.Directory.Name -eq 'windows' } | Select-Object -First 1
    if (-not $inst) { Die "the download didn't have windows\install.ps1" }
    $env:QC_BIN = $QcSelfDir
    & $PsExe -NoProfile -ExecutionPolicy Bypass -File $inst.FullName -Update
  } catch { Die "the update failed: $($_.Exception.Message)" }
  finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------------- tab completion, guide, help
function Cmd-Completion([string]$which) {
  $subs = 'list new add rm show edit path guide history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table save learn hosts push pull ping dash chart sample alerts uptime backups last secret note undo share get plugins colorlog help'
  Out-Line @"
# qc tab completion and the qc save helper for PowerShell
function qc {
  # qc save gets the command you ran just before it
  if (`$args.Count -and `$args[0] -eq 'save' -and -not `$env:QC_LAST_CMD) { `$h = Get-History -Count 1; if (`$h) { `$env:QC_LAST_CMD = `$h.CommandLine } }
  # PowerShell drops a bare -- before qc sees it, so qc is told how many words came after it
  try {
    `$ast = [System.Management.Automation.Language.Parser]::ParseInput(`$MyInvocation.Line, [ref]`$null, [ref]`$null)
    `$col = `$MyInvocation.OffsetInLine
    `$c = `$ast.FindAll({ `$args[0] -is [System.Management.Automation.Language.CommandAst] -and `$args[0].GetCommandName() -eq 'qc' }, `$true) | Where-Object { `$_.Extent.StartColumnNumber -eq `$col } | Select-Object -First 1
    if (`$c) { `$el = @(`$c.CommandElements); for (`$i = 1; `$i -lt `$el.Count; `$i++) { if (`$el[`$i].Extent.Text -eq '--') { `$env:QC_DD = [string](`$el.Count - `$i - 1); break } } }
  } catch { }
  # The words go to qc in QC_ARGV, exactly as typed: Windows PowerShell 5.1 would pass
  # a " inside a word, or an empty word, to a program wrongly
  `$env:QC_ARGV = 'v1:' + `$args.Count + ':' + ((@(`$args) | ForEach-Object { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]`$_)) }) -join ',')
  # qc runs as its own program, so its output can be piped (qc list --json | ConvertFrom-Json)
  try { & '$PsExe' -NoProfile -NoLogo -ExecutionPolicy Bypass -File '$QcSelf' } finally { Remove-Item env:QC_LAST_CMD, env:QC_DD, env:QC_ARGV -ErrorAction SilentlyContinue }
}
Register-ArgumentCompleter -Native -CommandName qc, qc.cmd, qc.ps1 -ScriptBlock {
  param(`$word, `$ast, `$cursor)
  `$w = @(`$ast.CommandElements | Select-Object -Skip 1 | ForEach-Object { `$_.Extent.Text } | Where-Object { -not `$_.StartsWith('-') })
  if (`$word -and `$w.Count -and `$w[-1] -eq `$word) { `$w = @(`$w | Select-Object -SkipLast 1) }
  `$subs = '$subs' -split ' '
  `$two = 'list ls show rm fav edit path status rcon schedule add note share last dash chart backups undo sample'.Split(' ')
  `$hostish = 'push pull ping'.Split(' ')
  `$qcx = { & '$PsExe' -NoProfile -NoLogo -ExecutionPolicy Bypass -File '$QcSelf' __complete @args 2>`$null }
  `$res = @()
  if (`$w.Count -eq 0) { `$res = @(& `$qcx projects) + `$subs }
  elseif (`$w.Count -eq 1 -and `$two -contains `$w[0]) { `$res = @(& `$qcx projects) }
  elseif (`$w.Count -eq 1 -and `$hostish -contains `$w[0]) { `$res = @(& `$qcx projects) + @(& `$qcx hosts) }
  elseif (`$w.Count -eq 1 -and `$subs -notcontains `$w[0]) { `$res = @(& `$qcx commands `$w[0]) }
  elseif (`$w.Count -eq 2 -and ('show', 'rm', 'fav', 'schedule', 'last') -contains `$w[0]) { `$res = @(& `$qcx commands `$w[1]) }
  foreach (`$r in `$res) {
    `$x = `$r.Split("``t", 2); `$v = `$x[0]; `$tip = if (`$x.Count -gt 1) { `$x[1] } else { `$v }
    if (`$v -like "`$word*") { [System.Management.Automation.CompletionResult]::new(`$v, `$v, 'ParameterValue', `$tip) }
  }
}
"@
}
function Cmd-Complete($words) {   # hidden helper for tab completion (never asks anything)
  $projects = Get-Projects
  switch ($(if ($words.Count) { $words[0] } else { '' })) {
    'projects' { foreach ($e in $projects) { if ($e.Slug -ne '.') { Out-Line "$($e.Slug)$TAB$($e.Title)" } } }
    'hosts' { foreach ($h in (Host-Entries)) { Out-Line "$($h.Name)$TAB$($h.Target)" }; foreach ($n in (Ssh-ConfigNames)) { Out-Line $n } }
    'commands' {
      if ($words.Count -lt 2) { return }
      $i = -1; foreach ($k in 0..($projects.Count - 1)) { if ($projects.Count -and $projects[$k].Slug -eq $words[1]) { $i = $k } }
      if ($i -lt 0 -or -not $projects[$i].Trusted) { return }
      $p = Read-Project $projects[$i].File
      for ($k = 0; $k -lt $p.Cmds.Count; $k++) { Out-Line "$($k + 1)$TAB$($p.Cmds[$k].Label)" }
    }
  }
}
function Cmd-Guide {
  $g = ''
  foreach ($x in @((Join-Path $QcHome 'AI_GUIDE.md'), (Join-Path (Split-Path -Parent $QcSelfDir) 'AI_GUIDE.md'), (Join-Path $QcSelfDir 'AI_GUIDE.md'))) { if (Test-Path -LiteralPath $x) { $g = $x; break } }
  if ($g) { [Console]::Out.Write([IO.File]::ReadAllText($g)) } else { Out-Line 'See AI_GUIDE.md in https://github.com/Protto2010/QC' }
  Out-Line @'

## On Windows

- This is qc for Windows (PowerShell). Commands of a project run in
  PowerShell on this computer, unless the project says "shell = bash" (Git
  Bash or WSL) or "shell = cmd". A project with "host = ..." runs its commands
  over SSH with bash, exactly like qc on a Mac.
- {{name}} values reach PowerShell commands as ${env:QC_VAL_name}, so write
  commands with {{name}} as usual; quotes in a value can't break a command.
- PowerShell removes a bare -- from what you type, but qc still sees it when
  you run qc from PowerShell with the qc function (qc completion powershell),
  from cmd (qc.cmd) or from another program. "---" works everywhere too.
- Projects: %USERPROFILE%\.config\qc\projects. History, saved output, logs:
  %LOCALAPPDATA%\qc. Schedules are tasks in Task Scheduler, folder "qc".
'@
}
function Cmd-Help {
  Out-Line @"
$($CB)qc$CR - quick commands for Windows (version $QcVersion)

  qc                         open the menu: pick a project, then a command
  qc <project>               open one project's commands
  qc <project> <n|label> [name=value ...]
                             run a command right away (e.g. qc skybound 1)
  qc -n <project> <n>        dry run: show exactly what would run, run nothing
  qc -t <project> <n>        show this run's output as a table
  qc -w 2 <project> <n>      run it every 2 seconds and redraw (q stops)
  qc <project> <n> -- words  pass extra words on to the command
  qc last [project] [n]      show what a command printed last time
  qc again                   run the last command again
  qc list [project] [--json] print projects and their numbered commands
  qc show <project> <n>      print a command without running it

  Adding
  qc save [project] ["Label"]   save the command you just ran (asks only for a label)
  qc learn [--min 3]         find commands you type often and offer to save them
  qc new <name> ["Title"] [folder] [--template T] [--host user@pc]
  qc add <project> "Label" "command"   (- reads the command from the pipeline)
         options: --ask --background --rcon --table --log --dash --desc "..."
                  --section "..." --key r --then "2, 3" --timeout 5m --retry 2
                  --watch 2 --by "name"
  qc rm <project> <n|label>  remove a command
  qc import [project] [folder]   commands from package.json, Makefile, compose, .sln...
  qc templates               ready-made projects (Minecraft, Windows services, Docker...)
  qc edit [project]          open a project file in your editor

  Everyday
  qc history [n]   qc recent   qc fav <project> <n>   qc status [project]
  qc rcon <project> <minecraft command>
  qc table [file]            draw CSV, tabs, | rows, JSON or column output as a table
         e.g. docker ps | qc table    Get-Process | ConvertTo-Json | qc table
         options: --sort col -r --cols a,b --where cpu>50 --warn cpu>80
                  --good status=up --bars cpu --total --title T --sep X
                  --no-header --ascii --plain --out csv|tsv|md|json
                  --save file.csv --copy

  Watching
  qc dash [project] [--every 5]   live dashboard (status, charts, tables)
  qc chart [project]   qc sample   small charts of "metric name = command"
  qc uptime   qc backups [project]   qc alerts on|off (a Windows notice when a server goes down)
  command | qc colorlog      errors red, warnings yellow

  Other computers
  qc hosts [add <name> <user@address> [ssh options] | rm <name>]
  qc ping [host]   qc push <project|host> <file> [path]   qc pull <project|host> <path> [here]
  (a project with "hosts = pc, vm" runs each command on all of them)

  Safety and sharing
  qc secret set|rm|list [name]   use in commands as {{secret:name}} (encrypted with your Windows login)
  qc note <project> ["text"]     qc undo [project]
  qc share <project> [file|--gist]   qc get <file|link> [name]
  qc plugins [new <name>]        your own qc <name> commands
  qc schedule <project> <n> "daily 04:00"   qc schedule list   qc unschedule <n>
  qc sync init <git address>   qc sync

  Upkeep
  qc check   qc doctor   qc log   qc trust   qc update [--check]   qc path [project]
  qc completion powershell   qc mcp   qc guide (the format, for AIs)

  In the menu: type the number (it runs at once), or use the arrow keys and
  Enter. / searches, b goes back, * marks a favorite, t shows tables, q quits.

  Projects live in: $QcProjects
  A .qc file in the current folder shows up as project "." once you trust it.
  Settings: QC_HOME, QC_STATE, QC_STAY=1, QC_SHELL, QC_NOTIFY_AFTER (seconds, default 20), NO_COLOR=1.
"@
}

# ---------------------------------------------------------------- main
$Yes = $false; $DryRun = $false; $Json = $false; $Ask = $false; $OptBg = $false; $OptRcon = $false; $TrustFlag = $false; $OptTable = $false
$OptWatch = $null; $OptTimeout = $null; $OptHosts = ''; $OptGist = $false; $OptAlert = $false; $OptCheck = $false
$OptKey = ''; $OptThen = ''; $OptRetry = ''; $OptLog = $false; $OptDash = $false; $OptDesc = ''; $OptSection = ''; $OptTemplate = ''; $OptHost = ''
$Words = New-Object Collections.Generic.List[string]; $DDAt = -1; $Extra = @()
# PowerShell drops a bare "--"; the qc function in your profile says how many words came after it
$argList = @($Rest | ForEach-Object { [string]$_ })
if ($env:QC_ARGV -match '^v1:(\d+):(.*)$' -and $argList.Count -eq 0) {   # words from the qc helper, exactly as typed
  $n = [int]$Matches[1]; $parts = $Matches[2].Split(',')
  $argList = @(for ($k = 0; $k -lt $n; $k++) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($parts[$k])) })
}
Remove-Item env:QC_ARGV -ErrorAction SilentlyContinue
if ($env:QC_DD -match '^\d+$' -and $argList -notcontains '--' -and $argList -notcontains '---') {
  $k = $argList.Count - [int]$env:QC_DD
  if ($k -ge 0 -and $k -le $argList.Count) { $argList = @($argList | Select-Object -First $k) + @('--') + @($argList | Select-Object -Skip $k) }
}
Remove-Item env:QC_DD -ErrorAction SilentlyContinue
for ($i = 0; $i -lt $argList.Count; $i++) {
  $a = $argList[$i]
  $val = { $script:i++; if ($script:i -ge $argList.Count) { Die "$a needs a value" }; return $argList[$script:i] }
  switch -Regex ($a) {
    '^(-y|--yes)$' { $Yes = $true; continue }
    '^(-n|--dry-run)$' { $DryRun = $true; continue }
    '^(--json|-json)$' { $Json = $true; continue }
    '^(--ask|-ask|--confirm)$' { $Ask = $true; continue }
    '^(--background|--bg)$' { $OptBg = $true; continue }
    '^--rcon$' { $OptRcon = $true; continue }
    '^(-t|--table)$' { $OptTable = $true; continue }
    '^--trust$' { $TrustFlag = $true; continue }
    '^(--desc|--description)$' { $i++; $OptDesc = $argList[$i]; continue }
    '^--section$' { $i++; $OptSection = $argList[$i]; continue }
    '^--template$' { $i++; $OptTemplate = $argList[$i]; continue }
    '^--host$' { $i++; $OptHost = $argList[$i]; continue }
    '^--by$' { $i++; $env:QC_BY = $argList[$i]; continue }
    '^(--watch|-w)$' { $i++; $OptWatch = Parse-Duration $(if ($i -lt $argList.Count) { $argList[$i] } else { '2' }); if ($null -eq $OptWatch) { Die '--watch takes seconds, like --watch 2' }; continue }
    '^--timeout$' { $i++; $OptTimeout = Parse-Duration $argList[$i]; if ($null -eq $OptTimeout) { Die '--timeout takes a time like 30s or 5m' }; continue }
    '^--hosts$' { $i++; $OptHosts = $argList[$i]; continue }
    '^--gist$' { $OptGist = $true; continue }
    '^--key$' { $i++; $OptKey = $argList[$i].ToLowerInvariant(); continue }
    '^--then$' { $i++; $OptThen = $argList[$i]; continue }
    '^--retry$' { $i++; $OptRetry = $argList[$i]; if (-not (IsNumber $OptRetry)) { Die '--retry takes a number' }; continue }
    '^--log$' { $OptLog = $true; continue }
    '^--dash$' { $OptDash = $true; continue }
    '^--alert$' { $OptAlert = $true; continue }
    '^--check$' { $OptCheck = $true; continue }
    '^(--|---)$' { $DDAt = $Words.Count; for ($j = $i + 1; $j -lt $argList.Count; $j++) { $Words.Add($argList[$j]) }; $i = $argList.Count; continue }
    default { $Words.Add($a) }
  }
}
# "qc -- project n -- words" (how programs call qc): a second -- starts the words for the command
if ($DDAt -ge 0 -and $DDAt -lt 2) {
  for ($k = 2; $k -lt $Words.Count; $k++) { if ($Words[$k] -eq '--' -or $Words[$k] -eq '---') { $DDAt = $k; $Words.RemoveAt($k); break } }
}
$W = @($Words)
$first = if ($W.Count) { $W[0] } else { '' }
$w1 = if ($W.Count -gt 1) { $W[1] } else { '' }
$w2 = if ($W.Count -gt 2) { $W[2] } else { '' }
$restW = @($W | Select-Object -Skip 1)
switch -Regex ($first) {
  '^$' { if (Interactive) { Start-Interactive '' } else { Cmd-List '' }; break }
  '^(-h|--help|help)$' { Cmd-Help; break }
  '^(-v|--version|version)$' { Out-Line "qc $QcVersion (Windows)"; break }
  '^(list|ls)$' { Cmd-List $w1; break }
  '^new$' { New-QcProject $w1 $w2 $(if ($W.Count -gt 3) { $W[3] } else { '' }); break }
  '^add$' { Cmd-Add $w1 $w2 $(if ($W.Count -gt 3) { $W[3] } else { '' }); break }
  '^(rm|remove)$' { Cmd-Rm $w1 $w2; break }
  '^show$' { if (-not $w1 -or -not $w2) { Die 'usage: qc show <project> <number|label>' }; $p = Open-Project $w1; Out-Line $p.Cmds[(Find-CmdIndex $p $w2)].Body; break }
  '^guide$' { Cmd-Guide; break }
  '^history$' { Cmd-History $w1; break }
  '^again$' { Cmd-Again; break }
  '^recent$' { Cmd-Recent; break }
  '^fav$' { Cmd-Fav $w1 $w2; break }
  '^status$' { Cmd-Status $w1; break }
  '^check$' { exit (Cmd-Check) }
  '^trust$' { Cmd-Trust $w1; break }
  '^import$' { Cmd-Import $restW; break }
  '^templates$' { Cmd-Templates; break }
  '^completion$' { Cmd-Completion $w1; break }
  '^__complete$' { Cmd-Complete $restW; break }
  '^doctor$' { Cmd-Doctor; break }
  '^update$' { Cmd-Update; break }
  '^(hosts|host)$' { Cmd-Hosts $restW; break }
  '^push$' { Cmd-Push $restW; break }
  '^pull$' { Cmd-Pull $restW; break }
  '^ping$' { Cmd-Ping $w1; break }
  '^(dash|dashboard)$' { Cmd-Dash $restW; break }
  '^(chart|charts)$' { Cmd-Chart $w1; break }
  '^sample$' { Cmd-Sample $w1; break }
  '^alerts$' { Cmd-Alerts $restW; break }
  '^uptime$' { Cmd-Uptime; break }
  '^backups$' { exit (Cmd-Backups $w1) }
  '^last$' { Cmd-Last $w1 $w2; break }
  '^(secret|secrets)$' { Cmd-Secret $restW; break }
  '^(note|notes)$' { Cmd-Note $restW; break }
  '^undo$' { Cmd-Undo $w1; break }
  '^(share|export)$' { Cmd-Share $restW; break }
  '^get$' { Cmd-Get $restW; break }
  '^(plugins|plugin)$' { Cmd-Plugins $restW; break }
  '^(colorlog|logcolor|colors)$' { ColorLog-Text ([Console]::In.ReadToEnd()); break }
  '^save$' {
    if ($DDAt -ge 1) { $Extra = @($W | Select-Object -Skip $DDAt); $sw = @($W | Select-Object -First $DDAt | Select-Object -Skip 1) } else { $sw = $restW }
    Cmd-Save $sw; break
  }
  '^learn$' { Cmd-Learn $restW; break }
  '^schedule$' { Cmd-Schedule $restW; break }
  '^unschedule$' { Cmd-Unschedule $w1; break }
  '^sync$' { Cmd-Sync $restW; break }
  '^log$' { Cmd-Log $w1; break }
  '^mcp$' { Cmd-Mcp; break }
  '^rcon$' { Cmd-Rcon $restW; break }
  '^table$' {
    $o = @($restW); if ($DDAt -ge 1) { $o = @($W | Select-Object -Skip 1) }
    if ($Json) { $o += '--out'; $o += 'json' }
    $pos = @(); for ($k = 0; $k -lt $o.Count; $k++) { if ($o[$k] -match '^--(sep|sort|cols|columns|title|out|file|warn|good|ok|where|filter|bars|bar|save)$|^-[sf]$') { $k++; continue }; if (-not $o[$k].StartsWith('-') -or $o[$k] -eq '-') { $pos += $o[$k] } }
    if ($pos.Count -eq 0 -and [Console]::IsInputRedirected) {
      $text = [Console]::In.ReadToEnd(); $script:Json = $false; Show-Table -Text $text -Opts $o
    } else {
      if ($pos.Count -eq 0 -and -not ($o -contains '--file' -or $o -contains '-f')) { Die "usage: qc table [file]   or   command | qc table   or   qc table `"Name|Port`" `"mc|25565`"" }
      $script:Json = $false; Show-Table -Opts $o
    }
    break
  }
  '^path$' { if ($w1) { $pr = Get-Projects; Out-Line $pr[(Find-ProjectIndex $pr $w1)].File } else { Out-Line $QcProjects }; break }
  '^edit$' { if ($w1) { $pr = Get-Projects; Edit-File $pr[(Find-ProjectIndex $pr $w1)].File } else { if (-not (Test-Path $QcProjects)) { New-Item -ItemType Directory -Force -Path $QcProjects | Out-Null }; if ($IsWin) { Start-Process explorer.exe $QcProjects } else { Edit-File $QcProjects } }; break }
  '^run-file$' { $p = Open-ProjectFile $w1; exit (Run-Label $p $w2 ([ordered]@{})) }
  default {
    if ($first -eq 'run') { $W = @($W | Select-Object -Skip 1); if ($DDAt -gt 0) { $DDAt-- }; $first = if ($W.Count) { $W[0] } else { '' } }
    $projects = Get-Projects
    $isProj = $false
    foreach ($e in $projects) { if ($e.Slug.ToLowerInvariant() -eq $first.ToLowerInvariant() -or $e.Slug.ToLowerInvariant().StartsWith($first.ToLowerInvariant())) { $isProj = $true } }
    if ((IsNumber $first)) { $isProj = $true }
    $pl = Plugin-Path $first
    if ($pl -and -not $isProj) { Run-Plugin $pl @($W | Select-Object -Skip 1) }
    if ($W.Count -ge 2) {
      $p = Open-Project $W[0]; $ci = Find-CmdIndex $p $W[1]
      $rw = @($W | Select-Object -Skip 2)
      if ($DDAt -ge 2) { $Extra = @($W | Select-Object -Skip $DDAt); $rw = @($W | Select-Object -Skip 2 | Select-Object -First ($DDAt - 2)) }
      $vals = [ordered]@{}
      foreach ($x in $rw) { if ($x -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $vals[$Matches[1]] = $Matches[2] } else { Die "extra word '$x'. Values go like name=value, and words for the command go after --" } }
      exit (Run-Command $p $ci $vals $Extra)
    } elseif (Interactive) { Start-Interactive $first }
    else { Cmd-List $first }
  }
}
exit 0
