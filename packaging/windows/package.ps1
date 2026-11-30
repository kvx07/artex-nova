# Build nova.exe and an MSI. Run from a VS developer prompt, after Swift is on PATH.
param(
    [string]$Version = "0.2.0",
    [string]$Configuration = "release",
    [switch]$SkipBuild
)
$ErrorActionPreference = "Stop"
# PowerShell variables are case-insensitive, so this name must not be reused as $root.
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $RepoRoot

if ($Version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') {
    throw "Version must look like 0.2.0 (WiX rejects prerelease suffixes)"
}
$WixVersion = if ($Version.Split(".").Count -eq 3) { "$Version.0" } else { $Version }

if (-not $SkipBuild) {
    # Swift 6.4 on Windows keeps only the last --product, so build them separately.
    foreach ($product in @("nova", "NovaSelfTest")) {
        Write-Host "==> swift build -c $Configuration --product $product"
        swift build -c $Configuration --product $product
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
}

$Payload = Join-Path $RepoRoot "build\windows-payload"
New-Item -ItemType Directory -Force -Path $Payload | Out-Null
$built = Get-ChildItem -Path (Join-Path $RepoRoot ".build") -Filter nova.exe -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match [regex]::Escape($Configuration) } |
    Select-Object -First 1
if (-not $built) {
    Get-ChildItem -Path (Join-Path $RepoRoot ".build") -Filter *.exe -Recurse -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host $_.FullName }
    throw "nova.exe was not produced"
}
Write-Host "nova.exe: $($built.FullName)"
Copy-Item $built.FullName (Join-Path $Payload "nova.exe") -Force
Copy-Item "packaging\windows\serve.cmd" (Join-Path $Payload "serve.cmd") -Force
Copy-Item "LICENSE" (Join-Path $Payload "LICENSE") -Force
Copy-Item "packaging\windows\README-windows.txt" (Join-Path $Payload "README-windows.txt") -Force

$runtime = $null
foreach ($root in @(
    "$env:LOCALAPPDATA\Programs\Swift",
    "$env:USERPROFILE\AppData\Local\Programs\Swift",
    "$env:ProgramFiles\Swift"
)) {
    if (-not $root -or -not (Test-Path $root)) { continue }
    $runtime = Get-ChildItem -Path $root -Filter swiftCore.dll -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($runtime) { break }
}
if (-not $runtime) { throw "swiftCore.dll not found; the MSI must ship the Swift runtime next to nova.exe" }
Copy-Item (Join-Path $runtime.Directory.FullName "*.dll") $Payload -Force
Write-Host "Bundled Swift runtime from $($runtime.Directory.FullName)"

if (-not (Get-Command wix -ErrorAction SilentlyContinue)) {
    dotnet tool install --global wix --version 5.0.2
    $env:Path = "$(Join-Path $env:USERPROFILE ".dotnet\tools");$env:Path"
}

$Msi = Join-Path $RepoRoot "build\ARTEXNova-$Version-windows-x64.msi"
Write-Host "==> wix build $Msi"
wix build "packaging\windows\ARTEXNova.wxs" `
    -d "Version=$WixVersion" `
    -d "NovaExe=$(Join-Path $Payload 'nova.exe')" `
    -d "ServeCmd=$(Join-Path $Payload 'serve.cmd')" `
    -d "License=$(Join-Path $Payload 'LICENSE')" `
    -d "Readme=$(Join-Path $Payload 'README-windows.txt')" `
    -d "PayloadDir=$Payload" `
    -o $Msi
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "OK: $Msi"
Get-Item $Msi | Format-List FullName, Length
