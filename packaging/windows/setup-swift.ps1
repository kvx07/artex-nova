# Make a Swift-for-Windows install usable by SwiftPM.
# The +Asserts toolchain omits usr\lib\swift\windows and expects SDKROOT.
# SwiftPM's manifest compiler does not pass SDKROOT, so link the Platform
# SDK stdlib into the toolchain and export SDKROOT when running in Actions.
param(
    [string]$Version = "6.4.3"
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

function Swift-Roots {
    @(
        "$env:LOCALAPPDATA\Programs\Swift",
        "$env:USERPROFILE\AppData\Local\Programs\Swift",
        "$env:ProgramFiles\Swift"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
}

function Install-Swift([string]$Version) {
    $url = "https://download.swift.org/swift-$Version-release/windows10/swift-$Version-RELEASE/swift-$Version-RELEASE-windows10.exe"
    $exe = Join-Path $env:TEMP "swift-$Version-setup.exe"
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $exe
    Write-Host "Installing Swift $Version"
    $proc = Start-Process -FilePath $exe -ArgumentList "/quiet" -Wait -PassThru
    # 3010 = success, reboot required.
    if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
        throw "Swift installer exited $($proc.ExitCode)"
    }
}

if (-not (Swift-Roots)) {
    Install-Swift $Version
}

$base = Swift-Roots | Select-Object -First 1
if (-not $base) { throw "Swift install not found after setup" }
Write-Host "Swift root: $base"

$swiftExe = Get-ChildItem -Path (Join-Path $base "Toolchains") -Filter swift.exe -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\usr\\bin\\swift\.exe$' } |
    Select-Object -First 1
if (-not $swiftExe) { throw "swift.exe not found under $base\Toolchains" }
$tcRoot = Split-Path (Split-Path (Split-Path $swiftExe.FullName))
Write-Host "Toolchain: $tcRoot"

$core = Get-ChildItem -Path (Join-Path $base "Platforms") -Filter swiftCore.lib -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\usr\\lib\\swift\\windows\\x86_64\\swiftCore\.lib$' } |
    Select-Object -First 1
if (-not $core) {
    Write-Host "No swiftCore.lib. Layout:"
    Get-ChildItem $base -Recurse -Depth 5 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_.FullName }
    throw "Platform SDK stdlib not found"
}

$sdkWindows = $core.Directory.Parent.FullName
$dest = Join-Path $tcRoot "usr\lib\swift\windows"
$destLib = Join-Path $dest "x86_64\swiftCore.lib"
if (-not (Test-Path $destLib)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    New-Item -ItemType Junction -Path $dest -Target $sdkWindows | Out-Null
    Write-Host "Linked $dest -> $sdkWindows"
} else {
    Write-Host "Stdlib already at $destLib"
}

$sdkRoot = $core.FullName
while ($sdkRoot -and -not $sdkRoot.EndsWith("Windows.sdk")) {
    $sdkRoot = Split-Path $sdkRoot
}
if (-not $sdkRoot) { throw "Windows.sdk root not found from $($core.FullName)" }
Write-Host "SDKROOT=$sdkRoot"
$env:SDKROOT = $sdkRoot
if ($env:GITHUB_ENV) {
    Add-Content -Path $env:GITHUB_ENV -Value "SDKROOT=$sdkRoot"
}

$runtime = Get-ChildItem -Path $base -Filter swiftCore.dll -Recurse -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $runtime) { throw "swiftCore.dll not found under $base" }
Write-Host "Runtime: $($runtime.Directory.FullName)"
# The manifest executable and nova.exe load these DLLs from PATH, not from SDKROOT.
Copy-Item (Join-Path $runtime.Directory.FullName "*.dll") $swiftExe.Directory.FullName -Force
$bins = @($swiftExe.Directory.FullName, $runtime.Directory.FullName) | Select-Object -Unique
foreach ($bin in $bins) {
    if ($env:GITHUB_PATH) { Add-Content -Path $env:GITHUB_PATH -Value $bin }
}
$env:Path = (($bins -join ";") + ";" + $env:Path)

& $swiftExe.FullName --version
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$probeSrc = Join-Path $env:TEMP "nova-swift-probe.swift"
$probeExe = Join-Path $env:TEMP "nova-swift-probe.exe"
Set-Content -Path $probeSrc -Value 'print("probe-ok")' -Encoding ascii
& (Join-Path $swiftExe.Directory.FullName "swiftc.exe") -o $probeExe $probeSrc
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $probeExe
if ($LASTEXITCODE -ne 0) { throw "swift probe exited $LASTEXITCODE (runtime DLLs are not loadable)" }
Write-Host "swiftc linked and ran a probe"
