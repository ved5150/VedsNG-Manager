# BeamHost basics, mostly from FREEDOM Mod Manager. Needs $DataDir, $AppName and $AppVersion. Keep this file ASCII: PowerShell 5.1 reads it as ANSI.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem, Microsoft.VisualBasic, System.Web.Extensions
$Ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Ser.MaxJsonLength = [int]::MaxValue
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Inv = [Globalization.CultureInfo]::InvariantCulture
$LogFile = Join-Path $DataDir 'beamhost.log'

function New-Dir([string]$p) { if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }
New-Dir $DataDir

function Log([string]$m) {
  try {
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) { Move-Item -LiteralPath $LogFile -Destination "$LogFile.old" -Force }
    [IO.File]::AppendAllText($LogFile, ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $m + "`r`n"), $Utf8)
  } catch {}
}

function ToJson($v) {
  if ($null -eq $v) { return 'null' }
  if ($v -is [string] -or $v -is [char]) { return $Ser.Serialize([string]$v) }
  if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
  if ($v -is [datetime]) { return $Ser.Serialize($v.ToString('o')) }
  if ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal]) { return ([double]$v).ToString('R', $Inv) }
  if ($v -is [System.Collections.IDictionary]) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($k in @($v.Keys)) { $parts.Add($Ser.Serialize([string]$k) + ':' + (ToJson $v[$k])) }
    return '{' + ($parts -join ',') + '}'
  }
  if ($v -is [System.Collections.IEnumerable]) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($x in $v) { $parts.Add((ToJson $x)) }
    return '[' + ($parts -join ',') + ']'
  }
  return $Ser.Serialize([string]$v)
}

function FromJson([string]$t) { if (-not $t) { return $null }; return ,($Ser.DeserializeObject($t)) }

# value of key k in a dictionary, or $null (never unrolls arrays)
function G($d, [string]$k) {
  if ($d -is [System.Collections.IDictionary]) { foreach ($kk in $d.Keys) { if ($kk -eq $k) { return ,($d[$kk]) } } }
  return $null
}

# the items of a list one by one, for @(L $d 'k'): @(G $d 'k') would be a list with the list in it. Not for lists of lists.
function L($d, [string]$k) { foreach ($x in (G $d $k)) { $x } }

function NewDict { return ,(New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)) }

function Load-JsonFile([string]$path) {
  $d = NewDict
  if (Test-Path -LiteralPath $path) {
    try { $o = FromJson ([IO.File]::ReadAllText($path)); if ($o -is [System.Collections.IDictionary]) { foreach ($k in $o.Keys) { $d[$k] = $o[$k] } } }
    catch {
      # keep the unreadable file: the next save would overwrite it
      Log "could not read $path : $($_.Exception.Message)"; Copy-Item -LiteralPath $path -Destination "$path.broken" -Force
    }
  }
  return ,$d
}

function Save-JsonFile([string]$path, $obj) {
  $tmp = "$path.tmp"
  [IO.File]::WriteAllText($tmp, (ToJson $obj), $Utf8)
  Move-Item -LiteralPath $tmp -Destination $path -Force
}

function Html-Text([string]$s) {
  $s = [regex]::Replace($s, '<[^>]+>', '')
  return ([regex]::Replace([Net.WebUtility]::HtmlDecode($s), '\s+', ' ')).Trim()
}

function Invoke-Http([string]$url, [int]$timeout = 20000) {
  $req = [Net.HttpWebRequest]::Create($url)
  $req.UserAgent = "BeamHost/$AppVersion (BeamMP server manager)"
  $req.Timeout = $timeout; $req.ReadWriteTimeout = $timeout
  $req.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
  $resp = $req.GetResponse()
  try { $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8); return $sr.ReadToEnd() } finally { $resp.Close() }
}

function Remove-ToBin([string]$path) {
  if (Test-Path -LiteralPath $path) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
}

# ------------------------------------------------------------------ downloads in the background
$script:Transfers = New-Object System.Collections.ArrayList
$script:Jobs = New-Object System.Collections.ArrayList   # what the window shows: title, state (working, done, failed), detail, progress

function New-Job([string]$title) {
  $j = @{ id = [guid]::NewGuid().ToString('N').Substring(0, 8); title = $title; state = 'working'; detail = ''; progress = 0 }
  $script:Jobs.Insert(0, $j)
  while ($script:Jobs.Count -gt 12) { $script:Jobs.RemoveAt($script:Jobs.Count - 1) }
  return $j
}

# $onDone gets (downloaded file, the name the site gave it) and may throw a reason to fail
function Start-Transfer([string]$url, [string]$dest, $job, [scriptblock]$onDone) {
  $sync = [hashtable]::Synchronized(@{ done = $false; error = ''; got = 0L; total = 0L; name = '' })
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($url, $dest, $sync, $ua)
      $out = $null; $resp = $null
      try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = $ua; $req.Timeout = 30000; $req.ReadWriteTimeout = 60000
        $resp = $req.GetResponse(); $sync.total = $resp.ContentLength
        $sync.name = [Uri]::UnescapeDataString([IO.Path]::GetFileName($resp.ResponseUri.AbsolutePath))
        $in = $resp.GetResponseStream(); $out = [IO.File]::Create($dest)
        $buf = New-Object byte[] 262144
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n); $sync.got += $n }
        if ($sync.total -gt 0 -and $sync.got -ne $sync.total) { throw 'the download was cut off' }
      } catch { $sync.error = $_.Exception.Message } finally { if ($out) { $out.Close() }; if ($resp) { $resp.Close() }; $sync.done = $true }
    }).AddArgument($url).AddArgument($dest).AddArgument($sync).AddArgument("BeamHost/$AppVersion (BeamMP server manager)")
  [void]$script:Transfers.Add(@{ ps = $ps; handle = $ps.BeginInvoke(); sync = $sync; job = $job; dest = $dest; onDone = $onDone })
}

function Step-Transfers {
  for ($i = $script:Transfers.Count - 1; $i -ge 0; $i--) {
    $t = $script:Transfers[$i]
    if ($t.sync.total -gt 0) { $t.job.progress = [int](100 * $t.sync.got / $t.sync.total) }
    if (-not $t.sync.done) { continue }
    $script:Transfers.RemoveAt($i)
    try { [void]$t.ps.EndInvoke($t.handle) } catch {}
    $t.ps.Dispose()
    try {
      if ($t.sync.error) { throw $t.sync.error }
      $said = & $t.onDone $t.dest $t.sync.name
      $t.job.state = 'done'; $t.job.detail = [string]$said
    } catch { $t.job.state = 'failed'; $t.job.detail = $_.Exception.Message; Log "$($t.job.title): $($_.Exception.Message)" }
    if (Test-Path -LiteralPath $t.dest) { Remove-Item -LiteralPath $t.dest -Force -ErrorAction SilentlyContinue }
  }
}
