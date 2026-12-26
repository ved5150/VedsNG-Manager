# New versions of this app, from its GitHub releases (after FREEDOM Mod Manager). ASCII only.
# A newer version is downloaded and checked by itself. It goes in at once when the app was just opened and the server
# is off; otherwise the window shows a button. apply-update.ps1 swaps the files. The data folder is never touched.
$AppRepo = 'ved5150/VedsNG-Manager'
$ReleaseApi = "https://api.github.com/repos/$AppRepo/releases/latest"
$ReleaseUrl = "https://github.com/$AppRepo/releases/download/"
$UpdDir = Join-Path $DataDir 'update'
$script:Upd = @{ version = ''; top = ''; from = ''; next = [datetime]::MinValue; opened = (Get-Date) }

# version, address and checksum of a newer release, or $null
function Read-Release($r) {
  if ([string](G $r 'tag_name') -notmatch '^v(\d+\.\d+\.\d+)$') { return $null }
  $v = $matches[1]; if ([version]$v -le [version]$AppVersion) { return $null }
  $a = @(L $r 'assets' | Where-Object { [string](G $_ 'name') -ceq "VedsNG-Manager-$v.zip" })
  if (-not $a.Count) { return $null }
  $u = [string](G $a[0] 'browser_download_url'); $d = [string](G $a[0] 'digest')
  if ($u -cne "${ReleaseUrl}v$v/VedsNG-Manager-$v.zip" -or $d -notmatch '^sha256:([0-9a-f]{64})$') { return $null }
  return @{ version = $v; url = $u; sha = $matches[1] }
}

# unpacks a downloaded version and returns its folder, or throws when anything about it is wrong
function Expand-Update([string]$file, $rel) {
  if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $rel.sha) { throw 'The update is not the file GitHub published, so it was thrown away.' }
  $new = Join-Path $UpdDir 'new'
  if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
  [IO.Compression.ZipFile]::ExtractToDirectory($file, $new)
  $top = Join-Path $new 'VedsNG Manager'
  foreach ($need in 'VedsNG Manager.cmd', 'app\beamhost.ps1', 'app\apply-update.ps1', 'app\ui\index.html') { if (-not (Test-Path -LiteralPath (Join-Path $top $need))) { throw "The update is missing $need." } }
  if (Test-Path -LiteralPath (Join-Path $top 'data')) { throw 'The update holds a data folder.' }
  if ([regex]::Match([IO.File]::ReadAllText((Join-Path $top 'app\beamhost.ps1')), "(?m)^\`$AppVersion = '([\d.]+)'").Groups[1].Value -ne $rel.version) { throw 'The update holds another version than it says.' }
  foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $top 'app') -Filter '*.ps1')) {
    $tok = $null; $bad = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tok, [ref]$bad)
    if ($bad.Count) { throw "The update's $($f.Name) is damaged." }
  }
  return $top
}

function Start-UpdateCheck {
  $rel = Read-Release (FromJson (Invoke-Http $ReleaseApi 8000))   # shortcut: the window waits up to 8 seconds, move to the background if that is felt
  if (-not $rel -or $rel.version -eq $script:Upd.version) { return }
  $failed = Join-Path $UpdDir 'failed.txt'
  if ((Test-Path -LiteralPath $failed) -and [IO.File]::ReadAllText($failed).Trim() -eq $rel.version) { return }   # could not be put in place before: do not try for ever
  New-Dir $UpdDir
  $upd = $script:Upd   # a closure has its own script scope
  Start-Transfer $rel.url (Join-Path $WorkDir 'app.part') (New-Job "$AppName $($rel.version)") {
    param($file, $name)
    $upd.top = Expand-Update $file $rel; $upd.version = $rel.version
    return 'Ready'
  }.GetNewClosure()
}

function Install-Update {
  if (-not $script:Upd.top) { throw 'There is no update ready.' }
  if ($script:Transfers.Count) { throw 'Something is still downloading. Update when it is done.' }
  $helper = Join-Path $UpdDir 'apply-update.ps1'
  Copy-Item -LiteralPath (Join-Path $AppDir 'apply-update.ps1') -Destination $helper -Force
  $a = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$helper`" -WaitPid $PID -Source `"$($script:Upd.top)`" -Root `"$(Split-Path -Parent $AppDir)`" -Data `"$DataDir`" -To $($script:Upd.version) $(if (Test-SrvUp) { '-StartServer' })"
  Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -WindowStyle Hidden
  Log "updating to $($script:Upd.version)"
  $script:Quit = $true
}

function Step-Update {
  if ($script:Upd.top -and -not (Test-SrvUp) -and -not $script:Transfers.Count -and ((Get-Date) - $script:Upd.opened).TotalMinutes -lt 2) { Install-Update; return }
  if ((Get-Date) -lt $script:Upd.next) { return }
  $script:Upd.next = (Get-Date).AddHours(6)
  try { Start-UpdateCheck } catch { Log "update check: $($_.Exception.Message)" }
}
