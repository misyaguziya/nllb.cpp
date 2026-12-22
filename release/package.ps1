param(
    [Parameter(Mandatory)][string] $Work,
    [Parameter(Mandatory)][string] $Cache,
    [Parameter(Mandatory)][string] $Zip,
    [Parameter(Mandatory)] $Spec
)

$ErrorActionPreference='Stop'
$source=Join-Path $Work $spec.name
if ((Test-Path -LiteralPath $Zip) -or (Test-Path -LiteralPath "$Zip.sha256")) {
    throw "Release files already exist: $Zip"
}

. (Join-Path $PSScriptRoot 'verified-download.ps1')

$timer=[Diagnostics.Stopwatch]::StartNew()
$stage=Join-Path $Work 'stage'
$licenses=Join-Path $stage 'licenses'
$stageCpu=Join-Path $stage 'cpu'
New-Item -ItemType Directory -Path $licenses | Out-Null
if ($spec.ggml) { New-Item -ItemType Directory -Path $stageCpu | Out-Null }
Copy-Item -LiteralPath (Join-Path $source 'LICENSE') -Destination $licenses
if ($spec.ggml) {
    Copy-Item -LiteralPath (Join-Path $source 'ggml/LICENSE') -Destination (Join-Path $licenses 'ggml-LICENSE')
}
$spirvLicense=Join-Path $Work "tools/$($spec.spirv.directory)/LICENSE"
Copy-Item -LiteralPath $spirvLicense -Destination (Join-Path $licenses 'SPIRV-Headers-LICENSE')
foreach ($notice in $spec.embedded_notices) {
    $contents=Get-Content -LiteralPath (Join-Path $source $notice.path) -Raw
    $start=$contents.LastIndexOf([string]::Concat([char]10,'/*'))
    $tail=$contents.TrimEnd()
    if ($start -lt 0 -or !$tail.EndsWith('*/')) { throw "Missing license in $($notice.path)" }
    $license=$tail.Substring($start + 3, $tail.Length - $start - 5).Trim()
    if (!$license.Contains('This software is available')) { throw "Unexpected notice in $($notice.path)" }
    [IO.File]::WriteAllText((Join-Path $licenses $notice.name), ($license.Replace([string][char]13,'') + [char]10))
}
foreach ($notice in $spec.notices) {
    Copy-Item -LiteralPath (Get-Input $notice) -Destination $licenses
}

foreach ($file in $spec.files) {
    $variantName='vulkan'
    if ($file.StartsWith('cpu/')) { $variantName='cpu' }
    $built=Join-Path $Work "$variantName/bin/$([IO.Path]::GetFileName($file))"
    $destination=Join-Path $stage $file
    Copy-Item -LiteralPath $built -Destination $destination
    $dump=& dumpbin.exe /DEPENDENTS $destination
    if ($LASTEXITCODE -ne 0) { throw "dumpbin failed for $file" }
    $dependencies=@($dump | ForEach-Object {
        if ($_ -match '^\s+(\S+\.dll)\s*$') { $Matches[1] }
    })
    if (!$dependencies.Count -or ($dependencies -match '^(msvcp|msvcr(?!t\.dll$)|vcruntime|concrt|vcomp|libiomp|libomp|ucrtbase|api-ms-win-crt)')) {
        throw "Unexpected CRT or OpenMP import in ${file}: $($dependencies -join ', ')"
    }
    if ($variantName -eq 'cpu' -and $dependencies -contains 'vulkan-1.dll') {
        throw "The CPU build requires the Vulkan loader: $file"
    }
    foreach ($dependency in ($dependencies -match '^(ggml|whisper|nllb).*\.dll$')) {
        $relative=$dependency
        if ($variantName -eq 'cpu') { $relative="cpu/$dependency" }
        if ($relative -notin $spec.files) { throw "Missing bundled dependency: $relative" }
    }
    Write-Output ("PE {0} | {1} B | {2} | {3}" -f $file,(Get-Item -LiteralPath $destination).Length,
        (Get-ArchiveHash $destination).ToLowerInvariant(),($dependencies -join ', '))
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$partial=Join-Path $Work 'payload.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$partial,[IO.Compression.CompressionLevel]::Optimal,$false)
$hash=(Get-ArchiveHash $partial).ToLowerInvariant()
Move-Item -LiteralPath $partial -Destination $zip
"{0}  {1}" -f $hash,(Split-Path -Leaf $zip) | Set-Content -LiteralPath "$zip.sha256" -Encoding Ascii
Write-Output ("ZIP {0} | {1} B | {2}" -f (Split-Path -Leaf $zip),(Get-Item -LiteralPath $zip).Length,$hash)
Write-Output ('TIMING notices-verify-and-package {0:N1} s' -f $timer.Elapsed.TotalSeconds)
