#requires -Version 7

<#
.SYNOPSIS
    Pulls upstream mem0/openmemory changes and replays local patches on top.

.DESCRIPTION
    Maintains the fork-tracking layout described in README_Local.md:
      - upstream-main : pristine mirror of upstream/main (fast-forward only)
      - local         : your patches as commits on top of upstream-main

    The script:
      1. Fetches upstream.
      2. Fast-forwards upstream-main to upstream/main.
      3. Rebases local onto upstream-main.
      4. Rebuilds the openmemory-mcp image with a GIT_REV build arg.
      5. Restarts the openmemory stack.
      6. Pushes branches and tags to origin if origin is configured.

    On rebase conflict the script stops and leaves you in the conflict state.

.PARAMETER Push
    Push 'upstream-main' and 'local' (with --force-with-lease) plus tags to 'origin'
    after a successful rebuild. Skipped if no 'origin' remote is configured.

.PARAMETER Tag
    Optional tag to place on the new HEAD of 'local'. Example: -Tag v1.0.12-local.1

.PARAMETER SkipBuild
    Do the git work but don't rebuild the docker image or restart the stack.

.EXAMPLE
    .\update-from-upstream.ps1
    .\update-from-upstream.ps1 -Tag v1.0.12-local.1 -Push
#>

[CmdletBinding()]
param(
    [switch]$Push,
    [string]$Tag,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$repoRoot     = $PSScriptRoot
$composeDir   = Join-Path $repoRoot 'openmemory'
$composeFile  = Join-Path $composeDir 'docker-compose.yml'

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments = $true)] [string[]]$Args)
    & git -C $repoRoot @Args
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Args -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Test-WorkingTreeClean {
    $status = & git -C $repoRoot status --porcelain
    if ($status) {
        Write-Host "Working tree is dirty:" -ForegroundColor Yellow
        Write-Host $status
        throw "Refusing to update from upstream with a dirty working tree. Commit or stash first."
    }
}

Write-Host "==> Repo root: $repoRoot"

Test-WorkingTreeClean

Write-Host "==> Fetching upstream..."
Invoke-Git fetch upstream --tags --prune

Write-Host "==> Fast-forwarding 'upstream-main' to 'upstream/main'..."
Invoke-Git checkout upstream-main
Invoke-Git merge --ff-only upstream/main

Write-Host "==> Rebasing 'local' onto 'upstream-main'..."
Invoke-Git checkout local
& git -C $repoRoot rebase upstream-main
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "Rebase paused due to conflicts." -ForegroundColor Red
    Write-Host "Resolve conflicts, then run:" -ForegroundColor Yellow
    Write-Host "  git -C `"$repoRoot`" rebase --continue" -ForegroundColor Yellow
    Write-Host "Re-run this script (without -Push) to finish the build/up cycle." -ForegroundColor Yellow
    exit 1
}

if ($Tag) {
    Write-Host "==> Tagging local HEAD as $Tag..."
    Invoke-Git tag $Tag
}

if (-not $SkipBuild) {
    $gitRev = (& git -C $repoRoot describe --tags --always --dirty).Trim()
    Write-Host "==> Building openmemory-mcp image (GIT_REV=$gitRev)..."
    & docker compose -f $composeFile build --build-arg "GIT_REV=$gitRev" openmemory-mcp
    if ($LASTEXITCODE -ne 0) { throw "docker compose build failed" }

    Write-Host "==> Bringing the stack up..."
    & docker compose -f $composeFile up -d
    if ($LASTEXITCODE -ne 0) { throw "docker compose up failed" }

    Write-Host "==> Running revision: $gitRev"
}

if ($Push) {
    $hasOrigin = $false
    try { Invoke-Git remote get-url origin | Out-Null; $hasOrigin = $true } catch { $hasOrigin = $false }

    if ($hasOrigin) {
        Write-Host "==> Pushing branches and tags to 'origin'..."
        Invoke-Git push origin upstream-main
        Invoke-Git push origin local --force-with-lease
        Invoke-Git push origin --tags
    } else {
        Write-Host "==> No 'origin' remote configured. Skipping push." -ForegroundColor Yellow
        Write-Host "    Add it with: git remote add origin <your-fork-url>"
    }
}

Write-Host ""
Write-Host "Done." -ForegroundColor Green
