# Samba 4.26.0pre1-GIT-90457660b180
Windows PowerShell, MSYS2, GPG, adb and NDK 30.0.16248370 are required. Use a fresh cache and an isolated test device.

    ./build.ps1 -BuildScope all -BuildProfile size -DeviceSerial SERIAL -CacheRoot C:/smb-rc21-cache

Copy smbd, samba-dcerpcd, rpcd_classic, rpcd_lsad and rpcd_winreg from dist/android-arm64-size to ../bin. From the module root run python scripts/package_module.py.
