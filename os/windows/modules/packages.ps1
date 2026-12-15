# os/windows/modules/packages.ps1 -- Chocolatey bootstrap and package install.
#
# Packages that choco already tracks, or whose command is already on PATH, are skipped.
# That matters for git: when the installer runs from Git Bash, git's own files are in use
# and its setup exits 1. Upgrade git from PowerShell, not Git Bash.

function Invoke-PackagesModule {
    Write-Info 'Installing packages...'

    if (-not (Get-Command choco -ErrorAction SilentlyContinue)) {
        Invoke-Step 'install Chocolatey' {
            Set-ExecutionPolicy Bypass -Scope Process -Force
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
            Invoke-Expression ((New-Object Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
        }
        Update-SessionPath
    }

    $installed = Get-ChocoInstalled
    $failed = [System.Collections.Generic.List[string]]::new()

    foreach ($entry in (Read-PackageList (Join-Path $global:Dotfiles.Win 'choco-packages.txt'))) {
        $pkg = $entry.Id
        if ($installed.Contains($pkg)) {
            Write-Debug2 "already installed: $pkg"
            continue
        }
        if ($entry.Command -and (Get-Command $entry.Command -ErrorAction SilentlyContinue)) {
            Write-Debug2 "already on PATH ($($entry.Command)): $pkg"
            continue
        }

        Invoke-Step "choco install $pkg" {
            choco install $pkg -y --no-progress --limit-output
            if ($LASTEXITCODE -notin 0, 1641, 3010) {
                $failed.Add($pkg)
                throw "choco exited with $LASTEXITCODE"
            }
        }
    }

    if ($failed.Count -gt 0) {
        Write-Warn "Packages that failed to install: $($failed -join ', ')"
    }

    Update-SessionPath
}

# Parses '<id> [command]' lines; blank lines and '#' comments are ignored.
function Read-PackageList {
    param([string]$Path)
    foreach ($line in (Get-Content $Path)) {
        $line = ($line -replace '#.*$', '').Trim()
        if (-not $line) { continue }
        $parts = $line -split '\s+'
        [pscustomobject]@{ Id = $parts[0]; Command = $(if ($parts.Count -gt 1) { $parts[1] }) }
    }
}

# Package ids choco already tracks (choco v2 `list` is local-only).
function Get-ChocoInstalled {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        foreach ($line in (choco list --limit-output 2>$null)) {
            $id = ($line -split '\|')[0]
            if ($id) { [void]$set.Add($id) }
        }
    }
    # Comma keeps PowerShell from unrolling the set into the pipeline.
    return , $set
}
