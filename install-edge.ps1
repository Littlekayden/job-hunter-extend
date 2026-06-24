$extensionPath = $PWD.Path

$edgePaths = @(
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    "${env:ProgramFiles}\Microsoft\Edge\Application\msedge.exe",
    "${env:LOCALAPPDATA}\Microsoft\Edge\Application\msedge.exe"
)

$edgeExe = $null
foreach ($path in $edgePaths) {
    if (Test-Path $path) {
        $edgeExe = $path
        break
    }
}

if (-not $edgeExe) {
    Write-Host "Error: Edge browser not found" -ForegroundColor Red
    Write-Host "Please install Microsoft Edge first" -ForegroundColor Yellow
    exit 1
}

Write-Host "Found Edge: $edgeExe" -ForegroundColor Green
Write-Host "Extension path: $extensionPath" -ForegroundColor Green

Start-Process -FilePath $edgeExe -ArgumentList "--load-extension=`"$extensionPath`""

Write-Host ""
Write-Host "Extension loaded to Edge!" -ForegroundColor Green
Write-Host ""
Write-Host "Note:" -ForegroundColor Yellow
Write-Host "1. For permanent installation, open Edge extensions (edge://extensions/)" -ForegroundColor Yellow
Write-Host "2. Enable developer mode" -ForegroundColor Yellow
Write-Host "3. Click 'Load unpacked' and select this project folder" -ForegroundColor Yellow