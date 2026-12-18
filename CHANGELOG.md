# v0.3.18

- 更新 Samba 與四個 RPC 輔助程式，採用 Samba 4.26.0pre1 開發分支的固定提交 `90457660b180`，保留 Android 相容性修正與串流效能優化。
- 修正匿名列舉共享時 IPC$ 無法進入私有目錄的問題。改用獨立空目錄，保留共享認證、唯讀限制與私有暫存目錄權限。
- 合併重複的 IPC$ 斷線錯誤，保留原因、狀態碼與次數。減少服務及 RPC 啟動訊息，原始日誌仍可供診斷。
- 支援 KernelSU 原生熱安裝，升級保留設定。不支援熱安裝的環境仍需重新啟動才能套用。服務交接期間現有連線會短暫中斷。
- 改善網路切換、掛載變動與共享目錄重新就緒後的自動恢復，降低閒置時的喚醒次數。
- 更新 WebUI、通知與設定管理，改善舊版 Android 核心的隨機數相容性及啟動穩定性。

請刷入 `smbdwebui-v0.3.18.zip`。完整原始碼與建置依賴收錄於 `smbdwebui-v0.3.18-full-source.zip`。

# v0.3.18-rc20 — 2026-12-18

- Samba 更新至 4.26.0pre1，固定上游提交 [90457660b180](https://github.com/samba-team/samba/commit/90457660b180e435e95dd0a1f46c6aa63b50af50)，重建 smbd 與四個 RPC 輔助程式。
- 沿用 RC19 的 Android 相容修正、串流與效能補丁。更新 RPC 來源檔校驗值，保留原有日誌處理。
- 保留通知、設定、WebUI、熱安裝及網路與掛載事件恢復機制。

# v0.3.18-rc19 — 2026-12-15

- 候選版使用 Samba 4.26.0pre1，固定提交 5de3e41585e6，版本代碼為 78。

# v0.3.18-rc18 — 2026-11-08

- Rebuild Samba 4.25.1 server/RPC with Nettle 4.0, retaining all existing Android patches.
- Add Android runtime temporary paths, source-pin checks and static ELF/RNG release guards.
- Update Rust dependencies; adapt MD4 formatting with unchanged NT hash vectors. Retain dynamic PIE smbctl.
- Preserve hot installation, WebUI/themes and event-driven network/mount recovery.
- See docs/UPDATE_20261108.md for spare-device results, review and scope limits.

# v0.3.18-rc17 — 2026-10-25

- Restore the original dynamic PIE smbctl, rebuilt byte-identically; verify randomized runtime bases on the spare phone.
- Retain static smbd/RPC r30 RNG compatibility and all existing Android patches and features. Controller and server/RPC regressions passed; see docs/DYNAMIC_PIE_20261025.txt.

# v0.3.18-rc16 — 2026-10-25

- Build smbctl with a private static r30 libc and stateless getrandom RNG, removing the system dynamic-libc startup dependency. Preserve controller logic and existing Android patches.
- Pass on-device controller and full SMB/RPC regressions both normally and under MADV_WIPEONFORK failure injection. See docs/SMBCTL_R30_COMPAT_20261025.txt for corrected rc15 attribution and test limits.

# v0.3.18-rc15 — 2026-10-25

- Fix missing NDK r30 legacy-kernel arc4random compatibility in smbd and all four RPC executables. Preserve all existing Samba Android patches.
- Rebuilt in fresh Samba work tree; normal and MADV_WIPEONFORK-failure server/RPC tests pass. See docs/R30_COMPAT_20261025.txt for scope and controller limitation.

## v0.3.18-rc5 — 2026-10-25

- 補齊 samba-dcerpcd 與 rpcd_* 啟動版本／版權訊息抑制，保留警告、錯誤與 -V。

- 支援 KernelSU 原生熱安裝；停止舊監聽器、從正式目錄啟用並驗證新版。
- 保留使用者設定；成功後無待重啟標記，啟用失敗保留錯誤與重啟狀態。
- 未支援原生熱安裝的安裝器保留重啟套用流程。

# v0.3.18-rc3 — 2026-10-25

- Preserve relevant transient link/address loss across rtnetlink event coalescing; include interface index in event snapshots. Recheck owned listeners and retain healthy sessions.
- Watch mountinfo and share-root replacement events; invalidate old SMB sessions only for affected exported topology.
- Consume mount/directory readiness even with invalid configuration, avoiding a persistent readiness loop.
- Persist the applied topology so watcher restarts recover changes made while it was stopped.
- Retain Samba 4.25.1 binaries and existing Android patches. No polling or recursive filesystem scans added.
- Active connections are interrupted on affected topology replacement; clients must reconnect. External storage remains untested (not available).

# v0.3.18-rc2 — 2026-10-24

- Upgrade Samba server and four RPC workers to 4.25.1; retain the existing Android/Bionic, static-link, credential, tagged-pointer and robust-mutex fixes.
- Build with NDK r30, target API 28, and the existing size/ThinLTO profile.
- Add an explicit Samba version selector to reproduce this release.

# v0.3.17

SMB 管理後端遷移至單一 Rust ELF，保留 Samba 4.25.0 資料傳輸引擎與既有帳密。

- 狀態查詢、設定解析與原子保存、啟停鎖、程序身分與監聽 socket 驗證整合進 smbctl。
- rtnetlink、inotify、pidfd 與 CE 屬性事件驅動；健康待機無固定輪詢。屬性等待內建於 Rust，移除 netwatch、ntlmhash、propwait 舊 ELF。
- 修正開機解密等待、分享路徑初始化、日誌按開機輪替，以及 MT_COMPAT_MODE 舊設定升級相容。安裝失敗顯示實際錯誤。
- 修正 Android robust mutex 不可用時的 Samba 日誌，更新通知元件與圖示，保留真正的錯誤輸出。
- NDK r30/API 28，ARM64；Rust ELF LOAD/RELRO 16 KiB 對齊。

驗證：16 個 Android 單元測試、Guest 上下載、帳密及錯誤密碼、程序崩潰恢復、設定事件、停止持續性通過；健康待機 CPU 增量為零的取樣通過。以回報者設定重現舊版失敗，修正版自檢與設定保存通過。

相容範圍：仍使用 NTLMv2；Rust 遷移不等於淘汰 NTLM。需要核心提供可用 pidfd（含權限）、rtnetlink、inotify，API 28 不代表所有舊核心皆相容。其他 ROM、群友裝置完整升級仍需實測。

附件含可刷 ZIP、源碼與建置資料包及 SHA256。Source 包含專案與 vendor 依賴；第三方來源／下載需求以 README 建置說明為準。
