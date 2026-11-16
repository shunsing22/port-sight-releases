# Port-Sight updater for Windows (Docker Desktop). Run from the install folder:
#
#   .\update.ps1
#
# Pulls the current images for the channel in .env (PORT_SIGHT_VERSION:
# latest, beta, or a pinned number), restarts the stack, then removes the
# Port-Sight image versions no container uses. Every release left behind by a
# plain "docker compose pull" is half a gigabyte that stays on disk forever.
# -- Helpers and compose-file patches (v2.20.5) -----------------------------
# update.ps1 never re-downloads docker-compose.yml, so a change to the shipped
# compose file reaches an existing install only through an idempotent patch
# here -- the same two patches update.sh carries, producing the same bytes for
# the same input (backend/tests/test_windows_scripts.py checks that against
# update.sh). Each patch finds out whether it is needed (a no-op prints nothing
# and writes nothing), takes a dated .bak copy once, validates the result with
# "docker compose config -q" and puts the old file back if that fails.
# Files are written as UTF-8 without a byte-order mark and with LF line
# endings: a BOM or CRLF in a compose file or .env breaks Docker on a Linux
# engine. PORT_SIGHT_UPDATER_SOURCE_ONLY=1 makes this script stop after these
# definitions when it is dot-sourced (the tests do that).

function Resolve-FullPath {
  param([string]$Path)
  return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Read-LfText {
  param([string]$Path)
  $enc = New-Object System.Text.UTF8Encoding($false)
  return $enc.GetString([System.IO.File]::ReadAllBytes((Resolve-FullPath $Path)))
}

function Write-LfText {
  param([string]$Path, [string]$Text)
  $enc = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllBytes((Resolve-FullPath $Path), $enc.GetBytes($Text))
}

# Lines of a text the way awk reads it: split on LF, no phantom last line.
function ConvertTo-LineList {
  param([string]$Text)
  $list = New-Object System.Collections.Generic.List[string]
  if ($Text.Length -eq 0) { return ,$list }
  foreach ($l in ($Text -split "`n")) { $list.Add($l) }
  if ($list[$list.Count - 1] -eq "") { $list.RemoveAt($list.Count - 1) }
  return ,$list
}

function ConvertFrom-LineList {
  param($Lines)
  if ($Lines.Count -eq 0) { return "" }
  return (($Lines -join "`n") + "`n")
}

# Restrict a file to the current user: inheritance removed, one full-control
# entry. Never fails the caller; says so when it cannot.
function Set-OwnerOnlyAcl {
  param([string]$Path)
  try {
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $acl = Get-Acl -LiteralPath $full
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($r in @($acl.Access)) { $null = $acl.RemoveAccessRule($r) }
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, "FullControl", "Allow")
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $full -AclObject $acl
  } catch {
    Write-Host "  Note: could not restrict $Path to the current user ($($_.Exception.Message)); do it by hand: icacls $Path /inheritance:r /grant:r `"%USERNAME%:F`""
  }
}

function Test-ComposeValid {
  param([string]$File)
  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return $true }
  $full = Resolve-FullPath $File
  $dir = Split-Path -Parent $full
  $leaf = Split-Path -Leaf $full
  $saved = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $ok = $true
  Push-Location $dir
  try {
    & docker compose -f $leaf config -q 2>$null | Out-Null
    $ok = ($LASTEXITCODE -eq 0)
  } catch {
    $ok = $false
  } finally {
    Pop-Location
    $ErrorActionPreference = $saved
  }
  return $ok
}

# True when the file may be patched. Windows line endings and a file that does
# not validate before the patch are left alone (say why, once).
function Test-ComposePatchable {
  param([string]$File)
  $bytes = [System.IO.File]::ReadAllBytes((Resolve-FullPath $File))
  if ($bytes -contains 13) {
    Write-Host "  Note: $File has Windows line endings; not patched automatically (see docs/docker-deployment.md)."
    return $false
  }
  if (-not (Test-ComposeValid $File)) {
    Write-Host "  Note: $File does not validate as it is; not patched. Check it with 'docker compose config'."
    return $false
  }
  return $true
}

# Replace the file with the patched text, keep a dated backup once per day,
# validate, and restore on failure. $What = what was added (for the message).
function Invoke-ComposeApply {
  param([string]$File, [string]$NewText, [string]$What)
  $bak = "$File.bak-" + (Get-Date).ToUniversalTime().ToString("yyyyMMdd")
  if ($NewText.Length -eq 0) {
    Write-Host "  WARNING: patching $File ($What) produced an empty file; left it unchanged."
    return $false
  }
  $enc = New-Object System.Text.UTF8Encoding($false)
  $oldBytes = [System.IO.File]::ReadAllBytes((Resolve-FullPath $File))
  $newBytes = $enc.GetBytes($NewText)
  if ([Convert]::ToBase64String($oldBytes) -ceq [Convert]::ToBase64String($newBytes)) { return $true }
  $keep = "$File.prepatch.$PID"
  Copy-Item -LiteralPath (Resolve-FullPath $File) -Destination (Resolve-FullPath $keep) -Force
  if (-not (Test-Path -LiteralPath (Resolve-FullPath $bak))) {
    Copy-Item -LiteralPath (Resolve-FullPath $File) -Destination (Resolve-FullPath $bak) -Force
  }
  [System.IO.File]::WriteAllBytes((Resolve-FullPath $File), $newBytes)
  if (-not (Test-ComposeValid $File)) {
    Copy-Item -LiteralPath (Resolve-FullPath $keep) -Destination (Resolve-FullPath $File) -Force
    Remove-Item -LiteralPath (Resolve-FullPath $keep) -Force
    Write-Host "  WARNING: the automatic change to $File ($What) did not validate; restored the previous file."
    Write-Host "  The update continues. See docs/troubleshooting.md or ask support."
    return $false
  }
  Remove-Item -LiteralPath (Resolve-FullPath $keep) -Force
  Write-Host "  Added $What to $File (backup: $bak)."
  return $true
}

# The frontend container needs HTTPS_PORT (for its HTTP-to-HTTPS redirect),
# TRUSTED_PROXY_CIDRS and HSTS_MAX_AGE from its environment.
function Add-FrontendEnvironment {
  param([string]$File = "docker-compose.yml")
  if (-not (Test-Path -LiteralPath (Resolve-FullPath $File))) { return }
  $text = Read-LfText $File
  $lines = ConvertTo-LineList $text

  # Scan: where is the frontend service and what does its environment hold.
  $inSvc = $false; $inFront = $false; $inEnv = $false
  $found = $false; $hasEnv = $false; $inline = $false; $style = "map"
  $haveHttps = $false; $haveTrust = $false; $haveHsts = $false
  foreach ($line in $lines) {
    if ($line -cmatch '^[^ #]') {
      $inSvc = ($line -cmatch '^services:'); $inFront = $false; $inEnv = $false
      continue
    }
    if ($inSvc -and ($line -cmatch '^  [^ #][^:]*:')) {
      $inFront = ($line -cmatch '^  frontend:[ \t]*(#.*)?$'); $inEnv = $false
      if ($inFront) { $found = $true }
      continue
    }
    if ($inFront -and ($line -cmatch '^    environment:')) {
      $hasEnv = $true; $inEnv = $true
      $rest = $line -creplace '^    environment:[ \t]*', ''
      if ($rest -ne "" -and ($rest -cnotmatch '^#')) { $inline = $true }
      continue
    }
    if ($inFront -and ($line -cmatch '^    [^ #]')) { $inEnv = $false }
    if ($inFront -and $inEnv) {
      if ($line -cmatch '^      - ') { $style = "list" }
      if ($line -cmatch '^      (- *)?HTTPS_PORT[:=]') { $haveHttps = $true }
      if ($line -cmatch '^      (- *)?TRUSTED_PROXY_CIDRS[:=]') { $haveTrust = $true }
      if ($line -cmatch '^      (- *)?HSTS_MAX_AGE[:=]') { $haveHsts = $true }
    }
  }
  if (-not $found) { return }
  $mHttps = -not $haveHttps; $mTrust = -not $haveTrust; $mHsts = -not $haveHsts
  if ((-not $mHttps) -and (-not $mTrust) -and (-not $mHsts)) { return }
  if ($inline) {
    Write-Host "  Note: the frontend service in $File has an inline environment; add HTTPS_PORT, TRUSTED_PROXY_CIDRS and HSTS_MAX_AGE by hand (see docker-compose.prod.yml)."
    return
  }
  if (-not (Test-ComposePatchable $File)) { return }

  $httpsDefault = "443"
  if ($text.Contains("PORT_SIGHT_CHANNEL: beta")) { $httpsDefault = "8443" }
  $entries = New-Object System.Collections.Generic.List[string]
  if ($style -eq "list") {
    if ($mHttps) { $entries.Add('      - HTTPS_PORT=${HTTPS_PORT:-' + $httpsDefault + '}') }
    if ($mTrust) { $entries.Add('      - TRUSTED_PROXY_CIDRS=${TRUSTED_PROXY_CIDRS:-}') }
    if ($mHsts) { $entries.Add('      - HSTS_MAX_AGE=${HSTS_MAX_AGE:-31536000}') }
  } else {
    if ($mHttps) { $entries.Add('      HTTPS_PORT: ${HTTPS_PORT:-' + $httpsDefault + '}') }
    if ($mTrust) { $entries.Add('      TRUSTED_PROXY_CIDRS: ${TRUSTED_PROXY_CIDRS:-}') }
    if ($mHsts) { $entries.Add('      HSTS_MAX_AGE: ${HSTS_MAX_AGE:-31536000}') }
  }

  # Patch. Blank and comment lines at the end of a service are held back
  # ("pending") so the new block lands before them, as update.sh does.
  $out = New-Object System.Collections.Generic.List[string]
  $pend = New-Object System.Collections.Generic.List[string]
  $inSvc = $false; $inFront = $false; $inserted = $false; $done = $false
  foreach ($line in $lines) {
    $top = ($line -cmatch '^[^ #]')
    $svc = ($inSvc -and ($line -cmatch '^  [^ #][^:]*:'))
    if ($top -or $svc) {
      if ($inFront -and (-not $hasEnv) -and (-not $inserted)) {
        $out.Add("    environment:"); $out.AddRange($entries); $inserted = $true
      }
      $out.AddRange($pend); $pend.Clear()
      $inFront = $false
      if ($top) { $inSvc = ($line -cmatch '^services:') }
      elseif ($line -cmatch '^  frontend:[ \t]*(#.*)?$') { $inFront = $true }
      $out.Add($line)
      continue
    }
    if ($inFront -and (-not $hasEnv) -and (-not $inserted)) {
      if ($line -cmatch '^[ \t]*(#.*)?$') { $pend.Add($line); continue }
      if ($line -cmatch '^    volumes:') {
        $out.Add("    environment:"); $out.AddRange($entries); $inserted = $true
      }
      $out.AddRange($pend); $pend.Clear()
      $out.Add($line)
      continue
    }
    $out.Add($line)
    if ($inFront -and $hasEnv -and (-not $done) -and ($line -cmatch '^    environment:')) {
      $out.AddRange($entries); $done = $true
    }
  }
  if ($inFront -and (-not $hasEnv) -and (-not $inserted)) {
    $out.Add("    environment:"); $out.AddRange($entries); $inserted = $true
  }
  $out.AddRange($pend)
  $null = Invoke-ComposeApply $File (ConvertFrom-LineList $out) "the frontend's HTTPS_PORT / TRUSTED_PROXY_CIDRS / HSTS_MAX_AGE settings"
}

# Container logs are capped (json-file, 20m x 5 files) so they stop growing
# without limit on the database's disk. A service that sets its own logging:
# keeps it; a file that already has an x-logging: block is left alone.
function Add-LogRotation {
  param([string]$File = "docker-compose.yml")
  if (-not (Test-Path -LiteralPath (Resolve-FullPath $File))) { return }
  $lines = ConvertTo-LineList (Read-LfText $File)
  $hasX = $false; $hasServices = $false
  foreach ($l in $lines) {
    if ($l -cmatch '^x-logging:') { $hasX = $true }
    if ($l -cmatch '^services:') { $hasServices = $true }
  }
  if ($hasX) { return }
  if (-not $hasServices) { return }
  if (-not (Test-ComposePatchable $File)) { return }

  $out = New-Object System.Collections.Generic.List[string]
  $pend = New-Object System.Collections.Generic.List[string]
  $inSvc = $false; $item = $false; $hasLog = $false
  foreach ($line in $lines) {
    $top = ($line -cmatch '^[^ #]')
    $svc = ($inSvc -and ($line -cmatch '^  [^ #][^:]*:'))
    if ($top -or $svc) {
      if ($item -and (-not $hasLog)) { $out.Add("    logging: *default-logging") }
      $out.AddRange($pend); $pend.Clear(); $item = $false; $hasLog = $false
      if ($top) {
        if ($line -cmatch '^services:') {
          $out.Add("# Container logs are capped. Docker default json-file driver keeps")
          $out.Add("# every line for ever, on the same disk as the database.")
          $out.Add("x-logging: &default-logging")
          $out.Add("  driver: json-file")
          $out.Add("  options:")
          $out.Add('    max-size: "20m"')
          $out.Add('    max-file: "5"')
          $out.Add("")
        }
        $inSvc = ($line -cmatch '^services:')
      } else {
        $item = $true
      }
      $out.Add($line)
      continue
    }
    if ($item) {
      if ($line -cmatch '^[ \t]*(#.*)?$') { $pend.Add($line); continue }
      if ($line -cmatch '^    logging:') { $hasLog = $true }
      $out.AddRange($pend); $pend.Clear()
    }
    $out.Add($line)
  }
  if ($item -and (-not $hasLog)) { $out.Add("    logging: *default-logging") }
  $out.AddRange($pend)
  $null = Invoke-ComposeApply $File (ConvertFrom-LineList $out) "log rotation (20 MB x 5 files per container)"
}

if ($env:PORT_SIGHT_UPDATER_SOURCE_ONLY -eq "1") { return }

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

if (-not (Test-Path "docker-compose.yml") -or -not (Test-Path ".env")) {
  Write-Host "Run this from your Port-Sight install folder (docker-compose.yml and .env not found in $PSScriptRoot)."
  exit 1
}

# .env holds the database password and the signing/encryption keys: current
# user only (update.sh does chmod 600).
Set-OwnerOnlyAcl ".env"

# -- Channel + self-refresh (v2.13.0-beta.5) -------------------------------
# Same idea as update.sh: fetch this script's current copy for the install's
# channel (beta/ folder for beta installs) and re-run once if it changed, so
# a release that changes what the updater must do never depends on the copy
# already on disk. Best effort.
$releasesUrl = "https://raw.githubusercontent.com/shunsing22/port-sight-releases/main"
$channel = "stable"
$envText = Get-Content ".env" -Raw
$composeText = Get-Content "docker-compose.yml" -Raw
if ($envText -match '(?m)^PORT_SIGHT_VERSION=.*beta' -or $composeText -match 'PORT_SIGHT_CHANNEL: beta') { $channel = "beta" }
$scriptsUrl = $releasesUrl
if ($channel -eq "beta") { $scriptsUrl = "$releasesUrl/beta" }
if ($env:PORT_SIGHT_UPDATER_REFRESHED -ne "1") {
  try {
    $self = Join-Path $PSScriptRoot "update.ps1"
    Invoke-WebRequest -Uri "$scriptsUrl/update.ps1" -OutFile "$self.new" -UseBasicParsing
    if ((Test-Path "$self.new") -and ((Get-Item "$self.new").Length -gt 0)) {
      $newText = Get-Content "$self.new" -Raw
      $oldText = Get-Content $self -Raw
      if ($newText -ne $oldText) {
        Move-Item -Force "$self.new" $self
        Write-Host "Updater refreshed from the $channel channel; re-running."
        $env:PORT_SIGHT_UPDATER_REFRESHED = "1"
        & powershell -NoProfile -ExecutionPolicy Bypass -File $self
        exit $LASTEXITCODE
      }
      Remove-Item -Force "$self.new"
    }
  } catch {
    if (Test-Path "$self.new") { Remove-Item -Force "$self.new" }
  }
}


# -- Flow collector (v2.13 WP N2) --------------------------------
# Existing installs have a local docker-compose.yml copied at install time
# (install.ps1 downloads it once; update.ps1 never re-downloads it) -- so a
# fresh v2.13 release needs to ADD the flow service to whatever is already
# there, idempotently, before pulling (otherwise the pull below never
# fetches the flow image at all). Two independent checks so re-running this
# on an already-updated file is a safe no-op either way.
function Add-FlowCollector {
  $composeFile = "docker-compose.yml"
  $content = Get-Content $composeFile
  $needService = -not ($content -match "port-sight/flow")
  $needUrl = -not ($content -match "FLOW_URL")
  if (-not $needService -and -not $needUrl) { return }

  $portDefault = "2055"
  $tagDefault = "latest"
  if ($content -match "PORT_SIGHT_CHANNEL: beta") {
    $portDefault = "2056"
    $tagDefault = "beta"
  }

  $stamp = Get-Date -Format "yyyyMMdd"
  Copy-Item $composeFile "$composeFile.bak-$stamp" -Force

  $flowBlock = @(
    "  # NetFlow/IPFIX/sFlow collector (v2.13 WP N2) -- decodes flows in"
    "  # memory only, never writes to disk or the database. Not a"
    "  # depends_on of backend: the app must start and run normally"
    "  # when this container is absent. Added by update.ps1."
    "  flow:"
    "    image: ghcr.io/shunsing22/port-sight/flow:`${PORT_SIGHT_VERSION:-$tagDefault}"
    "    restart: unless-stopped"
    "    ports:"
    "      - `"`${FLOW_PORT:-$portDefault}:2055/udp`""
    "    environment:"
    "      PORT_SIGHT_VERSION: `${PORT_SIGHT_VERSION:-$tagDefault}"
    "    mem_limit: `${FLOW_MEM_LIMIT:-2g}"
    "    cpus: `${FLOW_CPUS:-2.0}"
    ""
  )

  $out = New-Object System.Collections.Generic.List[string]
  $inBackend = $false
  $inEnv = $false
  $envDone = $false
  $flowInserted = $false

  foreach ($line in $content) {
    if ($line -match '^  [A-Za-z_][A-Za-z0-9_]*:') {
      $inBackend = ($line -eq "  backend:")
      $inEnv = $false
    }
    if ($needUrl -and $inBackend -and $line -match '^    environment:') {
      $inEnv = $true
      $out.Add($line)
      continue
    }
    if ($needUrl -and $inEnv) {
      if ($line -match '^      [A-Za-z_]') {
        $out.Add($line)
        continue
      }
      if (-not $envDone) {
        $out.Add("      FLOW_URL: http://flow:8085")
        $envDone = $true
      }
      $inEnv = $false
    }
    if ($needService -and -not $flowInserted -and $line -eq "volumes:") {
      $out.AddRange([string[]]$flowBlock)
      $flowInserted = $true
    }
    $out.Add($line)
  }
  if ($needUrl -and $inEnv -and -not $envDone) {
    $out.Add("      FLOW_URL: http://flow:8085")
  }
  if ($needService -and -not $flowInserted) {
    $out.AddRange([string[]]$flowBlock)
  }

  Write-LfText $composeFile (ConvertFrom-LineList $out)

  if ($needService) {
    Write-Host "  Added the flow collector service to docker-compose.yml (UDP port $portDefault; backup: $composeFile.bak-$stamp)."
    Write-Host "  Make sure UDP $portDefault is reachable from your NetFlow/IPFIX/sFlow exporters."
  }
  if ($needUrl) {
    Write-Host "  Added FLOW_URL to the backend service's environment in docker-compose.yml."
  }
}
try { Add-FlowCollector } catch { Write-Host "  (could not update docker-compose.yml for the flow collector: $_)" }
# v2.20.2 compose patches (update.sh has the same two): the frontend's HTTPS
# and proxy settings, and container log rotation.
try { Add-FrontendEnvironment } catch { Write-Host "  (could not add the frontend environment settings to docker-compose.yml: $_)" }
try { Add-LogRotation } catch { Write-Host "  (could not add log rotation to docker-compose.yml: $_)" }

# Raise an older flow service block's resource budget in place: 512m -> 1g
# in v2.13.0-beta.11, then 1g -> 2g and one core -> two in v2.13.13 (see
# update.sh's own comment for the production evidence -- goflow2 was being
# OOM-killed with three exporters on a 1 GiB / 1-core cap). Only values WE
# wrote are replaced, so an admin who has tuned these keeps their own.
try {
  $lines = Get-Content "docker-compose.yml"
  $inFlow = $false; $changed = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^  [A-Za-z_][A-Za-z0-9_]*:') { $inFlow = ($lines[$i] -eq "  flow:") }
    if ($inFlow -and $lines[$i] -match '^\s+mem_limit: (512m|1g)\s*$') {
      $lines[$i] = '    mem_limit: ${FLOW_MEM_LIMIT:-2g}'; $changed = $true
    }
    if ($inFlow -and $lines[$i] -match '^\s+cpus: 1\.0\s*$') {
      $lines[$i] = '    cpus: ${FLOW_CPUS:-2.0}'; $changed = $true
    }
  }
  if ($changed) { Write-LfText "docker-compose.yml" (ConvertFrom-LineList $lines); Write-Host "  Raised the flow collector's memory and CPU limits (2g / 2 cores) in docker-compose.yml." }
} catch { }

# v2.13.13: give an older install's flow block the PORT_SIGHT_VERSION
# variable so the collector can log and report which build it is (it used to
# log a hardcoded literal). See update.sh for the matching logic. Skipped
# when the block already has an `environment:` key, so a hand-edited compose
# file never gets a duplicate YAML key; the guard anchors on key lines
# because the flow service's `image:` line contains PORT_SIGHT_VERSION as
# part of its tag.
try {
  $raw = Get-Content "docker-compose.yml"
  $inFlow = $false; $hasEnv = $false
  foreach ($line in $raw) {
    if ($line -match '^  [A-Za-z_][A-Za-z0-9_]*:') { $inFlow = ($line -eq "  flow:") }
    if ($inFlow -and ($line -match '^    environment:' -or $line -match '^      PORT_SIGHT_VERSION:')) { $hasEnv = $true }
  }
  if ((Select-String -Path "docker-compose.yml" -Pattern 'port-sight/flow' -Quiet) -and (-not $hasEnv)) {
    $tagDefaultEnv = "latest"
    if (Select-String -Path "docker-compose.yml" -Pattern 'PORT_SIGHT_VERSION:-beta' -Quiet) { $tagDefaultEnv = "beta" }
    $out = New-Object System.Collections.Generic.List[string]
    $inFlow = $false; $inserted = $false
    foreach ($line in $raw) {
      if ($line -match '^  [A-Za-z_][A-Za-z0-9_]*:') { $inFlow = ($line -eq "  flow:") }
      if ($inFlow -and (-not $inserted) -and ($line -match '^    (mem_limit|cpus):')) {
        $out.Add("    environment:")
        $out.Add('      PORT_SIGHT_VERSION: ${PORT_SIGHT_VERSION:-' + $tagDefaultEnv + '}')
        $inserted = $true
      }
      $out.Add($line)
    }
    if ($inserted) {
      Write-LfText "docker-compose.yml" (ConvertFrom-LineList $out)
      Write-Host "  Told the flow collector its own version (PORT_SIGHT_VERSION) in docker-compose.yml."
    }
  }
} catch { }

Write-Host "Updating Port-Sight in $PSScriptRoot"
& docker compose pull
& docker compose up -d
# A plain "up -d" has been seen to leave the frontend on the old image.
& docker compose up -d --force-recreate frontend 2>$null

# Which tag the stack runs (kept even when the stack is stopped).
$keep = "latest"
$line = Get-Content ".env" | Where-Object { $_ -match '^PORT_SIGHT_VERSION=' } | Select-Object -Last 1
if ($line) { $v = ($line -split "=", 2)[1].Trim().Trim('"').Trim("'"); if ($v) { $keep = $v } }

$removed = 0
$refs = & docker images --filter "reference=ghcr.io/shunsing22/port-sight/*" --format "{{.Repository}}:{{.Tag}}" 2>$null
foreach ($ref in $refs) {
  if (-not $ref -or $ref.EndsWith(":<none>") -or $ref.EndsWith(":$keep")) { continue }
  # Docker refuses to remove a tag a container still uses -- the guard we want.
  & docker image rm $ref 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { Write-Host "  removed $ref"; $removed++ }
}
# Untagged leftovers (the previous :latest after each pull); dangling only.
& docker image prune -f | Select-String "Total reclaimed" | ForEach-Object { Write-Host "  $_" }

Write-Host ""
& docker compose ps
Write-Host ""
Write-Host "  Port-Sight updated; removed $removed old image tag(s). Version: see Admin > System."
