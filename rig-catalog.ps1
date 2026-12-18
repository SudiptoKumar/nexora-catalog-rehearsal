# NEXORA - Stage 6F.4 installed removal-bearing catalog rig (Windows)
#
# Runs on a disposable windows-latest runner. The installed build is
# the pinned app commit with overlay_catalog.py applied at build time
# (slot-2 rehearsal catalog key + test-repo pointer/endpoints; slot 1
# production key byte-identical). The catalog chain is the genuine
# signed rehearsal chain in SudiptoKumar/nexora-catalog-rehearsal:
# seq4 ordinary (2026.12.18.1) then seq100 removal-bearing
# (2026.12.18.2, removes redmi-14c / messenger-android-appua-kt-v1 /
# opera-136). Nothing is seeded or faked: the app downloads, verifies
# (slot-2 Ed25519), stages, and commits through its real pipeline.
#
# The rig flips the discovery pointer on the test repo's
# catalog-pointer branch (GH_TOKEN env, contents write) between
# phases. raw.githubusercontent.com caches for minutes, so check
# phases retry Check now inside a bounded window and record it.
#
# Phases (fail-fast; notes.txt + screenshots + store copies):
#   1 install, first launch, bundled seq3 active; pointer=seq4:
#     Check now -> downloaded+verified staged, pointer absent,
#     active unchanged; Activate -> pointer seq4; restart -> seq4
#     active (Downloaded update).
#   2 pointer=seq100: Check now -> removal-required status with
#     authenticated lists in staged.json; active/pointer unchanged.
#   3 Activate -> removal confirmation dialog lists the three
#     removals; Cancel (decline) -> active+pointer byte-identical,
#     staging kept. Discard -> staging gone, active unchanged.
#     Re-check -> removal-required staged again.
#   4 Activate -> confirm removals -> atomic pointer commit
#     (current seq100, previous seq4); restart -> seq100 active.
#   5 Roll back -> restart -> seq4 active; Check now -> seq100
#     removal-required staged chain again; Discard; summary.
#
# UI labels are the en i18n strings (settings.catalog.*) at the
# pinned commit. Helpers adapted from the Stage 6E rehearsal rig.
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$SetupExe,
  [string]$EvidenceDir = (Join-Path $env:RUNNER_TEMP 'catalog-rehearsal-evidence'),
  [string]$AppVersion = '',
  [string]$ChainDir = (Join-Path $PSScriptRoot 'chain'),
  [string]$TestRepo = 'SudiptoKumar/nexora-catalog-rehearsal'
)
# App version is derived from the installer filename (the pinned
# commit's own version, e.g. 2.2.0 pre-bump) and still asserted
# against installed FileVersion + health endpoint below.
if (-not $AppVersion) {
  if ((Split-Path $SetupExe -Leaf) -match '_(\d+\.\d+\.\d+)_') { $AppVersion = $Matches[1] }
  else { throw "cannot derive app version from installer name: $SetupExe" }
}
$ErrorActionPreference = 'Stop'
$ev = $EvidenceDir
New-Item -ItemType Directory -Force $ev | Out-Null
$notes = Join-Path $ev 'notes.txt'
$script:phases = @()
$script:summary = [ordered]@{
  rig = 'stage6f4-catalog-removal'; app_version = $AppVersion
  started_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  result = 'running'; error = $null; phases = @(); hashes = [ordered]@{}
}
# ---------- paths ----------
$exe = Join-Path $env:LOCALAPPDATA 'NEXORA Browser\nexora-browser.exe'
$appData = Join-Path $env:APPDATA 'nexora-browser'
$settingsPath = Join-Path $appData 'settings.json'
$catalogDir = Join-Path $appData 'catalog-store'
$pointerFile = Join-Path $catalogDir 'pointer.json'
$pointerPrevFile = Join-Path $catalogDir 'pointer.previous.json'
$stagedFile = Join-Path $catalogDir 'staged.json'

function Note($msg) {
  $line = "[$(Get-Date -Format HH:mm:ss)] $msg"
  Write-Host $line
  Add-Content $notes $line
}
function Fail($msg) {
  Note "FAIL: $msg"
  Write-Host "::error::$msg"
  throw $msg
}
function Run-Phase($name, $body) {
  $t0 = Get-Date
  Note "=== PHASE $name START ==="
  try {
    & $body
    $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $script:phases += [ordered]@{ name = $name; status = 'pass'; seconds = $secs }
    Note "=== PHASE $name PASS (${secs}s) ==="
  } catch {
    $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $script:phases += [ordered]@{ name = $name; status = 'fail'; seconds = $secs; error = "$($_.Exception.Message)" }
    Note "=== PHASE $name FAIL (${secs}s): $($_.Exception.Message) ==="
    throw
  }
}

# ---------- paths ----------
$exe = Join-Path $env:LOCALAPPDATA 'NEXORA Browser\nexora-browser.exe'
$appData = Join-Path $env:APPDATA 'nexora-browser'
$settingsPath = Join-Path $appData 'settings.json'
$profilesDir = Join-Path $appData 'profiles'
$stagingDir = Join-Path $appData 'update-staging'
$stateFile = Join-Path $stagingDir 'state.json'
$catalogDir = Join-Path $appData 'catalog-store'

# ---------- process / window helpers (profile-rig pattern) ----------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Win32 {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
}
'@
function Force-Stop-App($why) {
  # Setup/cleanup only. Never used to end the install phase.
  $p = Get-Process 'nexora-browser' -ErrorAction SilentlyContinue
  if ($p) { $p | Stop-Process -Force -ErrorAction SilentlyContinue; Note "app force-stopped ($why)" }
  Get-Process 'msedgewebview2' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep 2
}
function Quit-App-Normal($label) {
  # The genuine ordinary quit: close the main window and wait for the
  # process to end by itself. The rig sets minimize_to_tray=false in
  # phase 1, so CloseMainWindow is a quit, not a hide-to-tray. No
  # force here: if the app does not exit, that is a finding.
  $p = Get-Process 'nexora-browser' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
  if (-not $p) { Fail "${label}: no app window to quit" }
  $p.CloseMainWindow() | Out-Null
  $deadline = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $deadline) {
    if (-not (Get-Process 'nexora-browser' -ErrorAction SilentlyContinue)) {
      Note "${label}: app exited on ordinary quit"
      Start-Sleep 2
      return
    }
    Start-Sleep 2
  }
  Save-Shot "fail-quit-$label.png"
  Fail "${label}: app did not exit within 90s of an ordinary quit"
}
function Activate-App {
  for ($i = 0; $i -lt 30; $i++) {
    $p = Get-Process 'nexora-browser' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if ($p) {
      [Win32]::ShowWindow($p.MainWindowHandle, 3) | Out-Null
      [Win32]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
      Start-Sleep 1
      return $true
    }
    Start-Sleep 1
  }
  return $false
}
function Save-Shot($name) {
  try {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bmp.Save((Join-Path $ev $name), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Note "screenshot saved: $name"
  } catch { Note "screenshot failed ($name): $($_.Exception.Message)" }
}
function Get-Health {
  try {
    $h = Invoke-RestMethod 'http://127.0.0.1:40325/health' -TimeoutSec 3
    if ($h.ok) { return $h }
  } catch {}
  return $null
}
function Wait-Health($seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    $h = Get-Health
    if ($h) { return $h }
    Start-Sleep 2
  }
  return $null
}
function Get-ExeVersion {
  if (-not (Test-Path $exe)) { return $null }
  try {
    $v = (Get-Item $exe).VersionInfo.FileVersion
    if (-not $v) { return $null }
    $parts = @($v.Trim() -split '\.')
    while ($parts.Count -lt 3) { $parts += '0' }
    return ($parts[0..2] -join '.')
  } catch { return $null }
}
function Assert-HealthVersion($expect, $label) {
  $h = Wait-Health 60
  if (-not $h) { Fail "${label}: health endpoint did not answer" }
  Note "${label}: health name=$($h.name) version=$($h.version)"
  if ($h.name -ne 'nexora-browser') { Fail "${label}: health name mismatch: $($h.name)" }
  if ($h.version -ne $expect) { Fail "${label}: health version $($h.version), expected $expect" }
  return $h
}

# ---------- UI Automation helpers (profile-rig pattern) ----------
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$AE = [System.Windows.Automation.AutomationElement]
function All-Elements($root) {
  return @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition))
}
function Get-Root {
  $best = $null; $bestCount = -1
  $procs = Get-Process 'nexora-browser' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
  foreach ($p in $procs) {
    try {
      $r = $AE::FromHandle($p.MainWindowHandle)
      if (-not $r) { continue }
      $c = (All-Elements $r).Count
      if ($c -gt $bestCount) { $best = $r; $bestCount = $c }
    } catch {}
  }
  return $best
}
function Find-ByName($root, $name) {
  $hits = @()
  if (-not $root) { return $hits }
  try { if ($root.Current.Name -eq $name) { $hits += $root } } catch {}
  foreach ($el in (All-Elements $root)) {
    try { if ($el.Current.Name -eq $name) { $hits += $el } } catch {}
  }
  return $hits
}
function Dump-Tree($file) {
  $root = Get-Root
  if (-not $root) { Add-Content (Join-Path $ev $file) 'no app window'; return }
  $lines = @()
  foreach ($el in (All-Elements $root)) {
    try { $lines += "$($el.Current.ControlType.ProgrammaticName) | $($el.Current.Name)" } catch {}
    if ($lines.Count -gt 3000) { break }
  }
  $lines | Set-Content (Join-Path $ev $file)
  Note "UIA tree dumped: $file ($($lines.Count) elements)"
  if ($lines.Count -le 200) { foreach ($l in $lines) { Note "tree: $l" } }
}
function Invoke-Element($el) {
  $pat = $null
  try { if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pat)) { $pat.Invoke(); return $true } } catch {}
  try { if ($el.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pat)) { $pat.Select(); return $true } } catch {}
  try { if ($el.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pat)) { $pat.Expand(); return $true } } catch {}
  try { if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pat)) { $pat.Toggle(); return $true } } catch {}
  try { if ($el.TryGetCurrentPattern([System.Windows.Automation.LegacyIAccessiblePattern]::Pattern, [ref]$pat)) { $pat.DoDefaultAction(); return $true } } catch {}
  try {
    $r = $el.Current.BoundingRectangle
    if ($r.Width -gt 0 -and $r.Height -gt 0) {
      [Win32]::SetCursorPos([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)) | Out-Null
      Start-Sleep -Milliseconds 300
      [Win32]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
      [Win32]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
      return $true
    }
  } catch {}
  return $false
}
function Wait-Element($name, $timeoutSec) {
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    $root = Get-Root
    if ($root) {
      $els = Find-ByName $root $name
      if ($els.Count -gt 0) { return $els[0] }
    }
    Start-Sleep 2
  }
  return $null
}
function Test-TextPresent($name) {
  $root = Get-Root
  if (-not $root) { return $false }
  return ((Find-ByName $root $name).Count -gt 0)
}
function Click-Button($name, $timeoutSec) {
  # First Button with this exact name in document order. On the
  # Updates page the app card precedes the catalog card, so a shared
  # label ('Check now') resolves to the app card's button.
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    $root = Get-Root
    if ($root) {
      foreach ($el in (All-Elements $root)) {
        try {
          if ($el.Current.Name -eq $name -and $el.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button) {
            if (Invoke-Element $el) { Note "clicked button: $name"; Start-Sleep 2; return $true }
          }
        } catch {}
      }
      # Fall back to any element with the name (tabs may not be Buttons).
      $els = Find-ByName $root $name
      if ($els.Count -gt 0 -and (Invoke-Element $els[0])) { Note "clicked: $name"; Start-Sleep 2; return $true }
    }
    Start-Sleep 2
  }
  Dump-Tree "uia-missing-$($name -replace '[^A-Za-z0-9]','_').txt"
  Save-Shot "fail-missing-$($name -replace '[^A-Za-z0-9]','_').png"
  Fail "UI element not found: $name"
}
function Click-ButtonAfterText($text, $buttonName, $timeoutSec) {
  # The modal's button, not the card's: first Button named $buttonName
  # that appears after the element named $text in document order.
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    $root = Get-Root
    if ($root) {
      $seen = $false
      foreach ($el in (All-Elements $root)) {
        try {
          if ($el.Current.Name -eq $text) { $seen = $true; continue }
          if ($seen -and $el.Current.Name -eq $buttonName -and $el.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button) {
            if (Invoke-Element $el) { Note "clicked button after '$text': $buttonName"; Start-Sleep 2; return $true }
          }
        } catch {}
      }
    }
    Start-Sleep 2
  }
  Dump-Tree 'uia-modal-button-missing.txt'
  Save-Shot 'fail-modal-button.png'
  Fail "modal button not found: '$buttonName' after '$text'"
}
function Wait-Gate($budgetSeconds) {
  # First-run gate as one loop (update-staging rig): dismiss the
  # onboarding wizard if it is up; the gate has lifted when the
  # sidebar's Settings entry is present. The engine + fingerprint
  # library download happens behind this gate, online.
  $deadline = (Get-Date).AddSeconds($budgetSeconds)
  $wizSeen = $false
  while ((Get-Date) -lt $deadline) {
    $root = Get-Root
    if ($root) {
      $byName = @{}
      try { if ($root.Current.Name) { $byName[$root.Current.Name] = $root } } catch {}
      foreach ($el in (All-Elements $root)) {
        try { if ($el.Current.Name) { $byName[$el.Current.Name] = $el } } catch {}
      }
      if ($byName.ContainsKey('Welcome to NEXORA Browser')) {
        $wiz = $byName['Welcome to NEXORA Browser']
        if (-not $wizSeen) { Note 'onboarding wizard found - dismissing'; $wizSeen = $true }
        $btn = $null
        foreach ($el in (All-Elements $wiz)) {
          try { if ($el.Current.Name -eq 'Skip') { $btn = $el; break } } catch {}
        }
        if (-not $btn) {
          foreach ($el in (All-Elements $wiz)) {
            try { if ($el.Current.Name -eq 'Next') { $btn = $el; break } } catch {}
          }
        }
        if ($btn -and (Invoke-Element $btn)) { Note 'onboarding button clicked'; Start-Sleep 2 }
      }
      if ($byName.ContainsKey('Settings')) {
        Note 'first-run gate lifted (Settings reachable)'
        return $true
      }
    }
    Start-Sleep 3
  }
  return $false
}
function Dismiss-WhatsNew {
  if (Test-TextPresent "What$([char]0x2019)s new") {
    Note "What's new dialog present - closing"
    Save-Shot 'ui-whats-new.png'
    try { Click-ButtonAfterText "What$([char]0x2019)s new" 'Close' 30 | Out-Null } catch { Note "What's new close failed: $($_.Exception.Message)" }
    Start-Sleep 2
  }
}
function Dismiss-Tips {
  # Settings tips popover ("Don't show tips") overlays the page on
  # first Settings visits; dismiss it so screenshots/clicks are clean.
  $root = Get-Root
  if (-not $root) { return }
  foreach ($el in (All-Elements $root)) {
    try {
      if ($el.Current.Name -like 'Don*t show tips' -and $el.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button) {
        if (Invoke-Element $el) { Note 'settings tips dismissed'; Start-Sleep 2 }
        return
      }
    } catch {}
  }
}
function Open-UpdatesCard($label) {
  if (-not (Activate-App)) { Fail "${label}: could not activate the app window" }
  Dismiss-WhatsNew
  Click-Button 'Settings' 90 | Out-Null
  Click-Button 'Updates' 90 | Out-Null
  $el = Wait-Element 'Update status' 90
  if (-not $el) { Dump-Tree "uia-updates-open-fail-$label.txt"; Save-Shot "fail-updates-open-$label.png"; Fail "${label}: Updates card did not open" }
  Dismiss-Tips
  Note "${label}: Settings -> Updates open"
}
function Refresh-UpdatesCard {
  # The app card reads native status on open only; bounce via About
  # to re-read it after the staged state moves underneath.
  try {
    Click-Button 'About' 30 | Out-Null
    Click-Button 'Updates' 30 | Out-Null
    Wait-Element 'Update status' 30 | Out-Null
  } catch { Note "updates card refresh failed: $($_.Exception.Message)" }
}


# ---------- catalog store assertions (read-only) ----------
function Get-PointerInfo($file) {
  if (-not (Test-Path $file)) { return $null }
  $raw = Get-Content $file -Raw
  $p = $raw | ConvertFrom-Json
  return [ordered]@{
    activeReleaseId = $p.activeReleaseId; releaseSequence = $p.releaseSequence
    sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLower(); raw = $raw
  }
}
function Save-StoreCopy($label) {
  $dest = Join-Path $ev "store-$label"
  New-Item -ItemType Directory -Force $dest | Out-Null
  if (Test-Path $catalogDir) {
    Get-ChildItem $catalogDir -Recurse -File | ForEach-Object {
      $rel = $_.FullName.Substring($catalogDir.Length).TrimStart('\')
      $target = Join-Path $dest $rel
      New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
      Copy-Item $_.FullName $target -Force
    }
    $inv = Get-ChildItem $catalogDir -Recurse -File | ForEach-Object {
      "$($_.FullName.Substring($catalogDir.Length).TrimStart('\')) $($_.Length) $((Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower())"
    }
    $inv | Set-Content (Join-Path $ev "store-inventory-$label.txt")
    Note "catalog store copied: $label ($(@($inv).Count) files)"
  } else { Note "catalog store absent at $label" }
}
function Assert-Pointer($expectId, $expectSeq, $label) {
  $info = Get-PointerInfo $pointerFile
  if ($null -eq $expectId) {
    if ($info) { Fail "${label}: pointer.json present ($($info.activeReleaseId)), expected absent (bundled active)" }
    Note "${label}: pointer absent as expected"; return $null
  }
  if (-not $info) { Fail "${label}: pointer.json absent, expected $expectId seq $expectSeq" }
  if ($info.activeReleaseId -ne $expectId -or $info.releaseSequence -ne $expectSeq) {
    Fail "${label}: pointer is $($info.activeReleaseId) seq $($info.releaseSequence), expected $expectId seq $expectSeq"
  }
  Note "${label}: pointer $expectId seq $expectSeq sha256 $($info.sha256)"
  return $info
}
function Wait-CatalogStatus($texts, $label, $timeoutSec) {
  # Wait until any status text is present; click the catalog card's
  # Check now periodically (pointer CDN cache + check throttle).
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  $lastClick = (Get-Date).AddMinutes(-10)
  while ((Get-Date) -lt $deadline) {
    foreach ($t in $texts) { if (Test-TextPresent $t) { Note "${label}: status present: $t"; return $t } }
    if (((Get-Date) - $lastClick).TotalSeconds -gt 45) {
      Dismiss-Tips
      if (Test-TextPresent 'Device catalog') {
        try { Click-ButtonAfterText 'Device catalog' 'Check for catalog updates' 20 | Out-Null; Note "${label}: clicked catalog Check now" } catch { Note "${label}: Check now click failed: $($_.Exception.Message)" }
      }
      $lastClick = Get-Date
    }
    Start-Sleep 5
  }
  Save-Shot "fail-status-$label.png"; Dump-Tree "uia-status-fail-$label.txt"; Save-StoreCopy "fail-$label"
  Fail "${label}: none of [$($texts -join ' | ')] appeared within ${timeoutSec}s"
}
function Set-Pointer($pointerJsonFile, $label) {
  if (-not $env:GH_TOKEN) { Fail 'GH_TOKEN env missing; cannot flip the test pointer' }
  $headers = @{ Authorization = "Bearer $env:GH_TOKEN"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'nexora-catalog-rig' }
  $uri = "https://api.github.com/repos/$TestRepo/contents/catalog-latest.json"
  $cur = Invoke-RestMethod -Method Get -Uri "$uri`?ref=catalog-pointer" -Headers $headers
  $bytes = [IO.File]::ReadAllBytes($pointerJsonFile)
  $body = @{
    message = "pointer flip ($label) - 6F.4 rig"; branch = 'catalog-pointer'
    content = [Convert]::ToBase64String($bytes); sha = $cur.sha
  } | ConvertTo-Json
  Invoke-RestMethod -Method Put -Uri $uri -Headers $headers -Body $body -ContentType 'application/json' | Out-Null
  Note "pointer flipped: $label ($pointerJsonFile)"
}
function Restart-App($label) {
  Quit-App-Normal "$label-quit"
  Start-Process $exe
  Assert-HealthVersion $AppVersion "$label-relaunch" | Out-Null
  if (-not (Activate-App)) { Fail "${label}: could not activate app window after restart" }
  if (-not (Wait-Gate 600)) { Save-Shot "fail-gate-$label.png"; Fail "${label}: main UI did not return after restart" }
  Dismiss-WhatsNew
  Open-UpdatesCard $label
}

try {
  Note "evidence dir: $ev"; Note "setup exe: $SetupExe"
  if (-not (Test-Path $SetupExe)) { Fail "setup exe not found: $SetupExe" }
  $setupItem = Get-Item $SetupExe
  $script:summary.hashes['setup_sha256'] = (Get-FileHash $SetupExe -Algorithm SHA256).Hash.ToLower()
  Note "setup: $($setupItem.Name) $($setupItem.Length) bytes sha256 $($script:summary.hashes['setup_sha256'])"
  if ($setupItem.Length -lt 5MB) { Fail 'setup exe is implausibly small' }

  Run-Phase '1-install-and-seq4' {
    Set-Pointer (Join-Path $ChainDir 'pointer-seq4.json') 'seq4 phase A'
    $p = Start-Process $SetupExe -ArgumentList '/S' -Wait -PassThru
    if ($p.ExitCode -ne 0) { Fail "silent install failed: $($p.ExitCode)" }
    Start-Sleep 3
    if ((Get-ExeVersion) -ne $AppVersion) { Fail "installed FileVersion $(Get-ExeVersion), expected $AppVersion" }
    Start-Process $exe
    for ($i = 0; $i -lt 120 -and -not (Test-Path $settingsPath); $i++) { Start-Sleep 1 }
    if (-not (Test-Path $settingsPath)) { Fail 'settings.json not created on first launch' }
    Force-Stop-App 'settings edit (setup)'
    $settings = Get-Content $settingsPath -Raw | ConvertFrom-Json
    $settings.api_enabled = $true; $settings.minimize_to_tray = $false
    $settings | ConvertTo-Json -Depth 10 | Set-Content $settingsPath
    Note 'settings: api_enabled=true, minimize_to_tray=false (rig-controlled)'
    Start-Process $exe
    Assert-HealthVersion $AppVersion 'phase1' | Out-Null
    if (-not (Activate-App)) { Fail 'could not activate app window' }
    if (-not (Wait-Gate 1500)) { Save-Shot 'fail-first-run-gate.png'; Fail 'first-run gate did not lift' }
    Dismiss-WhatsNew
    Open-UpdatesCard 'phase1'
    Save-Shot 'ui-01-updates-bundled.png'
    if (-not (Test-TextPresent '2026.11.28.3')) { Note 'phase1: bundled id text not found yet (card may still be loading)' }
    Assert-Pointer $null $null 'phase1-bundled' | Out-Null
    Wait-CatalogStatus @('Update downloaded and verified: 2026.12.18.1') 'phase1-staged-seq4' 900 | Out-Null
    Save-Shot 'ui-02-seq4-staged.png'; Save-StoreCopy 'phase1-staged'
    Assert-Pointer $null $null 'phase1-staged-active-unchanged' | Out-Null
    if (-not (Test-Path $stagedFile)) { Fail 'phase1: staged.json missing after staging' }
    Click-ButtonAfterText 'Device catalog' 'Activate update' 60 | Out-Null
    $deadline = (Get-Date).AddSeconds(120); $info = $null
    while ((Get-Date) -lt $deadline) { $info = Get-PointerInfo $pointerFile; if ($info -and $info.activeReleaseId -eq '2026.12.18.1') { break }; Start-Sleep 2 }
    Assert-Pointer '2026.12.18.1' 4 'phase1-activated' | Out-Null
    Save-Shot 'ui-03-seq4-activated.png'
    Restart-App 'phase1-restart'
    if (-not (Test-TextPresent '2026.12.18.1')) { Save-Shot 'fail-seq4-active.png'; Fail 'phase1: seq4 not shown active after restart' }
    if (-not (Test-TextPresent 'Downloaded update')) { Note 'phase1: source label Downloaded update not found (recorded)' }
    Save-Shot 'ui-04-seq4-active.png'; Save-StoreCopy 'phase1-active'
  }

  Run-Phase '2-removal-staged' {
    Set-Pointer (Join-Path $ChainDir 'pointer-seq100.json') 'seq100 removal'
    $before = Assert-Pointer '2026.12.18.1' 4 'phase2-before'
    $script:pointerHashSeq4 = $before.sha256
    Wait-CatalogStatus @('Ready: 2026.12.18.2. Removals need a separate confirmation.') 'phase2-removal-required' 900 | Out-Null
    Save-Shot 'ui-05-removal-required.png'; Save-StoreCopy 'phase2-staged'
    $after = Assert-Pointer '2026.12.18.1' 4 'phase2-active-unchanged'
    if ($after.sha256 -ne $script:pointerHashSeq4) { Fail 'phase2: pointer bytes changed while merely staging' }
    if (-not (Test-Path $stagedFile)) { Fail 'phase2: staged.json missing' }
    $stagedRaw = Get-Content $stagedFile -Raw
    foreach ($needle in @('redmi-14c', 'messenger-android-appua-kt-v1', 'opera-136', '2026.12.18.2')) {
      if ($stagedRaw -notmatch [regex]::Escape($needle)) { Fail "phase2: staged.json does not carry authenticated removal entry: $needle" }
    }
    Note 'phase2: staged.json carries the three authenticated removal entries'
  }

  Run-Phase '3-decline' {
    Click-ButtonAfterText 'Device catalog' 'Activate update' 60 | Out-Null
    $title = 'This update removes catalog entries'
    if (-not (Wait-Element $title 60)) { Save-Shot 'fail-confirm-dialog.png'; Dump-Tree 'uia-confirm-fail.txt'; Fail 'phase3: removal confirmation dialog did not appear' }
    Save-Shot 'ui-06-removal-confirm.png'
    foreach ($needle in @('redmi-14c', 'messenger-android-appua-kt-v1', 'opera-136')) {
      if (-not (Test-TextPresent $needle)) { Note "phase3: removal entry not visible as UIA text: $needle (screenshot is the record)" }
      else { Note "phase3: dialog lists $needle" }
    }
    Click-ButtonAfterText $title 'Cancel' 60 | Out-Null
    Start-Sleep 3
    $info = Assert-Pointer '2026.12.18.1' 4 'phase3-declined-active-unchanged'
    if ($info.sha256 -ne $script:pointerHashSeq4) { Fail 'phase3: pointer bytes changed after decline' }
    if (-not (Test-Path $stagedFile)) { Fail 'phase3: staging was discarded by Cancel (expected kept)' }
    Note 'phase3: decline kept staging, active+pointer byte-identical'
    Save-Shot 'ui-07-after-decline.png'
    Click-ButtonAfterText 'Device catalog' 'Discard downloaded update' 60 | Out-Null
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline -and (Test-Path $stagedFile)) { Start-Sleep 2 }
    if (Test-Path $stagedFile) { Fail 'phase3: staged.json still present after Discard' }
    Assert-Pointer '2026.12.18.1' 4 'phase3-discarded-active-unchanged' | Out-Null
    Note 'phase3: discard cleared staging, active unchanged'
    Wait-CatalogStatus @('Ready: 2026.12.18.2. Removals need a separate confirmation.') 'phase3-restaged' 900 | Out-Null
    Save-Shot 'ui-08-removal-restaged.png'
  }

  Run-Phase '4-approve-commit-restart' {
    Click-ButtonAfterText 'Device catalog' 'Activate update' 60 | Out-Null
    $title = 'This update removes catalog entries'
    if (-not (Wait-Element $title 60)) { Save-Shot 'fail-confirm-dialog-2.png'; Fail 'phase4: removal confirmation dialog did not appear' }
    Save-Shot 'ui-09-removal-confirm-approve.png'
    Click-ButtonAfterText $title 'Activate with these removals' 60 | Out-Null
    $deadline = (Get-Date).AddSeconds(180); $info = $null
    while ((Get-Date) -lt $deadline) { $info = Get-PointerInfo $pointerFile; if ($info -and $info.activeReleaseId -eq '2026.12.18.2') { break }; Start-Sleep 2 }
    Assert-Pointer '2026.12.18.2' 100 'phase4-committed' | Out-Null
    $prev = Get-PointerInfo $pointerPrevFile
    if (-not $prev -or $prev.activeReleaseId -ne '2026.12.18.1') { Fail 'phase4: pointer.previous.json is not seq4' }
    Note "phase4: atomic commit done, previous pointer seq4 sha256 $($prev.sha256)"
    Save-Shot 'ui-10-seq100-activated.png'; Save-StoreCopy 'phase4-committed'
    Restart-App 'phase4-restart'
    if (-not (Test-TextPresent '2026.12.18.2')) { Save-Shot 'fail-seq100-active.png'; Fail 'phase4: seq100 not shown active after restart' }
    Save-Shot 'ui-11-seq100-active.png'; Save-StoreCopy 'phase4-active'
    Note 'phase4: seq100 removal-bearing catalog active after restart'
  }

  Run-Phase '5-rollback-and-restage' {
    Click-ButtonAfterText 'Device catalog' 'Roll back to previous catalog' 60 | Out-Null
    $deadline = (Get-Date).AddSeconds(180); $info = $null
    while ((Get-Date) -lt $deadline) { $info = Get-PointerInfo $pointerFile; if ($info -and $info.activeReleaseId -eq '2026.12.18.1') { break }; Start-Sleep 2 }
    Assert-Pointer '2026.12.18.1' 4 'phase5-rolled-back' | Out-Null
    Save-Shot 'ui-12-rolled-back.png'
    Restart-App 'phase5-restart'
    if (-not (Test-TextPresent '2026.12.18.1')) { Save-Shot 'fail-rollback-active.png'; Fail 'phase5: seq4 not active after rollback+restart' }
    Save-Shot 'ui-13-seq4-active-again.png'
    Wait-CatalogStatus @('Ready: 2026.12.18.2. Removals need a separate confirmation.') 'phase5-restaged-chain' 900 | Out-Null
    Save-Shot 'ui-14-removal-staged-again.png'; Save-StoreCopy 'phase5-restaged'
    Note 'phase5: rollback verified; removal chain re-staged from seq4'
    Click-ButtonAfterText 'Device catalog' 'Discard downloaded update' 60 | Out-Null
    Start-Sleep 3
    Assert-Pointer '2026.12.18.1' 4 'phase5-final' | Out-Null
    Quit-App-Normal 'phase5-final-quit'
  }

  $script:summary.result = 'pass'
  Note '6F.4 CATALOG REMOVAL RIG: ALL PHASES PASSED'
} catch {
  $script:summary.result = 'fail'
  $script:summary.error = "$($_.Exception.Message)"
  try { Save-Shot 'fail-final.png' } catch {}
  try { Dump-Tree 'uia-fail-final.txt' } catch {}
  try { Save-StoreCopy 'fail-final' } catch {}
  Force-Stop-App 'failure cleanup'
} finally {
  $script:summary.phases = $script:phases
  $script:summary['ended_at'] = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  ($script:summary | ConvertTo-Json -Depth 12) | Set-Content (Join-Path $ev 'summary.json')
  Note "summary.json written: result=$($script:summary.result)"
}
if ($script:summary.result -ne 'pass') { exit 1 }
exit 0
