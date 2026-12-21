#requires -Version 7.0

Set-StrictMode -Version Latest

function Read-ItemOrganizerSettings {
    param([string]$Path)
    $result = @{}
    foreach ($line in Get-Content -LiteralPath $Path -ErrorAction Stop) {
        if (-not $line -or $line.StartsWith('#')) { continue }
        if ($line -notmatch '^([A-Z][A-Z0-9_]*)=(.+)$' -or $result.ContainsKey($Matches[1])) {
            throw 'Settings require unique, nonempty, unquoted KEY=value entries.'
        }
        $result[$Matches[1]] = $Matches[2]
    }
    return $result
}

function Save-ItemOrganizerDownload {
    param([string]$Uri, [string]$Path, [string]$Sha256 = '')
    $address = [uri]$Uri
    if (-not $address.IsAbsoluteUri -or $address.Scheme -ne 'https' -or
        $address.UserInfo -or $address.Query -or $address.Fragment) {
        throw 'Installer downloads require HTTPS without embedded credentials, queries or fragments.'
    }
    Invoke-WebRequest -Uri $address -OutFile $Path -TimeoutSec 600 -ErrorAction Stop
    if ($Sha256 -and (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Sha256) {
        Remove-Item -LiteralPath $Path -Force
        throw 'Downloaded prerequisite failed its pinned SHA-256 integrity check.'
    }
}

function Get-ItemOrganizerDistributions {
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { return @() }
    $output = @(& wsl.exe --list --verbose 2>&1)
    $listing = ($output -join "`n").Replace([string][char]0, '')
    $result = @()
    foreach ($line in $listing -split "`n") {
        if ($line -match '^\s*\*?\s*(.+?)\s+\S+\s+([12])\s*$') {
            $result += [pscustomobject]@{ Name = $Matches[1].Trim(); Version = [int]$Matches[2] }
        }
    }
    if ($LASTEXITCODE -ne 0 -and $listing -notmatch 'no installed distributions') {
        throw 'Cannot list WSL distributions. Resolve the WSL error before continuing.'
    }
    return $result
}

function Get-ItemOrganizerUbuntu {
    param([string]$Requested = '')
    $eligible = @()
    foreach ($distribution in @(Get-ItemOrganizerDistributions)) {
        if ($Requested -and $distribution.Name -ne $Requested) { continue }
        if ($distribution.Version -ne 2) {
            if ($Requested) { throw 'The selected distribution is WSL 1; conversion must be explicitly administrator-managed.' }
            continue
        }
        $release = @(& wsl.exe --distribution $distribution.Name --user root --exec cat /etc/os-release)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect the selected WSL distribution.' }
        if (($release -join "`n") -match '(?m)^ID=ubuntu\r?$') {
            $eligible += $distribution.Name
        } elseif ($Requested) {
            throw 'The selected WSL distribution is not Ubuntu.'
        }
    }
    if ($eligible.Count -gt 1) { throw 'Several Ubuntu WSL 2 distributions exist; specify --distribution.' }
    if ($Requested -and $eligible.Count -eq 0) { throw 'The explicitly selected Ubuntu WSL 2 distribution is not installed.' }
    if ($eligible.Count -eq 1) { return $eligible[0] }
    return ''
}

function Protect-ItemOrganizerWindowsFile {
    param([string]$Path)
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetOwner($user)
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sid in @($user, [Security.Principal.SecurityIdentifier]::new('S-1-5-18'),
        [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow'))
    }
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
}

function Test-ItemOrganizerAdministrator {
    $admin = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    return $admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-ItemOrganizerPlatform {
    param([string]$Manifest, [string]$Requested = '')
    $settings = Read-ItemOrganizerSettings $Manifest
    $pins = Read-ItemOrganizerSettings (Join-Path $PSScriptRoot 'tool-versions.conf')
    foreach ($key in @('WSL_RELEASE_BASE_URI', 'UBUNTU_WSL_BASE_URI', 'NUGET_CONFIG', 'NPM_CONFIG')) {
        if (-not $settings.ContainsKey($key)) { throw "Missing installer source key $key." }
    }
    if (-not (Test-ItemOrganizerAdministrator)) {
        throw 'Run the opt-in prerequisite installer from elevated PowerShell 7 (pwsh).'
    }
    Import-Module Dism -UseWindowsPowerShell -Force -ErrorAction Stop
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('itemorganizer-prerequisites-' + [guid]::NewGuid())
    [void][IO.Directory]::CreateDirectory($temporary)
    try {
        $restart = $false
        foreach ($feature in @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform')) {
            $state = Get-WindowsOptionalFeature -Online -FeatureName $feature -ErrorAction Stop
            if ($state.State -ne 'Enabled') {
                $changed = Enable-WindowsOptionalFeature -Online -FeatureName $feature -All -NoRestart -ErrorAction Stop
                $restart = $restart -or $changed.RestartNeeded
            }
        }
        if ($restart) { throw 'WSL Windows features are enabled. Restart Windows manually, then rerun this installer.' }
        $architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
        if ($architecture -notin @('x64', 'arm64')) { throw 'WSL installation supports x64/arm64 Windows only.' }
        $wslVersion = @(& wsl.exe --version 2>&1)
        if ($LASTEXITCODE -ne 0) {
            $msi = Join-Path $temporary 'wsl.msi'
            $base = $settings.WSL_RELEASE_BASE_URI.TrimEnd('/')
            Save-ItemOrganizerDownload "$base/$($pins.WSL_VERSION)/wsl.$($pins.WSL_VERSION).0.$architecture.msi" $msi
            $signature = Get-AuthenticodeSignature -LiteralPath $msi
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
                throw 'WSL installer does not have a valid Microsoft signature.'
            }
            $process = Start-Process msiexec.exe -ArgumentList @('/i', "`"$msi`"", '/passive', '/norestart') -Wait -PassThru
            if ($process.ExitCode -eq 3010) { throw 'WSL requires a Windows restart. Restart manually and rerun.' }
            if ($process.ExitCode -ne 0) { throw "WSL installation failed with exit $($process.ExitCode)." }
        }
        $distribution = Get-ItemOrganizerUbuntu $Requested
        if (-not $distribution) {
            $distribution = 'Ubuntu-24.04'
            if (@(Get-ItemOrganizerDistributions | Where-Object Name -eq $distribution).Count) {
                throw 'Ubuntu-24.04 already exists but is not eligible; it will not be replaced or converted.'
            }
            $imageArchitecture = if ($architecture -eq 'x64') { 'amd64' } else { 'arm64' }
            $hash = $pins["UBUNTU_WSL_$($imageArchitecture.ToUpperInvariant())_SHA256"]
            $image = Join-Path $temporary 'ubuntu.wsl'
            $base = $settings.UBUNTU_WSL_BASE_URI.TrimEnd('/')
            $release = $pins.UBUNTU_WSL_VERSION
            $releasePath = "$release"
            if ($imageArchitecture -eq 'arm64') {
                if (-not $settings.ContainsKey('UBUNTU_WSL_ARM64_BASE_URI')) { throw 'Missing installer source key UBUNTU_WSL_ARM64_BASE_URI.' }
                $base = $settings.UBUNTU_WSL_ARM64_BASE_URI.TrimEnd('/')
                $releasePath = "$release/release"
            }
            Save-ItemOrganizerDownload "$base/$releasePath/ubuntu-$release-wsl-$imageArchitecture.wsl" $image $hash
            & wsl.exe --install --from-file $image --name $distribution --version 2 --no-launch | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Ubuntu installation failed; inspect WSL diagnostics. No existing distribution was removed.' }
        }
        foreach ($key in @('NUGET_CONFIG', 'NPM_CONFIG')) {
            if ([IO.Path]::IsPathFullyQualified($settings[$key]) -and -not $settings[$key].StartsWith('/')) {
                if (-not (Test-Path -LiteralPath $settings[$key] -PathType Leaf)) { throw "Native $key file is missing." }
                Protect-ItemOrganizerWindowsFile $settings[$key]
            }
        }
        return $distribution
    } finally {
        foreach ($name in @('wsl.msi', 'ubuntu.wsl')) {
            $path = Join-Path $temporary $name
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
        Remove-Item -LiteralPath $temporary -Force
    }
}

function ConvertTo-ItemOrganizerWslPath {
    param([string]$Distribution, [string]$Path)

    if ($Path.StartsWith('/')) {
        return $Path
    }
    $windowsPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    $converted = @(& wsl.exe --distribution $Distribution --user root --exec wslpath -a -u $windowsPath)
    if ($LASTEXITCODE -ne 0 -or $converted.Count -ne 1) {
        throw 'WSL path conversion failed. Check that the selected distribution can access the file.'
    }
    $linuxPath = ([string]$converted[0]).TrimEnd("`r")
    if (-not $linuxPath.StartsWith('/')) {
        throw 'WSL returned an invalid absolute path.'
    }
    return $linuxPath
}

function Start-ItemOrganizerWslKeepAlive {
    param([string]$Distribution, [string]$ScriptPath)
    $start = [Diagnostics.ProcessStartInfo]::new('wsl.exe')
    $start.UseShellExecute = $true
    $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    foreach ($argument in @('--distribution', $Distribution, '--user', 'root', '--exec',
        'bash', $ScriptPath, '--internal-keepalive')) {
        $start.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::Start($start)
    Start-Sleep -Seconds 1
    if ($process.HasExited) {
        throw "WSL workspace keepalive exited with code $($process.ExitCode); detached servers may stop."
    }
}

function Disable-ItemOrganizerHypervisorLaunch {
    & "$env:SystemRoot\System32\bcdedit.exe" /set '{current}' hypervisorlaunchtype off | Out-Host
    return $LASTEXITCODE
}

function Invoke-ItemOrganizerWsl {
    param(
        [ValidateSet('start-environment', 'stop-environment', 'install-prerequisites', 'reset-and-seed', 'smoke-test', 'backup-db', 'restore-db')]
        [string]$ScriptName,
        [string[]]$ScriptArguments = @()
    )

    $distribution = ''
    $distributionSpecified = $false
    $stopWsl = $ScriptName -eq 'stop-environment'
    $keepHyperV = $false
    $forwarded = [System.Collections.Generic.List[string]]::new()
    for ($index = 0; $index -lt $ScriptArguments.Count; $index++) {
        if ($ScriptArguments[$index] -eq '--stop-wsl' -and $ScriptName -eq 'stop-environment') {
            $stopWsl = $true
        } elseif ($ScriptArguments[$index] -eq '--keep-wsl' -and $ScriptName -eq 'stop-environment') {
            $stopWsl = $false
        } elseif ($ScriptArguments[$index] -eq '--keep-hyperv' -and $ScriptName -eq 'stop-environment') {
            $keepHyperV = $true
        } elseif ($ScriptArguments[$index] -eq '--distribution') {
            if ($distributionSpecified -or $index + 1 -ge $ScriptArguments.Count -or
                [string]::IsNullOrWhiteSpace($ScriptArguments[$index + 1]) -or
                $ScriptArguments[$index + 1].StartsWith('--')) {
                throw '--distribution requires one distribution name and may be specified only once.'
            }
            $distribution = $ScriptArguments[++$index]
            $distributionSpecified = $true
        } else {
            $forwarded.Add($ScriptArguments[$index])
        }
    }

    $disableHypervisor = $stopWsl -and -not $keepHyperV -and '--help' -notin $forwarded
    if ($disableHypervisor) {
        if (-not (Test-ItemOrganizerAdministrator)) {
            throw 'Run stop-environment.ps1 in elevated PowerShell 7 to disable Hyper-V at boot, or use --keep-hyperv to leave boot settings unchanged.'
        }
        Write-Warning 'Stopping all WSL distributions and disabling the Windows hypervisor at next boot. This affects WSL 2, Hyper-V and virtualization-based security.'
    }

    if ($ScriptName -eq 'install-prerequisites' -and '--install' -in $forwarded) {
        $sourceIndex = $forwarded.IndexOf('--sources')
        if ($sourceIndex -lt 0 -or $sourceIndex + 1 -ge $forwarded.Count) { throw '--install requires --sources.' }
        $distribution = Initialize-ItemOrganizerPlatform -Manifest $forwarded[$sourceIndex + 1] -Requested $distribution
    } else {
        $distribution = Get-ItemOrganizerUbuntu $distribution
        if (-not $distribution) { throw 'No eligible Ubuntu WSL 2 distribution is installed. Run the explicit prerequisite installer.' }
    }

    $pathOptions = @('--sources', '--ai-config', '--credentials', '--download-auth', '--apt-auth', '--docker-config', '--custom-ca', '--directory', '--file')
    for ($index = 0; $index -lt $forwarded.Count; $index++) {
        if ($forwarded[$index] -in $pathOptions) {
            if ($index + 1 -ge $forwarded.Count -or [string]::IsNullOrEmpty($forwarded[$index + 1]) -or
                $forwarded[$index + 1].StartsWith('--')) {
                throw "$($forwarded[$index]) requires a file or directory path."
            }
            $index++
            $forwarded[$index] = ConvertTo-ItemOrganizerWslPath -Distribution $distribution -Path $forwarded[$index]
        }
    }

    $scriptPath = ConvertTo-ItemOrganizerWslPath -Distribution $distribution -Path (Join-Path $PSScriptRoot "$ScriptName.sh")
    $command = [System.Collections.Generic.List[string]]::new()
    $command.Add('bash')
    $command.Add($scriptPath)
    if ($ScriptName -eq 'smoke-test') {
        $command.Add('--host')
    }
    $command.AddRange($forwarded)
    & wsl.exe --distribution $distribution --user root --exec @command | Out-Host
    $status = $LASTEXITCODE
    if ($status -eq 0 -and $stopWsl -and '--help' -notin $forwarded) {
        & wsl.exe --shutdown | Out-Host
        $status = $LASTEXITCODE
        if ($status -ne 0 -or -not $disableHypervisor) { return $status }
        $status = Disable-ItemOrganizerHypervisorLaunch
        if ($status -ne 0) {
            Write-Error 'WSL stopped, but changing hypervisor launch failed.' -ErrorAction Continue
            return $status
        }
        Write-Host 'Restart Windows manually to run without the hypervisor.'
        Write-Host "To restore WSL 2 and Hyper-V, run as administrator: bcdedit.exe /set '{current}' hypervisorlaunchtype auto"
        Write-Host 'Then restart Windows again.'
        return 0
    }
    if ($status -eq 0 -and $ScriptName -eq 'start-environment' -and '--detach' -in $forwarded -and
        '--validate-only' -notin $forwarded -and '--skip-application-start' -notin $forwarded -and
        '--prepare-workspace' -notin $forwarded -and '--help' -notin $forwarded) {
        # systemd services alone do not keep a WSL distribution running.
        Start-ItemOrganizerWslKeepAlive -Distribution $distribution -ScriptPath $scriptPath
    }
    return $status
}
