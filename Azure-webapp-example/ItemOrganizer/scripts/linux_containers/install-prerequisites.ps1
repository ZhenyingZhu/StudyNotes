#requires -Version 7.0

. "$PSScriptRoot\wsl-dispatch.ps1"
try {
    exit (Invoke-ItemOrganizerWsl -ScriptName install-prerequisites -ScriptArguments $args)
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
