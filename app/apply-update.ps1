# Puts a new version in place. The app starts this by itself; it is not meant to be run by hand. ASCII only.
# Waits for the app to close, keeps the old files in data\update\backup, copies the new ones, opens the app again.
param([int]$WaitPid, [string]$Source, [string]$Root, [string]$Data, [string]$To, [switch]$StartServer)
$ErrorActionPreference = 'Stop'
function L([string]$m) { try { [IO.File]::AppendAllText((Join-Path $Data 'beamhost.log'), "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))  update: $m`r`n") } catch {} }
$upd = Join-Path $Data 'update'; $backup = Join-Path $upd 'backup'; $done = @()
try {
  $p = Get-Process -Id $WaitPid -ErrorAction SilentlyContinue
  if ($p -and -not $p.WaitForExit(60000)) { throw 'the app did not close' }
  Start-Sleep -Seconds 1
  if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
  $files = @(Get-ChildItem -LiteralPath $Source -Recurse -File | ForEach-Object { $_.FullName.Substring($Source.Length).TrimStart('\') })
  foreach ($f in $files) { $old = Join-Path $Root $f; if (Test-Path -LiteralPath $old) { $b = Join-Path $backup $f; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $b)); [IO.File]::Copy($old, $b, $true) } }
  foreach ($f in $files) {
    $to1 = Join-Path $Root $f; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $to1)); $done += $f
    for ($i = 0; ; $i++) { try { [IO.File]::Copy((Join-Path $Source $f), $to1, $true); break } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 500 } }
  }
  L "$To is in place, $($files.Count) files"
} catch {
  L "FAILED, the old version stays: $($_.Exception.Message)"
  foreach ($f in $done) { $b = Join-Path $backup $f; try { if (Test-Path -LiteralPath $b) { [IO.File]::Copy($b, (Join-Path $Root $f), $true) } } catch { L "could not put back $f" } }
  try { [IO.File]::WriteAllText((Join-Path $upd 'failed.txt'), $To) } catch {}
}
try { Remove-Item -LiteralPath (Split-Path -Parent $Source) -Recurse -Force } catch {}
$a = @('-Updated'); if ($StartServer) { $a += '-StartServer' }
Start-Process -FilePath (Join-Path $Root 'VedsNG Manager.cmd') -ArgumentList $a -WorkingDirectory $Root
