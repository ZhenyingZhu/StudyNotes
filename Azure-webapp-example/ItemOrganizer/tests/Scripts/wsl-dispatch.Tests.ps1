#requires -Version 7.0

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$project = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. (Join-Path $project 'scripts\linux_containers\wsl-dispatch.ps1')
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('itemorganizer-wsl-test-' + [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($temporary)
$manifest = Join-Path $temporary 'sources with spaces.conf'
$native = Join-Path $temporary 'native config'
Set-Content -LiteralPath $native -Value 'synthetic'
Set-Content -LiteralPath $manifest -Value @(
    "NUGET_CONFIG=$native", "NPM_CONFIG=$native",
    'WSL_RELEASE_BASE_URI=https://wsl.example/releases',
    'UBUNTU_WSL_BASE_URI=https://ubuntu.example/wsl',
    'UBUNTU_WSL_ARM64_BASE_URI=https://ubuntu.example/arm64')
$script:calls = [Collections.Generic.List[object]]::new()
$script:scenario = 'success'
$script:installed = $false
$script:passed = 0

function wsl.exe {
    $script:calls.Add([string[]]$args)
    if ($args[0] -eq '--distribution' -and
        ($args[2] -ne '--user' -or $args[3] -ne 'root')) {
        throw 'Distribution commands must not depend on a personal default WSL account.'
    }
    $global:LASTEXITCODE = 0
    if ($args[0] -eq '--version') { return 'WSL version: 3.0.5.0' }
    if ($args[0] -eq '--install') { $script:installed = $true; return }
    if ($args[0] -eq '--shutdown') {
        if ($script:scenario -eq 'shutdown-failure') { $global:LASTEXITCODE = 29 }
        return
    }
    if ($args[0] -eq '--list') {
        if ($script:scenario -eq 'list-failure') { $global:LASTEXITCODE = 19; return 'Listing failed' }
        if ($script:scenario -eq 'empty' -and -not $script:installed) {
            $global:LASTEXITCODE = 1
            return 'Windows Subsystem for Linux has no installed distributions.'
        }
        $version = if ($script:scenario -eq 'wsl1') { 1 } else { 2 }
        $name = if ($script:installed) { 'Ubuntu-24.04' } else { 'Ubuntu' }
        $listing = "* $name Stopped $version"
        if ($script:scenario -eq 'multiple') { $listing += "`n Ubuntu-24.04 Running 2" }
        if ($script:scenario -eq 'utf16') { $listing = ($listing.ToCharArray() | ForEach-Object { "$_$([char]0)" }) -join '' }
        return $listing
    }
    if ('cat' -in $args) {
        if ($script:scenario -eq 'not-ubuntu') { return 'ID=debian' }
        return 'ID=ubuntu'
    }
    if ('id' -in $args) { return 'developer' }
    if ('wslpath' -in $args) {
        if ($script:scenario -eq 'path-failure') { $global:LASTEXITCODE = 21; return }
        if ($script:scenario -eq 'invalid-path') { return 'relative/path' }
        $path = $args[$args.Count - 1]
        if ($path -match '^([A-Za-z]):\\(.*)$') {
            return "/mnt/$($Matches[1].ToLowerInvariant())/$($Matches[2].Replace('\', '/'))"
        }
        throw 'Unexpected path in test.'
    }
    if ($script:scenario -eq 'command-failure') { $global:LASTEXITCODE = 23 }
    Write-Output 'Simulated application output'
}
function Test-ItemOrganizerAdministrator { return $script:scenario -ne 'not-admin' }
function Disable-ItemOrganizerHypervisorLaunch {
    $script:calls.Add(@('disable-hypervisor'))
    if ($script:scenario -eq 'boot-failure') { return 31 }
    return 0
}
function Start-ItemOrganizerWslKeepAlive {
    param([string]$Distribution, [string]$ScriptPath)
    $script:calls.Add([string[]]@('keepalive', $Distribution, $ScriptPath))
}
function Import-Module {
    param([string]$Name, [switch]$UseWindowsPowerShell, [switch]$Force, [string]$ErrorAction)
    $script:calls.Add([string[]]@('import', $Name, $UseWindowsPowerShell.IsPresent, $Force.IsPresent, $ErrorAction))
    if ($script:scenario -eq 'import-failure') { throw 'DISM compatibility import failed.' }
}
function Get-WindowsOptionalFeature {
    $imports = @($script:calls | Where-Object { $_[0] -eq 'import' })
    if ($imports.Count -ne 1) { throw 'DISM compatibility import must precede feature queries.' }
    Assert-Equal $imports[0][1] 'Dism'
    Assert-Equal $imports[0][2] 'True'
    Assert-Equal $imports[0][3] 'True'
    Assert-Equal $imports[0][4] 'Stop'
    return [pscustomobject]@{ State = 'Enabled' }
}
function Enable-WindowsOptionalFeature { throw 'Unexpected host feature change in test.' }
function Save-ItemOrganizerDownload {
    param([string]$Uri, [string]$Path, [string]$Sha256)
    $script:calls.Add(@('download', $Uri, $Sha256))
    Set-Content -LiteralPath $Path -Value 'synthetic archive'
}
function Protect-ItemOrganizerWindowsFile {
    param([string]$Path)
    $script:calls.Add(@('protect', $Path))
}
function Assert-Equal {
    param($Actual, $Expected)
    if ($Actual -cne $Expected) { throw "Expected '$Expected', got '$Actual'." }
}
function Pass {
    param([string]$Name)
    $script:passed++
    Write-Host "PASS: $Name"
}
function Invoke-Test {
    param([string]$Name, [string[]]$Arguments = @(), [string]$Scenario = 'success')
    $script:scenario = $Scenario
    $script:installed = $false
    $script:calls.Clear()
    return Invoke-ItemOrganizerWsl -ScriptName $Name -ScriptArguments $Arguments
}
function Assert-Failure {
    param([string]$Name, [string[]]$Arguments, [string]$Scenario, [string]$Message)
    $failed = $false
    try { Invoke-Test $Name $Arguments $Scenario | Out-Null } catch {
        if (-not $_.Exception.Message.Contains($Message)) { throw }
        $failed = $true
    }
    Assert-Equal $failed $true
    foreach ($call in $script:calls) {
        if ('bash' -in $call) { throw 'Invalid prerequisites dispatched application work.' }
    }
    Pass "$Scenario fails before application dispatch"
}

try {
    foreach ($file in Get-ChildItem (Join-Path $project 'scripts\linux_containers') -Filter '*.ps1') {
        $tokens = $null; $errors = $null
        [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors) | Out-Null
        Assert-Equal $errors.Count 0
    }
    Pass 'All PowerShell entry points parse'
    foreach ($file in Get-ChildItem (Join-Path $project 'scripts\linux_containers') -Filter '*.ps1') {
        $output = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file.FullName 2>&1)
        if ($LASTEXITCODE -eq 0 -or ($output -join "`n") -notmatch '7\.0') {
            throw "Windows PowerShell 5.1 did not reject $($file.Name) for its version requirement."
        }
    }
    Pass 'Windows PowerShell 5.1 rejects scripts before provisioning or dispatch'
    foreach ($name in @('start-environment', 'stop-environment', 'install-prerequisites', 'smoke-test', 'reset-and-seed', 'backup-db', 'restore-db')) {
        Assert-Equal (Invoke-Test $name @('--help')) 0
        $call = $script:calls[$script:calls.Count - 1]
        Assert-Equal $call[1] 'Ubuntu'
        Assert-Equal $call[2] '--user'
        Assert-Equal $call[3] 'root'
        Assert-Equal $call[5] 'bash'
        Assert-Equal $call[6].EndsWith("/$name.sh") $true
        Assert-Equal (@($script:calls | Where-Object { $_[0] -in @('download', '--install', 'protect', 'import') }).Count) 0
        Pass "$name dispatches without provisioning"
    }
    Assert-Equal (Invoke-Test backup-db @('--directory', $temporary)) 0
    Assert-Equal $script:calls[$script:calls.Count - 1][8].StartsWith('/mnt/') $true
    Assert-Equal (Invoke-Test restore-db @('--file', $manifest, '--confirm')) 0
    Assert-Equal $script:calls[$script:calls.Count - 1][8].EndsWith('/sources with spaces.conf') $true
    Assert-Equal $script:calls[$script:calls.Count - 1][9] '--confirm'
    Pass 'Database backup directories and restore files are converted to WSL paths'
    Assert-Failure restore-db @('--file') 'success' 'requires a file'
    Assert-Equal (Invoke-Test start-environment @('--sources', $manifest, '--deployment-name', 'literal;not-a-command')) 0
    $call = $script:calls[$script:calls.Count - 1]
    Assert-Equal $call[8].EndsWith('/sources with spaces.conf') $true
    Assert-Equal $call[10] 'literal;not-a-command'
    Pass 'Windows paths, spaces and literal arguments survive dispatch'
    Assert-Equal (Invoke-Test start-environment @('--sources', $manifest, '--mode', 'live', '--ai-config', $manifest)) 0
    $call = $script:calls[$script:calls.Count - 1]
    Assert-Equal $call[11] '--ai-config'
    Assert-Equal $call[12].EndsWith('/sources with spaces.conf') $true
    Pass 'AI configuration paths are converted to WSL without changing their contents'
    Assert-Failure start-environment @('--mode', 'live', '--ai-config') 'success' 'requires a file'
    Assert-Equal (Invoke-Test start-environment @('--sources', '/home/user/sources.conf', '--detach')) 0
    Assert-Equal $script:calls[$script:calls.Count - 2][8] '/home/user/sources.conf'
    $keepAlive = $script:calls[$script:calls.Count - 1]
    Assert-Equal $keepAlive[0] 'keepalive'
    Assert-Equal $keepAlive[1] 'Ubuntu'
    Assert-Equal $keepAlive[2].EndsWith('/start-environment.sh') $true
    Pass 'Linux-native paths are preserved and detached startup keeps WSL alive as root'
    Assert-Equal (Invoke-Test start-environment @('--sources', $manifest, '--detach', '--validate-only')) 0
    Assert-Equal (@($script:calls | Where-Object { $_[0] -eq 'keepalive' }).Count) 0
    Pass 'Validation does not leave a WSL keepalive process'
    Assert-Failure stop-environment @() 'not-admin' '--keep-hyperv'
    Assert-Equal (Invoke-Test stop-environment) 0
    Assert-Equal $script:calls[-2][0] '--shutdown'
    Assert-Equal $script:calls[-1][0] 'disable-hypervisor'
    Assert-Equal (Invoke-Test stop-environment @() 'boot-failure') 31
    Pass 'Default stop requires elevation and disables hypervisor launch only after WSL shutdown'
    Assert-Equal (Invoke-Test stop-environment @('--keep-hyperv') 'not-admin') 0
    Assert-Equal $script:calls[$script:calls.Count - 1][0] '--shutdown'
    Assert-Equal $script:calls[$script:calls.Count - 1].Count 1
    Assert-Equal (Invoke-Test stop-environment @('--keep-wsl') 'not-admin') 0
    Assert-Equal (@($script:calls | Where-Object { $_[0] -eq '--shutdown' }).Count) 0
    Assert-Equal (Invoke-Test stop-environment @('--distribution', 'Ubuntu-24.04', '--keep-hyperv') 'multiple') 0
    $call = $script:calls[$script:calls.Count - 1]
    Assert-Equal $call[0] '--shutdown'
    Assert-Equal $call.Count 1
    $dispatch = @($script:calls | Where-Object { 'bash' -in $_ })
    Assert-Equal $dispatch[0][1] 'Ubuntu-24.04'
    Assert-Equal (Invoke-Test stop-environment @('--stop-wsl', '--help')) 0
    Assert-Equal (@($script:calls | Where-Object { $_[0] -eq '--shutdown' }).Count) 0
    Assert-Equal (Invoke-Test stop-environment @('--stop-wsl')) 0
    Assert-Equal $script:calls[-2][0] '--shutdown'
    Pass 'Stop shuts down all WSL distributions by default; keep-wsl and help preserve WSL'
    Assert-Equal (Invoke-Test stop-environment @() 'command-failure') 23
    Assert-Equal (@($script:calls | Where-Object { $_[0] -eq '--shutdown' }).Count) 0
    Assert-Equal (Invoke-Test stop-environment @() 'shutdown-failure') 29
    Assert-Equal $script:calls[-1][0] '--shutdown'
    Pass 'Stop preserves container-stop and WSL-shutdown failure statuses'
    Assert-Equal (Invoke-Test start-environment @('--distribution', 'Ubuntu-24.04', '--help') 'multiple') 0
    Assert-Equal $script:calls[$script:calls.Count - 1][1] 'Ubuntu-24.04'
    Pass 'Explicit selection resolves multiple eligible distributions'
    Assert-Failure start-environment @('--help') 'multiple' 'Several Ubuntu'
    Assert-Failure start-environment @('--help') 'empty' 'No eligible Ubuntu'
    Assert-Failure start-environment @('--help') 'list-failure' 'Cannot list'
    Assert-Failure start-environment @('--distribution', 'Ubuntu', '--help') 'wsl1' 'WSL 1'
    Assert-Failure start-environment @('--distribution', 'Ubuntu', '--help') 'not-ubuntu' 'not Ubuntu'
    Assert-Failure start-environment @('--sources', $manifest) 'path-failure' 'path conversion failed'
    Assert-Failure start-environment @('--sources', $manifest) 'invalid-path' 'invalid absolute path'
    Assert-Failure start-environment @('--sources') 'success' 'requires a file'
    Assert-Failure start-environment @('--distribution', 'Ubuntu', '--distribution', 'Ubuntu') 'success' 'only once'
    Assert-Equal (Invoke-Test start-environment @('--help') 'utf16') 0
    Pass 'UTF-16 WSL listings are normalized'
    Assert-Equal (Invoke-Test start-environment @('--help') 'command-failure') 23
    Pass 'Native command output and failure status are preserved'
    Assert-Failure install-prerequisites @('--install', '--sources', $manifest) 'not-admin' 'elevated'
    Assert-Equal $script:calls.Count 0
    Assert-Failure install-prerequisites @('--install', '--sources', $manifest) 'import-failure' 'DISM compatibility import failed'
    Assert-Equal $script:calls.Count 1
    Assert-Equal $script:calls[0][0] 'import'
    Pass 'DISM compatibility import is administrator-only and failures stop provisioning'
    Assert-Equal (Invoke-Test install-prerequisites @('--install', '--sources', $manifest) 'empty') 0
    $call = $script:calls[$script:calls.Count - 1]
    Assert-Equal $call[2] '--user'
    Assert-Equal $call[3] 'root'
    $download = @($script:calls | Where-Object { $_[0] -eq 'download' })
    Assert-Equal $download.Count 1
    $pins = Read-ItemOrganizerSettings (Join-Path $project 'scripts\linux_containers\tool-versions.conf')
    $release = $pins.UBUNTU_WSL_VERSION
    $architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
    $expectedImage = if ($architecture -eq 'arm64') {
        "https://ubuntu.example/arm64/$release/release/ubuntu-$release-wsl-arm64.wsl"
    } else {
        "https://ubuntu.example/wsl/$release/ubuntu-$release-wsl-amd64.wsl"
    }
    Assert-Equal $download[0][1] $expectedImage
    Assert-Equal $download[0][2].Length 64
    Pass 'Only approved installer provisions pinned Ubuntu and uses administrator execution'
    Assert-Equal (Invoke-Test install-prerequisites @('--install', '--sources', $manifest)) 0
    Assert-Equal (@($script:calls | Where-Object { $_[0] -eq 'download' }).Count) 0
    Pass 'Installer imports DISM through Windows PowerShell before querying features and reuses existing Ubuntu'
    Write-Host "$script:passed Windows cases passed; WSL and host provisioning were mocked."
} finally {
    Remove-Item -LiteralPath $manifest, $native -Force
    Remove-Item -LiteralPath $temporary -Force
    Remove-Item Function:\wsl.exe
}
