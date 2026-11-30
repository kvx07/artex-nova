# Build nova.exe and an MSI. Run from a VS developer prompt, after Swift is on PATH.
param(
    [string]$Version = "0.2.0",
    [string]$Configuration = "release",
    [switch]$SkipBuild
)
$ErrorActionPreference = "Stop"
$Root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $Root

if ($Version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') {
    throw "Version must look like 0.2.0 (WiX rejects prerelease suffixes)"
}
$WixVersion = if ($Version.Split(".").Count -eq 3) { "$Version.0" } else { $Version }

if (-not $SkipBuild) {
    Write-Host "==> swift build -c $Configuration --product nova --product NovaSelfTest"
    swift build -c $Configuration --product nova --product NovaSelfTest
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$Payload = Join-Path $Root "build\windows-payload"
New-Item -ItemType Directory -Force -Path $Payload | Out-Null
Copy-Item ".build\$Configuration\nova.exe" (Join-Path $Payload "nova.exe") -Force
Copy-Item "packaging\windows\serve.cmd" (Join-Path $Payload "serve.cmd") -Force
Copy-Item "LICENSE" (Join-Path $Payload "LICENSE") -Force
Copy-Item "packaging\windows\README-windows.txt" (Join-Path $Payload "README-windows.txt") -Force

if (-not (Get-Command wix -ErrorAction SilentlyContinue)) {
    dotnet tool install --global wix --version 5.0.2
    $env:Path = "$(Join-Path $env:USERPROFILE ".dotnet\tools");$env:Path"
}

$Msi = Join-Path $Root "build\ARTEXNova-$Version-windows-x64.msi"
Write-Host "==> wix build $Msi"
wix build "packaging\windows\ARTEXNova.wxs" `
    -d "Version=$WixVersion" `
    -d "NovaExe=$(Join-Path $Payload 'nova.exe')" `
    -d "ServeCmd=$(Join-Path $Payload 'serve.cmd')" `
    -d "License=$(Join-Path $Payload 'LICENSE')" `
    -d "Readme=$(Join-Path $Payload 'README-windows.txt')" `
    -o $Msi
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "OK: $Msi"
Get-Item $Msi | Format-List FullName, Length
