#!/system/bin/sh
MODDIR=${0%/*}
[ "$MODDIR" = /data/adb/modules/smbdwebui ] || exit 2
RUNTIME=/data/adb/smbdwebui/runtime
# KSU may report a successful directory swap even if this callback fails.
# Keep its normal reboot indicator until runtime verification has succeeded.
touch "$MODDIR/update" || exit 1
mkdir -p "$RUNTIME/log" || exit 1
printf 'activating\n' > "$RUNTIME/hotinstall.state" || exit 1
hot_fail() {
  printf 'failed: %s\n' "$1" > "$RUNTIME/hotinstall.state"
  echo "! SMB hot activation failed: $1; reboot required"
  exit 1
}
"$MODDIR/bin/smbctl" hot-activate || hot_fail 'initial reconciliation'
rm -f "$MODDIR/logs"
ln -s "$RUNTIME/log" "$MODDIR/logs" || hot_fail 'log link'
/system/bin/setsid "$MODDIR/bin/smbctl" watch </dev/null >>"$RUNTIME/log/module.log" 2>&1 &
_i=0
while [ "$_i" -lt 100 ]; do
  _pid=$(cat "$RUNTIME/watch.pid" 2>/dev/null)
  case "$_pid" in ''|*[!0-9]*) ;; *)
    if [ "$(readlink "/proc/$_pid/exe")" = "$MODDIR/bin/smbctl" ] && kill -0 "$_pid" 2>/dev/null; then
      "$MODDIR/bin/smbctl" refresh_card || hot_fail 'status publication'
      printf 'ready\n' > "$RUNTIME/hotinstall.state" || hot_fail 'state publication'
      rm -f "$MODDIR/update" || hot_fail 'update marker'
      echo '- SMB hot activation verified; no reboot required'
      exit 0
    fi ;;
  esac
  sleep 0.05
  _i=$((_i+1))
done
hot_fail 'Rust watcher readiness timeout'
