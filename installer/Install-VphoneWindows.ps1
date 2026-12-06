# Downloads the latest vphone-windows release (the emulator app) from GitHub and installs it
# silently, per user (no administrator rights). Called by VPhoneInstaller.ps1 in the background.
param([string]$Log = (Join-Path $env:TEMP 'vphone-windows-install.log'))
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Write-Log([string]$m) { Add-Content -LiteralPath $Log -Value ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }
try {
    $api = 'https://api.github.com/repos/atomsprout/vphone-windows/releases/latest'
    Write-Log "asking GitHub for the latest release: $api"
    $rel = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'vphone-installer' }
    $asset = $rel.assets | Where-Object { $_.name -like '*-setup.exe' } | Select-Object -First 1
    if (-not $asset) { throw "no *-setup.exe asset in release $($rel.tag_name)" }
    $exe = Join-Path $env:TEMP $asset.name
    Write-Log "downloading $($asset.name) ($([int]($asset.size / 1MB)) MB)"
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $exe -UseBasicParsing -Headers @{ 'User-Agent' = 'vphone-installer' }
    Write-Log "running the installer silently (NSIS /S)"
    $p = Start-Process -FilePath $exe -ArgumentList '/S' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "the vphone-windows installer exited with code $($p.ExitCode)" }
    Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
    Write-Log 'vphone-windows installed'
    exit 0
} catch {
    Write-Log "ERROR $($_.Exception.Message)"
    exit 1
}
