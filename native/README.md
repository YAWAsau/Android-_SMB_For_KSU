# Rebuild smbctl (rc17: dynamic PIE)

Use Windows PowerShell, Rust 1.96.0 with aarch64-linux-android target, and NDK
r30 30.0.16248370. Rust dependencies are vendored and Cargo.lock is required.

```powershell
./native/build.ps1 -Ndk C:/path/to/android-ndk-r30
./native/build.ps1 -Ndk C:/path/to/android-ndk-r30 -BuildTests
```

The build uses Android API28, dynamic PIE and 16 KiB segment alignment. It
requires /system/bin/linker64, libc.so and libdl.so. Output is bin/smbctl;
provenance is native/out/smbctl-build.json. Test executables are built with
--no-run and must be run on an explicitly selected spare Android device.

rc17 restores the original dynamic controller: the rebuilt release bytes are
identical to the pre-rc16 dynamic binary. Controller Rust logic is unchanged.
The old native/prepare-runtime.py helper is retained for historical rc16
reproduction only; the active build no longer invokes it or its private libc.

The five Samba server/RPC executables remain fully static with the existing
getrandom compatibility patch. Their shared private-libc recipe remains under
build/tools/samba_android; see SERVER-BUILD.md there. Existing Android patches,
notification DEX and WebUI are preserved.

Acceptance: 20 on-device unit tests, controller normal regression, five starts
with distinct runtime load bases, normal full server/RPC regression, and
server/RPC-only MADV_WIPEONFORK failure injection. Do not apply the blanket
filter to this dynamic controller: it also affects the device system libc and
is not evidence of an embedded static-r30 bug. This is not a physical old-ROM
compatibility certification. See docs/DYNAMIC_PIE_20261025.txt and evidence/ in
the full source delivery. Notification build instructions: notify/README.md.
