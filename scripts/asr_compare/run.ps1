#requires -Version 7.3
# Non-installing Android arm64 ONNX benchmark.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Serial,
    [Parameter(Mandatory)][string]$Processed,
    [Parameter(Mandatory)][string]$Parakeet,
    [Parameter(Mandatory)][string]$Preprocessors,
    [Parameter(Mandatory)][string]$OrtAar,
    [string]$Python = 'python',
    [string]$BuildTools = '36.0.0',
    [string]$Output = 'build/asr-compare',
    [ValidateRange(1, 5)][int]$Repeat = 1
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Resolve-Path $Processed).Path
$para = (Resolve-Path $Parakeet).Path
$front = (Resolve-Path $Preprocessors).Path
$aar = (Resolve-Path $OrtAar).Path
$py = (Get-Command $Python).Source
$nano = Join-Path $root 'cohere_transcribe2_eval/nano_galgame_onnx/step-00001000'
$dest = '/data/local/tmp/kiko-asr-' + [Guid]::NewGuid().ToString('N')
$work = New-Item -ItemType Directory -Path (Join-Path $Output (Split-Path $dest -Leaf))
$uploaded = [System.Collections.Generic.List[string]]::new()
function Send-BenchFile([string]$File, [string]$Subdir) {
    $name = Split-Path $File -Leaf
    if ($name -notmatch '^[a-zA-Z0-9_.-]+$') { throw "Invalid name $name" }
    $target = "$dest/$Subdir$name"
    $uploaded.Add($target)
    adb -s $Serial push $File $target
}
function Invoke-BenchCase([string]$Model, [string]$Mode, [int]$Round) {
    $key = "$Model-$Mode-$Round"
    $workers = if ($Mode -eq 'bal') { 4 } else { 2 }
    $gap = if ($Mode -eq 'gap') { 250 } else { 0 }
    $prefix = switch ($Mode) {
        'bal' { 'nice -n 1' }
        'two' { 'nice -n 10' }
        'pin' { 'taskset 03 nice -n 10' }
        'gap' { 'taskset 03 nice -n 10' }
    }
    adb -s $Serial shell input keyevent KEYCODE_UNKNOWN
    $temp = adb -s $Serial shell dumpsys battery | Select-String 'temperature:'
    $temp.ToString() | Set-Content "$key.temp"
    if ([int]$temp.ToString().Split(':')[1] -gt 400) { throw 'Device warm, stopping' }
    $vm = "dalvikvm64 -Xmx256m -Djava.library.path=$dest -cp $dest/classes.dex Bench"
    adb -s $Serial shell "cd $dest && export LD_LIBRARY_PATH=$dest && timeout 120 $prefix $vm $Model $workers $count $gap" > "$key.log" 2>&1
    if ((Get-Content "$key.log" -Tail 1) -ne 'DONE') { throw "Incomplete run $key" }
    (adb -s $Serial shell dumpsys battery | Select-String 'temperature:').ToString() | Add-Content "$key.temp"
    Write-Output "Completed $key"
}
Push-Location $work.FullName
try {
    if ((adb -s $Serial get-state) -ne 'device') { throw 'Device not ready' }
    $caps = adb -s $Serial shell 'cat /sys/devices/system/cpu/cpu[0-7]/cpu_capacity'
    if ($caps.Count -ne 8 -or $caps[0] -ne $caps[1] -or
        [int]$caps[0] -ne ($caps | Measure-Object -Minimum).Minimum -or
        (adb -s $Serial shell getprop ro.soc.model).Trim() -ne 'SM8850') {
        throw 'Confirm the topology before using the SM8850 CPU 0-1 mask on other devices'
    }
    & $py "$PSScriptRoot/prepare.py" $root
    $count = (Get-Content clips.json -Raw | ConvertFrom-Json).Count
    tar -xf $aar classes.jar jni/arm64-v8a
    javac -encoding UTF-8 --release 11 -cp classes.jar -d . "$PSScriptRoot/Bench.java"
    & "$env:ANDROID_HOME/build-tools/$BuildTools/d8.bat" --min-api 33 --lib "$env:ANDROID_HOME/platforms/android-36/android.jar" --output . Bench.class classes.jar
    adb -s $Serial shell "mkdir $dest && mkdir $dest/para $dest/nano"
    try {
        Send-BenchFile 'classes.dex' ''
        foreach ($name in 'libonnxruntime.so','libonnxruntime4j_jni.so') { Send-BenchFile "jni/arm64-v8a/$name" '' }
        foreach ($name in 'nemo80.onnx','nemo128.onnx') { Send-BenchFile "$front/$name" '' }
        foreach ($name in 'encoder.onnx','decoder.onnx') { Send-BenchFile "$nano/$name" 'nano/' }
        foreach ($name in 'encoder-model.onnx','decoder_joint-model.onnx') {
            Send-BenchFile "$para/$name" 'para/'
            Send-BenchFile "$para/$($name)_data" 'para/'
        }
        foreach ($i in 0..($count-1)) { Send-BenchFile "$i.pcm" '' }
        foreach ($round in 1..$Repeat) {
            $order = if ($round % 2) { 'para','nano' } else { 'nano','para' }
            foreach ($mode in 'bal','two','pin','gap') {
                foreach ($model in $order) { Invoke-BenchCase $model $mode $round }
            }
        }
        & $py "$PSScriptRoot/summarize.py" $root $para
    } finally {
        if ($uploaded.Count) { adb -s $Serial shell rm -f @uploaded }
        adb -s $Serial shell rmdir "$dest/para" "$dest/nano" $dest
    }
} finally {
    Pop-Location
}
