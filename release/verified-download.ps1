function Invoke-Checked([string] $Program, [string[]] $Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

function Get-ArchiveHash([string] $File) {
    $stream = [IO.File]::OpenRead($file)
    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha256.ComputeHash($stream)).Replace('-', '')
    } finally {
        $sha256.Dispose()
        $stream.Dispose()
    }
}

function Get-VerifiedArchive([string] $Name, [string] $Url, [string] $Expected) {
    $file = Join-Path $Cache $Name
    if ((Test-Path -LiteralPath $file -PathType Leaf) -and (Get-ArchiveHash $file) -eq $Expected) {
        return $file
    }
    $partial = "$file.part"
    try {
        Invoke-Checked curl.exe @('-fsSL', '--retry', '3', '-o', $partial, $Url)
        $actual = Get-ArchiveHash $partial
        if ($actual -ne $Expected) {
            throw "SHA-256 mismatch for ${file}: expected $Expected, got $actual"
        }
        Move-Item -LiteralPath $partial -Destination $file -Force
    } finally {
        if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
    }
    return $file
}
