param([Parameter(Mandatory=$true)][string]$Ndk, [switch]$BuildTests)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Toolchain = Join-Path $Ndk 'toolchains/llvm/prebuilt/windows-x86_64/bin'
if (-not (Test-Path (Join-Path $Toolchain 'clang.exe'))) { throw 'NDK LLVM toolchain not found' }
$Props = Get-Content (Join-Path $Ndk 'source.properties') -Raw
if ($Props -notmatch 'Pkg.Revision\s*=\s*30\.0\.16248370') { throw 'Use pinned NDK r30 30.0.16248370' }
$Names = @('CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER','CARGO_ENCODED_RUSTFLAGS','RUSTFLAGS','CARGO_TARGET_DIR')
$Saved = @{}
foreach ($Name in $Names) { $Saved[$Name] = [Environment]::GetEnvironmentVariable($Name,'Process') }
try {
    $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = Join-Path $Toolchain 'clang.exe'
    $env:RUSTFLAGS = $null
    $Flags = @("--remap-path-prefix=$PSScriptRoot=/smb/native",'-C','target-feature=-crt-static','-C','relocation-model=pic',
        '-C','link-arg=--target=aarch64-linux-android28','-C','link-arg=-pie',
        '-C','link-arg=-Wl,-z,max-page-size=16384','-C','link-arg=-Wl,-z,common-page-size=16384')
    $env:CARGO_ENCODED_RUSTFLAGS = $Flags -join [char]31
    $env:CARGO_TARGET_DIR = Join-Path $PSScriptRoot 'smbctl/target-dynamic-pie'
    Push-Location (Join-Path $PSScriptRoot 'smbctl')
    try {
        if ($BuildTests) { cargo test --offline --locked --release --target aarch64-linux-android --no-run }
        else { cargo build --offline --locked --release --target aarch64-linux-android }
        if ($LASTEXITCODE -ne 0) { throw 'Rust build failed' }
    } finally { Pop-Location }
    if (-not $BuildTests) {
        $Binary = Join-Path $env:CARGO_TARGET_DIR 'aarch64-linux-android/release/smbctl'
        $Elf = & (Join-Path $Toolchain 'llvm-readelf.exe') -h -l -d $Binary
        if ($LASTEXITCODE -ne 0 -or -not ($Elf -match 'INTERP') -or -not ($Elf -match 'NEEDED') -or -not ($Elf -match 'AArch64') -or -not ($Elf -match 'NOW PIE')) { throw 'Expected dynamic PIE ARM64 ELF' }
        $Metadata = @{
            ndk_revision='30.0.16248370'; android_api=28; static=$false; pie=$true; page_alignment=16384
            runtime='Android system libc.so / libdl.so via /system/bin/linker64'
            rustc=((& rustc --version) -join ' '); flags=$Flags
            binary_sha256=(Get-FileHash -Algorithm SHA256 $Binary).Hash.ToLowerInvariant()
        }
        New-Item -ItemType Directory -Force (Join-Path $PSScriptRoot 'out') | Out-Null
        $Metadata | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $PSScriptRoot 'out/smbctl-build.json')
        Copy-Item -LiteralPath $Binary -Destination (Join-Path $Root 'bin/smbctl')
    }
} finally {
    foreach ($Name in $Names) { [Environment]::SetEnvironmentVariable($Name,$Saved[$Name],'Process') }
}
# smbd/RPC, controller source, DEX and WebUI remain unchanged.
