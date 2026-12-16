param([string]$Organization = 'com.example')
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter SDK is missing from PATH. Install Flutter stable, reopen your terminal, then rerun this script. See README.md.'
}
if (Test-Path -LiteralPath (Join-Path $projectRoot 'android')) {
    throw 'Native folders already exist. Run flutter pub get instead. This script will not overwrite them.'
}
if (Test-Path -LiteralPath (Join-Path $projectRoot 'ios')) {
    throw 'An iOS folder already exists. Bootstrap stopped to preserve it.'
}
$templateRoot = Join-Path $projectRoot ('.bootstrap-' + [guid]::NewGuid().ToString('N'))
Push-Location $projectRoot
try {
    & flutter create --project-name nearchat --org $Organization --platforms android,ios --no-pub $templateRoot
    if ($LASTEXITCODE -ne 0) { throw 'Flutter template generation failed.' }
    foreach ($folder in @('android', 'ios')) {
        Copy-Item -LiteralPath (Join-Path $templateRoot $folder) -Destination (Join-Path $projectRoot $folder) -Recurse
    }
    Copy-Item -LiteralPath (Join-Path $templateRoot '.metadata') -Destination (Join-Path $projectRoot '.metadata')
    # FlutterFire needs a recent iOS deployment target.
    $pbx = Join-Path $projectRoot 'ios\Runner.xcodeproj\project.pbxproj'
    $pbxText = Get-Content -LiteralPath $pbx -Raw
    $pbxText = [regex]::Replace($pbxText, 'IPHONEOS_DEPLOYMENT_TARGET = (\d+)(\.\d+)*;', {
        param($match)
        if ([int]$match.Groups[1].Value -lt 15) { 'IPHONEOS_DEPLOYMENT_TARGET = 15.0;' } else { $match.Value }
    })
    Set-Content -LiteralPath $pbx -Value $pbxText -Encoding utf8
    & flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed. Review the output and README.md.' }
    Write-Host 'Native folders generated. Next: flutter analyze; flutter test; flutter run'
    Write-Host "Template retained at $templateRoot; your lib/ and test/ files were preserved."
} finally {
    Pop-Location
}
