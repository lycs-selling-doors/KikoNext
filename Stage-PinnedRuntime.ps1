param(
    [string]$Archive,
    [string]$WorkDir,
    [ValidateSet('snapdragon', 'cpu', 'all')]
    [string]$Variant = 'snapdragon'
)

$ErrorActionPreference = 'Stop'
$tag = 'b13876'

function Test-PinnedArchive($Path, $Digest) {
    (Test-Path -LiteralPath $Path -PathType Leaf) -and
        ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Digest)
}

function Stage-OneVariant {
    param([string]$TargetVariant, [string]$ExplicitArchive, [string]$ExplicitWorkDir)

    if ($TargetVariant -eq 'snapdragon') {
        $name = "llama-$tag-bin-android-arm64-snapdragon.tar.gz"
        $expected = '6763e02d5b2cfc8d7025ca797f60245e9b39d9ac99597e0c14d14f8ee0e23da4'
        $checksumFile = Join-Path $PSScriptRoot 'Runtime-SHA256.txt'
    } else {
        $name = "llama-$tag-bin-android-arm64.tar.gz"
        $expected = '2c73ffe52e7e400e59b96fd3eb5e25d1a46ad1a9f26ffd4c7c1cc00af91b6444'
        $checksumFile = Join-Path $PSScriptRoot 'Runtime-CPU-SHA256.txt'
    }

    $work = if ($ExplicitWorkDir) { $ExplicitWorkDir } else { Join-Path $PSScriptRoot "android/.gradle/pinned-runtime/$TargetVariant" }
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $archivePath = $ExplicitArchive
    if (-not $archivePath) {
        $archivePath = Join-Path $work $name
        $build = Join-Path $PSScriptRoot '../qwen-asr-android/build'
        $candidates = @((Join-Path $build "llama-$tag/$name"), (Join-Path $build "llama-$tag-cpu/$name"))
        if ($TargetVariant -eq 'cpu') {
            $candidates += Join-Path $build "llama-$tag/llama-$tag-bin-android-arm64-cpu.tar.gz"
        }
        foreach ($sibling in $candidates) {
            if (Test-PinnedArchive $sibling $expected) {
                $archivePath = (Resolve-Path -LiteralPath $sibling).Path
                break
            }
        }
        if (-not (Test-PinnedArchive $archivePath $expected)) {
            $partial = "$archivePath.partial"
            $url = "https://github.com/ggml-org/llama.cpp/releases/download/$tag/$name"
            try {
                try {
                    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $partial -TimeoutSec 240
                } catch {
                    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $partial -TimeoutSec 240 -Proxy 'http://127.0.0.1:7897'
                }
                if (-not (Test-PinnedArchive $partial $expected)) {
                    throw "Downloaded $name SHA-256 differs from the pinned digest."
                }
                Move-Item -LiteralPath $partial -Destination $archivePath -Force
            } finally {
                if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial }
            }
        }
    }
    if (-not (Test-PinnedArchive $archivePath $expected)) {
        throw "$name SHA-256 differs from the pinned digest."
    }

    tar -xf $archivePath -C $work
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $name." }
    $runtime = Join-Path $work "llama-$tag"

    if ($TargetVariant -eq 'snapdragon') {
        if (-not (Test-Path (Join-Path $runtime 'bin/llama-server'))) { throw 'Unexpected Snapdragon runtime archive layout.' }
        & (Join-Path $PSScriptRoot 'Stage-Hexagon.ps1') -LocalRuntime $runtime
    } else {
        if (-not (Test-Path (Join-Path $runtime 'llama-server'))) { throw 'Unexpected Android ARM64 CPU runtime archive layout.' }
        $jniDir = Join-Path $PSScriptRoot 'android/app/runtime-cpu/jniLibs/arm64-v8a'
        $assetsDir = Join-Path $PSScriptRoot 'android/app/runtime-cpu/assets'
        New-Item -ItemType Directory -Force -Path $jniDir, $assetsDir | Out-Null
        Copy-Item -LiteralPath (Join-Path $runtime 'llama-server') -Destination (Join-Path $jniDir 'libllama_asr_cli.so') -Force
        Copy-Item -LiteralPath (Join-Path $runtime 'LICENSE') -Destination (Join-Path $assetsDir 'llama.cpp-LICENSE.txt') -Force
        $coreLibs = @(
            'libllama-server-impl.so', 'libllama-common.so', 'libmtmd.so',
            'libllama.so', 'libggml.so', 'libggml-base.so'
        )
        $cpuPlugins = Get-ChildItem -LiteralPath $runtime -File -Filter 'libggml-cpu-android_*.so' |
            Sort-Object Name | Select-Object -ExpandProperty Name
        if (-not $cpuPlugins) { throw 'No Android ARM64 CPU backend libraries found.' }
        foreach ($libName in ($coreLibs + $cpuPlugins)) {
            Copy-Item -LiteralPath (Join-Path $runtime $libName) -Destination (Join-Path $jniDir $libName) -Force
        }
    }

    $checksums = Get-Content -LiteralPath $checksumFile
    foreach ($entry in $checksums) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        $digest, $relative = $entry -split ' ', 2
        $actual = Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $relative) -Algorithm SHA256
        if ($actual.Hash -ne $digest) { throw "Staged runtime file differs from its pinned digest: $relative" }
    }
    $runtimeName = if ($TargetVariant -eq 'snapdragon') { 'runtime' } else { 'runtime-cpu' }
    $legacyLauncher = Join-Path $PSScriptRoot "android/app/$runtimeName/jniLibs/arm64-v8a/libqwen_llama_server.so"
    if (Test-Path -LiteralPath $legacyLauncher -PathType Leaf) {
        Remove-Item -LiteralPath $legacyLauncher
    }
    Write-Output "Android arm64 ($TargetVariant) runtime verified: $tag (6ea86e84164929ef675bc0dbbfaef131f9117427)."
}

if ($Variant -eq 'all') {
    if ($Archive) { throw 'Use -Archive with a single variant.' }
    $snapWork = if ($WorkDir) { Join-Path $WorkDir 'snapdragon' } else { '' }
    $cpuWork = if ($WorkDir) { Join-Path $WorkDir 'cpu' } else { '' }
    Stage-OneVariant -TargetVariant 'snapdragon' -ExplicitWorkDir $snapWork
    Stage-OneVariant -TargetVariant 'cpu' -ExplicitWorkDir $cpuWork
} else {
    Stage-OneVariant -TargetVariant $Variant -ExplicitArchive $Archive -ExplicitWorkDir $WorkDir
}
