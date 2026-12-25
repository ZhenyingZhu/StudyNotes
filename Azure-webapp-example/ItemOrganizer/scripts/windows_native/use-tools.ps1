#requires -Version 7.0

& {
    $project = Split-Path (Split-Path $PSScriptRoot)
    $arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
    $hash = (Get-FileHash -LiteralPath "$PSScriptRoot\tool-versions.conf").Hash.Substring(0,12)
    $tools = Join-Path $project ".tools\windows-$arch-$hash"
    if (-not (Test-Path -LiteralPath "$tools\node\node.exe")) {
        throw 'Run scripts\windows_native\install-prerequisites.ps1 --install first.'
    }
    $prefix = "$tools\node;$tools\bin;"
    if (-not $env:PATH.StartsWith($prefix)) { $env:PATH = $prefix + $env:PATH }
    $env:NPM_CONFIG_CACHE = "$project\.cache\npm"
    $env:NPM_CONFIG_PREFIX = "$tools\bin"
    $env:NPM_CONFIG_STORE_DIR = "$project\.cache\pnpm"
    $env:NUGET_PLUGIN_PATHS = "$tools\nuget\plugins\netcore\CredentialProvider.Microsoft\CredentialProvider.Microsoft.exe"
}
