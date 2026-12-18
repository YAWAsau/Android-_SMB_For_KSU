# shellcheck disable=SC2034
SKIPUNZIP=1

MODID=smbdwebui
LIVE_MODPATH="/data/adb/modules/$MODID"
DATA_DIR="/data/adb/smbdwebui"
CFG="$DATA_DIR/config.conf"
INSTALL_LOG="$DATA_DIR/runtime/log/module.log"
mkdir -p "$DATA_DIR/runtime/log" 2>/dev/null
log_install() {
  printf '%s pid=%s component=install level=%s stage=%s %s\n'     "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$$" "$1" "$2" "$3"     >> "$INSTALL_LOG" 2>/dev/null
}
log_install INFO INSTALL_START "開始安裝/熱更新"
ui_print "- Installing Android SMB Server WebUI"
ui_print "- ARCH=$ARCH API=$API"
if [ "$ARCH" != "arm64" ]; then
  abort "! This build currently includes arm64-v8a smbd only"
fi

log_install INFO EXTRACT "開始解壓模組檔案"
ui_print "- Extracting module files"
unzip -o "$ZIPFILE" 'module.prop' -d "$MODPATH" >&2 || abort '! Cannot extract module metadata'
unzip -o "$ZIPFILE" 'service.sh' 'hotinstall.sh' 'network_watch.sh' 'notify.sh' 'diagnose.sh' 'action.sh' 'uninstall.sh' 'control.sh' 'README.md' 'sha256sum.txt' -d "$MODPATH" >&2 || abort '! Cannot extract module scripts'
mkdir -p "$MODPATH/bin" "$MODPATH/webroot"
unzip -o "$ZIPFILE" 'bin/*' 'webroot/*' -d "$MODPATH" >&2 || abort '! Cannot extract runtime files'
touch "$MODPATH/skip_mount"

chmod 755 "$MODPATH/bin/smbctl"
if SELF_CHECK_OUTPUT="$("$MODPATH/bin/smbctl" selfcheck 2>&1)"; then
  log_install INFO SELF_CHECK "$SELF_CHECK_OUTPUT"
else
  SELF_CHECK_RC=$?
  log_install ERROR SELF_CHECK "exit=$SELF_CHECK_RC $SELF_CHECK_OUTPUT"
  ui_print "! SMB backend self-check failed (exit=$SELF_CHECK_RC)"
  while IFS= read -r SELF_CHECK_LINE; do
    ui_print "! $SELF_CHECK_LINE"
  done <<EOF
$SELF_CHECK_OUTPUT
EOF
  abort "! See the specific self-check error above"
fi

# First installation only; upgrades preserve the existing configuration verbatim.
if [ ! -f "$CFG" ]; then
  cat > "$CFG" <<'EOF'
AUTO_START=0
ENABLED=0
SHARE_PATH=/sdcard/SpeedBackup
SHARE_NAME=SpeedBackup
READ_ONLY=0
MIN_PROTOCOL=SMB2_02
MAX_PROTOCOL=SMB3
BIND_INTERFACES=1
INTERFACES_AUTO=1
EXTRA_INTERFACES=
PORT=445
NETBIOS_NAME=ANDROIDSMB
WORKGROUP=WORKGROUP
AUTH_MODE=guest
SMB_USERNAME=speedbackup
EOF
  chmod 600 "$CFG" || abort '! Cannot protect config'
fi
set_perm_recursive "$MODPATH" 0 0 0755 0644
for _f in "$MODPATH"/*.sh "$MODPATH"/bin/*; do
  [ -f "$_f" ] && chmod 0755 "$_f"
done
[ ! -f "$MODPATH/bin/smbnotify.dex" ] || chmod 0644 "$MODPATH/bin/smbnotify.dex"

if [ "$KSU_HAS_HOT_INSTALL" = true ]; then
  # Stop using the old paths before KSU renames the live directory.
  # The staged native command leaves configuration bytes untouched.
  if [ -x "$LIVE_MODPATH/bin/smbctl" ]; then
    if ! "$MODPATH/bin/smbctl" hot-quiesce; then
      /system/bin/setsid "$LIVE_MODPATH/bin/smbctl" watch </dev/null >>"$INSTALL_LOG" 2>&1 &
      abort '! Cannot quiesce old SMB service'
    fi
  fi
  export MODULE_HOT_INSTALL_REQUEST=true
  export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
  ui_print '- Native KSU hot install: activate and verify from the final directory'
else
  ui_print '- Installer has no native hot install support; reboot to apply'
fi
