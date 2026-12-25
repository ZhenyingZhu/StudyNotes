#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\prerequisite-helpers.ps1"
$project = Split-Path (Split-Path $PSScriptRoot)
$manifest = Join-Path $project 'sources.conf'
$install = $false
for ($i = 0; $i -lt $args.Count; $i++) {
    switch ($args[$i]) {
        '--help' {
            Write-Host 'Usage: pwsh -File .\scripts\windows_native\install-prerequisites.ps1 --install [--sources .\sources.conf]'
            Write-Host 'Requires Windows, Git and .NET SDK 10. Installs portable Node.js, npm, pnpm and feed helpers in .tools.'
            return
        }
        '--install' { $install = $true }
        '--sources' {
            $i++
            if ($i -ge $args.Count -or $args[$i].StartsWith('--')) { throw '--sources requires a manifest path.' }
            $manifest = $args[$i]
        }
        default { throw 'Unknown option. Use --help for usage.' }
    }
}
if (-not $install) { throw 'Explicit --install is required.' }
if (-not $IsWindows) { throw 'This installer requires Windows.' }
$arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($arch -notin 'x64', 'arm64') { throw "Unsupported Windows architecture: $arch." }
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { throw 'Install Git for Windows first.' }
if (-not (Get-Command dotnet.exe -ErrorAction SilentlyContinue) -or
    -not ((& dotnet.exe --list-sdks) -match '^10\.0\.\d+ ')) {
    throw 'Install a stable .NET 10 SDK first.'
}
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    Write-Warning 'Install Azure CLI separately before signing in to Azure development resources.'
}

$sources = Read-ItemOrganizerSettings $manifest
$repository = & git.exe -C $project rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw 'Cannot determine the repository root.' }
foreach ($key in 'NUGET_CONFIG', 'NPM_CONFIG') {
    $file = $sources[$key]
    if (-not $file -or -not [IO.Path]::IsPathFullyQualified($file) -or
        -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "$key must reference an existing external file by absolute path."
    }
    if ([IO.Path]::GetFullPath($file).StartsWith([IO.Path]::GetFullPath($repository) + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "$key must be outside the repository."
    }
}
foreach ($key in 'NODE_WINDOWS_BASE_URI', 'NUGET_CREDENTIAL_PROVIDER_BASE_URI', 'NPM_CREDENTIAL_PROVIDER_REGISTRY_URI') {
    $uri = [uri]$sources[$key]
    if (-not $uri -or -not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) { throw "$key requires a credential-free HTTPS URI." }
}

$pinFile = Join-Path $PSScriptRoot 'tool-versions.conf'
$pins = Read-ItemOrganizerSettings $pinFile
$tools = Join-Path $project '.tools'
$cache = Join-Path $project '.cache\npm'
$target = Join-Path $tools "windows-$arch-$((Get-FileHash $pinFile).Hash.Substring(0,12))"

function Install-PinnedPackage {
    param([string]$Package, [string]$Integrity, [string]$Config, [string]$Registry)
    $options = @("--userconfig=$Config", "--cache=$cache", '--strict-ssl=true', '--ignore-scripts', '--no-audit', '--no-fund')
    if ($Registry) { $options += "--registry=$Registry" }
    $metadata = & $node $npm pack $Package --json @options
    if ($LASTEXITCODE) { throw "Failed to download $Package." }
    $archive = @($metadata -join "`n" | ConvertFrom-Json)[0].filename
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash
    $bytes = for ($j = 0; $j -lt $hash.Length; $j += 2) { [Convert]::ToByte($hash.Substring($j, 2), 16) }
    if ("sha512-$([Convert]::ToBase64String($bytes))" -cne $Integrity) {
        throw "Integrity check failed for $Package."
    }
    & $node $npm install --global --prefix $bin @options ".\$archive"
    if ($LASTEXITCODE) { throw "Failed to install $Package." }
}

function Confirm-Toolchain([string]$Directory) {
    if ((& "$Directory\node\node.exe" --version) -cne "v$($pins.NODE_VERSION)") { throw 'Unexpected Node.js version.' }
    if ((& "$Directory\bin\pnpm.cmd" --version) -cne $pins.PNPM_VERSION) { throw 'Unexpected pnpm version.' }
    & "$Directory\bin\artifacts-npm-credprovider.cmd" --help | Out-Null
    if ($LASTEXITCODE) { throw 'npm credential provider is unavailable.' }
    if (-not (Test-Path -LiteralPath "$Directory\nuget\plugins\netcore\CredentialProvider.Microsoft\CredentialProvider.Microsoft.exe")) {
        throw 'NuGet credential provider is unavailable.'
    }
}

$originalPath = $env:PATH
$stage = Join-Path $tools ([guid]::NewGuid().ToString())
try {
    if (Test-Path -LiteralPath $target) {
        $env:PATH = "$target\node;$originalPath"
        Confirm-Toolchain $target
    } else {
        [void][IO.Directory]::CreateDirectory("$stage\payload")
        Push-Location -LiteralPath $stage
        try {
            $name = "node-v$($pins.NODE_VERSION)-win-$arch"
            $base = $sources.NODE_WINDOWS_BASE_URI.TrimEnd('/')
            Save-ItemOrganizerDownload "$base/v$($pins.NODE_VERSION)/$name.zip" "$stage\node.zip" $pins["NODE_${arch}_SHA256"]
            Expand-Archive -LiteralPath .\node.zip -DestinationPath .
            Move-Item -LiteralPath $name -Destination .\payload\node
            $base = $sources.NUGET_CREDENTIAL_PROVIDER_BASE_URI.TrimEnd('/')
            $asset = "Microsoft.win-$arch.NuGet.CredentialProvider.zip"
            Save-ItemOrganizerDownload "$base/v$($pins.NUGET_CREDENTIAL_PROVIDER_VERSION)/$asset" "$stage\nuget.zip" $pins["NUGET_CREDENTIAL_PROVIDER_${arch}_SHA256"]
            Expand-Archive -LiteralPath .\nuget.zip -DestinationPath .\payload\nuget

            $node = "$stage\payload\node\node.exe"
            $npm = "$stage\payload\node\node_modules\npm\bin\npm-cli.js"
            $bin = "$stage\payload\bin"
            $env:PATH = "$stage\payload\node;$originalPath"
            $emptyConfig = New-Item -ItemType File -Path .\bootstrap.npmrc
            Install-PinnedPackage "@microsoft/artifacts-npm-credprovider@$($pins.NPM_CREDENTIAL_PROVIDER_VERSION)" `
                $pins.NPM_CREDENTIAL_PROVIDER_INTEGRITY $emptyConfig.FullName $sources.NPM_CREDENTIAL_PROVIDER_REGISTRY_URI
            Install-PinnedPackage "pnpm@$($pins.PNPM_VERSION)" $pins.PNPM_INTEGRITY $sources.NPM_CONFIG
            Confirm-Toolchain "$stage\payload"
            [IO.Directory]::Move("$stage\payload", $target)
        } finally {
            Pop-Location
        }
    }
    Write-Host "Native tools ready: $target"
    Write-Host 'For this PowerShell session, dot-source scripts\windows_native\use-tools.ps1.'
    Write-Host 'Package-feed authorization and Azure sign-in are separate steps.'
} finally {
    $env:PATH = $originalPath
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
