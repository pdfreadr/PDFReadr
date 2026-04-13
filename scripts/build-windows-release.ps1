param(
  [string]$ReleaseDir = "build/windows/x64/runner/Release",
  [string]$OutputDir = "build/release",
  [switch]$SkipFlutterBuild,
  [switch]$SkipInstaller,
  [string]$SigningCertificatePath = "",
  [string]$SigningCertificatePassword = "",
  [string]$TimestampServer = "",
  [switch]$RequireSigning
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$projectRoot = Split-Path -Parent $PSScriptRoot
$pubspecPath = Join-Path $projectRoot "pubspec.yaml"
$installerScript = Join-Path $projectRoot "installer\PDFReadr.iss"

if (-not (Test-Path -LiteralPath $pubspecPath)) {
  throw "Could not find pubspec.yaml at '$pubspecPath'."
}

$versionMatch = Select-String -Path $pubspecPath -Pattern '^version:\s*(.+)$'
if (-not $versionMatch) {
  throw "Unable to read the app version from pubspec.yaml."
}

$buildVersion = $versionMatch.Matches[0].Groups[1].Value.Trim()
$displayVersion = ($buildVersion -split '\+')[0]
$installerVersion = if ($buildVersion -match '^\d+\.\d+\.\d+\+(\d+)$') {
  "$displayVersion.$($Matches[1])"
} elseif ($displayVersion -match '^\d+\.\d+\.\d+$') {
  "$displayVersion.0"
} else {
  throw "Unsupported version format '$buildVersion'. Expected semantic versioning such as 0.1.0+1."
}

$resolvedReleaseDir = Join-Path $projectRoot $ReleaseDir
$resolvedOutputDir = Join-Path $projectRoot $OutputDir
$portableStageDir = Join-Path $resolvedOutputDir "portable\PDFReadr-$displayVersion"
$zipPath = Join-Path $resolvedOutputDir "PDFReadr-windows-x64-$displayVersion.zip"
$installerOutputDir = Join-Path $resolvedOutputDir "installer"
$installerBaseName = "PDFReadr-Setup-$displayVersion"
$installerPath = Join-Path $installerOutputDir "$installerBaseName.exe"
$pdfrxWasmRemoved = $false
$appExeName = "PDFReadr.exe"

if ([string]::IsNullOrWhiteSpace($SigningCertificatePath)) {
  $SigningCertificatePath = $env:SIGNING_CERTIFICATE_PATH
}

if ([string]::IsNullOrWhiteSpace($SigningCertificatePassword)) {
  $SigningCertificatePassword = $env:SIGNING_CERTIFICATE_PASSWORD
}

if ([string]::IsNullOrWhiteSpace($TimestampServer)) {
  $TimestampServer = $env:SIGNING_TIMESTAMP_URL
}

if (-not $RequireSigning -and $env:REQUIRE_SIGNING -eq "true") {
  $RequireSigning = $true
}

function Write-GitHubOutput {
  param(
    [Parameter(Mandatory = $true)]
    [string]$Name,
    [Parameter(Mandatory = $true)]
    [string]$Value
  )

  if ([string]::IsNullOrWhiteSpace($env:GITHUB_OUTPUT)) {
    return
  }

  Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "$Name=$Value"
}

function Resolve-IsccPath {
  $iscc = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
  if ($iscc) {
    return $iscc.Source
  }

  $commonCandidates = @(
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe"
  )

  foreach ($candidate in $commonCandidates) {
    if (Test-Path -LiteralPath $candidate) {
      return $candidate
    }
  }

  throw "ISCC.exe was not found. Install Inno Setup 6 before building release installers."
}

function Resolve-SignToolPath {
  $signTool = Get-Command "signtool.exe" -ErrorAction SilentlyContinue
  if ($signTool) {
    return $signTool.Source
  }

  $sdkRoots = @(
    "${env:ProgramFiles(x86)}\Windows Kits\10\bin",
    "${env:ProgramFiles}\Windows Kits\10\bin"
  ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path -LiteralPath $_) }

  foreach ($sdkRoot in $sdkRoots) {
    $candidate = Get-ChildItem -Path $sdkRoot -Filter signtool.exe -Recurse -ErrorAction SilentlyContinue |
      Sort-Object FullName -Descending |
      Select-Object -First 1
    if ($candidate) {
      return $candidate.FullName
    }
  }

  throw "signtool.exe was not found. Install the Windows SDK or run on a host that includes SignTool."
}

function Write-Sha256File {
  param(
    [Parameter(Mandatory = $true)]
    [string]$TargetPath
  )

  $hash = Get-FileHash -LiteralPath $TargetPath -Algorithm SHA256
  $hashPath = "$TargetPath.sha256"
  Set-Content -LiteralPath $hashPath -Value "$($hash.Hash.ToLowerInvariant()) *$([System.IO.Path]::GetFileName($TargetPath))"
  return $hashPath
}

function Invoke-SigningIfConfigured {
  param(
    [Parameter(Mandatory = $true)]
    [string]$TargetPath
  )

  $hasCertificate = -not [string]::IsNullOrWhiteSpace($SigningCertificatePath)
  if (-not $hasCertificate) {
    if ($RequireSigning) {
      throw "Signing is required, but no signing certificate path was provided."
    }
    return $false
  }

  if (-not (Test-Path -LiteralPath $SigningCertificatePath)) {
    throw "Signing certificate was not found at '$SigningCertificatePath'."
  }

  $signToolPath = Resolve-SignToolPath
  $arguments = @(
    'sign',
    '/fd', 'SHA256',
    '/f', $SigningCertificatePath
  )

  if (-not [string]::IsNullOrWhiteSpace($SigningCertificatePassword)) {
    $arguments += @('/p', $SigningCertificatePassword)
  }

  if (-not [string]::IsNullOrWhiteSpace($TimestampServer)) {
    $arguments += @('/tr', $TimestampServer, '/td', 'SHA256')
  }

  $arguments += $TargetPath
  & $signToolPath @arguments
  if ($LASTEXITCODE -ne 0) {
    throw "SignTool failed while signing '$TargetPath'."
  }

  return $true
}

if (-not $SkipFlutterBuild) {
  Push-Location $projectRoot
  try {
    flutter config --enable-windows-desktop
    flutter pub get
    dart run pdfrx:remove_wasm_modules
    $pdfrxWasmRemoved = $true
    flutter build windows --release
  } finally {
    if ($pdfrxWasmRemoved) {
      dart run pdfrx:remove_wasm_modules --revert
    }
    Pop-Location
  }
}

if (-not (Test-Path -LiteralPath $resolvedReleaseDir)) {
  throw "Expected Windows release output at '$resolvedReleaseDir', but it was not found."
}

$releaseExePath = Join-Path $resolvedReleaseDir $appExeName
if (-not (Test-Path -LiteralPath $releaseExePath)) {
  throw "Expected app executable at '$releaseExePath', but it was not found."
}

$releaseExeSigned = Invoke-SigningIfConfigured -TargetPath $releaseExePath

New-Item -ItemType Directory -Force -Path $resolvedOutputDir | Out-Null
New-Item -ItemType Directory -Force -Path $installerOutputDir | Out-Null

if (Test-Path -LiteralPath $portableStageDir) {
  Remove-Item -LiteralPath $portableStageDir -Recurse -Force
}

New-Item -ItemType Directory -Force -Path $portableStageDir | Out-Null
Copy-Item -Path (Join-Path $resolvedReleaseDir "*") -Destination $portableStageDir -Recurse -Force

if (Test-Path -LiteralPath $zipPath) {
  Remove-Item -LiteralPath $zipPath -Force
}

Compress-Archive -Path (Join-Path $portableStageDir "*") -DestinationPath $zipPath -Force

$zipShaPath = Write-Sha256File -TargetPath $zipPath

$installerShaPath = $null
if (-not $SkipInstaller) {
  $isccPath = Resolve-IsccPath
  & $isccPath `
    "/DAppVersion=$displayVersion" `
    "/DInstallerVersion=$installerVersion" `
    "/DSourceDir=$portableStageDir" `
    "/DOutputDir=$installerOutputDir" `
    "/DOutputBaseFilename=$installerBaseName" `
    $installerScript

  if (-not (Test-Path -LiteralPath $installerPath)) {
    throw "Expected installer output at '$installerPath', but it was not created."
  }

  $installerSigned = Invoke-SigningIfConfigured -TargetPath $installerPath
  $installerShaPath = Write-Sha256File -TargetPath $installerPath
}

Write-Host "Prepared release assets:"
Write-Host "  ZIP: $zipPath"
Write-Host "  ZIP SHA256: $zipShaPath"
Write-Host "  App signed: $releaseExeSigned"
if (-not $SkipInstaller) {
  Write-Host "  Installer: $installerPath"
  Write-Host "  Installer signed: $installerSigned"
  Write-Host "  Installer SHA256: $installerShaPath"
}

Write-GitHubOutput -Name "version" -Value $displayVersion
Write-GitHubOutput -Name "build_version" -Value $buildVersion
Write-GitHubOutput -Name "installer_version" -Value $installerVersion
Write-GitHubOutput -Name "portable_dir" -Value $portableStageDir
Write-GitHubOutput -Name "zip_path" -Value $zipPath
Write-GitHubOutput -Name "zip_sha_path" -Value $zipShaPath
Write-GitHubOutput -Name "app_signed" -Value $releaseExeSigned
if (-not $SkipInstaller) {
  Write-GitHubOutput -Name "installer_path" -Value $installerPath
  Write-GitHubOutput -Name "installer_sha_path" -Value $installerShaPath
  Write-GitHubOutput -Name "installer_signed" -Value $installerSigned
}
