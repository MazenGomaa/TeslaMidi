# Drives the app over adb by accessibility labels (Flutter semantics show up
# in `uiautomator dump`). Device test 2026-12-04, see docs/STATUS.md.
# Usage: ui.ps1 tap <regex> [index] | shot <name> | list [regex] | key <code> | swipe x1 y1 x2 y2 [ms] | xy x y | longtap <regex> [index]
# Device: $env:TM_DEVICE (adb serial, e.g. <phone-ip>:<port> for wireless
# debugging; the port changes each time). Output files: $env:TM_OUT or %TEMP%\tm.
param([string]$cmd, [string]$a, [string]$b, [string]$c, [string]$d2, [string]$e)
$s = $env:TM_DEVICE
if (-not $s) { Write-Output 'Set $env:TM_DEVICE to the adb serial first.'; exit 2 }
$d = if ($env:TM_OUT) { $env:TM_OUT } else { Join-Path $env:TEMP 'tm' }
New-Item -ItemType Directory -Force $d | Out-Null
function Get-Nodes {
  adb -s $s shell uiautomator dump /sdcard/ui.xml | Out-Null
  adb -s $s pull /sdcard/ui.xml "$d\ui.xml" | Out-Null
  [xml]$x = Get-Content "$d\ui.xml" -Raw -Encoding UTF8
  $x.SelectNodes('//node') | ForEach-Object {
    $lbl = ($_.'content-desc' + ' ' + $_.text).Trim() -replace "`n", ' | '
    if ($_.bounds -match '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') {
      [pscustomobject]@{ L = $lbl; X = [int](([int]$matches[1] + [int]$matches[3]) / 2); Y = [int](([int]$matches[2] + [int]$matches[4]) / 2); Cl = $_.clickable; Ch = $_.checked }
    }
  }
}
switch ($cmd) {
  'list' { Get-Nodes | Where-Object { $_.L -and (-not $a -or $_.L -match $a) } | ForEach-Object { "{0} @({1},{2}) click={3} checked={4}" -f $_.L, $_.X, $_.Y, $_.Cl, $_.Ch } }
  'tap' {
    $m = @(Get-Nodes | Where-Object { $_.L -match $a })
    $i = if ($b) { [int]$b } else { 0 }
    if ($m.Count -le $i) { Write-Output "NOT FOUND: $a"; exit 1 }
    adb -s $s shell input tap $m[$i].X $m[$i].Y; Write-Output ("tapped '{0}' @({1},{2})" -f $m[$i].L, $m[$i].X, $m[$i].Y)
  }
  'longtap' {
    $m = @(Get-Nodes | Where-Object { $_.L -match $a })
    $i = if ($b) { [int]$b } else { 0 }
    if ($m.Count -le $i) { Write-Output "NOT FOUND: $a"; exit 1 }
    adb -s $s shell input swipe $m[$i].X $m[$i].Y $m[$i].X $m[$i].Y 900; Write-Output ("long-tapped '{0}'" -f $m[$i].L)
  }
  'xy' { adb -s $s shell input tap $a $b }
  'key' { adb -s $s shell input keyevent $a }
  'swipe' { $ms = if ($e) { $e } else { 300 }; adb -s $s shell input swipe $a $b $c $d2 $ms }
  'shot' { adb -s $s shell screencap -p /sdcard/s.png; adb -s $s pull /sdcard/s.png "$d\$a.png" | Out-Null; Write-Output "$d\$a.png" }
}
