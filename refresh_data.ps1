# Refresh the bundled data/ files from the SharePoint-synced payroll folder and
# push to GitHub so the Streamlit Cloud deploy picks up the latest payroll
# register + C2C exports.
#
# Usage:
#   .\refresh_data.ps1
# or just double-click the file in Explorer.
#
# Safe to run repeatedly — if nothing changed since last push, it skips the commit.
#
# The payroll register is exported with a timestamped name
# (Payroll_Register_Export_by_Date_Range_<stamp>.xlsx); this copies the NEWEST one
# to the stable name data/payroll_register.xlsx that the app looks for. The C2C
# files already have stable names.

$ErrorActionPreference = "Stop"

$repo = $PSScriptRoot
$dst  = Join-Path $repo "data"

# Source = the SharePoint-synced payroll-audit folder in this user's OneDrive.
# Override by setting $env:PAYROLL_AUDIT_DIR before running, if your sync path
# differs.
$src = $env:PAYROLL_AUDIT_DIR
if (-not $src) {
    $src = Join-Path $env:USERPROFILE "OakTree Software, Inc d b a OakTree Staffing\Management - PBW Agents\OakTree Operations\_shared\payroll-audit"
}

if (-not (Test-Path $src)) {
    Write-Error "Payroll-audit folder not found: $src`nSet `$env:PAYROLL_AUDIT_DIR to the correct path and re-run."
}
if (-not (Test-Path $dst)) { New-Item -ItemType Directory -Force $dst | Out-Null }

Set-Location $repo
Write-Host "Copying source files from the synced payroll folder..." -ForegroundColor Cyan

# Newest payroll register -> stable name.
$register = Get-ChildItem -Path $src -Filter "Payroll_Register_Export_*.xlsx" |
    Where-Object { $_.Name -notlike "~$*" } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $register) {
    Write-Error "No Payroll_Register_Export_*.xlsx found in $src"
}
Copy-Item $register.FullName (Join-Path $dst "payroll_register.xlsx") -Force
Write-Host "  payroll_register.xlsx  <-  $($register.Name)"

# C2C files (stable names).
foreach ($name in @("C2C - CTS.xlsx", "C2C - OTS.xlsx")) {
    $path = Join-Path $src $name
    if (Test-Path $path) {
        Copy-Item $path (Join-Path $dst $name) -Force
        Write-Host "  $name"
    } else {
        Write-Host "  (skipped, not found) $name" -ForegroundColor Yellow
    }
}

# Stage and commit only if the data actually changed.
git add data/ | Out-Null
$status = git status --porcelain data/
if ($status) {
    Write-Host ""
    Write-Host "Changes to commit:" -ForegroundColor Cyan
    $status | ForEach-Object { Write-Host "  $_" }
    $stamp = Get-Date -Format "yyyy-MM-dd HH:mm"
    git commit -m "Refresh data $stamp" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "git commit FAILED (exit $LASTEXITCODE). Nothing pushed." -ForegroundColor Red
        exit 1
    }
} else {
    Write-Host ""
    Write-Host "No new data changes." -ForegroundColor Yellow
}

# Integrate anything that landed on the remote first (e.g. a file added through
# the GitHub/Streamlit web UI) BEFORE pushing, so the push is a clean
# fast-forward. Without this, one divergent commit on the remote makes every
# push fail; because the old script ignored that failure, refresh commits piled
# up locally and the Cloud app silently went stale. --autostash protects any
# stray local edits during the rebase.
Write-Host "Syncing with GitHub (pull --rebase)..." -ForegroundColor Cyan
git pull --rebase --autostash origin main
if ($LASTEXITCODE -ne 0) {
    git rebase --abort 2>$null
    Write-Host "Could not rebase onto origin/main (likely a merge conflict). Your" -ForegroundColor Red
    Write-Host "commits are saved locally but NOT pushed. Resolve it by hand, then run:" -ForegroundColor Red
    Write-Host "  git push origin main" -ForegroundColor Red
    exit 1
}

# Push only if we are actually ahead of the remote (covers commits from this run
# AND any that failed to push on earlier runs).
$ahead = git rev-list --count origin/main..HEAD
if ([int]$ahead -eq 0) {
    Write-Host ""
    Write-Host "Already up to date with GitHub. Cloud app has the latest." -ForegroundColor Yellow
    exit 0
}

Write-Host "Pushing $ahead commit(s) to GitHub..." -ForegroundColor Cyan
git push origin main
if ($LASTEXITCODE -ne 0) {
    Write-Host "git push FAILED (exit $LASTEXITCODE). Your commit(s) are saved locally" -ForegroundColor Red
    Write-Host "but are NOT on GitHub, so Streamlit Cloud will NOT see them. Fix the" -ForegroundColor Red
    Write-Host "push (check network / credentials) and re-run this script." -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Pushed $ahead commit(s). Streamlit Cloud will auto-redeploy in ~30 seconds." -ForegroundColor Green
