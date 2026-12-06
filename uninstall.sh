#!/usr/bin/env bash
# Remove fortigate-threatfeeds.
#   sudo ./uninstall.sh          # keep config (key, password) and the generated lists
#   sudo ./uninstall.sh --purge  # remove those and the fgtfeeds user too
set -euo pipefail
PURGE=0
[[ "${1:-}" == "--purge" ]] && PURGE=1
[[ $EUID -eq 0 ]] || { echo "run as root: sudo $0 $*" >&2; exit 1; }

systemctl disable --now fortigate-threatfeeds-generate.timer fortigate-threatfeeds-serve.service 2>/dev/null || true
systemctl stop fortigate-threatfeeds-generate.service 2>/dev/null || true
rm -f /etc/systemd/system/fortigate-threatfeeds-generate.service \
      /etc/systemd/system/fortigate-threatfeeds-generate.timer \
      /etc/systemd/system/fortigate-threatfeeds-serve.service
systemctl daemon-reload
rm -f /usr/local/bin/fortigate-threatfeeds
rm -rf /usr/local/lib/fortigate-threatfeeds

if [[ $PURGE -eq 1 ]]; then
    OUT="$(python3 -I -c 'import json; print(json.load(open("/etc/fortigate-threatfeeds/config.json")).get("output_dir",""))' 2>/dev/null || true)"
    rm -rf /etc/fortigate-threatfeeds /var/lib/fortigate-threatfeeds
    [[ -n "$OUT" && "$OUT" != /var/lib/fortigate-threatfeeds/* && -d "$OUT" ]] && rm -f "$OUT"/blocklist*.txt "$OUT"/status.json && rm -rf "$OUT/feeds"
    id fgtfeeds >/dev/null 2>&1 && userdel fgtfeeds
    echo "Removed everything."
else
    echo "Removed. Kept /etc/fortigate-threatfeeds and /var/lib/fortigate-threatfeeds (use --purge to remove)."
fi
