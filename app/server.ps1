# BeamHost: settings, the BeamMP-Server process, Windows Firewall and the router. ASCII only.
$SettingsFile = Join-Path $DataDir 'settings.json'
$SrvDir = Join-Path $DataDir 'server'
$SrvExe = Join-Path $SrvDir 'BeamMP-Server.exe'
$ModsOn = Join-Path $SrvDir 'Resources\Client'
New-Dir $ModsOn

$Settings = Load-JsonFile $SettingsFile
$defaults = [ordered]@{ key = ''; name = 'My BeamNG server'; description = ''; map = '/levels/gridmap_v2/info.json'; maxPlayers = 8; maxCars = 2; private = $true; guests = $true; port = 30814; tags = 'Freeroam'; router = $true; serverVersion = ''; info = $true; steamShare = $false }
foreach ($k in $defaults.Keys) { if (-not $Settings.ContainsKey($k)) { $Settings[$k] = $defaults[$k] } }
function Save-Settings { Save-JsonFile $SettingsFile $Settings }

function Test-Key([string]$k) { return $k -match '^[0-9A-Za-z]{8}-([0-9A-Za-z]{4}-){3}[0-9A-Za-z]{12}$' }

function Toml-Str([string]$s) {
  $s = [regex]::Replace($s, '[\x00-\x1f\x7f]+', ' ').Trim()
  return '"' + $s.Replace('\', '\\').Replace('"', '\"') + '"'
}
function Toml-Bool($b) { if ($b) { return 'true' } else { return 'false' } }

function Get-ConfigText {
  $s = $Settings
  return (@(
      '[General]'
      "AuthKey = $(Toml-Str $s['key'])"
      "Name = $(Toml-Str $s['name'])"
      "Description = $(Toml-Str $s['description'])"
      "Tags = $(Toml-Str $s['tags'])"
      "Map = $(Toml-Str $s['map'])"
      "Port = $([int]$s['port'])"
      "MaxPlayers = $([int]$s['maxPlayers'])"
      "MaxCars = $([int]$s['maxCars'])"
      "Private = $(Toml-Bool $s['private'])"
      "AllowGuests = $(Toml-Bool $s['guests'])"
      'LogChat = true'
      'Debug = false'
      "InformationPacket = $(Toml-Bool $s['info'])"
      'IP = "::"'
      'ResourceFolder = "Resources"'
      ''
      '[Misc]'
      'ImScaredOfUpdates = true'
      'UpdateReminderTime = "30s"'
    ) -join "`n") + "`n"
}

function Set-Number($body, [string]$k, [int]$min, [int]$max, [string]$label) {
  $v = G $body $k; if ($null -eq $v) { return }
  $n = 0
  if (-not [int]::TryParse([string]$v, [ref]$n) -or $n -lt $min -or $n -gt $max) { throw "$label must be a number from $min to $max." }
  $Settings[$k] = $n
}
function Update-Settings($body) {
  Set-Number $body 'maxPlayers' 1 100 'Player limit'
  Set-Number $body 'maxCars' 1 50 'Cars per player'
  Set-Number $body 'port' 1024 65535 'Port'
  $n = G $body 'name'; if ($null -ne $n) { $n = ([string]$n).Trim(); if (-not $n) { throw 'Give your server a name.' }; $Settings['name'] = $n.Substring(0, [Math]::Min($n.Length, 250)) }
  foreach ($k in 'description', 'tags') { $v = G $body $k; if ($null -ne $v) { $v = [string]$v; $Settings[$k] = $v.Substring(0, [Math]::Min($v.Length, 1000)) } }
  foreach ($k in 'private', 'router', 'info', 'steamShare') { $v = G $body $k; if ($null -ne $v) { $Settings[$k] = [bool]$v } }
  $own = Clean 's:120:' (G $body 'ownMap')   # a map typed by hand: BeamHost cannot check that it is there
  if ($own) {
    $id = ($own.Replace('\', '/') -replace '^.*levels/', '').Trim('/').Split('/')[0]
    if ($id -notmatch '^\w[\w.-]*$') { throw 'Type the map''s folder name, like small_island, or its path, like /levels/small_island/info.json.' }
    $Settings['map'] = $Settings['ownMap'] = "/levels/$id/info.json"
  }
  $m = G $body 'map'
  if ($null -ne $m) { if ([string]$m -notmatch '^/levels/[^/"\\]+/info\.json$') { throw 'That is not a map.' }; $Settings['map'] = [string]$m }
  $script:Stale = $true; Save-Settings
}

# ------------------------------------------------------------------ the server process
# C#: reads output on its own thread (a long upload must not stall the server), and a job object so Windows closes the
# server if BeamHost dies: it can never keep running unseen.
if (-not ('BeamProc' -as [type])) {
  Add-Type -TypeDefinition @'
using System; using System.Collections.Concurrent; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text;
public class BeamProc {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attr, string name);
  [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(IntPtr job, int cls, IntPtr info, int len);
  [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr proc);
  [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);
  static IntPtr job = MakeJob();
  static IntPtr MakeJob() {
    IntPtr j = CreateJobObject(IntPtr.Zero, null);
    int len = IntPtr.Size == 8 ? 144 : 112;               // JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    IntPtr p = Marshal.AllocHGlobal(len);
    Marshal.Copy(new byte[len], 0, p, len);
    Marshal.WriteInt32(p, 16, 0x2000);                    // LimitFlags = KILL_ON_JOB_CLOSE
    SetInformationJobObject(j, 9, p, len);
    Marshal.FreeHGlobal(p);
    return j;
  }
  public Process P;
  public ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
  public BeamProc(string exe, string dir) {
    var si = new ProcessStartInfo(exe) { WorkingDirectory = dir, UseShellExecute = false, CreateNoWindow = true,
      RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
      StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8 };
    P = new Process { StartInfo = si };
    P.OutputDataReceived += (s, e) => { if (e.Data != null) Lines.Enqueue(e.Data); };
    P.ErrorDataReceived += (s, e) => { if (e.Data != null) Lines.Enqueue(e.Data); };
    try { Console.InputEncoding = new UTF8Encoding(false); } catch {}   // else .NET may send a byte order mark before the first command
    P.Start();
    AssignProcessToJobObject(job, P.Handle);
    P.BeginOutputReadLine(); P.BeginErrorReadLine();
  }
  public void Send(string line) {
    byte[] b = new UTF8Encoding(false).GetBytes(line + "\n");
    P.StandardInput.BaseStream.Write(b, 0, b.Length); P.StandardInput.BaseStream.Flush();
  }
}
'@
}

$script:Srv = @{ state = 'stopped'; proc = $null; error = ''; warn = ''; players = (New-Object System.Collections.ArrayList); since = $null; check = $null; ran = ''; again = $false; stopBy = $null; listNext = $null; inList = $false; lastBad = '' }
$script:SrvLog = New-Object System.Collections.ArrayList
$script:LogSeq = 0

function Add-SrvLog([string]$kind, [string]$text, [string]$time = '') {
  if (-not $time) { $time = (Get-Date).ToString('HH:mm:ss') }
  $script:LogSeq++
  [void]$script:SrvLog.Add(@{ n = $script:LogSeq; t = $time; k = $kind; x = $text })
  if ($script:SrvLog.Count -gt 600) { $script:SrvLog.RemoveRange(0, 100) }
}

function Test-SrvUp { return $script:Srv.state -in @('starting', 'running', 'stopping') }

# one line the server printed
function Read-SrvLine([string]$line) {
  $s = $script:Srv
  $line = [regex]::Replace($line, '\x1b\[[0-9;]*[A-Za-z]', '').TrimEnd()
  if (-not $line) { return }
  if ($line.StartsWith('##BH ')) { if ($script:BhToken -and $line.StartsWith("##BH $script:BhToken {")) { try { Read-Plugin $line.Substring(6 + $script:BhToken.Length) } catch { Log "plugin: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } }; return }
  if ($line -match '^(> |lua( @\S+)?> )') { $s.inList = $false; return }   # the server repeating our own commands
  if ($line -match '^Name\s+ID\s+Cars$') { $s.players = New-Object System.Collections.ArrayList; $s.inList = $true; return }
  if ($line -eq 'No players online.') { $s.players = New-Object System.Collections.ArrayList; $s.inList = $false; return }
  if ($s.inList -and $line -notmatch '^\[\S+ \d\d:\d\d:\d\d\]' -and $line -match '^(.+?)\s+(\d+)\s+(\d+)$') { [void]$s.players.Add(@{ name = $matches[1]; id = [int]$matches[2]; cars = [int]$matches[3] }); return }
  $s.inList = $false
  if ($line -match '^(Attached to Lua|Detached from Lua|Mods reloaded)') { return }
  $time = ''; $kind = 'info'; $text = $line
  if ($text -match '^\[\S+ (\d\d:\d\d:\d\d)\]\s*(.*)$') { $time = $matches[1]; $text = $matches[2] }
  if ($text -match '^\[(INFO|WARN|ERROR|LUA ERROR|LUA WARN|LUA|CHAT|FATAL)\]\s?(.*)$') {
    $text = $matches[2]
    $kind = switch ($matches[1]) { 'CHAT' { 'chat' } { $_ -in 'WARN', 'LUA WARN' } { 'warn' } { $_ -in 'ERROR', 'LUA ERROR', 'FATAL' } { 'error' } default { 'info' } }
  }
  if ($kind -eq 'chat') { $text = $text -replace '^<Server> \(to everyone\)\s*', '<Server> ' }
  if ($kind -eq 'error' -and $s.state -eq 'stopping') { $kind = 'info' }   # closing its connections always prints errors
  if ($kind -eq 'chat') { Add-SrvLog $kind $text $time; return }   # players type this: never read it as a server message
  if ($text -match '^(ALL SYSTEMS STARTED SUCCESSFULLY|STARTUP NOT SUCCESSFUL)' -and $s.state -eq 'starting') {
    $s.state = 'running'; $s.since = Get-Date; $s.listNext = Get-Date
    if ($kind -eq 'error') { $s.warn = 'The server started, but a part of it had a problem. The log may say why.' }
  }
  elseif ($text -match 'Backend REFUSED the auth key\. Reason: (.*)') { $s.warn = "BeamMP did not accept your key ($($matches[1].Trim())). Check it in Settings, and that no other server is using it." }
  elseif ($text -match 'No AuthKey specified') { $s.lastBad = 'Your BeamMP key is missing. Add it in Settings.' }
  elseif ($text -match 'bind\(\) failed|Failed to bind') { $s.lastBad = "Port $($Settings['port']) is already in use. Close the other server, or pick another port in Settings." }
  elseif ($text -match 'Response from Server Check API: (.*)') { $s.check = @{ ok = ($kind -eq 'info'); text = $matches[1]; busy = $false } }
  elseif ($text -match 'Failed to parse Server Check API') { $s.check = @{ ok = $false; text = 'BeamMP''s check did not answer. Try again in a minute.'; busy = $false } }
  elseif ($kind -eq 'error' -and $s.state -eq 'starting') { $s.lastBad = $text }
  Add-SrvLog $kind $text $time
}

function Send-Srv([string]$line) {
  if (-not $script:Srv.proc -or $script:Srv.state -ne 'running') { throw 'The server is not running.' }
  $script:Srv.proc.Send([regex]::Replace($line, '[\x00-\x1f\x7f]+', ' ').Trim())
}

# by ID through the server's Lua console: its own kick command matches partial names, so "Bob" could kick "Bobby"
function Kick-Player([int]$id, [string]$reason) {
  if (-not $reason.Trim()) { $reason = 'Kicked by the host' }
  $r = [regex]::Replace($reason, '[^\w .,!?''-]', '').Replace("'", "\'")
  Send-Srv 'lua'; Send-Srv "MP.DropPlayer($id, '$r')"; Send-Srv ':exit'
  $script:Srv.listNext = (Get-Date).AddSeconds(1)
}

function Get-PortUser([int]$port) {
  $ids = @(Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | ForEach-Object { $_.OwningProcess }) + @(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue | ForEach-Object { $_.OwningProcess })
  foreach ($i in ($ids | Select-Object -Unique)) { $p = Get-Process -Id $i -ErrorAction SilentlyContinue; if ($p) { return $p.ProcessName } else { return 'another program' } }
  return ''
}

function Start-Srv {
  $s = $script:Srv
  if (Test-SrvUp) { throw 'The server is already running.' }
  if (-not (Test-Path -LiteralPath $SrvExe)) { throw 'Get the server program first.' }
  if (-not (Test-Key $Settings['key'])) { throw 'Add your BeamMP key first.' }
  Test-MapThere
  $who = Get-PortUser ([int]$Settings['port'])
  if ($who) { throw "Port $($Settings['port']) is already used by $who. Close it, or pick another port in Settings." }
  $s.error = ''; $s.warn = ''; $s.lastBad = ''; $s.check = $null; $s.again = $false; $s.players = New-Object System.Collections.ArrayList
  $s.ran = Get-ConfigText
  [IO.File]::WriteAllText((Join-Path $SrvDir 'ServerConfig.toml'), $s.ran, $Utf8)
  Install-Plugin
  Add-SrvLog 'info' 'Starting the server...'
  $s.proc = New-Object BeamProc($SrvExe, $SrvDir)
  $s.state = 'starting'
  [void][BeamProc]::SetThreadExecutionState([uint32]2147483649)   # keep the PC awake (ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
  if ($Settings['router']) { Start-Router $true }
}

function Stop-Srv([bool]$again = $false) {
  $s = $script:Srv
  if ($s.state -notin @('starting', 'running')) { return }
  $s.again = $again
  try { $s.proc.Send('exit') } catch {}
  $s.state = 'stopping'; $s.stopBy = (Get-Date).AddSeconds(12)
}

function Step-Srv {
  $s = $script:Srv
  if (-not $s.proc) { return }
  $gone = $s.proc.P.HasExited
  $l = ''; while ($s.proc.Lines.TryDequeue([ref]$l)) { Read-SrvLine $l }
  if ($gone) {
    $code = $s.proc.P.ExitCode
    $s.proc.P.WaitForExit(); while ($s.proc.Lines.TryDequeue([ref]$l)) { Read-SrvLine $l }
    $planned = $s.state -eq 'stopping'
    $s.proc.P.Dispose(); $s.proc = $null; $s.since = $null; $s.players = New-Object System.Collections.ArrayList
    [void][BeamProc]::SetThreadExecutionState([uint32]2147483648)
    $s.state = 'stopped'; $s.warn = ''
    if (-not $planned) {
      $s.error = if ($code -eq -1073741515) { 'Windows is missing the Visual C++ files the server needs. Install them from https://aka.ms/vs/17/release/vc_redist.x64.exe and try again.' }
      elseif ($s.lastBad) { $s.lastBad } else { "The server stopped by itself (code $code). The log below may say why." }
      Log "server stopped by itself, code $code : $($s.lastBad)"
    }
    Add-SrvLog $(if ($planned) { 'info' } else { 'error' }) $(if ($planned) { 'Server stopped.' } else { $s.error })
    if ($s.again) { $s.again = $false; try { Start-Srv } catch { $s.error = $_.Exception.Message } }
    elseif ($script:Router.mine) { Start-Router $false }
    return
  }
  if ($s.state -eq 'stopping' -and (Get-Date) -gt $s.stopBy) { Log 'server did not stop by itself: closing it'; try { $s.proc.P.Kill() } catch {} }
  if ($s.state -eq 'running' -and (Get-Date) -ge $s.listNext) { $s.listNext = (Get-Date).AddSeconds(5); try { Send-Srv 'list' } catch {} }
}

# ------------------------------------------------------------------ getting the server program
$script:Latest = @{ tag = ''; url = ''; sha = '' }
function Read-LatestServer {
  $r = FromJson (Invoke-Http 'https://api.github.com/repos/BeamMP/BeamMP-Server/releases/latest')
  foreach ($a in (G $r 'assets')) {
    if ((G $a 'name') -eq 'BeamMP-Server.exe') { $script:Latest = @{ tag = [string](G $r 'tag_name'); url = [string](G $a 'browser_download_url'); sha = ([string](G $a 'digest')) -replace '^sha256:', '' } }
  }
}

function Get-ServerProgram {
  if (Test-SrvUp) { throw 'Stop the server first.' }
  Read-LatestServer
  if (-not $script:Latest.url -or $script:Latest.sha -notmatch '^[0-9a-f]{64}$') { throw 'BeamMP''s download page did not list the server program. Try again later.' }
  New-Dir (Join-Path $DataDir 'work')
  Start-Transfer $script:Latest.url (Join-Path $DataDir 'work\server.part') (New-Job "BeamMP server $($script:Latest.tag)") {
    param($file, $name)
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $script:Latest.sha) { throw 'The download does not match BeamMP''s published file, so it was thrown away. Try again.' }
    if (Test-SrvUp) { throw 'Stop the server first.' }
    Move-Item -LiteralPath $file -Destination $SrvExe -Force
    $Settings['serverVersion'] = $script:Latest.tag; Save-Settings
    return 'Ready'
  }
}

# ------------------------------------------------------------------ Windows Firewall
$script:FwCache = @{ time = [datetime]::MinValue; ok = $false }
function Test-Firewall {
  if (((Get-Date) - $script:FwCache.time).TotalSeconds -lt 15) { return $script:FwCache.ok }
  $ok = $true
  try {
    $rules = (New-Object -ComObject HNetCfg.FwPolicy2).Rules
    foreach ($p in 'TCP', 'UDP') {
      $r = $null; try { $r = $rules.Item("BeamHost $p") } catch {}
      if (-not $r -or -not $r.Enabled -or $r.Action -ne 1 -or $r.ApplicationName -ne $SrvExe -or $r.LocalPorts -ne [string]$Settings['port']) { $ok = $false }
    }
  } catch { $ok = $false; Log "firewall check: $($_.Exception.Message)" }
  $script:FwCache = @{ time = Get-Date; ok = $ok }
  return $ok
}

# the rules let in this one program on this one port, nothing else
function Get-FirewallScript {
  $exe = $SrvExe.Replace("'", "''"); $port = [int]$Settings['port']
  return "`$ErrorActionPreference='Stop'; `$exe='$exe'; " +
  "Get-NetFirewallApplicationFilter -Program `$exe -ErrorAction SilentlyContinue | Get-NetFirewallRule | Remove-NetFirewallRule; " +
  "Get-NetFirewallRule -DisplayName 'BeamHost TCP','BeamHost UDP' -ErrorAction SilentlyContinue | Remove-NetFirewallRule; " +
  "foreach(`$p in 'TCP','UDP'){ New-NetFirewallRule -DisplayName `"BeamHost `$p`" -Description 'Lets friends reach your BeamNG server. Made by BeamHost.' -Direction Inbound -Action Allow -Program `$exe -Protocol `$p -LocalPort $port | Out-Null }"
}
function Set-Firewall {
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((Get-FirewallScript)))
  try { $p = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc }
  catch { throw 'Windows did not get your OK, so nothing was changed. Press Allow again and choose Yes.' }
  [void]$p.WaitForExit(30000)
  $script:FwCache.time = [datetime]::MinValue
  if (-not (Test-Firewall)) { throw 'Windows Firewall did not take the rule. Another security program may be in charge of it.' }
}

# ------------------------------------------------------------------ the router (UPnP), in the background because it can take seconds
$script:Router = @{ state = 'off'; error = ''; external = ''; mine = $false; run = $null; next = $null }

function Get-LanIp {
  foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($n.OperationalStatus -ne 'Up' -or $n.NetworkInterfaceType -eq 'Loopback') { continue }
    $ipp = $n.GetIPProperties()
    if (-not @($ipp.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }).Count) { continue }
    foreach ($a in $ipp.UnicastAddresses) { if ($a.Address.AddressFamily -eq 'InterNetwork') { return $a.Address.ToString() } }
  }
  return ''
}

function Test-PrivateIp([string]$ip) { return $ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)' }

function Start-Router([bool]$open) {
  $r = $script:Router
  if ($r.run) { $r.next = $open; return }   # one at a time: do this when the current one is done
  $sync = [hashtable]::Synchronized(@{ error = ''; external = ''; mine = $false })
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($open, $port, $ip, $sync)
      try {
        $c = (New-Object -ComObject HNetCfg.NATUPnP).StaticPortMappingCollection
        if ($null -eq $c) { throw 'noupnp' }
        foreach ($proto in 'TCP', 'UDP') {
          $m = $null; try { $m = $c.Item($port, $proto) } catch {}
          if ($open) {
            if ($m -and $m.InternalClient -ne $ip) { throw "taken $($m.InternalClient)" }
            if (-not $m) { $m = $c.Add($port, $proto, $port, $ip, $true, 'BeamHost') }
            if ($m.Description -eq 'BeamHost') { $sync.mine = $true }
            $sync.external = [string]$m.ExternalIPAddress
          } elseif ($m -and $m.InternalClient -eq $ip -and $m.Description -eq 'BeamHost') { $c.Remove($port, $proto) }
        }
      } catch { $sync.error = $_.Exception.Message }
    }).AddArgument($open).AddArgument([int]$Settings['port']).AddArgument((Get-LanIp)).AddArgument($sync)
  $r.run = @{ ps = $ps; handle = $ps.BeginInvoke(); sync = $sync; open = $open }
  $r.state = 'working'; $r.error = ''
}

function Step-Router {
  $r = $script:Router
  if (-not $r.run -or -not $r.run.handle.IsCompleted) { return }
  $run = $r.run; $r.run = $null
  try { [void]$run.ps.EndInvoke($run.handle) } catch {}
  $run.ps.Dispose()
  $e = [string]$run.sync.error; $port = $Settings['port']
  if ($e) { Log "router: $e" }
  if ($run.open) {
    $r.mine = $run.sync.mine; $r.external = $run.sync.external
    if (-not $e) {
      $r.state = 'open'
      if (Test-PrivateIp $r.external) { $r.state = 'failed'; $r.error = 'Your internet provider shares one address between homes, so friends cannot reach a server on this connection. Ask the provider for a public IP address.' }
    } else {
      $r.state = 'failed'
      $r.error = if ($e -match 'taken (\S+)') { "Your router already sends port $port to another device ($($matches[1])). Pick another port in Settings." }
      elseif ($e -match 'noupnp') { "Your router does not open ports by itself. Turn on UPnP in the router, or forward port $port (TCP and UDP) to $(Get-LanIp)." }
      else { "The router refused to open the port. Forward port $port (TCP and UDP) to $(Get-LanIp) in the router." }
    }
  } else { $r.state = 'off'; $r.mine = $false; $r.external = '' }
  if ($null -ne $r.next) { $n = $r.next; $r.next = $null; if ($n -ne $run.open) { Start-Router $n } }
}
