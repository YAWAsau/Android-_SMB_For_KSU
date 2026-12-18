param(
    [string]$Ndk,
    [string]$Msys = 'C:\msys64',
    [string]$CacheRoot = "$env:USERPROFILE\SambaElf4251PublisherBuild",
    [ValidateRange(1,128)][int]$Jobs = 8,
    [string]$Adb = 'C:\platform-tools\adb.exe',
    [string]$Gpg = 'C:\Program Files\Git\usr\bin\gpg.exe',
    [string]$DeviceSerial,
    [switch]$Clean,
    [ValidateSet('standard','size')][string]$BuildProfile = 'size',
    [ValidateSet('all','client')][string]$BuildScope = 'all'
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# Windows PowerShell 5.1 otherwise decodes MSYS2 UTF-8 output as the OEM codepage.
$Utf8 = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8
$OutputEncoding = $Utf8
$env:PYTHONUTF8 = '1'
$env:LC_ALL = 'C.UTF-8'
$Repo = Split-Path -Parent $MyInvocation.MyCommand.Path
$Cache = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CacheRoot)
if ($Cache -match '\s' -or $Cache.Contains("'")) {
    throw 'Use -CacheRoot with an ASCII directory without spaces or apostrophes.'
}
if ($Cache.ToCharArray() | Where-Object { [int]$_ -gt 127 }) {
    throw 'Use -CacheRoot with an ASCII directory.'
}
$Work = Join-Path $Cache 'work-r30-api28-ident-v1'
$Tool = Join-Path $Cache 'toolchain'
$NdkZip = Join-Path $Cache 'android-ndk-r30-windows.zip'
if (-not $Ndk) {
    foreach ($candidate in @(
        "$env:USERPROFILE\SambaAndroidBuild\toolchain\android-ndk-r30",
        $env:ANDROID_NDK_HOME,
        "$env:LOCALAPPDATA\Android\Sdk\ndk\30.0.16248370"
    )) {
        if ($candidate -and (Test-Path -LiteralPath "$candidate\source.properties")) {
            if ((Get-Content -Raw -LiteralPath "$candidate\source.properties") -match 'Pkg.Revision\s*=\s*30\.0\.16248370\s') {
                $Ndk = $candidate
                break
            }
        }
    }
    if (-not $Ndk) { $Ndk = Join-Path $Tool 'android-ndk-r30' }
} elseif (-not (Test-Path -LiteralPath (Join-Path $Ndk 'source.properties'))) {
    throw "The explicitly selected NDK does not exist: $Ndk"
}
$SourceRoot = Join-Path $Work 'src'
$DepsRoot = Join-Path $Cache 'deps'
$DepsSource = Join-Path $DepsRoot 'src-r30-api28'
$PerlDependencyArchive = Join-Path $DepsRoot 'Parse-Yapp-1.21.tar.gz'
$PerlDependencyRoot = Join-Path $DepsRoot 'perl'
$PerlYappLib = Join-Path $PerlDependencyRoot 'Parse-Yapp-1.21\lib'
$Prefix = Join-Path $Cache 'android-prefix-r30-api28'
# Existing custom caches must not silently keep the previous Nettle ABI.
# Do not delete user-selected caches; a new cache root rebuilds all crypto.
if (Test-Path -LiteralPath (Join-Path $Prefix 'lib/libnettle.a')) {
    $NettlePc = Join-Path $Prefix 'lib/pkgconfig/nettle.pc'
    if (-not (Test-Path -LiteralPath $NettlePc) -or
        [IO.File]::ReadAllText($NettlePc) -notmatch '(?m)^Version:\s*4\.0\s*$') {
        throw 'Cached Nettle is not 4.0. Use a fresh -CacheRoot to rebuild all crypto dependencies.'
    }
}
$OutDir = Join-Path $Repo 'dist\android-arm64'
if ($BuildProfile -eq 'size') {
    $Work = Join-Path $Cache 'work-r30-api28-size-ident-v1'
    $SourceRoot = Join-Path $Work 'src'
    $OutDir = Join-Path $Repo 'dist\android-arm64-size'
}
$MsysBash = Join-Path $Msys 'usr\bin\bash.exe'
$ExpectedNdkSha1 = '9bf167a1985fa7d4a036186b78f702eab9179408'
$SambaSigningFingerprint = '81F5E2832BD2545A1897B713AA99442FB680B620'

function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Command failed ($LASTEXITCODE): $Exe $($Arguments -join ' ')" }
}

function Get-GpgFingerprints([string]$HomeDirectory) {
    # PS5.1 turns redirected native stderr into NativeCommandError records,
    # including successful GPG first-use/keybox diagnostics. Check the native
    # exit code explicitly before parsing the machine-readable public-key list.
    $previousErrorPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $keyLines = @(& $Gpg --batch --homedir $HomeDirectory --with-colons --fingerprint --list-keys 2>&1 | ForEach-Object { $_.ToString() })
        $keyExitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorPreference
    }
    if ($keyExitCode -ne 0) { throw "GPG key listing failed ($keyExitCode): $($keyLines -join ' ')" }
    foreach ($keyLine in $keyLines) {
        if ($keyLine -like 'fpr:*') { ($keyLine -split ':')[9] }
        elseif ($keyLine -like 'gpg:*') { Write-Host $keyLine }
    }
}

function ConvertTo-MsysPath([string]$WindowsPath) {
    # Convert in .NET without a native stdout encoding round-trip through cygpath.
    $FullPath = [System.IO.Path]::GetFullPath($WindowsPath).Replace('\','/')
    if ($FullPath -notmatch '^([A-Za-z]):/(.*)$') {
        throw "Expected an absolute Windows drive path: $WindowsPath"
    }
    return '/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2]
}

function Remove-SambaBuildDirectory([string]$Directory) {
    $resolved = [IO.Path]::GetFullPath($Directory).TrimEnd('\')
    $cachePrefix = [IO.Path]::GetFullPath($Cache).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($cachePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove a directory outside the build cache: $resolved"
    }
    if (Test-Path -LiteralPath $resolved) {
        $item = Get-Item -LiteralPath $resolved -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to remove a linked build directory: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

if (-not (Test-Path $MsysBash)) { throw "MSYS2 not found at $MsysBash. Install MSYS2 first." }
if (-not (Test-Path $Gpg)) { throw "Git for Windows GPG not found at $Gpg." }
if (-not (Test-Path $Adb)) { throw "adb not found at $Adb. Install Android platform-tools." }
New-Item -ItemType Directory -Force -Path $Cache,$Work,$Tool,$SourceRoot,$DepsRoot,$DepsSource,$OutDir | Out-Null
if ($Clean) { Remove-SambaBuildDirectory $Work; New-Item -ItemType Directory -Force -Path $Work,$SourceRoot | Out-Null }

# Seed the existing verified-download cache from the bundled source archives.
$BundledSource = Join-Path $Repo 'upstream-source'
$BundledDependencies = @('gmp-6.3.0.tar.xz','gmp-6.3.0.tar.xz.sig',
    'nettle-4.0.tar.gz','nettle-4.0.tar.gz.sig',
    'gnutls-3.8.14.tar.xz','gnutls-3.8.14.tar.xz.sig','Parse-Yapp-1.21.tar.gz')
foreach ($SourceFile in Get-ChildItem -LiteralPath $BundledSource -File) {
    if ($SourceFile.Name -match '^samba-([0-9]+\.[0-9]+\.[0-9]+\.tar\.(gz|asc)|pubkey\.asc)$') {
        $SeedDestination = Join-Path $Cache $SourceFile.Name
    } elseif ($BundledDependencies -contains $SourceFile.Name) {
        $SeedDestination = Join-Path $DepsRoot $SourceFile.Name
    } else { continue }
    if (-not (Test-Path -LiteralPath $SeedDestination)) {
        Copy-Item -LiteralPath $SourceFile.FullName -Destination $SeedDestination
    }
}

# Install the host compiler through the existing MSYS2 package manager.
$HostGcc = Join-Path $Tool 'ucrt64\bin\x86_64-w64-mingw32-gcc.exe'
if (-not (Test-Path $HostGcc)) {
    Write-Host '[1/6] Preparing the MSYS2 UCRT64 host compiler...'
    $Ucrt = $null
    foreach ($candidate in @(
        (Join-Path $Repo '.build\msys-root\ucrt64'),
        "$env:USERPROFILE\SambaAndroidBuild\toolchain\ucrt64",
        (Join-Path $Msys 'ucrt64')
    )) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'bin\x86_64-w64-mingw32-gcc.exe')) {
            $Ucrt = $candidate
            break
        }
    }
    if (-not $Ucrt) {
        Invoke-Checked $MsysBash @('-lc','pacman -Sy --needed --noconfirm mingw-w64-ucrt-x86_64-gcc')
        $Ucrt = Join-Path $Msys 'ucrt64'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $Ucrt 'bin\x86_64-w64-mingw32-gcc.exe'))) {
        throw "MSYS2 host GCC was not installed in $Ucrt."
    }
    $HostToolDirectory = Join-Path $Tool 'ucrt64'
    New-Item -ItemType Directory -Path $HostToolDirectory -Force | Out-Null
    # Copy contents so retries do not create an extra ucrt64/ucrt64 level.
    Get-ChildItem -LiteralPath $Ucrt -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $HostToolDirectory -Recurse -Force
    }
    if (-not (Test-Path -LiteralPath $HostGcc)) { throw 'Host GCC copy is incomplete.' }
}
$HostGeneratorsReady = & $MsysBash -lc 'command -v flex >/dev/null 2>&1 && command -v bison >/dev/null 2>&1'
if ($LASTEXITCODE -ne 0) {
    Write-Host '[1/6] Installing the MSYS2 Flex/Bison host generators...'
    Invoke-Checked $MsysBash @('-lc','pacman -S --needed --noconfirm flex bison')
}
$MsysGccReady = & $MsysBash -lc 'command -v gcc >/dev/null 2>&1'
if ($LASTEXITCODE -ne 0) {
    Write-Host '[1/6] Installing the native MSYS2 GCC host compiler...'
    Invoke-Checked $MsysBash @('-lc','pacman -S --needed --noconfirm gcc')
}

if (-not (Test-Path $Ndk)) {
    Write-Host '[2/6] Downloading Android NDK r30 (first run only)...'
    if (-not (Test-Path $NdkZip)) {
        $Seed = Join-Path $Repo '.build\android-ndk-r30-windows.zip'
        if (Test-Path $Seed) { Copy-Item -LiteralPath $Seed -Destination $NdkZip }
        else { Invoke-WebRequest -UseBasicParsing 'https://dl.google.com/android/repository/android-ndk-r30-windows.zip' -OutFile $NdkZip }
    }
    $NdkSha1 = (Get-FileHash -Algorithm SHA1 -LiteralPath $NdkZip).Hash.ToLowerInvariant()
    if ($NdkSha1 -ne $ExpectedNdkSha1) { throw "NDK SHA1 mismatch: $NdkSha1" }
    Expand-Archive -LiteralPath $NdkZip -DestinationPath $Tool -Force
}
$Clang = Join-Path $Ndk 'toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe'
if (-not (Test-Path $Clang)) { throw "NDK compiler not found: $Clang" }
$NdkProperties = Get-Content -Raw -LiteralPath (Join-Path $Ndk 'source.properties')
if ($NdkProperties -notmatch 'Pkg.Revision\s*=\s*30\.0\.16248370') {
    throw 'The selected NDK is not the pinned r30 release (30.0.16248370).'
}

# The Samba master snapshot and the expected Android patch outputs are pinned.
$Version = '4.26.0pre1'
$SourceCommit = '90457660b180e435e95dd0a1f46c6aa63b50af50'
$TarGz = Join-Path $Repo 'samba-90457660.tar.gz'
$ExpectedSourceHash = '9524a9bb32c6cdc501cd12d1e12941ae27bdf022c0ca2f3cf73a675f2303ed14'
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $TarGz).Hash.ToLowerInvariant() -ne $ExpectedSourceHash) {
    throw 'Pinned Samba source archive checksum mismatch'
}
$Source = Join-Path $SourceRoot "samba-$SourceCommit"
$GpgHome = Join-Path $Cache 'gnupg'
try {
    if (-not (Test-Path (Join-Path $Source '.extracted-ok'))) {
        $SourceRootPosix = (ConvertTo-MsysPath $SourceRoot)
        $TarGzPosix = (ConvertTo-MsysPath $TarGz)
        $Extractor = (ConvertTo-MsysPath (Join-Path $Repo 'tools/samba_android/extract-source.py'))
        if (Test-Path -LiteralPath $Source) { Remove-SambaBuildDirectory $Source }
        Invoke-Checked $MsysBash @('-lc',"python3 '$Extractor' '$TarGzPosix' '$SourceRootPosix'")
    }

# Build the crypto stack locally as static Android libraries. Source archives
# and detached signatures are pinned to upstream release versions and checked
# against explicitly trusted upstream primary fingerprints.
$DependencyKeyHome = Join-Path $Cache 'dependency-gnupg'
New-Item -ItemType Directory -Force -Path $DependencyKeyHome | Out-Null
$DependencyKeyHomePosix = (ConvertTo-MsysPath $DependencyKeyHome)
$DependencyKeyFile = Join-Path $Repo 'tools\samba_android\upstream-crypto-keys.asc'
$DependencyKeyFilePosix = (ConvertTo-MsysPath $DependencyKeyFile)
$DependencyFingerprints = @('343C2FF0FBEE5EC2EDBEF399F3599FF828C67298','5D46CB0F763405A7053556F47A75A648B3F9220C','E987AB7F7E89667776D05B3BB0E9DD20B29F1432')
$ImportedFingerprints = @(Get-GpgFingerprints $DependencyKeyHomePosix)
if (-not ($DependencyFingerprints | Where-Object { $ImportedFingerprints -contains $_ })) {
    Invoke-Checked $Gpg @('--batch','--homedir',$DependencyKeyHomePosix,'--import',$DependencyKeyFilePosix)
}
$ImportedFingerprints = @(Get-GpgFingerprints $DependencyKeyHomePosix)
foreach ($ExpectedFingerprint in $DependencyFingerprints) {
    if ($ImportedFingerprints -notcontains $ExpectedFingerprint) { throw "Bundled upstream key fingerprint missing: $ExpectedFingerprint" }
}
$Dependencies = @(
    @{ Name='gmp-6.3.0'; Archive='gmp-6.3.0.tar.xz'; Url='https://gmplib.org/download/gmp/gmp-6.3.0.tar.xz'; SigUrl='https://gmplib.org/download/gmp/gmp-6.3.0.tar.xz.sig'; Fingerprints=@('343C2FF0FBEE5EC2EDBEF399F3599FF828C67298'); Key='343C2FF0FBEE5EC2EDBEF399F3599FF828C67298' },
    @{ Name='nettle-4.0'; Archive='nettle-4.0.tar.gz'; Url='https://ftp.gnu.org/gnu/nettle/nettle-4.0.tar.gz'; SigUrl='https://ftp.gnu.org/gnu/nettle/nettle-4.0.tar.gz.sig'; Fingerprints=@('343C2FF0FBEE5EC2EDBEF399F3599FF828C67298'); Key='343C2FF0FBEE5EC2EDBEF399F3599FF828C67298' },
    @{ Name='gnutls-3.8.14'; Archive='gnutls-3.8.14.tar.xz'; Url='https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz'; SigUrl='https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz.sig'; Fingerprints=@('5D46CB0F763405A7053556F47A75A648B3F9220C','E987AB7F7E89667776D05B3BB0E9DD20B29F1432'); Key='5D46CB0F763405A7053556F47A75A648B3F9220C' }
)
foreach ($Dependency in $Dependencies) {
    $ArchivePath = Join-Path $DepsRoot $Dependency.Archive
    $SignaturePath = "$ArchivePath.sig"
    if (-not (Test-Path $ArchivePath)) { Invoke-WebRequest -UseBasicParsing $Dependency.Url -OutFile $ArchivePath }
    if (-not (Test-Path $SignaturePath)) { Invoke-WebRequest -UseBasicParsing $Dependency.SigUrl -OutFile $SignaturePath }
    $ArchivePosix = (ConvertTo-MsysPath $ArchivePath)
    $SignaturePosix = (ConvertTo-MsysPath $SignaturePath)
    # GPG writes successful verification diagnostics to stderr. Windows
    # PowerShell 5.1 wraps redirected stderr in NativeCommandError records.
    # Capture those locally, then enforce the exit code AND signing fingerprint.
    $SavedErrorPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $VerifyStatus = @(& $Gpg --batch --homedir $DependencyKeyHomePosix --status-fd 1 --verify $SignaturePosix $ArchivePosix 2>&1 | ForEach-Object { $_.ToString() })
        $VerifyExitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $SavedErrorPreference
    }
    $AllowedSignature = $false
    foreach ($StatusLine in $VerifyStatus) {
        if ($StatusLine -match '^\[GNUPG:\] VALIDSIG\s+') {
            $StatusFields = ($StatusLine -replace '^\[GNUPG:\] VALIDSIG\s+','') -split '\s+'
            if ($Dependency.Fingerprints -contains $StatusFields[0] -or $Dependency.Fingerprints -contains $StatusFields[-1]) { $AllowedSignature = $true }
        }
    }
    if ($VerifyExitCode -ne 0 -or -not $AllowedSignature) { throw "Upstream signature verification failed or used an unexpected key for $($Dependency.Archive): $($VerifyStatus -join ' ')" }
    $DependencySource = Join-Path $DepsSource $Dependency.Name
    if (-not (Test-Path (Join-Path $DependencySource '.extracted-ok'))) {
        if (Test-Path $DependencySource) { Remove-SambaBuildDirectory $DependencySource }
        $DepsSourcePosix = (ConvertTo-MsysPath $DepsSource)
        $Extractor = (ConvertTo-MsysPath (Join-Path $Repo 'tools\samba_android\extract-source.py'))
        Invoke-Checked $MsysBash @('-lc',"python3 '$Extractor' '$ArchivePosix' '$DepsSourcePosix'")
    }
}

# Samba's Waf configuration needs Parse::Yapp::Driver from this pure-Perl
# CPAN distribution. Keep it private to the build cache and pin the archive.
if (-not (Test-Path $PerlDependencyArchive)) {
    Invoke-WebRequest -UseBasicParsing 'https://cpan.metacpan.org/authors/id/W/WB/WBRASWELL/Parse-Yapp-1.21.tar.gz' -OutFile $PerlDependencyArchive
}
$PerlDependencySha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $PerlDependencyArchive).Hash.ToUpperInvariant()
if ($PerlDependencySha256 -ne '3810E998308FBA2E0F4F26043035032B027CE51CE5C8A52A8B8E340CA65F13E5') {
    throw "Parse-Yapp source SHA256 mismatch: $PerlDependencySha256"
}
if (-not (Test-Path (Join-Path $PerlYappLib 'Parse\Yapp\Driver.pm'))) {
    if (Test-Path $PerlDependencyRoot) { Remove-SambaBuildDirectory $PerlDependencyRoot }
    New-Item -ItemType Directory -Force -Path $PerlDependencyRoot | Out-Null
    $PerlArchivePosix = (ConvertTo-MsysPath $PerlDependencyArchive)
    $PerlRootPosix = (ConvertTo-MsysPath $PerlDependencyRoot)
    $Extractor = (ConvertTo-MsysPath (Join-Path $Repo 'tools\samba_android\extract-source.py'))
    Invoke-Checked $MsysBash @('-lc',"python3 '$Extractor' '$PerlArchivePosix' '$PerlRootPosix'")
}

Write-Host '[5/6] Checking Android target device...'
$DeviceLines = & $Adb devices
if (-not $DeviceSerial) {
    $Online = @($DeviceLines | Select-String '\tdevice$')
    if ($Online.Count -ne 1) { throw 'Connect exactly one adb device or pass -DeviceSerial.' }
    $DeviceSerial = ($Online[0].Line -split '\s+')[0]
}
Invoke-Checked $Adb @('-s',$DeviceSerial,'shell','getprop','ro.product.cpu.abi')

Write-Host "[6/6] Configuring and building Samba $Version for Android arm64 (profile: $BuildProfile)..."
$RepoPosix = (ConvertTo-MsysPath $Repo)
$CachePosix = (ConvertTo-MsysPath $Cache)
$ShellScript = Join-Path $Repo 'tools\samba_android\build-samba.sh'
$Runner = Join-Path $Repo 'tools\samba_android\adb-runner.sh'
$AnswerFile = Join-Path $Cache "cross-answers-$Version-r30-api28.txt"
# Bionic/Linux provides POSIX fcntl record locks. Samba's configure source
# probe hits a Waf gccdeps path-index issue on Windows when including ../tests.
$FcntlLockAnswer = 'Checking whether fcntl locking is available: OK'
$CurrentAnswers = @(Get-Content -LiteralPath $AnswerFile -ErrorAction SilentlyContinue)
if ($CurrentAnswers -notcontains $FcntlLockAnswer) {
    Add-Content -LiteralPath $AnswerFile -Value $FcntlLockAnswer -Encoding Ascii
}
$CryptoScript = Join-Path $Repo 'tools\samba_android\build-crypto.sh'
$BashEnv = @{
    SAMBA_BUILD_ROOT = (ConvertTo-MsysPath $Source)
    SAMBA_CACHE = $CachePosix
    SAMBA_DEPS_SOURCE = (ConvertTo-MsysPath $DepsSource)
    SAMBA_PREFIX = (ConvertTo-MsysPath $Prefix)
    SAMBA_REPO = $RepoPosix
    SAMBA_NDK = (ConvertTo-MsysPath $Ndk)
    SAMBA_STATIC_CRT = (ConvertTo-MsysPath (Join-Path $Cache 'crt-r30-api28-ident-v1'))
    SAMBA_HOST_TOOL = (ConvertTo-MsysPath (Join-Path $Tool 'ucrt64'))
    SAMBA_ADB = (ConvertTo-MsysPath $Adb)
    SAMBA_DEVICE = $DeviceSerial
    SAMBA_ANSWERS = (ConvertTo-MsysPath $AnswerFile)
    SAMBA_OUT = (ConvertTo-MsysPath $OutDir)
    SAMBA_VERSION = $Version
    SAMBA_BUILD_PROFILE = $BuildProfile
    SAMBA_BUILD_SCOPE = $BuildScope
    SAMBA_JOBS = "$Jobs"
    SAMBA_PERL5LIB = (ConvertTo-MsysPath $PerlYappLib)
    SAMBA_YAPP_BIN = (ConvertTo-MsysPath (Join-Path $PerlDependencyRoot 'Parse-Yapp-1.21'))
}
$EnvPrefix = ($BashEnv.GetEnumerator() | ForEach-Object { "export $($_.Key)='$($_.Value.Replace("'", "'\''"))'" }) -join '; '
$CryptoPosix = (ConvertTo-MsysPath $CryptoScript)
$ShellScriptPosix = (ConvertTo-MsysPath $ShellScript)
$CrtScriptPosix = (ConvertTo-MsysPath (Join-Path $Repo 'tools\samba_android\prepare-static-crt.py'))
$Command = "set -e; $EnvPrefix; python3 '$CrtScriptPosix'; bash '$CryptoPosix'; bash '$ShellScriptPosix'"
Invoke-Checked $MsysBash @('-lc',$Command)
$BuildMetadata = @{ ndk = 'r30'; ndk_revision = '30.0.16248370'; android_api = 28; target = 'aarch64-linux-android28'; samba_version = $Version; build_profile = $BuildProfile; build_scope = $BuildScope }
$BuildMetadata.crypto_versions = @{ gmp = '6.3.0'; nettle = '4.0'; gnutls = '3.8.14' }
$BuildMetadata.android_ident = 'target-api28-ndkr30; private CRT note override; stateless arc4random compatibility'
$BuildMetadata.android_patchset = 'android-4.26.0pre1-publisher-pipe-runtime-v2'
$BuildMetadata.source_commit = $SourceCommit
$BuildMetadata.source_archive_sha256 = $ExpectedSourceHash
$BuildMetadata.android_patch_recipe_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Repo 'tools\samba_android\patch-samba.py')).Hash.ToLowerInvariant()
$BuildMetadata.publisher_patch_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Repo 'tools\samba_android\patch-publisher.py')).Hash.ToLowerInvariant()
$BuildMetadata.patch_manifest_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Repo 'tools\samba_android\patch-manifest.json')).Hash.ToLowerInvariant()
$BuildMetadata.pipe_upload_patch_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Repo 'tools\samba_android\patch-pipe-upload.py')).Hash.ToLowerInvariant()
if ($BuildProfile -eq 'size') {
    $BuildMetadata.samba_cflags = '-Os -fPIE -ffunction-sections -fdata-sections -flto=thin'
    $BuildMetadata.crypto_cflags = '-O2 -fPIC'
}
$BuildMetadata.arc4random_compat = 'stateless-getrandom-v1; private libc; installed NDK unchanged'

[System.IO.File]::WriteAllText((Join-Path $OutDir 'build-metadata.json'), ($BuildMetadata | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
$BuiltHash = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $OutDir 'smbclient')).Hash.ToLowerInvariant()
$BinaryNames = @('smbclient','smbd','samba-dcerpcd','rpcd_classic','rpcd_lsad','rpcd_winreg')
if ($BuildScope -eq 'client') { $BinaryNames = @('smbclient') }
$HashLines = foreach ($BinaryName in $BinaryNames) {
    $Hash = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $OutDir $BinaryName)).Hash.ToLowerInvariant()
    "$Hash  $BinaryName"
}
[System.IO.File]::WriteAllText((Join-Path $OutDir 'SHA256SUMS.txt'), ($HashLines -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
$TestReport = Join-Path $OutDir 'functional-test-report.json'
if (Test-Path -LiteralPath $TestReport) {
    $PreviousTest = Get-Content -Raw -LiteralPath $TestReport | ConvertFrom-Json
    if ($PreviousTest.binary_sha256 -ne $BuiltHash) { Remove-Item -LiteralPath $TestReport }
}
$ServerReport = Join-Path $OutDir 'server-functional-test-report.json'
if ($BuildScope -eq 'all' -and (Test-Path -LiteralPath $ServerReport)) {
    $PreviousServerTest = Get-Content -Raw -LiteralPath $ServerReport | ConvertFrom-Json
    foreach ($Name in @('smbd','samba-dcerpcd','rpcd_classic','rpcd_lsad','rpcd_winreg')) {
        $CurrentHash = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $OutDir $Name)).Hash.ToLowerInvariant()
        if ($PreviousServerTest.binary_sha256.$Name -ne $CurrentHash) {
            Remove-Item -LiteralPath $ServerReport
            break
        }
    }
}
Write-Host "Build complete: $OutDir (profile: $BuildProfile; binaries: $($BinaryNames -join ', '))"
} finally {
    # These two key stores belong to this build. GPG agents inherit redirected
    # handles on Windows; stop them so parent shells and log files can close.
    $GpgConf = Join-Path (Split-Path -Parent $Gpg) 'gpgconf.exe'
    if (Test-Path -LiteralPath $GpgConf) {
        $cleanupPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            foreach ($keyHome in @($GpgHome, (Join-Path $Cache 'dependency-gnupg'))) {
                if (Test-Path -LiteralPath $keyHome) {
                    & $GpgConf --homedir (ConvertTo-MsysPath $keyHome) --kill gpg-agent 2>$null
                }
            }
        } finally { $ErrorActionPreference = $cleanupPreference }
    }
}
