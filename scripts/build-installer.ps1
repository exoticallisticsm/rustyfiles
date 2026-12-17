# Builds the Windows installer on this PC the way the release workflow does (.github/workflows/release.yml, x64), then has Windows
# Defender scan everything it made and stops if Defender flags any of it.
#
#   scripts\build-installer.ps1                          build, pack, scan  ->  target\installer\Releases\rustyfiles-win-Setup.exe
#   scripts\build-installer.ps1 -NoBuild                 pack and scan the binaries already in target\release
#   scripts\build-installer.ps1 -CertThumbprint <sha1>   also sign with a code-signing certificate from Cert:\CurrentUser\My
#   scripts\build-installer.ps1 -UpdateRepo <url>        where the installed copy looks for updates (default: this clone's origin)
#
# UPDATES. The installed copy looks for updates in -UpdateRepo's GitHub releases, which defaults to `git remote get-url origin`: a
# fork's installer is built from the fork and never replaces itself with the official build. A fork without releases simply never
# finds an update. The build is checked to carry that address.
#
# WHY. Defender's detections of rustyfiles (Trojan:Win32/Wacatac.B!ml, Suschil!rfn: issues 1200, 1507) were machine-learning verdicts on
# new unsigned files, chiefly Velopack's execution stub, which carried the app's icon and version written into a prebuilt binary. The
# release replaces that stub with our own launcher (crates/rf-launcher, through scripts/vpk-sign.ps1). This script does the same, checks
# the swap happened, and scans the result, so a build that Defender would flag never leaves the PC unnoticed.
#
# Signing is what stops machine-learning and reputation verdicts for good (and SmartScreen and Smart App Control warnings), but only with
# a certificate from a public certificate authority (or SignPath, as the release does). A self-signed certificate is trusted on this PC
# only: it would hide a detection here and help nobody who downloads the installer, so this script refuses one.
#
# Needs: Rust (rustup), the MSVC build tools, vpk 1.2.161 (`dotnet tool install -g vpk --version 1.2.161`), Windows Defender. Signing also
# needs signtool.exe from the Windows SDK.
param(
	[switch]$NoBuild,
	[string]$Version = '',
	[string]$CertThumbprint = '',
	[string]$TimestampUrl = 'http://timestamp.digicert.com',
	[string]$UpdateRepo = '',
	[switch]$SkipScan
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$work = Join-Path $root 'target\installer'
$release = Join-Path $root 'target\release'
$publish = Join-Path $work 'publish'
$launcherDir = Join-Path $work 'launcher'
$out = Join-Path $work 'Releases'

function Find-Tool([string]$name, [string[]]$candidates) {
	$cmd = Get-Command $name -ErrorAction SilentlyContinue
	if ($cmd) { return $cmd.Source }
	foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
	throw "$name not found"
}

# (the workspace's version, as the release tag would say it)
if (-not $Version) {
	$m = Select-String -Path (Join-Path $root 'Cargo.toml') -Pattern '^version\s*=\s*"([^"]+)"' | Select-Object -First 1
	if (-not $m) { throw 'no version in Cargo.toml' }
	$Version = $m.Matches[0].Groups[1].Value
}
$vpk = Find-Tool 'vpk' @((Join-Path $env:USERPROFILE '.dotnet\tools\vpk.exe'))

if (-not $UpdateRepo) {
	$UpdateRepo = (git -C $root remote get-url origin 2>$null)
	if (-not $UpdateRepo) { throw 'no origin remote: name the update source with -UpdateRepo' }
}
# (GitHub's web address, as the update source wants it: no .git, no trailing slash, https)
$UpdateRepo = $UpdateRepo.Trim() -replace '\.git$', '' -replace '/$', '' -replace '^git@github\.com:', 'https://github.com/'
if ($UpdateRepo -notmatch '^https://github\.com/[^/]+/[^/]+$') { throw "not a GitHub repository address: $UpdateRepo" }
Write-Host "updates will come from $UpdateRepo"

$cert = $null
if ($CertThumbprint) {
	$cert = Get-Item "Cert:\CurrentUser\My\$CertThumbprint" -ErrorAction SilentlyContinue
	if (-not $cert) { throw "no certificate $CertThumbprint in Cert:\CurrentUser\My" }
	if (-not $cert.HasPrivateKey) { throw "certificate $CertThumbprint has no private key" }
	if ($cert.NotAfter -lt (Get-Date)) { throw "certificate $CertThumbprint expired on $($cert.NotAfter)" }
	if ($cert.Subject -eq $cert.Issuer) { throw "certificate $CertThumbprint is self-signed: it is trusted on this PC only and would not help anyone who downloads the installer" }
	$signtool = Find-Tool 'signtool' @(Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object FullName)
}
function Sign([string[]]$files) {
	if (-not $cert) { return }
	& $signtool sign /sha1 $cert.Thumbprint /fd sha256 /tr $TimestampUrl /td sha256 /d rustyfiles $files | Out-Host
	if ($LASTEXITCODE -ne 0) { throw "signtool failed ($LASTEXITCODE)" }
}

if (-not $NoBuild) {
	Push-Location $root
	try {
		# (the release's command, x64: --locked builds from Cargo.lock as committed)
		$env:RUSTYFILES_UPDATE_REPO = $UpdateRepo
		cargo build --release --locked -p rf-app -p rf-dialog -p rf-shellguard -p rf-elevate -p rf-launcher
		if ($LASTEXITCODE -ne 0) { throw 'the build failed' }
	} finally { Remove-Item Env:RUSTYFILES_UPDATE_REPO -ErrorAction SilentlyContinue; Pop-Location }
}

# the program must carry the update source (with -NoBuild the binaries may come from a build that did not name it)
$exeText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $release 'rustyfiles.exe')))
if (-not $exeText.Contains($UpdateRepo)) { throw "target\release\rustyfiles.exe does not look for updates in $UpdateRepo (build without -NoBuild)" }
Remove-Variable exeText

if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory $publish, $launcherDir -Force | Out-Null
$programFiles = 'rustyfiles.exe', 'directlook.exe', 'rustyfiles-shellguard.exe', 'rustyfiles-elevated.exe', 'rustyfiles_dialog.dll'
foreach ($f in $programFiles + 'rustyfiles-launcher.exe') {
	if (-not (Test-Path (Join-Path $release $f))) { throw "not built: $release\$f" }
}
Copy-Item ($programFiles | ForEach-Object { Join-Path $release $_ }) $publish
Copy-Item (Join-Path $root 'LICENSE') $publish
# the launcher is not one of the program files: it takes the place of Velopack's stub at the root (scripts/vpk-sign.ps1)
$launcher = Join-Path $launcherDir 'rustyfiles-launcher.exe'
Copy-Item (Join-Path $release 'rustyfiles-launcher.exe') $launcher

# the program files and the launcher are signed before packing, as the release signs them through SignPath
Sign (@((Get-ChildItem $publish -Include *.exe, *.dll -Recurse).FullName) + $launcher)

$assets = Join-Path $root 'crates\rf-app\assets'
$template = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$root\scripts\vpk-sign.ps1`" `"$launcher`" {{file}}"
# Velopack otherwise assumes x86; this release contains the x64 build.
& $vpk pack -u rustyfiles -v $Version -r win-x64 -p $publish -o $out -e rustyfiles.exe --packTitle rustyfiles --packAuthors 'Özer Güzel' `
	-i (Join-Path $assets 'rustyfiles.ico') -s (Join-Path $assets 'splash.gif') --splashProgressColor '#ff6a1a' `
	--signParallel 1 --signTemplate $template
if ($LASTEXITCODE -ne 0) { throw "vpk pack failed ($LASTEXITCODE)" }

$setup = Join-Path $out 'rustyfiles-win-Setup.exe'
$portable = Join-Path $out 'rustyfiles-win-Portable.zip'
foreach ($f in $setup, $portable) { if (-not (Test-Path $f)) { throw "vpk made no $f" } }

# nothing goes out with Velopack's stub by mistake: the portable zip's root rustyfiles.exe must be our launcher (as release.yml checks)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$check = Join-Path $work 'portable-check'
[IO.Compression.ZipFile]::ExtractToDirectory($portable, $check)
if ((Get-FileHash (Join-Path $check 'rustyfiles.exe')).Hash -ne (Get-FileHash $launcher).Hash) {
	throw "the portable zip's root rustyfiles.exe is not our launcher"
}
Write-Host "the portable zip's root rustyfiles.exe is our launcher"

# the installer is signed after packing, as the release does it
Sign $setup

if (-not $SkipScan) {
	$mp = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
	if (-not (Test-Path $mp)) { throw 'Windows Defender (MpCmdRun.exe) not found: nothing was scanned' }
	# (fresh definitions first: a scan against old ones proves little)
	& $mp -SignatureUpdate | Out-Null
	$scan = @($setup, $portable) + (Get-ChildItem $out -Filter *.nupkg).FullName + (Get-ChildItem $check -Recurse -Include *.exe, *.dll).FullName
	$flagged = @()
	foreach ($f in $scan) {
		# (-DisableRemediation: report, do not quarantine; the cloud is asked too when cloud protection is on)
		$text = & $mp -Scan -ScanType 3 -File $f -DisableRemediation 2>&1 | Out-String
		$clean = $LASTEXITCODE -eq 0 -and $text -match 'found no threats'
		$rel = $f.Replace("$work\", '')
		if ($clean) { Write-Host "clean    $rel" } else { Write-Host "FLAGGED  $rel"; $flagged += "$rel`n$text" }
	}
	if ($flagged) { throw "Windows Defender flagged $($flagged.Count) file(s):`n$($flagged -join "`n")" }
	$status = Get-MpComputerStatus
	Write-Host "Defender $($status.AMProductVersion), definitions $($status.AntivirusSignatureVersion): nothing flagged"
}

$sig = (Get-AuthenticodeSignature $setup).Status
Write-Host ""
Write-Host "Installer:    $setup"
Write-Host "Portable zip: $portable"
Write-Host "Version $Version, signature: $sig"
Write-Host "Updates from: $UpdateRepo"
