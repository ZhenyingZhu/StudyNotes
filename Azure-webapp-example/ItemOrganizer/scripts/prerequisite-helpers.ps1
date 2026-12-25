#requires -Version 7.0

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
