param(
    [Parameter(Mandatory)][string] $BuildTag,
    [Parameter(Mandatory)][string] $Work,
    [Parameter(Mandatory)][string] $Cache,
    [Parameter(Mandatory)][string] $Out
)

. (Join-Path $PSScriptRoot 'verified-download.ps1')

function Expand-VulkanSdk([string] $Installer, [string] $Sdk) {
    # Extract the embedded Bin, Include and Lib archives from the SHA-256-pinned
    # Qt installer as data. The byte ranges are specific to SDK 1.4.370.0 x64.
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Installer))
    $payload = Join-Path $Sdk 'payload.7z'
    # The tar.exe on windows-2022 cannot read LZMA.
    $env:PATH += ";$env:ProgramFiles\7-Zip"
    try {
        foreach ($archive in @(
            @{ Offset = 34778972; Size = 171067028; Files = @('Bin/glslc.exe', 'Bin/shaderc_shared.dll') }
            @{ Offset = 251802071; Size = 2016613; Files = @('Include') }
            @{ Offset = 253818724; Size = 22927079; Files = @('Lib/vulkan-1.lib') }
        )) {
            $reader.BaseStream.Position = $archive.Offset
            [IO.File]::WriteAllBytes($payload, $reader.ReadBytes($archive.Size))
            Invoke-Checked 7z.exe (@('x', $payload, "-o$Sdk", '-y') + $archive.Files)
        }
    } finally {
        $reader.Dispose()
        if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload }
    }
}

$spec=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pins.json') -Raw | ConvertFrom-Json
$ErrorActionPreference='Stop'
if ($BuildTag -cnotmatch ('^' + [regex]::Escape($spec.tag_prefix) + '[1-9][0-9]*\z')) {
    throw "Invalid build tag: $BuildTag"
}
$Work=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Work)
$Out=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
$Cache=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Cache)
$zip=Join-Path $Out "$($spec.name)-$BuildTag-windows-x64.zip"
if ((Test-Path -LiteralPath $zip) -or (Test-Path -LiteralPath "$zip.sha256")) {
    throw "Release files already exist: $zip"
}
New-Item -ItemType Directory -Path $Work | Out-Null
New-Item -ItemType Directory -Path $Out,$Cache -Force | Out-Null

function Get-Input($InputPin) {
    Get-VerifiedArchive $InputPin.name $InputPin.url $InputPin.sha256
}

function Expand-Source($Pin, [string] $Destination) {
    $archive = Get-Input $Pin
    # Match the application build: extract the files and directories, skipping symlinks.
    $listing = & tar.exe -tvf $archive
    if ($LASTEXITCODE -ne 0) { throw "Cannot list $archive" }
    $links = foreach ($line in $listing) {
        if ($line -match '^l.*?\s(\S+) -> .+$') { '--exclude'; $Matches[1] }
    }
    New-Item -ItemType Directory -Path $Destination | Out-Null
    Invoke-Checked tar.exe (@('-xf', $archive, '--strip-components', '1', '-C', $Destination) + @($links | Where-Object { $_ }))
}

$timer=[Diagnostics.Stopwatch]::StartNew()
$tools=Join-Path $Work 'tools'
$sdk=Join-Path $tools 'VulkanSDK'
$ninjaDir=Join-Path $tools 'ninja'
New-Item -ItemType Directory -Path $sdk,$ninjaDir | Out-Null
Invoke-Checked tar.exe @('-xf', (Get-Input $spec.cmake), '-C', $tools)
Invoke-Checked tar.exe @('-xf', (Get-Input $spec.ninja), '-C', $ninjaDir)
Invoke-Checked tar.exe @('-xf', (Get-Input $spec.spirv), '-C', $tools)
Expand-VulkanSdk (Get-Input $spec.vulkan) $sdk
$env:PATH="$(Join-Path $tools 'cmake-3.31.6-windows-x86_64/bin');$ninjaDir;$(Join-Path $sdk 'Bin');$env:PATH"
$env:VULKAN_SDK=$sdk
$env:CC='cl'
$env:CXX='cl'
$spirvBuild=Join-Path $tools 'spirv-build'
$spirvPrefix=Join-Path $tools 'spirv'
Invoke-Checked cmake @('-G', 'Ninja', '-S', (Join-Path $tools $spec.spirv.directory), '-B', $spirvBuild,
    '-DSPIRV_HEADERS_ENABLE_TESTS=OFF', "-DCMAKE_INSTALL_PREFIX=$spirvPrefix")
Invoke-Checked cmake @('--install', $spirvBuild)
$env:CMAKE_PREFIX_PATH=$spirvPrefix

$source=Join-Path $Work $spec.name
Expand-Source $spec.source $source
if ($spec.ggml) {
    # Codeload includes the empty gitlink directory for the ggml submodule.
    $ggml=Join-Path $source 'ggml'
    if (Test-Path -LiteralPath $ggml) { [IO.Directory]::Delete($ggml) }
    Expand-Source $spec.ggml $ggml
}
Write-Output ('TIMING inputs-and-setup {0:N1} s' -f $timer.Elapsed.TotalSeconds)

foreach ($variant in $spec.variants) {
    $timer.Restart()
    $build=Join-Path $Work $variant.name
    $argsList=@('-G', 'Ninja', '-S', $source, '-B', $build, '-DCMAKE_BUILD_TYPE=Release',
        '-DCMAKE_POLICY_DEFAULT_CMP0091=NEW', '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded',
        '-DBUILD_SHARED_LIBS=ON', '-DGGML_NATIVE=OFF', '-DGGML_OPENMP=OFF')
    if ($variant.name -eq 'vulkan') {
        New-Item -ItemType Directory -Path $build | Out-Null
        $projectSetup=Join-Path $build 'external-projects.cmake'
        @(
            'define_property(DIRECTORY PROPERTY EP_BASE INHERITED)'
            'set_property(DIRECTORY PROPERTY EP_BASE "${CMAKE_BINARY_DIR}/ep")'
        ) | Set-Content -LiteralPath $projectSetup -Encoding Ascii
        $argsList += "-DCMAKE_PROJECT_INCLUDE=$projectSetup"
    }
    Invoke-Checked cmake ($argsList + [string[]] $variant.options)
    Invoke-Checked cmake (@('--build', $build, '--target') + [string[]] $variant.targets)
    Write-Output ('TIMING {0}-compile {1:N1} s' -f $variant.name,$timer.Elapsed.TotalSeconds)
}

& (Join-Path $PSScriptRoot 'package.ps1') -Work $Work -Cache $Cache -Zip $zip -Spec $spec
