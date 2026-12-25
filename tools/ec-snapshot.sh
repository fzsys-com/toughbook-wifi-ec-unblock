#!/bin/sh
# ec-snapshot.sh: read-only snapshot of EC RAM + rfkill state, for finding the
# Wi-Fi enable bit on other Toughbook models / BIOS versions.
#
#   1. Boot, and before touching the wireless switch:  sudo ./ec-snapshot.sh stuck
#   2. Flip the switch off and back on, wait for Wi-Fi:  sudo ./ec-snapshot.sh working
#   3. Reboot and repeat both steps once more, then diff the files.
# Bytes that differ the same way every time (stuck vs working) are your candidates.
# Battery/thermal bytes change all the time; ignore anything that also differs between
# two "working" snapshots.
#
# Only reads the EC once (256 bytes). Does not touch I/O ports directly.
OUT=${OUT:-./ec-snapshots}; mkdir -p "$OUT"
F="$OUT/$(date +%Y%m%d-%H%M%S)-${1:-snap}.txt"
modprobe ec_sys 2>/dev/null
[ -r /sys/kernel/debug/ec/ec0/io ] || { echo "no /sys/kernel/debug/ec/ec0/io (need root, debugfs and ec_sys)" >&2; exit 1; }
{
  echo "date $(date '+%F %T')  uptime $(cut -d' ' -f1 /proc/uptime)  kernel $(uname -r)"
  echo "RFKILL:"; for d in /sys/class/rfkill/rfkill*; do echo "  $(cat $d/type) $(cat $d/name) soft=$(cat $d/soft) hard=$(cat $d/hard)"; done
  echo "EC:"; xxd /sys/kernel/debug/ec/ec0/io
} > "$F"
echo "$F"
