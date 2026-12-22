param([switch]$SplitRelease, [switch]$Release)

$ErrorActionPreference = 'Stop'
if ($SplitRelease -and $Release) { throw 'Choose either -Release or -SplitRelease' }
$root = Split-Path -Parent $PSScriptRoot
$env:JAVA_HOME = Join-Path $root '.tools/jdk'
$env:ANDROID_HOME = Join-Path $root '.tools/sdk'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:ANDROID_USER_HOME = Join-Path $root '.tools/android-user'
$env:PATH = "$env:JAVA_HOME\bin;$env:ANDROID_HOME\platform-tools;$root\.tools\flutter\bin;$env:PATH"
Push-Location (Join-Path $root 'mobile')
try {
    if ($SplitRelease) {
        flutter.bat build apk --release --split-per-abi
    } elseif ($Release) {
        flutter.bat build apk --release
    } else {
        flutter.bat build apk --debug
    }
    if ($LASTEXITCODE -ne 0) { throw 'Android build failed' }
    if ($SplitRelease) {
        Get-ChildItem -Path 'build/app/outputs/flutter-apk/app-*-release.apk'
    } elseif ($Release) {
        Get-Item -LiteralPath 'build/app/outputs/flutter-apk/app-release.apk'
    } else {
        Get-Item -LiteralPath 'build/app/outputs/flutter-apk/app-debug.apk'
    }
} finally {
    Pop-Location
}
