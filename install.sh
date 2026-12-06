#!/usr/bin/env bash
# Install / upgrade fortigate-threatfeeds. Safe to re-run (that is how you upgrade).
#
#   sudo ./install.sh --key-file ~/abusech.key --allow 192.0.2.1 --auth --self-signed
#
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESTDIR="${DESTDIR:-}"           # for packaging/testing: install into a staging root
PREFIX="/usr/local"
LIB_DIR="$PREFIX/lib/fortigate-threatfeeds"
BIN="$PREFIX/bin/fortigate-threatfeeds"
CONF_DIR="/etc/fortigate-threatfeeds"
CONF="$CONF_DIR/config.json"
STATE_DIR="/var/lib/fortigate-threatfeeds"
UNIT_DIR="/etc/systemd/system"
SVC_USER="fgtfeeds"

KEY="${ABUSECH_AUTH_KEY:-}"
PORT="" BIND="" OUTPUT_DIR=""
ALLOW=() ENABLE_FEEDS=() DISABLE_FEEDS=()
AUTH=0 AUTH_USER="fortigate"
TLS_CERT="" TLS_KEY="" SELF_SIGNED=0
SERVE=1 RUN_GENERATE=1

usage() {
    cat <<'EOF'
Usage: sudo ./install.sh [options]

Feeds
  --key-file FILE      abuse.ch Auth-Key for ThreatFox (or env ABUSECH_AUTH_KEY, or --key KEY)
  --enable FEED        enable a feed (repeatable): blocklist-de, ipsum-3, ...
  --disable FEED       disable a feed (repeatable)

Web server (the FortiGate downloads the list from it)
  --port PORT          listen port (default 8080)
  --bind ADDR          listen address (default 0.0.0.0; use :: for IPv4+IPv6)
  --allow IP/CIDR      only these clients may download, e.g. your FortiGate (repeatable)
  --auth               require HTTP basic auth; a random password is generated and shown
  --self-signed        create a self-signed TLS certificate and serve over HTTPS
  --tls-cert FILE --tls-key FILE   use your own certificate (must be readable by user fgtfeeds)
  --no-serve           don't run the built-in server (serve output_dir with your own web server)
  --output-dir DIR     where the list files are written (default /var/lib/fortigate-threatfeeds/www)

Other
  --no-generate        don't build the list now (the timer will)
  -h, --help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --key) KEY="${2:?}"; shift 2 ;;
        --key-file) KEY="$(tr -d '[:space:]' < "${2:?}")"; shift 2 ;;
        --enable) ENABLE_FEEDS+=("${2:?}"); shift 2 ;;
        --disable) DISABLE_FEEDS+=("${2:?}"); shift 2 ;;
        --port) PORT="${2:?}"; shift 2 ;;
        --bind) BIND="${2:?}"; shift 2 ;;
        --allow) ALLOW+=("${2:?}"); shift 2 ;;
        --auth) AUTH=1; shift ;;
        --self-signed) SELF_SIGNED=1; shift ;;
        --tls-cert) TLS_CERT="${2:?}"; shift 2 ;;
        --tls-key) TLS_KEY="${2:?}"; shift 2 ;;
        --no-serve) SERVE=0; shift ;;
        --output-dir) OUTPUT_DIR="${2:?}"; shift 2 ;;
        --no-generate) RUN_GENERATE=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
staging() { [[ -n "$DESTDIR" ]]; }

staging || [[ $EUID -eq 0 ]] || die "run as root (sudo $0 ...)"
command -v python3 >/dev/null || die "python3 is required"
python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' || die "python3 >= 3.8 is required"
[[ -z "$TLS_CERT" || -n "$TLS_KEY" ]] || die "--tls-cert needs --tls-key"

# ---------------------------------------------------------------- user + files
if ! staging && ! id "$SVC_USER" >/dev/null 2>&1; then
    say "Creating system user $SVC_USER"
    NOLOGIN="$(command -v nologin || echo /usr/sbin/nologin)"
    useradd --system --home-dir "$STATE_DIR" --no-create-home --shell "$NOLOGIN" "$SVC_USER"
fi
chown_svc() { staging || chown "$@"; }

say "Installing $BIN"
install -d -m 755 "$DESTDIR$LIB_DIR" "$DESTDIR$PREFIX/bin"
install -m 755 "$SRC_DIR/fortigate-threatfeeds" "$DESTDIR$LIB_DIR/fortigate-threatfeeds"
ln -sfn "$LIB_DIR/fortigate-threatfeeds" "$DESTDIR$BIN"

install -d -m 750 "$DESTDIR$CONF_DIR"
chown_svc "root:$SVC_USER" "$DESTDIR$CONF_DIR"
install -d -m 755 "$DESTDIR$STATE_DIR"
chown_svc "$SVC_USER:$SVC_USER" "$DESTDIR$STATE_DIR"

# ---------------------------------------------------------------- TLS
if [[ $SELF_SIGNED -eq 1 && -z "$TLS_CERT" ]]; then
    TLS_CERT="$CONF_DIR/tls/cert.pem"; TLS_KEY="$CONF_DIR/tls/key.pem"
    if [[ ! -f "$DESTDIR$TLS_CERT" ]]; then
        command -v openssl >/dev/null || die "--self-signed needs openssl"
        say "Creating a self-signed TLS certificate (10 years)"
        install -d -m 750 "$DESTDIR$CONF_DIR/tls"
        CN="$(hostname -f 2>/dev/null || hostname)"
        SAN="DNS:$CN"
        for ip in $(hostname -I 2>/dev/null); do SAN="$SAN,IP:$ip"; done
        openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -subj "/CN=$CN" \
            -addext "subjectAltName=$SAN" \
            -keyout "$DESTDIR$TLS_KEY" -out "$DESTDIR$TLS_CERT" 2>/dev/null
        chmod 640 "$DESTDIR$TLS_KEY"; chmod 644 "$DESTDIR$TLS_CERT"
        chown_svc -R "root:$SVC_USER" "$DESTDIR$CONF_DIR/tls"
    fi
fi
if [[ -n "$TLS_KEY" ]] && ! staging; then
    runuser -u "$SVC_USER" -- test -r "$TLS_KEY" || die "$TLS_KEY is not readable by user $SVC_USER"
    runuser -u "$SVC_USER" -- test -r "$TLS_CERT" || die "$TLS_CERT is not readable by user $SVC_USER"
fi

# ---------------------------------------------------------------- config
say "Configuring $CONF"
AUTH_PASSWORD=""
[[ $AUTH -eq 1 ]] && AUTH_PASSWORD="$(python3 -I -c 'import secrets; print(secrets.token_urlsafe(24))')"
join() { local IFS=,; echo "$*"; }
FGTF_DEFAULTS="$(python3 -I "$SRC_DIR/fortigate-threatfeeds" defaults)" \
FGTF_KEY="$KEY" FGTF_AUTH_PASSWORD="$AUTH_PASSWORD" \
python3 -I - "$DESTDIR$CONF" "$(join "${ENABLE_FEEDS[@]+"${ENABLE_FEEDS[@]}"}")" \
    "$(join "${DISABLE_FEEDS[@]+"${DISABLE_FEEDS[@]}"}")" "$(join "${ALLOW[@]+"${ALLOW[@]}"}")" \
    "$PORT" "$BIND" "$OUTPUT_DIR" "$AUTH_USER" "$TLS_CERT" "$TLS_KEY" <<'PY'
import ipaddress, json, os, sys
path, enable, disable, allow, port, bind, outdir, auth_user, cert, key = sys.argv[1:11]
defaults = json.loads(os.environ["FGTF_DEFAULTS"])
cfg = {}
if os.path.exists(path):
    with open(path) as f:
        cfg = json.load(f)
for k, v in defaults.items():
    if isinstance(v, dict):
        cfg.setdefault(k, {})
        for k2, v2 in v.items():
            cfg[k].setdefault(k2, v2)
    else:
        cfg.setdefault(k, v)
if os.environ.get("FGTF_KEY"):
    cfg["abusech_auth_key"] = os.environ["FGTF_KEY"].strip()
for f in filter(None, enable.split(",")):
    cfg["feeds"][f] = True
for f in filter(None, disable.split(",")):
    cfg["feeds"][f] = False
s = cfg["serve"]
if allow:
    nets = [str(ipaddress.ip_network(a.strip(), strict=False)) for a in allow.split(",") if a.strip()]
    s["allowed_clients"] = sorted(set(s.get("allowed_clients", [])) | set(nets))
if port:
    s["port"] = int(port)
if bind:
    s["bind"] = bind
if outdir:
    cfg["output_dir"] = outdir
if cert:
    s["tls_cert"], s["tls_key"] = cert, key
if os.environ.get("FGTF_AUTH_PASSWORD"):
    s["basic_auth_user"] = auth_user
    s["basic_auth_password"] = os.environ["FGTF_AUTH_PASSWORD"]
tmp = path + ".new"
fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o640)
with os.fdopen(fd, "w") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")
os.replace(tmp, path)
PY
chmod 640 "$DESTDIR$CONF"
chown_svc "root:$SVC_USER" "$DESTDIR$CONF"

read_cfg() { python3 -I -c 'import json,sys; c=json.load(open(sys.argv[1])); v=c
for k in sys.argv[2].split("."): v=v[k]
print(v if not isinstance(v,list) else ",".join(v))' "$DESTDIR$CONF" "$1"; }
OUT_DIR="$(read_cfg output_dir)"
case "$OUT_DIR/" in
    "$STATE_DIR"/*) RW_PATHS="$STATE_DIR" ;;
    *) RW_PATHS="$STATE_DIR $OUT_DIR"
       install -d -m 755 "$DESTDIR$OUT_DIR"; chown_svc "$SVC_USER:$SVC_USER" "$DESTDIR$OUT_DIR" ;;
esac

# ---------------------------------------------------------------- systemd
say "Installing systemd units"
install -d -m 755 "$DESTDIR$UNIT_DIR"
sed "s#@READWRITE_PATHS@#$RW_PATHS#" "$SRC_DIR/systemd/fortigate-threatfeeds-generate.service" \
    > "$DESTDIR$UNIT_DIR/fortigate-threatfeeds-generate.service"
install -m 644 "$SRC_DIR/systemd/fortigate-threatfeeds-generate.timer" \
    "$SRC_DIR/systemd/fortigate-threatfeeds-serve.service" "$DESTDIR$UNIT_DIR/"
chmod 644 "$DESTDIR$UNIT_DIR/fortigate-threatfeeds-generate.service"

if staging; then
    say "Staged install into $DESTDIR (systemctl, user creation and downloads skipped)"
    exit 0
fi

systemctl daemon-reload
systemctl enable --now fortigate-threatfeeds-generate.timer >/dev/null
if [[ $SERVE -eq 1 ]]; then
    systemctl enable fortigate-threatfeeds-serve.service >/dev/null 2>&1
    systemctl restart fortigate-threatfeeds-serve.service
else
    systemctl disable --now fortigate-threatfeeds-serve.service >/dev/null 2>&1 || true
fi

if [[ $RUN_GENERATE -eq 1 ]]; then
    say "Building the block list (first run can take a few minutes: ThreatFox is slow)"
    systemctl start fortigate-threatfeeds-generate.service \
        || warn "generation reported a problem - see: journalctl -u fortigate-threatfeeds-generate"
    journalctl -u fortigate-threatfeeds-generate.service -n 30 --no-pager -o cat 2>/dev/null \
        | grep -E '^\[' || true
fi

# ---------------------------------------------------------------- summary
PORT="$(read_cfg serve.port)"
SCHEME=http; [[ -n "$(read_cfg serve.tls_cert)" ]] && SCHEME=https
IP="$(hostname -I 2>/dev/null | awk '{print $1}')"; IP="${IP:-<this-server>}"
URL="$SCHEME://$IP:$PORT/blocklist.txt"
USER_CFG="$(read_cfg serve.basic_auth_user)"
PASS_CFG="$(read_cfg serve.basic_auth_password)"

echo
if [[ $SERVE -eq 1 ]]; then
    sleep 1
    systemctl is-active --quiet fortigate-threatfeeds-serve.service \
        || warn "the server is not running - see: journalctl -u fortigate-threatfeeds-serve"
    say "Block list URL for the FortiGate: $URL"
    [[ -n "$(read_cfg serve.allowed_clients)" ]] \
        || warn "every client may download the list - restrict it with --allow <FortiGate-IP>"
    echo "    Open TCP port $PORT in this server's firewall for the FortiGate."
else
    say "Built-in server disabled; publish $OUT_DIR/blocklist.txt with your own web server."
fi
cat <<EOF

FortiGate CLI:

config system external-resource
    edit "threatfeeds-ip"
        set type address
        set resource "$URL"
EOF
if [[ -n "$USER_CFG" ]]; then
    echo "        set username \"$USER_CFG\""
    echo "        set password \"$PASS_CFG\""
fi
cat <<'EOF'
        set refresh-rate 60
    next
end

Then use "threatfeeds-ip" as destination (outbound) or source (inbound) address
in a deny policy at the top of your policy list.

Domain list (DNS filter): same as above with
    edit "threatfeeds-domains"
        set type domain
        set category 192
        set resource "${URL%/blocklist.txt}/domainlist.txt"
and block category 192 in a DNS filter profile. See README.md for details.
EOF
echo
say "Done. Upgrade later with: git pull && sudo ./install.sh"
