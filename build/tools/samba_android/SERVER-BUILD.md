# Android Samba unified build kit (Windows local build)

This is the single build kit for both smbclient and the Samba server/RPC tools.
This combined source kit contains one shared source/patch/build system and
upstream source archives. Prebuilt ELF files and historical test reports are
not included. Replace newly built binaries in your own module manually.
The old client packaging entry point forwards to this unified packager.

```powershell
./build.ps1                     # all six ELF files
./build.ps1 -BuildScope client  # only smbclient, using the same build settings
```

The reviewed composition pins Samba 4.25.1, Nettle 4.0, GMP 6.3.0,
GnuTLS 3.8.14 and Parse::Yapp 1.21. Complete upstream archives and signatures
remain bundled, including the previous versions. Source drift is rejected by
apply-patches.py before editing. Upgrading requires reviewing the hash manifest.
The November 8 integration is source-only; no new runtime verification is claimed.

Run `./build.ps1` in Windows PowerShell 5.1 or PowerShell 7. Keep the extracted
directory structure intact. An authorized ARM64 Android device must be connected
through ADB for configure probes. Compilation and linking happen on the PC only;
no Termux is used. With several devices, pass `-DeviceSerial SERIAL`.

The script selects pinned Samba 4.25.1, verifies its
signature, builds static ARM64 executables with `-Os` / ThinLTO and publishes `dist/android-arm64-size/`:

- `smbd`: SMB server, the executable required by the module.
- `samba-dcerpcd`, `rpcd_classic`, `rpcd_lsad`, `rpcd_winreg`: RPC services.
- `smbclient`: client, never a replacement for `smbd`.

The build only produces ELF binaries and build metadata. This kit contains no flashable module, module template, or module packaging scripts.

The server RPC helper directory is compiled as `/data/adb/modules/smbdwebui/bin` and its default log directory is `/data/adb/smbdwebui/runtime/log`. Your module must provide these paths or appropriate supported overrides. Replacing binaries alone does not update module shell scripts.

The first run prepares MSYS2/NDK and source dependencies. Build cache lives at
`%USERPROFILE%/SambaElf4251PublisherBuild`; the `work-r30-api28-ident-v1`, `deps/src-r30-api28`
and `android-prefix-r30-api28` subdirectories isolate all target objects and
static dependencies from earlier toolchains. No S: drive mapping is needed. Chinese paths
are supported. `-Clean` rebuilds the selected source tree. An upstream release
that changes patch anchors stops with an explicit error instead of silently
omitting the Android fixes.

Source modifications are reproducible in `patch-samba.py`: Android credential
syscalls, tagged-pointer bounds arithmetic, nullable Android passwd fields,
static loader fallbacks, RPC dependency normalization and local host generators.
The recipe runs before Waf on every invocation, including cached builds.
The Android runtime-path additions use `/data/local/tmp` by default for Samba's
temporary directory (also used by IPC$), file credential caches and diagnostic
packet dumps. Heimdal keeps `secure_getenv` and uses TEMP, then TMPDIR, then the
Android default. Explicit overrides and non-Android behavior are preserved.
These additions require exact, unique source anchors or an already-applied
block; otherwise the recipe exits with an error before compilation. See
`../../ANDROID-PATCHES.md` for the porting decisions.
Unused linker sections are removed with safe identical-code folding. ELF output
is rejected if it contains PT_INTERP or DT_NEEDED. Dependencies and their pinned
signature fingerprints are in `build.ps1`.

The default is `-BuildProfile size -BuildScope all`, optimizing all six Samba
executables. For the client only, run `./build.ps1 -BuildScope client` (the size
legacy client ZIP may use an older default; the unified script defaults to all).
It builds Samba with `-Os -ffunction-sections -fdata-sections -flto=thin` in the
separate `work-r30-api28-size-ident-v1` cache and writes `dist/android-arm64-size`.
Crypto archives retain their original `-O2` flags; the Samba source is rebuilt
with ThinLTO. No protocol or authentication feature is explicitly disabled by
this profile. Both scopes only produce binaries; neither packages or flashes a module.
Use `-BuildProfile standard` for the previous `-O2` configuration and
`dist/android-arm64` output. The original module's non-Samba helper binaries
(`netwatch`, `propwait`, `ntlmhash`) are preserved; they are not Samba build targets.

This build script targets ARM64 Android using API 28 and NDK r30 (30.0.16248370).
The 2026-09-26 integrated kit built all six outputs locally with Windows PowerShell 5.1.
Static ELF checks, the original ADB configure probes and smbclient --version on
the ARM64 spare phone passed. A complete SMB server functional run was not
performed for these r30 outputs. See the outer verification directory for exact
hashes and scope. LAN guards and service lifecycle are managed by your separately maintained module.
The 2026-10-05 runtime-path additions have not yet been rebuilt or device-tested;
the verification directory records the earlier baseline only.
`build-metadata.json` records the compiler target, pinned NDK revision,
`android_patchset` and the SHA256 of `patch-samba.py` used for the build.
The TDB library falls back to file locks because Bionic lacks robust mutexes;
its fallback diagnostic can appear in the log.

Build success does not establish functional acceptance of future releases.
The preserved optional client test script requires a local Impacket dependency
directory. It must be run separately on a selected spare phone with unique test
files; it was not part of the integrated build verification. Historical server
test reports and their external fixtures are not bundled here.

Samba source: https://download.samba.org/pub/samba/stable/
Samba is GPLv3-or-later; the complete upstream source archive plus these patch
scripts are needed to reproduce these modified binaries. Dependency licenses
must also accompany redistribution.

The installed NDK is reused from `%USERPROFILE%/SambaElf4251PublisherBuild/toolchain/android-ndk-r30`. Its exact revision is checked. If absent, the official Windows archive is downloaded and its pinned SHA1 is verified.

## Static ELF identification with r30

NDK r30 ships a common static CRT identifying Android 37 without an NDK version. The build creates a private copy and replaces only its .note.android.ident section with the official API 28 / r30 / 16248370 note from the dynamic CRT. Static links select this copy using Clang -B; no dynamic CRT code is linked and the installed NDK stays unchanged. This is an identification override, not a runtime compatibility fix. The r30 static libc remains in use. Android 9 compatibility is unverified. Build metadata records the override. The new ident-v1 Samba work directory forces existing builds to relink; crypto archives are reusable.
