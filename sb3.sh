#!/usr/bin/env bash
# sb3 - 轻量 sing-box (Vless) + Snell v6 + Cloudflare Argo 管理脚本
# Author: flyto23
# License: GPL-3.0

SB_VER="v2.3.7"
SB_REPO="flyto23/sb3"
SB_RAW="https://raw.githubusercontent.com/${SB_REPO}/main/sb3.sh"
SB_API="https://api.github.com/repos/${SB_REPO}/contents/sb3.sh?ref=main"
SB_CORE_FALLBACK="v1.12.25"

SB_DIR="${SB_DIR:-/etc/sb3}"
SB_CORE="$SB_DIR/bin/sing-box"
SB_CONFIG="$SB_DIR/config.json"
SB_META="$SB_DIR/meta.conf"
SB_LINKS="$SB_DIR/links.txt"
SB_CLASH="$SB_DIR/clash.yaml"
SB_CLIENT="$SB_DIR/sing-box.json"
SB_SURGE="$SB_DIR/surge.conf"
SB_LOG="$SB_DIR/log"
SB_BIN="/usr/local/bin/sb3"
SB_SERVICE="sb3"
SB_SNELL_SERVICE="sb3-snell"
SB_ARGO_SERVICE="sb3-argo"
SB_ARGO_NODE_SERVICE="sb3-argo-node"

SB_SNELL_BIN="$SB_DIR/bin/snell-server"
SB_SNELL_DIR="$SB_DIR/snell"
SB_SNELL_CONF="$SB_SNELL_DIR/snell-main.conf"
SB_CORE_VER=""
SNELL_V6_FALLBACK="v6.0.0"
SNELL_RELEASE_NOTES_URL="https://kb.nssurge.com/surge-knowledge-base/release-notes/snell"
SNELL_RELEASE_NOTES_URL_ZH="https://kb.nssurge.com/surge-knowledge-base/zh/release-notes/snell"
SNELL_PSK_MIN=12
SNELL_PSK_MAX=255

ARGO_BIN="$SB_DIR/bin/cloudflared"
ARGO_CFG="$SB_DIR/argo.yml"
ARGO_LOG="$SB_LOG/argo.log"
ARGO_PID="$SB_DIR/argo.pid"
ARGO_NODE_CONFIG="$SB_DIR/argo-node.json"
ARGO_LINKS="$SB_DIR/argo-links.txt"

VLESS_PORT=55201
SNELL_PORT=55301
REALITY_SNI="www.microsoft.com"
VLESS_INSTALLED=1
VLESS_UUID=""
REALITY_PVK=""
REALITY_PBK=""
REALITY_SID=""
SNELL_INSTALLED=0
SNELL_PSK=""
SNELL_DNS=""
SNELL_MODE="default"
SNELL_DNS_IP_PREFERENCE="default"
SNELL_IPV6_ENABLE="true"
IPV4=""
IPV6=""
V4_COUNTRY=""
V6_COUNTRY=""
ARGO_NODE_PORT=""
ARGO_NODE_UUID=""
ARGO_NODE_PATH=""
ARGO_IP_VERSION="4"
ARGO_QUICK_HOST=""
ARGO_DOMAIN=""

if [[ -t 1 ]]; then
    C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m'
    C_CYAN=$'\033[36m' C_GREY=$'\033[90m' C_BOLD=$'\033[1m' C_END=$'\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_CYAN='' C_GREY='' C_BOLD='' C_END=''
fi

err() { echo -e "${C_RED}错误:${C_END} $*" >&2; exit 1; }
info() { echo -e "${C_CYAN}$*${C_END}"; }
ok() { echo -e "${C_GREEN}$*${C_END}"; }
warn() { echo -e "${C_YELLOW}$*${C_END}"; }
pause() { echo; read -rp "按回车继续..." _; }
clear_screen() { [[ -t 1 ]] && clear 2>/dev/null; return 0; }
confirm() { local a; read -rp "$1 [y/N]: " a; [[ $a == [yY] || $a == yes ]]; }
check_root() { [[ ${EUID:-$(id -u)} -eq 0 ]] || err "请使用 root 运行"; }

# ---------------------------------------------------------------- 交互
read_tty() {
    local prompt="$1" out=""
    if [[ -r /dev/tty ]]; then
        printf '%s' "$prompt" >/dev/tty
        IFS= read -r out </dev/tty || true
    elif [[ -t 0 ]]; then
        printf '%s' "$prompt" >&2
        IFS= read -r out || true
    fi
    printf '%s' "$out"
}

tty_print() { printf '%s\n' "$*" >/dev/tty 2>/dev/null || printf '%s\n' "$*" >&2; }
tty_red() { printf '%b\n' "${C_RED}$*${C_END}" >/dev/tty 2>/dev/null || printf '%b\n' "${C_RED}$*${C_END}" >&2; }
need_tty() { [[ -r /dev/tty || -t 0 ]] || err "需要交互终端，请下载脚本后执行：bash sb3.sh"; }

ask() {
    local input def="${2:-}"
    input=$(read_tty "$1${def:+ [$def]}: ")
    [[ -z $input && -n $def ]] && tty_print "  → 已采用默认值：$def"
    printf '%s' "${input:-$def}"
}

ask_domain() {
    local v
    while :; do
        v=$(ask "$1" "$2")
        [[ -z $v ]] && { tty_red "  域名不能为空"; continue; }
        v="${v#http://}"; v="${v#https://}"; v="${v%%/*}"
        valid_domain "$v" && { printf '%s' "$v"; return 0; }
        tty_red "  请输入有效域名，例如 example.com"
    done
}

detect_pm() {
    PM=""
    local c
    for c in apt-get dnf yum zypper apk; do
        command -v "$c" >/dev/null 2>&1 && { PM=$c; break; }
    done
}

pkg_install() {
    [[ $PM ]] || err "未找到可用的包管理器"
    case $PM in
    apt-get)
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@" >/dev/null 2>&1 && return 0
        apt-get update -qq >/dev/null 2>&1
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@" >/dev/null 2>&1
        ;;
    dnf | yum) "$PM" install -y "$@" >/dev/null 2>&1 ;;
    zypper) zypper --non-interactive install -y "$@" >/dev/null 2>&1 ;;
    apk)
        apk add "$@" >/dev/null 2>&1 && return 0
        apk update >/dev/null 2>&1
        apk add "$@" >/dev/null 2>&1
        ;;
    esac
}

ensure_deps() {
    local need=() c
    for c in curl tar; do command -v "$c" >/dev/null 2>&1 || need+=("$c"); done
    if ! command -v ss >/dev/null 2>&1 && ! command -v netstat >/dev/null 2>&1; then
        case $PM in
        apt-get | zypper | apk) need+=(iproute2) ;;
        dnf | yum) need+=(iproute) ;;
        esac
    fi
    [[ ! -f /etc/ssl/certs/ca-certificates.crt && ! -f /etc/pki/tls/certs/ca-bundle.crt ]] && need+=(ca-certificates)
    if [[ ${#need[@]} -gt 0 ]]; then
        pkg_install "${need[@]}" || err "依赖安装失败: ${need[*]}"
    fi
}

detect_arch() {
    case $(uname -m) in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64 | armv8*) ARCH=arm64 ;;
    armv7l | armv7) ARCH=armv7 ;;
    *) err "暂不支持此架构: $(uname -m)" ;;
    esac
}

detect_init() {
    if command -v systemctl >/dev/null 2>&1; then INIT=systemd
    elif command -v rc-service >/dev/null 2>&1; then INIT=openrc
    else err "需要 systemd 或 OpenRC"; fi
}

# ---------------------------------------------------------------- 下载 / 安装
http_get() {
    local url=$1 out=${2:-}
    if [[ $out ]]; then curl -fsSL --retry 2 --connect-timeout 10 -o "$out" "$url"
    else curl -fsSL --retry 2 --connect-timeout 10 "$url"; fi
}

fetch_script() {
    local out=$1
    curl -fsSL --retry 2 --connect-timeout 10 -H "Accept: application/vnd.github.raw" \
        -H "User-Agent: sb3-script" "$SB_API" -o "$out" && return 0
    curl -fsSL --retry 2 --connect-timeout 10 -o "$out" "${SB_RAW}?v=$(date +%s)"
}

install_core() {
    local ver=$SB_CORE_FALLBACK tmp url libc=""
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || err "mktemp 失败"
    [[ $PM == apk ]] && libc="-musl"
    url="https://github.com/SagerNet/sing-box/releases/download/${ver}/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    http_get "$url" "$tmp/core.tar.gz" || { rm -rf "$tmp"; err "sing-box 下载失败"; }
    tar -xzf "$tmp/core.tar.gz" -C "$tmp" --strip-components=1 || { rm -rf "$tmp"; err "解压 sing-box 失败"; }
    mkdir -p "$SB_DIR/bin"
    mv -f "$tmp/sing-box" "$SB_CORE" || { rm -rf "$tmp"; err "安装 sing-box 失败"; }
    chmod 755 "$SB_CORE"
    rm -rf "$tmp"
    "$SB_CORE" version >/dev/null 2>&1 || err "sing-box 无法运行"
}

core_ver() {
    [[ -x $SB_CORE ]] || { echo "未安装"; return; }
    "$SB_CORE" version 2>/dev/null | awk 'NR==1{print $3}'
}

install_self() {
    local src="" tmp="" real
    if [[ -f $0 && $0 != /dev/fd/* && $0 != /proc/*/fd/* ]]; then
        src=$(readlink -f "$0" 2>/dev/null || echo "$0")
    else
        tmp=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || err "mktemp 失败"
        fetch_script "$tmp" || { rm -f "$tmp"; err "下载脚本失败"; }
        src=$tmp
    fi
    real=$(readlink -f "$SB_DIR/sb3.sh" 2>/dev/null || echo "$SB_DIR/sb3.sh")
    [[ $src != "$real" && $src != "$SB_DIR/sb3.sh" ]] && { cp -f "$src" "$SB_DIR/sb3.sh" || err "写入脚本失败"; }
    chmod 755 "$SB_DIR/sb3.sh"
    mkdir -p /usr/local/bin
    [[ -d $SB_BIN && ! -L $SB_BIN ]] && err "$SB_BIN 是目录"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    [[ -n $tmp ]] && rm -f "$tmp"
}

remove_old_shortcuts() {
    local f
    for f in /usr/local/bin/sing-box /usr/bin/sing-box /usr/local/bin/suoha /usr/bin/suoha; do
        [[ -L $f ]] && { rm -f "$f"; continue; }
        [[ -f $f ]] && head -c 2 "$f" 2>/dev/null | grep -q '^#!' && rm -f "$f"
    done
    for f in /root/.bashrc /root/.bash_profile /root/.bash_login /root/.profile /root/.zshrc; do
        [[ -f $f ]] && sed -i -e '/^[[:space:]]*alias[[:space:]]\+\(sb3\|sing-box\|suoha\)=/d' "$f" 2>/dev/null
    done
}

# ---------------------------------------------------------------- 公网 IP
valid_ipv4() {
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS=. a
    for a in $1; do ((10#$a >= 0 && 10#$a <= 255)) || return 1; done
}

valid_ipv6() {
    [[ $1 == *:* && $1 =~ ^[0-9a-fA-F:]+$ ]] || return 1
    [[ $1 == fe80* || $1 == ::1 ]] && return 1
    return 0
}

fetch_geo() {
    local v=$1 ip cc out u key val raw
    for u in https://www.cloudflare.com/cdn-cgi/trace https://one.one.one.one/cdn-cgi/trace; do
        out=$(curl -"$v" -fsS --connect-timeout 3 --max-time 4 "$u" 2>/dev/null) || continue
        ip="" cc=""
        while IFS='=' read -r key val; do
            case $key in
            ip) ip=${val//[[:space:]]/} ;;
            loc) cc=${val//[[:space:]]/} ;;
            esac
        done <<<"$out"
        cc=${cc,,}
        [[ $cc =~ ^[a-z]{2}$ ]] || cc=""
        if [[ $v == 4 ]] && valid_ipv4 "$ip"; then printf '%s %s' "$ip" "$cc"; return 0; fi
        if [[ $v == 6 ]] && valid_ipv6 "$ip"; then printf '%s %s' "${ip%%\%*}" "$cc"; return 0; fi
    done
    if [[ $v == 4 ]]; then
        raw=$(curl -4 -fsS --connect-timeout 3 --max-time 4 https://api.ipify.org 2>/dev/null) || raw=""
        ip=${raw//[[:space:]]/}
        valid_ipv4 "$ip" && printf '%s xx' "$ip"
    else
        raw=$(curl -6 -fsS --connect-timeout 3 --max-time 4 https://api6.ipify.org 2>/dev/null) || raw=""
        ip=${raw//[[:space:]]/}
        valid_ipv6 "$ip" && printf '%s xx' "${ip%%\%*}"
    fi
}

refresh_ips() {
    local tmp p4 p6="" geo probe_v6=1 v6addrs=""
    IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
    if command -v ip >/dev/null 2>&1; then
        v6addrs=$(ip -6 addr show scope global 2>/dev/null) || v6addrs=""
        [[ $v6addrs == *inet6* ]] || probe_v6=0
    fi
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    (fetch_geo 4 >"$tmp/v4") & p4=$!
    ((probe_v6)) && { (fetch_geo 6 >"$tmp/v6") & p6=$!; }
    wait "$p4" 2>/dev/null || true
    [[ -n $p6 ]] && wait "$p6" 2>/dev/null || true
    IFS= read -r geo <"$tmp/v4" 2>/dev/null || true
    [[ -n $geo ]] && read -r IPV4 V4_COUNTRY <<<"$geo"
    if ((probe_v6)); then
        geo=""
        IFS= read -r geo <"$tmp/v6" 2>/dev/null || true
        [[ -n $geo ]] && read -r IPV6 V6_COUNTRY <<<"$geo"
    fi
    rm -rf "$tmp"
    [[ -n ${IPV4:-} || -n ${IPV6:-} ]]
}

gen_uuid() {
    [[ -r /proc/sys/kernel/random/uuid ]] && cat /proc/sys/kernel/random/uuid || "$SB_CORE" generate uuid
}

gen_reality() {
    local out
    out=$("$SB_CORE" generate reality-keypair) || err "生成 REALITY 密钥失败"
    REALITY_PVK=$(awk '/^PrivateKey:/{print $2}' <<<"$out")
    REALITY_PBK=$(awk '/^PublicKey:/{print $2}' <<<"$out")
    [[ -n $REALITY_PVK && -n $REALITY_PBK ]] || err "解析 REALITY 密钥失败"
}

gen_short_id() {
    local sid=""
    if command -v openssl >/dev/null 2>&1; then
        sid=$(openssl rand -hex 4 2>/dev/null || true)
    fi
    if [[ ! $sid =~ ^[0-9a-f]{8}$ ]]; then
        sid=$(od -An -tx1 -N4 /dev/urandom 2>/dev/null | tr -d ' \n' || true)
    fi
    if [[ ! $sid =~ ^[0-9a-f]{8}$ ]]; then
        # last-resort: 4 bytes from /dev/urandom via printf/hexdump-style
        sid=$(head -c 4 /dev/urandom 2>/dev/null | od -An -tx1 | tr -d ' \n' || true)
    fi
    if [[ ! $sid =~ ^[0-9a-f]{8}$ ]]; then
        # deterministic-enough fallback so SID is never empty (avoids mismatched empty short_id)
        sid=$(printf '%08x' "$((RANDOM * RANDOM + $$ + $(date +%s)))" 2>/dev/null | head -c 8)
    fi
    printf '%s' "${sid:-00000000}"
}

valid_short_id() {
    [[ -z $1 ]] && return 0
    [[ $1 =~ ^([0-9a-fA-F]{2}){1,8}$ ]]
}

esc() {
    local s="$1"
    s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\r'/\\r}"; s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

urlencode() {
    local s="$1" i c out="" LC_ALL=C
    for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        case "$c" in
        [a-zA-Z0-9.~_-]) out+="$c" ;;
        *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
        esac
    done
    printf '%s' "$out"
}

valid_port() { [[ $1 =~ ^[0-9]+$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535)); }
valid_domain() {
    local d=$1
    [[ $d =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $d == *.* ]] || return 1
    valid_ipv4 "$d" && return 1
    valid_ipv6 "$d" && return 1
    [[ $d =~ ^[0-9.]+$ ]] && return 1
    return 0
}
valid_uuid() { [[ $1 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; }
vless_enabled() { [[ ${VLESS_INSTALLED:-1} == 1 ]]; }

# VLESS_LISTEN_V6=1 when config actually binds [::] (used by write_outputs to avoid dead V6 links)
VLESS_LISTEN_V6=0

# Build one Vless inbound JSON object: $1=tag $2=listen address
_vless_inbound_json() {
    local tag=$1 listen=$2 sid_json="\"\""
    [[ -n ${REALITY_SID:-} ]] && sid_json="\"\", \"${REALITY_SID}\""
    cat <<EOF
    {
      "type": "vless", "tag": "$tag", "listen": "$listen", "listen_port": $VLESS_PORT,
      "users": [{ "uuid": "$VLESS_UUID", "flow": "xtls-rprx-vision" }],
      "tls": {
        "enabled": true, "server_name": "$REALITY_SNI",
        "reality": {
          "enabled": true,
          "handshake": { "server": "$REALITY_SNI", "server_port": 443 },
          "private_key": "$REALITY_PVK", "short_id": [$sid_json]
        }
      }
    }
EOF
}

# mode: auto | ipv4 | dual | ipv6
# auto picks based on IPV6 + bindv6only (read-only, never writes sysctl)
write_config() {
    local mode=${1:-auto}
    local tmp="$SB_CONFIG.tmp" bindv6only=0 body=""
    mkdir -p "$SB_LOG"
    [[ -r /proc/sys/net/ipv6/bindv6only ]] && bindv6only=$(tr -d ' \n' </proc/sys/net/ipv6/bindv6only 2>/dev/null || echo 0)

    if [[ $mode == auto ]]; then
        if [[ -z ${IPV6:-} ]]; then
            mode=ipv4
        elif [[ $bindv6only == 1 ]]; then
            mode=dual
        else
            # bindv6only=0: a single "::" socket accepts IPv4-mapped + IPv6
            mode=ipv6
        fi
    fi

    case $mode in
    dual)
        body="$(_vless_inbound_json vless-in 0.0.0.0),
$(_vless_inbound_json vless-in-v6 ::)"
        VLESS_LISTEN_V6=1
        ;;
    ipv6)
        body="$(_vless_inbound_json vless-in ::)"
        VLESS_LISTEN_V6=1
        ;;
    *)
        body="$(_vless_inbound_json vless-in 0.0.0.0)"
        VLESS_LISTEN_V6=0
        ;;
    esac

    cat >"$tmp" <<EOF
{
  "log": { "level": "warn", "timestamp": true, "output": "$SB_LOG/access.log" },
  "inbounds": [
$body
  ],
  "outbounds": [{ "type": "direct", "tag": "direct" }]
}
EOF
    if [[ ${SB_SKIP_CHECK:-0} != 1 ]]; then
        "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1 || {
            cat "$SB_DIR/.check.log" >&2; rm -f "$tmp" "$SB_DIR/.check.log"; err "sing-box 配置校验失败"
        }
        rm -f "$SB_DIR/.check.log"
    fi
    mv -f "$tmp" "$SB_CONFIG"
    chmod 600 "$SB_CONFIG"
}

node_name() {
    local proto=$1 ver=$2 cc
    [[ $ver == v4 ]] && cc=${V4_COUNTRY:-} || cc=${V6_COUNTRY:-}
    printf '%s-%s-%s' "${cc:-xx}" "$proto" "$ver"
}

vless_link() {
    local sid_param=""
    # pbk must stay raw base64 — urlencoding (+ / = → %XX) breaks many clients (v2rayN/clash import)
    [[ -n ${REALITY_SID:-} ]] && sid_param="&sid=${REALITY_SID}"
    printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s%s&type=tcp#%s\n' \
        "$VLESS_UUID" "$1" "$VLESS_PORT" "$REALITY_SNI" "$REALITY_PBK" "$sid_param" "$(urlencode "$2")"
}

yaml_vless() {
    cat <<EOF
  - name: "$1"
    type: vless
    server: "$2"
    port: $VLESS_PORT
    uuid: "$VLESS_UUID"
    network: tcp
    udp: true
    tls: true
    flow: xtls-rprx-vision
    servername: "$REALITY_SNI"
    client-fingerprint: chrome
    packet-encoding: xudp
    reality-opts:
      public-key: "$REALITY_PBK"
      short-id: "${REALITY_SID:-}"
EOF
}

json_vless() {
    cat <<EOF
  {
    "type": "vless", "tag": "$1", "server": "$2", "server_port": $VLESS_PORT,
    "uuid": "$VLESS_UUID", "flow": "xtls-rprx-vision", "packet_encoding": "xudp",
    "tls": {
      "enabled": true, "server_name": "$REALITY_SNI",
      "utls": { "enabled": true, "fingerprint": "chrome" },
      "reality": { "enabled": true, "public_key": "$REALITY_PBK", "short_id": "${REALITY_SID:-}" }
    }
  }
EOF
}

join_commas() {
    local first=1 x
    for x in "$@"; do
        ((first)) && { printf '%s' "$x"; first=0; } || printf ',\n%s' "$x"
    done
}

kill_by_exe() {
    local exe=$1 sig=${2:-TERM} pid real
    for pid in $(pgrep -f "$exe" 2>/dev/null); do
        [[ -d /proc/$pid ]] || continue
        real=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
        [[ ${real% (deleted)} == "$exe" ]] && kill -s "$sig" "$pid" 2>/dev/null
    done
}

service_active() {
    local name=$1
    [[ $INIT == systemd ]] && systemctl is-active --quiet "${name}.service" 2>/dev/null && return 0
    [[ $INIT == openrc ]] && rc-service "$name" status >/dev/null 2>&1 && return 0
    return 1
}

is_running() { service_active "$SB_SERVICE" || pgrep -f "$SB_CORE run -c $SB_CONFIG" >/dev/null 2>&1; }
argo_fixed_running() { service_active "$SB_ARGO_SERVICE" || pgrep -f "$ARGO_BIN.*--config $ARGO_CFG" >/dev/null 2>&1; }
argo_quick_running() {
    [[ -f $ARGO_PID ]] || return 1
    local pid; pid=$(cat "$ARGO_PID" 2>/dev/null)
    [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null
}
argo_running() { argo_fixed_running || argo_quick_running; }
argo_node_running() { service_active "$SB_ARGO_NODE_SERVICE" || pgrep -f "$SB_CORE run -c $ARGO_NODE_CONFIG" >/dev/null 2>&1; }

wait_running() {
    local i
    for ((i = 0; i < 5; i++)); do is_running && return 0; sleep 1; done
    return 1
}

port_listening() {
    local proto=$1 port=$2 flag
    [[ $proto == udp ]] && flag="-lun" || flag="-ltn"
    if command -v ss >/dev/null 2>&1; then
        ss "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    elif command -v netstat >/dev/null 2>&1; then
        netstat "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    else return 1; fi
}

wait_port() {
    local proto=$1 port=$2 i
    command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1 || return 0
    for ((i = 0; i < 10; i++)); do port_listening "$proto" "$port" && return 0; sleep 1; done
    return 1
}

unit_ctl() {
    local action=$1 name=$2
    case $INIT in
    systemd) systemctl "$action" "${name}.service" >/dev/null 2>&1 ;;
    openrc)
        case $action in
        enable) rc-update add "$name" default >/dev/null 2>&1 ;;
        disable) rc-update del "$name" default >/dev/null 2>&1 ;;
        *) rc-service "$name" "$action" >/dev/null 2>&1 ;;
        esac
        ;;
    esac
}

unit_remove() {
    local name=$1
    unit_ctl stop "$name"
    unit_ctl disable "$name"
    case $INIT in
    systemd)
        rm -f "/etc/systemd/system/${name}.service"
        rm -rf "/etc/systemd/system/${name}.service.d"
        if [[ ${SB_UNIT_BATCH:-0} == 1 ]]; then SB_UNIT_BATCH_DIRTY=1
        else systemctl reset-failed "${name}.service" >/dev/null 2>&1 || true; systemctl daemon-reload >/dev/null 2>&1; fi
        ;;
    openrc) rm -f "/etc/init.d/${name}" ;;
    esac
}

unit_remove_flush() {
    [[ ${SB_UNIT_BATCH_DIRTY:-0} == 1 ]] || return 0
    SB_UNIT_BATCH_DIRTY=0
    [[ ${INIT:-} == systemd ]] && { systemctl daemon-reload >/dev/null 2>&1 || true; systemctl reset-failed 'sb3*' >/dev/null 2>&1 || true; }
}

install_vless_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_SERVICE}.service" <<EOF
[Unit]
Description=sb3 (sing-box)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$SB_CORE run -c $SB_CONFIG
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_SERVICE}" <<EOF
#!/sbin/openrc-run
name="$SB_SERVICE"
command="$SB_CORE"
command_args="run -c $SB_CONFIG"
command_background=true
pidfile="/run/${SB_SERVICE}.pid"
output_log="$SB_LOG/access.log"
error_log="$SB_LOG/error.log"
supervisor=supervise-daemon
depend() { need net; after firewall; }
EOF
        chmod +x "/etc/init.d/${SB_SERVICE}"
        unit_ctl enable "$SB_SERVICE"
        ;;
    esac
}

_svc_try_start() {
    unit_ctl stop "$SB_SERVICE" 2>/dev/null || true
    sleep 0.3
    unit_ctl start "$SB_SERVICE" || return 1
    wait_running && wait_port tcp "$VLESS_PORT"
}

svc_restart() {
    local modes=() m
    # Prefer working dual-stack; always end with pure IPv4 as last resort
    if [[ -n ${IPV6:-} ]]; then
        local bindv6only=0
        [[ -r /proc/sys/net/ipv6/bindv6only ]] && bindv6only=$(tr -d ' \n' </proc/sys/net/ipv6/bindv6only 2>/dev/null || echo 0)
        if [[ $bindv6only == 1 ]]; then
            modes=(dual ipv4)
        else
            modes=(ipv6 dual ipv4)
        fi
    else
        modes=(ipv4)
    fi
    for m in "${modes[@]}"; do
        write_config "$m" || continue
        if _svc_try_start; then
            [[ $m == ipv4 && -n ${IPV6:-} ]] && warn "Vless 仅 IPv4 监听（IPv6 入站不可用，已省略 Vless-v6 节点）"
            [[ $m == ipv6 ]] && ok "Vless 双栈监听 (::) 已就绪"
            [[ $m == dual ]] && ok "Vless 双栈监听 (0.0.0.0 + ::) 已就绪"
            return 0
        fi
    done
    warn "sing-box 启动未就绪"
    [[ -f $SB_LOG/access.log ]] && tail -n 20 "$SB_LOG/access.log"
    return 1
}

install_vless() {
    write_config || return 1
    install_vless_service
    open_port "$VLESS_PORT" tcp
    svc_restart
}

update_script() {
    local tmp="$SB_DIR/.sb3.new"
    info "检查更新..."
    fetch_script "$tmp" || { rm -f "$tmp"; warn "下载失败"; return 1; }
    bash -n "$tmp" 2>/dev/null || { rm -f "$tmp"; warn "语法校验失败"; return 1; }
    cmp -s "$tmp" "$SB_DIR/sb3.sh" && { rm -f "$tmp"; ok "当前已是最新版本"; return 0; }
    chmod 755 "$tmp"
    mv -f "$tmp" "$SB_DIR/sb3.sh"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    remove_old_shortcuts
    ok "脚本已更新，重新输入 sb3 生效"
}

change_uuid() {
    local v; read -rp "新 UUID: " v
    valid_uuid "$v" || { warn "UUID 格式不正确"; pause; return; }
    VLESS_UUID=$v; commit_change; pause
}

change_vless_sni() {
    local v; read -rp "新 REALITY SNI: " v
    valid_domain "$v" || { warn "域名格式不正确"; pause; return; }
    REALITY_SNI=$v; commit_change; pause
}

modify_vless() {
    vless_enabled || { warn "Vless 未安装"; pause; return; }
    local c
    while :; do
        clear_screen
        section_header "Vless" "配置"
        printf '  %s[1]%s 端口  %s/tcp\n' "$C_GREEN" "$C_END" "$VLESS_PORT"
        printf '  %s[2]%s UUID\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s SNI   %s\n' "$C_GREEN" "$C_END" "$REALITY_SNI"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) change_port VLESS_PORT "$SNELL_PORT" tcp ;;
        2) change_uuid ;;
        3) change_vless_sni ;;
        0 | "") return ;;
        esac
    done
}

remove_vless_files() {
    unit_remove "$SB_SERVICE"
    kill_by_exe "$SB_CORE" TERM; sleep 1; kill_by_exe "$SB_CORE" KILL
    close_port "$VLESS_PORT" tcp
    rm -f "$SB_CONFIG" "$SB_DIR/.check.log"
}

remove_vless() {
    vless_enabled || { warn "Vless 未安装"; pause; return; }
    confirm "删除 Vless 配置？" || return
    remove_vless_files
    VLESS_INSTALLED=0; VLESS_UUID=""; REALITY_PVK=""; REALITY_PBK=""; REALITY_SID=""
    save_meta; write_outputs
    ok "Vless 已删除"; pause
}

# ---------------------------------------------------------------- Argo
argo_install() {
    [[ -x $ARGO_BIN ]] && return 0
    local a
    case $ARCH in amd64) a=amd64 ;; arm64) a=arm64 ;; armv7) a=arm ;; *) warn "Argo 不支持此架构"; return 1 ;; esac
    mkdir -p "$SB_DIR/bin"
    info "下载 cloudflared..."
    http_get "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${a}" "$ARGO_BIN" || {
        rm -f "$ARGO_BIN"; warn "cloudflared 下载失败"; return 1; }
    chmod 755 "$ARGO_BIN"
    "$ARGO_BIN" --version >/dev/null 2>&1 || { warn "cloudflared 无法运行"; return 1; }
}

argo_node_enabled() { [[ -n ${ARGO_NODE_PORT:-} && -n ${ARGO_NODE_UUID:-} && -n ${ARGO_NODE_PATH:-} ]]; }
argo_node_name() {
    local cc
    [[ ${ARGO_IP_VERSION:-4} == 6 ]] && cc=${V6_COUNTRY:-} || cc=${V4_COUNTRY:-}
    printf '%s-Vless-v%s' "${cc:-xx}" "${ARGO_IP_VERSION:-4}"
}

pick_port() {
    local p i
    for ((i = 0; i < 50; i++)); do
        p=$((10000 + RANDOM % 50000))
        port_listening tcp "$p" || { printf '%s' "$p"; return 0; }
    done
    printf '%s' "$((20000 + RANDOM % 20000))"
}

argo_node_state() {
    if ! argo_node_enabled; then printf '%s○ 未配置%s' "$C_GREY" "$C_END"
    elif argo_node_running; then printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else printf '%s● 已停止%s' "$C_RED" "$C_END"; fi
}

argo_quick_state() {
    if argo_quick_running && [[ -n ${ARGO_QUICK_HOST:-} ]]; then printf '%s%s%s' "$C_GREEN" "$ARGO_QUICK_HOST" "$C_END"
    else printf '%s未运行%s' "$C_GREY" "$C_END"; fi
}

argo_domain() {
    local d=${ARGO_DOMAIN:-}
    [[ -z $d && -f $ARGO_CFG ]] && d=$(awk '/^[[:space:]]*-[[:space:]]*hostname:/{print $3; exit}' "$ARGO_CFG")
    printf '%s' "${d:-未配置}"
}

argo_fixed_state() {
    local d; d=$(argo_domain)
    if [[ $d == 未配置 ]]; then printf '%s%s%s' "$C_GREY" "$d" "$C_END"
    elif argo_fixed_running; then printf '%s%s%s' "$C_GREEN" "$d" "$C_END"
    else printf '%s%s%s' "$C_YELLOW" "$d" "$C_END"; fi
}

argo_header() {
    printf '\n  %s%ssb3 · Argo%s\n  %s──────────────────────────────────────────────%s\n' "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$C_END"
    printf '  节点服务  %s  |  快速隧道  %s  |  固定隧道  %s\n' "$(argo_node_state)" "$(argo_quick_state)" "$(argo_fixed_state)"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
}

write_argo_node_config() {
    argo_node_enabled || { warn "Argo 节点未配置"; return 1; }
    local tmp="$ARGO_NODE_CONFIG.tmp"
    mkdir -p "$SB_LOG"
    cat >"$tmp" <<EOF
{
  "log": { "level": "warn", "timestamp": true, "output": "$SB_LOG/argo-node.log" },
  "inbounds": [{
    "type": "vless", "tag": "argo-in", "listen": "127.0.0.1", "listen_port": $ARGO_NODE_PORT,
    "users": [{ "name": "sb3", "uuid": "$ARGO_NODE_UUID", "flow": "" }],
    "transport": { "type": "ws", "path": "$ARGO_NODE_PATH" }
  }],
  "outbounds": [{ "type": "direct", "tag": "direct" }]
}
EOF
    "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1 || {
        tail -n 5 "$SB_DIR/.check.log"; rm -f "$tmp" "$SB_DIR/.check.log"; warn "Argo 节点配置校验失败"; return 1; }
    rm -f "$SB_DIR/.check.log"
    mv -f "$tmp" "$ARGO_NODE_CONFIG"
    chmod 600 "$ARGO_NODE_CONFIG"
}

install_argo_node_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service" <<EOF
[Unit]
Description=sb3 argo node (sing-box)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$SB_CORE run -c $ARGO_NODE_CONFIG
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_ARGO_NODE_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_ARGO_NODE_SERVICE}" <<EOF
#!/sbin/openrc-run
name="$SB_ARGO_NODE_SERVICE"
command="$SB_CORE"
command_args="run -c $ARGO_NODE_CONFIG"
command_background=true
pidfile="/run/${SB_ARGO_NODE_SERVICE}.pid"
output_log="$SB_LOG/argo-node.out.log"
error_log="$SB_LOG/argo-node.err.log"
supervisor=supervise-daemon
depend() { need net; after firewall; }
EOF
        chmod +x "/etc/init.d/${SB_ARGO_NODE_SERVICE}"
        unit_ctl enable "$SB_ARGO_NODE_SERVICE"
        ;;
    esac
}

argo_node_restart() {
    argo_node_enabled || { warn "Argo 节点未配置"; return 1; }
    if argo_node_running; then unit_ctl restart "$SB_ARGO_NODE_SERVICE"
    else unit_ctl start "$SB_ARGO_NODE_SERVICE"; fi
    wait_port tcp "$ARGO_NODE_PORT" || { warn "Argo 节点服务启动失败"; return 1; }
}

argo_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_ARGO_SERVICE}.service" <<EOF
[Unit]
Description=sb3 argo tunnel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$ARGO_BIN --edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_ARGO_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_ARGO_SERVICE}" <<EOF
#!/sbin/openrc-run
name="$SB_ARGO_SERVICE"
command="$ARGO_BIN"
command_args="--edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run"
command_background=true
pidfile="/run/${SB_ARGO_SERVICE}.pid"
supervisor=supervise-daemon
depend() { need net; after firewall; }
EOF
        chmod +x "/etc/init.d/${SB_ARGO_SERVICE}"
        unit_ctl enable "$SB_ARGO_SERVICE"
        ;;
    esac
}

argo_svc_start() {
    [[ -f $ARGO_CFG ]] || { warn "固定隧道未配置"; return 1; }
    [[ -f $ARGO_NODE_CONFIG ]] && { argo_node_restart || return 1; }
    if argo_fixed_running; then unit_ctl restart "$SB_ARGO_SERVICE"
    else unit_ctl start "$SB_ARGO_SERVICE"; fi
    sleep 2
    argo_fixed_running || { warn "cloudflared 启动失败"; return 1; }
}

argo_quick_stop() {
    local pid
    if argo_quick_running; then
        pid=$(cat "$ARGO_PID" 2>/dev/null)
        kill "$pid" 2>/dev/null; rm -f "$ARGO_PID"
    fi
    [[ -n ${ARGO_QUICK_HOST:-} ]] && { ARGO_QUICK_HOST=""; save_meta; }
}

choose_argo_ipver() {
    local v
    while :; do
        v=$(ask "Argo 边缘 IP 版本 [4/6]" "4")
        case $v in
        4) printf '4'; return 0 ;;
        6) [[ -z $IPV6 ]] && { tty_red "  IPv6 不可用"; continue; }; printf '6'; return 0 ;;
        *) tty_red "  请输入 4 或 6" ;;
        esac
    done
}

setup_argo_node() {
    local ipver=$1 geo
    [[ -x $SB_CORE ]] || { warn "sing-box 未安装"; return 1; }
    ARGO_IP_VERSION=$ipver
    ARGO_NODE_PORT=$(pick_port)
    ARGO_NODE_UUID=$(gen_uuid)
    ARGO_NODE_PATH="/${ARGO_NODE_UUID%%-*}"
    if [[ $ipver == 6 && -z $V6_COUNTRY ]]; then
        geo=$(fetch_geo 6) || geo=""; [[ -n $geo ]] && read -r _ V6_COUNTRY <<<"$geo"
    elif [[ $ipver != 6 && -z $V4_COUNTRY ]]; then
        geo=$(fetch_geo 4) || geo=""; [[ -n $geo ]] && read -r _ V4_COUNTRY <<<"$geo"
    fi
    write_argo_node_config || return 1
    install_argo_node_service
    argo_node_restart || return 1
    save_meta
}

write_argo_links() {
    local host=$1 name tmp="$ARGO_LINKS.tmp" params
    [[ -n $host && -n $ARGO_NODE_UUID && -n $ARGO_NODE_PATH ]] || return 1
    name=$(argo_node_name)
    params="encryption=none&type=ws&host=$(urlencode "$host")&path=$(urlencode "$ARGO_NODE_PATH")"
    {
        printf 'vless://%s@%s:443?security=tls&sni=%s&%s#%s\n' "$ARGO_NODE_UUID" "$host" "$(urlencode "$host")" "$params" "$(urlencode "$name")"
        printf 'vless://%s@%s:80?security=none&%s#%s\n' "$ARGO_NODE_UUID" "$host" "$params" "$(urlencode "${name}-80")"
    } >"$tmp"
    mv -f "$tmp" "$ARGO_LINKS"
    chmod 600 "$ARGO_LINKS"
}

show_argo_result() {
    [[ -s $ARGO_LINKS ]] || return 1
    echo; echo "========== Argo 节点信息 =========="; cat "$ARGO_LINKS"
    echo "节点文件: $ARGO_LINKS"; echo "本地入站: 127.0.0.1:$ARGO_NODE_PORT"; echo
}

argo_quick() {
    section_header "快速隧道"
    argo_install || return 1
    argo_fixed_running && { warn "固定隧道正在运行，请先停止"; return 1; }
    unit_remove "$SB_ARGO_SERVICE"; rm -f "$ARGO_CFG"; ARGO_DOMAIN=""; ARGO_QUICK_HOST=""; rm -f "$ARGO_LINKS"
    local ipver host i url
    ipver=$(choose_argo_ipver) || return 1
    argo_quick_stop
    setup_argo_node "$ipver" || return 1
    nohup "$ARGO_BIN" tunnel --url "http://localhost:$ARGO_NODE_PORT" --no-autoupdate \
        --edge-ip-version "$ipver" --protocol http2 >"$ARGO_LOG" 2>&1 &
    echo $! >"$ARGO_PID"
    for ((i = 0; i < 20; i++)); do
        url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$ARGO_LOG" 2>/dev/null | head -n1)
        [[ $url ]] && break; sleep 1
    done
    [[ -n $url ]] || { warn "获取地址失败"; return 1; }
    host=${url#https://}; ARGO_QUICK_HOST=$host; save_meta
    write_argo_links "$host" || return 1
    ok "快速隧道已启动: https://$host"; show_argo_result
}

argo_fixed() {
    section_header "固定隧道"
    argo_install || return 1
    argo_quick_running && argo_quick_stop
    ARGO_QUICK_HOST=""; rm -f "$ARGO_LINKS"
    local domain name tunnel_id ipver
    ipver=$(choose_argo_ipver) || return 1
    [[ -f /root/.cloudflared/cert.pem ]] || { "$ARGO_BIN" tunnel login || return 1; }
    domain=$(ask_domain "绑定域名（如 sb.example.com）" "")
    name="sb3-$(tr '[:upper:]' '[:lower:]' <<<"$domain" | tr '.' '-')"
    name=${name:0:40}; name=${name%-}
    "$ARGO_BIN" tunnel list 2>/dev/null | awk '{print $2}' | grep -qx "$name" ||
        "$ARGO_BIN" tunnel create "$name" >/dev/null || { warn "创建隧道失败"; return 1; }
    tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    [[ -n $tunnel_id ]] || { warn "未找到隧道"; return 1; }
    "$ARGO_BIN" tunnel route dns --overwrite-dns "$name" "$domain" >/dev/null 2>&1 || { warn "绑定域名失败"; return 1; }
    setup_argo_node "$ipver" || return 1
    ARGO_DOMAIN=$domain
    cat >"$ARGO_CFG" <<EOF
tunnel: $tunnel_id
credentials-file: /root/.cloudflared/$tunnel_id.json

ingress:
  - hostname: $domain
    service: http://localhost:$ARGO_NODE_PORT
  - service: http_status:404
EOF
    chmod 600 "$ARGO_CFG"
    argo_service
    argo_svc_start || return 1
    save_meta; write_argo_links "$domain" || return 1
    ok "固定隧道已启动: https://$domain"; show_argo_result
}

argo_status() {
    clear_screen; section_header "Argo 状态"
    [[ -x $ARGO_BIN ]] || { warn "cloudflared 未安装"; pause; return; }
    "$ARGO_BIN" tunnel list 2>/dev/null
    printf '\n  [1] 启动固定  [2] 停止全部  [3] 重启固定  [0] 返回\n'
    local a; read -rp "请选择: " a
    case $a in
    1) argo_svc_start && ok "已启动" ;;
    2) unit_ctl stop "$SB_ARGO_SERVICE"; argo_quick_stop; ok "已停止" ;;
    3) unit_ctl stop "$SB_ARGO_SERVICE"; sleep 1; argo_svc_start && ok "已重启" ;;
    0 | "") return ;;
    esac
    pause
}

argo_delete_tunnel() {
    clear_screen; section_header "删除 Argo 隧道"
    [[ -x $ARGO_BIN ]] || { warn "cloudflared 未安装"; return; }
    "$ARGO_BIN" tunnel list 2>/dev/null
    local name current_id del_id; read -rp "隧道名称: " name
    [[ -n $name ]] || return
    confirm "确认删除隧道 $name？" || return
    current_id=$(awk '/^tunnel:/{print $2; exit}' "$ARGO_CFG" 2>/dev/null)
    del_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
    "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
    if [[ -n $current_id && $current_id == "$del_id" ]]; then
        unit_ctl stop "$SB_ARGO_SERVICE"; rm -f "$ARGO_CFG"; ARGO_DOMAIN=""; save_meta
        argo_quick_running || rm -f "$ARGO_LINKS"
    fi
    ok "已删除隧道: $name"
}

argo_uninstall() {
    clear_screen; section_header "卸载 Argo"
    confirm "卸载 Argo？" || return
    SB_UNIT_BATCH=1; SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_ARGO_SERVICE"; unit_remove "$SB_ARGO_NODE_SERVICE"
    SB_UNIT_BATCH=0; unit_remove_flush
    kill_by_exe "$ARGO_BIN" TERM; kill_by_exe "$SB_CORE" TERM; sleep 1
    kill_by_exe "$ARGO_BIN" KILL; kill_by_exe "$SB_CORE" KILL
    rm -f "$ARGO_BIN" "$ARGO_CFG" "$ARGO_LOG" "$ARGO_PID" "$ARGO_NODE_CONFIG" "$ARGO_LINKS" \
        "/run/${SB_ARGO_SERVICE}.pid" "/run/${SB_ARGO_NODE_SERVICE}.pid"
    rm -rf /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared
    ARGO_NODE_PORT=""; ARGO_NODE_UUID=""; ARGO_NODE_PATH=""; ARGO_IP_VERSION="4"; ARGO_QUICK_HOST=""; ARGO_DOMAIN=""
    save_meta; ok "Argo 已卸载"
}

argo_menu() {
    local c
    while :; do
        clear_screen; argo_header
        printf '  %s[1]%s 快速隧道        %s[4]%s 删除隧道\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 固定隧道        %s[5]%s 卸载 Argo\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 状态/启停        %s[0]%s 返回\n\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) argo_quick; pause ;; 2) argo_fixed; pause ;; 3) argo_status ;;
        4) argo_delete_tunnel; pause ;; 5) argo_uninstall; pause ;; 0 | "") return ;;
        esac
    done
}

# ---------------------------------------------------------------- 状态与元数据
vless_state() {
    if ! vless_enabled; then printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif is_running; then printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else printf '%s● 已停止%s' "$C_RED" "$C_END"; fi
}

section_header() {
    printf '\n%s------------------------------------------------%s\n  %s%s%s %s%s%s\n%s------------------------------------------------%s\n' \
        "$C_CYAN" "$C_END" "$C_BOLD" "$1" "$C_END" "$C_GREY" "${2:-}" "$C_END" "$C_CYAN" "$C_END"
}

save_meta() {
    mkdir -p "$SB_DIR" || return 1
    (
        umask 077
        local k
        for k in VLESS_PORT VLESS_UUID REALITY_SNI REALITY_PVK REALITY_PBK REALITY_SID VLESS_INSTALLED VLESS_LISTEN_V6 \
            SNELL_PORT SNELL_PSK SNELL_DNS SNELL_MODE SNELL_DNS_IP_PREFERENCE SNELL_IPV6_ENABLE SNELL_INSTALLED \
            IPV4 IPV6 V4_COUNTRY V6_COUNTRY \
            ARGO_NODE_PORT ARGO_NODE_UUID ARGO_NODE_PATH ARGO_IP_VERSION ARGO_QUICK_HOST ARGO_DOMAIN; do
            printf '%s=%q\n' "$k" "${!k}"
        done >"$SB_META.tmp"
    ) || return 1
    mv -f "$SB_META.tmp" "$SB_META"
    chmod 600 "$SB_META"
}

load_meta() {
    [[ -f $SB_META ]] || err "配置文件不存在: $SB_META"
    # shellcheck disable=SC1090
    . "$SB_META"
    : "${VLESS_PORT:=55201}" "${SNELL_PORT:=55301}" "${REALITY_SNI:=www.microsoft.com}"
    : "${VLESS_UUID:=}" "${REALITY_PVK:=}" "${REALITY_PBK:=}" "${REALITY_SID:=}" "${VLESS_INSTALLED:=1}" "${VLESS_LISTEN_V6:=0}"
    : "${SNELL_PSK:=}" "${SNELL_DNS:=}" "${SNELL_MODE:=default}"
    : "${SNELL_DNS_IP_PREFERENCE:=default}" "${SNELL_IPV6_ENABLE:=true}" "${SNELL_INSTALLED:=0}"
    : "${IPV4:=}" "${IPV6:=}" "${V4_COUNTRY:=}" "${V6_COUNTRY:=}"
    : "${ARGO_NODE_PORT:=}" "${ARGO_NODE_UUID:=}" "${ARGO_NODE_PATH:=}"
    : "${ARGO_IP_VERSION:=4}" "${ARGO_QUICK_HOST:=}" "${ARGO_DOMAIN:=}"
}

# ---------------------------------------------------------------- Snell
snell_supported() {
    local id=""
    [[ -r /etc/os-release ]] && id=$(. /etc/os-release; echo "${ID:-}")
    [[ $id == debian || $id == ubuntu ]] && [[ ${INIT:-} == systemd ]]
}

snell_enabled() { [[ ${SNELL_INSTALLED:-0} == 1 && -f $SB_SNELL_CONF && -x $SB_SNELL_BIN ]]; }

snell_check_ipv6() {
    [[ -n ${IPV6:-} ]] && valid_ipv6 "$IPV6" && return 0
    IPV6="" V6_COUNTRY=""
    if [[ ${SNELL_IPV6_ENABLE:-true} == true ]]; then
        SNELL_IPV6_ENABLE="false"
        warn "IPv6 不可用，跳过 IPv6 节点创建"
    fi
    return 1
}

gen_psk() {
    local p=""
    command -v openssl >/dev/null 2>&1 && p=$(openssl rand -base64 48 2>/dev/null | tr -dc 'A-Za-z0-9' | head -c 24)
    [[ ${#p} -lt 24 ]] && p=$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | head -c 24)
    printf '%s' "$p"
}

check_psk_for_v6() {
    local psk="$1" len=${#1}
    [[ $psk == *\"* || $psk == *\\* ]] && { tty_red "  PSK 不能包含双引号或反斜杠"; return 1; }
    ((len >= SNELL_PSK_MIN && len <= SNELL_PSK_MAX)) && return 0
    tty_red "  PSK 长度需为 ${SNELL_PSK_MIN}-${SNELL_PSK_MAX} 字节"
    return 1
}

get_latest_snell_v6_version() {
    local notes="" ver=""
    notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 6 "$SNELL_RELEASE_NOTES_URL" 2>/dev/null) ||
        notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 6 "$SNELL_RELEASE_NOTES_URL_ZH" 2>/dev/null) || notes=""
    ver=$(printf '%s' "$notes" | grep -oE "snell-server-v6\.[0-9]+\.[0-9]+[a-zA-Z0-9]*" | awk '
        {
            v = $0; sub(/^snell-server-v/, "", v); ver = v; suffix = ""
            if (match(ver, /[a-zA-Z]+[0-9]*$/)) { suffix = tolower(substr(ver, RSTART)); ver = substr(ver, 1, RSTART - 1) }
            split(ver, part, "."); stage = 3; seq = 0
            if (suffix != "") { stage = (suffix ~ /^rc/) ? 2 : 1; digits = suffix; gsub(/[^0-9]/, "", digits); if (digits != "") seq = digits + 0 }
            key = sprintf("%03d.%03d.%03d.%d.%04d", part[1], part[2], part[3], stage, seq)
            if (key > best) { best = key; bestv = v }
        }
        END { print bestv }
    ')
    [[ -n $ver ]] && printf 'v%s' "$ver" || printf '%s' "$SNELL_V6_FALLBACK"
}

install_snell_binary() {
    local resolved url tmp_dir zip arch ver_out=""
    if [[ -x $SB_SNELL_BIN ]]; then
        ver_out=$("$SB_SNELL_BIN" --v 2>&1) || ver_out=""
        [[ ${ver_out,,} == *v6* ]] && return 0
    fi
    command -v unzip >/dev/null 2>&1 || pkg_install unzip || { warn "缺少 unzip"; return 1; }
    arch=$(uname -m)
    case $arch in
    x86_64 | amd64) arch=amd64 ;; i386 | i686) arch=i386 ;; aarch64 | arm64) arch=arm64 ;;
    *) warn "Snell v6 不支持架构: $arch"; return 1 ;;
    esac
    resolved=$(get_latest_snell_v6_version)
    url="https://dl.nssurge.com/snell/snell-server-${resolved}-linux-${arch}.zip"
    tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    zip="$tmp_dir/snell.zip"
    curl -fL --retry 2 --connect-timeout 10 --max-time 120 -o "$zip" "$url" >/dev/null 2>&1 || { rm -rf "$tmp_dir"; warn "Snell 下载失败"; return 1; }
    unzip -p "$zip" snell-server >"$tmp_dir/snell-server" 2>/dev/null && [[ -s $tmp_dir/snell-server ]] || {
        rm -rf "$tmp_dir"; warn "Snell 解压失败"; return 1; }
    mkdir -p "$SB_DIR/bin"
    install -m 755 "$tmp_dir/snell-server" "$SB_SNELL_BIN"
    rm -rf "$tmp_dir"
    ver_out=$("$SB_SNELL_BIN" --v 2>&1) || { rm -f "$SB_SNELL_BIN"; return 1; }
    [[ ${ver_out,,} == *v6* ]] || { rm -f "$SB_SNELL_BIN"; return 1; }
}

conf_value() { awk -F= -v k="$2" '$1 ~ "^[[:space:]]*"k"[[:space:]]*$" {sub(/^[[:space:]]+/, "", $2); sub(/[[:space:]]+$/, "", $2); print $2; exit}' "$1" 2>/dev/null; }
conf_port() { conf_value "$1" listen | sed -n 's/.*:\([0-9][0-9]*\)$/\1/p'; }
get_conf_mode() { local m; m=$(conf_value "$1" mode); printf '%s' "${m:-default}"; }
conf_ipv6() { grep -Eq '^[[:space:]]*listen[[:space:]]*=.*(\[::\]|::0)' "$1" 2>/dev/null; }

get_system_dns() {
    local d=""
    [[ -f /etc/resolv.conf ]] && d=$(awk '/^nameserver/{printf "%s%s", (n++?",":""), $2}' /etc/resolv.conf)
    printf '%s' "${d:-1.1.1.1,8.8.8.8}"
}

write_snell_conf_file() {
    local conf_file="$1" listen="$2" psk="$3" dns="${4:-1.1.1.1,8.8.8.8}" mode="${5:-default}" pref="${6:-default}"
    mkdir -p "$(dirname "$conf_file")" || return 1
    cat >"$conf_file" <<EOF
[snell-server]
listen = $listen
psk = $psk
mode = $mode
dns-ip-preference = $pref
dns = $dns
EOF
    chmod 600 "$conf_file"
}

ensure_snell_config_dir() { mkdir -p "$SB_SNELL_DIR" && chmod 700 "$SB_SNELL_DIR"; }

write_snell_main_config() {
    [[ -n $SNELL_PSK ]] || return 1
    SNELL_DNS=${SNELL_DNS:-$(get_system_dns)}
    SNELL_MODE=${SNELL_MODE:-default}
    SNELL_DNS_IP_PREFERENCE=${SNELL_DNS_IP_PREFERENCE:-default}
    ensure_snell_config_dir || return 1
    [[ -z ${IPV6:-} || ${SNELL_IPV6_ENABLE:-false} != true ]] && SNELL_IPV6_ENABLE="false"
    local listen="0.0.0.0:${SNELL_PORT}"
    [[ $SNELL_IPV6_ENABLE == true ]] && listen="0.0.0.0:${SNELL_PORT},[::]:${SNELL_PORT}"
    write_snell_conf_file "$SB_SNELL_CONF" "$listen" "$SNELL_PSK" "$SNELL_DNS" "$SNELL_MODE" "$SNELL_DNS_IP_PREFERENCE"
    # keep multi-user confs in sync (mode / dns / ipv6 listen) so all Snell nodes stay consistent
    sync_snell_multi_user_confs
}

# Propagate main mode/DNS/preference/IPv6 listen style to every multi-user conf (PSK & port stay per-user)
sync_snell_multi_user_confs() {
    local cf port psk listen
    [[ -d $SB_SNELL_DIR ]] || return 0
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf && $cf != "$SB_SNELL_CONF" ]] || continue
        port=$(conf_port "$cf")
        psk=$(conf_value "$cf" psk)
        [[ -n $port && -n $psk ]] || continue
        listen="0.0.0.0:${port}"
        [[ ${SNELL_IPV6_ENABLE:-false} == true && -n ${IPV6:-} ]] && listen="0.0.0.0:${port},[::]:${port}"
        write_snell_conf_file "$cf" "$listen" "$psk" "${SNELL_DNS:-$(get_system_dns)}" "${SNELL_MODE:-default}" "${SNELL_DNS_IP_PREFERENCE:-default}"
    done
}

write_snell_service_unit() {
    local svc="$1" conf="$2" desc="$3"
    cat >"/etc/systemd/system/${svc}.service" <<EOF
[Unit]
Description=${desc}
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/
ExecStart=${SB_SNELL_BIN} -c ${conf}
Restart=on-failure
RestartSec=2s
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF
}

snell_restart_unit() {
    local svc=$1 i
    systemctl restart "${svc}.service" >/dev/null 2>&1 || return 1
    for ((i = 0; i < 10; i++)); do systemctl is-active --quiet "${svc}.service" && return 0; sleep 1; done
    return 1
}

snell_main_running() { service_active "$SB_SNELL_SERVICE" || pgrep -f "$SB_SNELL_BIN -c $SB_SNELL_CONF" >/dev/null 2>&1; }

snell_state() {
    if ! snell_enabled; then printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif snell_main_running; then printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else printf '%s● 已停止%s' "$C_RED" "$C_END"; fi
}

repair_snell_if_needed() {
    [[ ${SNELL_INSTALLED:-0} == 1 && -f $SB_SNELL_CONF ]] || return 0
    local unit="/etc/systemd/system/${SB_SNELL_SERVICE}.service"
    if [[ ! -f $unit ]] || grep -Eq '^(ProtectSystem=strict|ReadOnlyPaths=)' "$unit" 2>/dev/null || ! snell_main_running; then
        warn "检测到 Snell 服务需修复，正在恢复..."
        install_snell && { save_meta || true; write_outputs || true; ok "Snell 已恢复"; }
    fi
}

# ---------------------------------------------------------------- 统一节点输出
SNELL_OUT_PORTS=() SNELL_OUT_PSKS=() SNELL_OUT_MODES=() SNELL_OUT_V6=() SNELL_OUT_READY=0

load_snell_cache() {
    [[ ${SNELL_OUT_READY:-0} == 1 ]] && return 0
    SNELL_OUT_PORTS=(); SNELL_OUT_PSKS=(); SNELL_OUT_MODES=(); SNELL_OUT_V6=()
    local cf port psk mode v6
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf ]] || continue
        port=$(conf_port "$cf"); psk=$(conf_value "$cf" psk); mode=$(get_conf_mode "$cf")
        [[ -n $port && -n $psk ]] || continue
        v6=0; conf_ipv6 "$cf" && v6=1
        SNELL_OUT_PORTS+=("$port"); SNELL_OUT_PSKS+=("$psk"); SNELL_OUT_MODES+=("$mode"); SNELL_OUT_V6+=("$v6")
    done
    SNELL_OUT_READY=1
}

snell_node_name() {
    local base; base=$(node_name Snell "$1")
    [[ $2 == "$SNELL_PORT" ]] && printf '%s' "$base" || printf '%s-%s' "$base" "$2"
}

snell_link() {
    local host=$1
    [[ $host == *:* && $host != \[* ]] && host="[$host]"
    printf 'snell://%s@%s:%s?version=6&mode=%s#%s\n' \
        "$(urlencode "$3")" "$host" "$2" "$(urlencode "$4")" "$(urlencode "$5")"
}

write_outputs() {
    SNELL_OUT_READY=0
    load_snell_cache
    local has_v4=0 has_v6=0 i port psk mode nm
    [[ -n ${IPV4:-} ]] && has_v4=1
    [[ -n ${IPV6:-} ]] && has_v6=1
    local argo_host="" argo_nm="" argo_params=""
    if argo_node_enabled; then
        if argo_quick_running && [[ -n ${ARGO_QUICK_HOST:-} ]]; then argo_host="$ARGO_QUICK_HOST"
        elif [[ -n ${ARGO_DOMAIN:-} ]]; then argo_host="$ARGO_DOMAIN"
        elif [[ -f $ARGO_CFG ]]; then argo_host=$(awk '/^[[:space:]]*-[[:space:]]*hostname:/{print $3; exit}' "$ARGO_CFG"); fi
        [[ -n $argo_host ]] && argo_nm=$(argo_node_name)
    fi
    if ((has_v4 == 0 && has_v6 == 0)) || { ! vless_enabled && ! snell_enabled && [[ -z $argo_host ]]; }; then
        rm -f "$SB_LINKS" "$SB_CLASH" "$SB_SURGE" "$SB_CLIENT"
        return 0
    fi

    local tmp="$SB_LINKS.tmp"
    {
        if ((has_v4)); then
            printf '#V4\n'
            vless_enabled && vless_link "$IPV4" "$(node_name Vless v4)"
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    snell_link "$IPV4" "${SNELL_OUT_PORTS[i]}" "${SNELL_OUT_PSKS[i]}" "${SNELL_OUT_MODES[i]}" "$(snell_node_name v4 "${SNELL_OUT_PORTS[i]}")"
                done
            fi
        fi
        if ((has_v6)); then
            ((has_v4)) && printf '\n'
            printf '#V6\n'
            # only emit Vless-v6 when inbound actually listens on [::]
            vless_enabled && [[ ${VLESS_LISTEN_V6:-0} == 1 ]] && vless_link "[$IPV6]" "$(node_name Vless v6)"
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    ((SNELL_OUT_V6[i])) || continue
                    snell_link "$IPV6" "${SNELL_OUT_PORTS[i]}" "${SNELL_OUT_PSKS[i]}" "${SNELL_OUT_MODES[i]}" "$(snell_node_name v6 "${SNELL_OUT_PORTS[i]}")"
                done
            fi
        fi
        if [[ -n $argo_host ]]; then
            ((has_v4 || has_v6)) && printf '\n'
            printf '#ARGO\n'
            argo_params="encryption=none&type=ws&host=$(urlencode "$argo_host")&path=$(urlencode "$ARGO_NODE_PATH")"
            printf 'vless://%s@%s:443?security=tls&sni=%s&%s#%s\n' "$ARGO_NODE_UUID" "$argo_host" "$(urlencode "$argo_host")" "$argo_params" "$(urlencode "$argo_nm")"
            printf 'vless://%s@%s:80?security=none&%s#%s\n' "$ARGO_NODE_UUID" "$argo_host" "$argo_params" "$(urlencode "${argo_nm}-80")"
        fi
    } >"$tmp" && mv -f "$tmp" "$SB_LINKS" && chmod 600 "$SB_LINKS"

    local names=() cnodes=()
    tmp="$SB_CLASH.tmp"
    {
        cat <<'EOF'
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true
proxies:
EOF
        if ((has_v4)); then
            if vless_enabled; then
                nm=$(node_name Vless v4); names+=("$nm"); yaml_vless "$nm" "$IPV4"; cnodes+=("$(json_vless "$nm" "$IPV4")")
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    port=${SNELL_OUT_PORTS[i]}; psk=${SNELL_OUT_PSKS[i]}; mode=${SNELL_OUT_MODES[i]}; nm=$(snell_node_name v4 "$port")
                    names+=("$nm")
                    cat <<EOF
  - name: "$nm"
    type: snell
    server: "$IPV4"
    port: $port
    psk: "$(esc "$psk")"
    version: 6
    mode: "$(esc "$mode")"
    udp: true
EOF
                    cnodes+=("$(cat <<EOF
  { "type": "snell", "tag": "$nm", "server": "$IPV4", "server_port": $port, "psk": "$(esc "$psk")", "version": 6, "mode": "$(esc "$mode")" }
EOF
)")
                done
            fi
        fi
        if ((has_v6)); then
            if vless_enabled && [[ ${VLESS_LISTEN_V6:-0} == 1 ]]; then
                nm=$(node_name Vless v6); names+=("$nm"); yaml_vless "$nm" "$IPV6"; cnodes+=("$(json_vless "$nm" "$IPV6")")
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    ((SNELL_OUT_V6[i])) || continue
                    port=${SNELL_OUT_PORTS[i]}; psk=${SNELL_OUT_PSKS[i]}; mode=${SNELL_OUT_MODES[i]}; nm=$(snell_node_name v6 "$port")
                    names+=("$nm")
                    cat <<EOF
  - name: "$nm"
    type: snell
    server: "$IPV6"
    port: $port
    psk: "$(esc "$psk")"
    version: 6
    mode: "$(esc "$mode")"
    udp: true
EOF
                    cnodes+=("$(cat <<EOF
  { "type": "snell", "tag": "$nm", "server": "$IPV6", "server_port": $port, "psk": "$(esc "$psk")", "version": 6, "mode": "$(esc "$mode")" }
EOF
)")
                done
            fi
        fi
        # Argo nodes (VLESS+WS) — keep exports consistent with links.txt
        if [[ -n $argo_host && -n $ARGO_NODE_UUID && -n $ARGO_NODE_PATH ]]; then
            nm="${argo_nm:-$(argo_node_name)}"
            names+=("$nm")
            cat <<EOF
  - name: "$nm"
    type: vless
    server: "$argo_host"
    port: 443
    uuid: "$ARGO_NODE_UUID"
    network: ws
    tls: true
    servername: "$argo_host"
    client-fingerprint: chrome
    ws-opts:
      path: "$ARGO_NODE_PATH"
      headers:
        Host: "$argo_host"
    udp: true
EOF
            cnodes+=("$(cat <<EOF
  { "type": "vless", "tag": "$nm", "server": "$argo_host", "server_port": 443, "uuid": "$ARGO_NODE_UUID", "tls": { "enabled": true, "server_name": "$argo_host", "utls": { "enabled": true, "fingerprint": "chrome" } }, "transport": { "type": "ws", "path": "$ARGO_NODE_PATH", "headers": { "Host": "$argo_host" } } }
EOF
)")
            nm="${argo_nm:-$(argo_node_name)}-80"
            names+=("$nm")
            cat <<EOF
  - name: "$nm"
    type: vless
    server: "$argo_host"
    port: 80
    uuid: "$ARGO_NODE_UUID"
    network: ws
    tls: false
    ws-opts:
      path: "$ARGO_NODE_PATH"
      headers:
        Host: "$argo_host"
    udp: true
EOF
            cnodes+=("$(cat <<EOF
  { "type": "vless", "tag": "$nm", "server": "$argo_host", "server_port": 80, "uuid": "$ARGO_NODE_UUID", "transport": { "type": "ws", "path": "$ARGO_NODE_PATH", "headers": { "Host": "$argo_host" } } }
EOF
)")
        fi
        printf 'proxy-groups:\n  - name: PROXY\n    type: select\n    proxies:\n'
        for nm in "${names[@]}"; do printf '      - "%s"\n' "$nm"; done
        printf '      - DIRECT\nrules:\n  - MATCH,PROXY\n'
    } >"$tmp" && mv -f "$tmp" "$SB_CLASH" && chmod 600 "$SB_CLASH"

    if snell_enabled; then
        tmp="$SB_SURGE.tmp"
        {
            if ((has_v4)); then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    nm=$(snell_node_name v4 "${SNELL_OUT_PORTS[i]}")
                    printf '%s = snell, %s, %s, psk = %s, version = 6, mode = %s, reuse = true, tfo = true\n' \
                        "$nm" "$IPV4" "${SNELL_OUT_PORTS[i]}" "${SNELL_OUT_PSKS[i]}" "${SNELL_OUT_MODES[i]}"
                done
            fi
            if ((has_v6)); then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    ((SNELL_OUT_V6[i])) || continue
                    nm=$(snell_node_name v6 "${SNELL_OUT_PORTS[i]}")
                    printf '%s = snell, [%s], %s, psk = %s, version = 6, mode = %s, reuse = true, tfo = true\n' \
                        "$nm" "$IPV6" "${SNELL_OUT_PORTS[i]}" "${SNELL_OUT_PSKS[i]}" "${SNELL_OUT_MODES[i]}"
                done
            fi
        } >"$tmp" && mv -f "$tmp" "$SB_SURGE" && chmod 600 "$SB_SURGE"
    else
        rm -f "$SB_SURGE"
    fi

    local tags="" nodes
    for nm in "${names[@]}"; do [[ -n $tags ]] && tags+=","; tags+="\"$nm\""; done
    nodes=$(join_commas "${cnodes[@]}")
    tmp="$SB_CLIENT.tmp"
    cat >"$tmp" <<EOF
{
  "log": { "level": "info", "timestamp": true },
  "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
  "outbounds": [
    { "type": "selector", "tag": "PROXY", "outbounds": [$tags], "default": "${names[0]}" },
$nodes,
    { "type": "direct", "tag": "direct" }
  ],
  "route": { "final": "PROXY", "auto_detect_interface": true }
}
EOF
    mv -f "$tmp" "$SB_CLIENT" && chmod 600 "$SB_CLIENT"
}

show_result() {
    [[ -s $SB_LINKS ]] || { warn "当前没有可用的节点配置"; return 0; }
    echo; echo "========== 分享链接 =========="; cat "$SB_LINKS"
    echo; echo "========== 文件位置 =========="
    echo "分享链接: $SB_LINKS"
    [[ -f $SB_CLASH ]] && echo "Clash YAML: $SB_CLASH"
    [[ -f $SB_CLIENT ]] && echo "sing-box JSON: $SB_CLIENT"
    [[ -f $SB_SURGE ]] && echo "Surge(Snell): $SB_SURGE"
    [[ -s $ARGO_LINKS ]] && echo "Argo 节点: $ARGO_LINKS"
    echo "配置目录: $SB_DIR"; echo
}

# ---------------------------------------------------------------- 防火墙
fw_protos() { case "$1" in tcp | udp) printf '%s' "$1" ;; *) printf 'tcp udp' ;; esac; }

open_port() {
    local port=$1 protos p; protos=$(fw_protos "${2:-tcp}")
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi 'Status: active'; then
        for p in $protos; do ufw allow "${port}/${p}" >/dev/null 2>&1 || true; done; return 0
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do firewall-cmd --permanent --add-port="${port}/${p}" >/dev/null 2>&1 || true; done
        firewall-cmd --reload >/dev/null 2>&1 || true; return 0
    fi
    local t changed=0
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        "$t" -L INPUT -n >/dev/null 2>&1 || continue
        for p in $protos; do
            "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 || {
                "$t" -I INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 && changed=1; }
        done
    done
    if ((changed)) && command -v iptables-save >/dev/null 2>&1; then
        [[ ! -d /etc/iptables ]] && { mkdir -p /etc/iptables 2>/dev/null || true; : >"$SB_DIR/.fw_iptables_dir_created"; }
        [[ ! -e /etc/iptables/rules.v4 ]] && : >"$SB_DIR/.fw_iptables_v4_created"
        iptables-save >/etc/iptables/rules.v4 2>/dev/null || true
        if command -v ip6tables-save >/dev/null 2>&1; then
            [[ ! -e /etc/iptables/rules.v6 ]] && : >"$SB_DIR/.fw_iptables_v6_created"
            ip6tables-save >/etc/iptables/rules.v6 2>/dev/null || true
        fi
    fi
}

close_port() {
    local port=$1 protos p; [[ -n $port ]] || return 0; protos=$(fw_protos "${2:-tcp}")
    if command -v ufw >/dev/null 2>&1; then
        for p in $protos; do ufw delete allow "${port}/${p}" >/dev/null 2>&1 || true; done
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do firewall-cmd --permanent --remove-port="${port}/${p}" >/dev/null 2>&1 || true; done
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    local t p_ok=0
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        for p in $protos; do
            while "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1; do
                "$t" -D INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 && p_ok=1 || break
            done
        done
    done
    if ((p_ok)); then
        command -v iptables-save >/dev/null 2>&1 && iptables-save >/etc/iptables/rules.v4 2>/dev/null || true
        command -v ip6tables-save >/dev/null 2>&1 && ip6tables-save >/etc/iptables/rules.v6 2>/dev/null || true
    fi
}

port_in_use() {
    case $1 in
    tcp) port_listening tcp "$2" ;;
    udp) port_listening udp "$2" ;;
    *) port_listening tcp "$2" || port_listening udp "$2" ;;
    esac
}

# ---------------------------------------------------------------- 交互参数与安装
ask_port() {
    local label=$1 def=$2 other=${3:-} proto=${4:-tcp} p
    while :; do
        p=$(ask "$label" "$def")
        valid_port "$p" || { tty_red "  端口无效（1-65535）"; continue; }
        p=$((10#$p))
        if [[ -n $other && $p == "$other" ]]; then tty_red "  端口不能与其他协议相同"
        elif port_in_use "$proto" "$p"; then tty_red "  端口 $p 已被占用"
        else printf '%s' "$p"; return 0; fi
    done
}

prompt_snell_dns() {
    local v IFS=, item ok_dns
    while :; do
        v=$(ask "Snell DNS 服务器（逗号分隔，回车用系统 DNS）" "${1:-}")
        [[ -z $v ]] && { SNELL_DNS=$(get_system_dns); return 0; }
        v="${v//[[:space:]]/}"
        ok_dns=1
        for item in $v; do
            if ! valid_ipv4 "$item" && ! valid_ipv6 "$item"; then
                ok_dns=0; break
            fi
        done
        ((ok_dns)) && { SNELL_DNS=$v; return 0; }
        tty_red "  DNS 格式无效，请输入逗号分隔的 IPv4/IPv6 地址"
    done
}

select_snell_mode() {
    local def="1"; case "${1:-}" in unshaped) def="2" ;; unsafe-raw) def="3" ;; esac
    printf '\n  1) default  2) unshaped  3) unsafe-raw\n'
    while :; do
        case $(ask "加密模式 [1-3]" "$def") in
        1) SNELL_MODE="default"; return 0 ;;
        2) SNELL_MODE="unshaped"; return 0 ;;
        3) SNELL_MODE="unsafe-raw"; return 0 ;;
        *) tty_red "  请输入 1-3" ;;
        esac
    done
}

select_snell_dns_preference() {
    local def="1"
    case "${1:-}" in prefer-ipv4) def="2" ;; prefer-ipv6) def="3" ;; ipv4-only) def="4" ;; ipv6-only) def="5" ;; esac
    printf '\n  1) default  2) prefer-ipv4  3) prefer-ipv6  4) ipv4-only  5) ipv6-only\n'
    while :; do
        case $(ask "DNS 偏好 [1-5]" "$def") in
        1) SNELL_DNS_IP_PREFERENCE="default"; return 0 ;;
        2) SNELL_DNS_IP_PREFERENCE="prefer-ipv4"; return 0 ;;
        3) SNELL_DNS_IP_PREFERENCE="prefer-ipv6"; return 0 ;;
        4) SNELL_DNS_IP_PREFERENCE="ipv4-only"; return 0 ;;
        5) SNELL_DNS_IP_PREFERENCE="ipv6-only"; return 0 ;;
        *) tty_red "  请输入 1-5" ;;
        esac
    done
}

prompt_snell_params() {
    prompt_snell_dns "${SNELL_DNS:-}"
    if [[ -n ${IPV6:-} ]] && valid_ipv6 "$IPV6"; then
        case $(ask "Snell 启用 IPv6 监听? [Y/n]" "Y") in
        [nN] | [nN][oO]) SNELL_IPV6_ENABLE="false" ;;
        *) SNELL_IPV6_ENABLE="true" ;;
        esac
    else
        SNELL_IPV6_ENABLE="false"
        warn "IPv6 不可用，跳过 IPv6 节点创建"
    fi
    select_snell_mode "${SNELL_MODE:-default}"
    select_snell_dns_preference "${SNELL_DNS_IP_PREFERENCE:-}"
}

apply_config() {
    snell_enabled && { write_snell_main_config || return 1; }
    # svc_restart calls write_config with best listen mode and sets VLESS_LISTEN_V6
    vless_enabled && { svc_restart || return 1; }
    save_meta || true
    write_outputs || return 1
    if snell_enabled; then
        snell_restart_unit "$SB_SNELL_SERVICE" || return 1
        local u svc
        for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
            [[ -f $u ]] || continue
            svc=${u##*/}; svc=${svc%.service}
            snell_restart_unit "$svc" || true
        done
    fi
}

commit_change() {
    save_meta || return 1
    apply_config && { ok "已修改并重启"; return 0; }
    warn "应用失败"
    return 1
}

restore_snell_after_failed_commit() {
    save_meta >/dev/null 2>&1 || true
    write_snell_main_config >/dev/null 2>&1 || true
    snell_restart_unit "$SB_SNELL_SERVICE" || true
    write_outputs >/dev/null 2>&1 || true
}

install_snell() {
    local prev=${SNELL_INSTALLED:-0}
    snell_supported || { warn "Snell 仅支持 Debian / Ubuntu + systemd"; return 1; }
    valid_port "${SNELL_PORT:-}" || { warn "Snell 端口无效"; return 1; }
    vless_enabled && [[ $SNELL_PORT == "$VLESS_PORT" ]] && { warn "Snell 端口不能与 Vless 相同"; return 1; }
    snell_check_ipv6 || true
    install_snell_binary || return 1
    ensure_snell_config_dir || return 1
    [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
    write_snell_main_config || return 1
    write_snell_service_unit "$SB_SNELL_SERVICE" "$SB_SNELL_CONF" "sb3 Snell Proxy Service (v6)"
    systemctl daemon-reload >/dev/null 2>&1 || return 1
    systemctl enable "${SB_SNELL_SERVICE}.service" >/dev/null 2>&1 || true
    open_port "$SNELL_PORT" both
    if ! snell_restart_unit "$SB_SNELL_SERVICE" || ! wait_port tcp "$SNELL_PORT"; then
        if [[ ${SNELL_IPV6_ENABLE:-false} == true ]]; then
            SNELL_IPV6_ENABLE="false"
            write_snell_main_config && snell_restart_unit "$SB_SNELL_SERVICE" && wait_port tcp "$SNELL_PORT" || {
                SNELL_INSTALLED=$prev; return 1; }
        else
            SNELL_INSTALLED=$prev; return 1
        fi
    fi
    SNELL_INSTALLED=1
    save_meta || true
}

do_install() {
    local snell_failed=0
    check_root; detect_pm; detect_arch; detect_init; ensure_deps
    mkdir -p "$SB_DIR/bin" "$SB_LOG" || err "创建目录失败"
    chmod 711 "$SB_DIR" 2>/dev/null || true
    install_self

    if [[ -f $SB_META ]]; then
        load_meta
        refresh_ips || true
        [[ -n $IPV4 || -n $IPV6 ]] || err "无法获取公网 IP"
        if [[ ${SNELL_INSTALLED:-0} != 1 && ${SNELL_INSTALLED:-0} != 3 ]]; then
            need_tty
            SNELL_PORT=$(ask_port "Snell 端口" "${SNELL_PORT:-55301}" "$(vless_enabled && echo "$VLESS_PORT")" both)
            prompt_snell_params
        fi
    else
        refresh_ips || err "无法获取公网 IP"
        need_tty
        VLESS_PORT=$(ask_port "Vless 端口" "55201" "" tcp)
        REALITY_SNI=$(ask_domain "Vless SNI" "www.microsoft.com")
        SNELL_PORT=$(ask_port "Snell 端口" "55301" "$VLESS_PORT" both)
        prompt_snell_params
        SNELL_INSTALLED=0
    fi

    [[ -x $SB_CORE ]] || install_core
    if vless_enabled; then
        [[ -n $VLESS_UUID ]] || VLESS_UUID=$(gen_uuid)
        [[ -n $REALITY_PVK && -n $REALITY_PBK ]] || gen_reality
        [[ -n ${REALITY_SID:-} ]] || REALITY_SID=$(gen_short_id)
    fi
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
        SNELL_DNS=${SNELL_DNS:-$(get_system_dns)}
    fi
    save_meta || err "保存配置失败"

    vless_enabled && { install_vless && ok "Vless 安装完成" || err "Vless 安装失败"; }
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        install_snell && ok "Snell 安装完成" || { warn "Snell 安装失败"; snell_supported && snell_failed=1; }
    fi
    # persist listen flags (VLESS_LISTEN_V6) set during svc_restart
    save_meta || true
    write_outputs || warn "客户端配置生成失败"
    remove_old_shortcuts
    # REALITY 需要服务端能访问握手目标，否则客户端会连上端口但握手失败
    if vless_enabled && [[ -n $REALITY_SNI ]]; then
        if ! curl -fsS --connect-timeout 4 --max-time 6 -o /dev/null "https://${REALITY_SNI}" 2>/dev/null \
            && ! curl -fsS --connect-timeout 4 --max-time 6 -o /dev/null "https://${REALITY_SNI}:443" 2>/dev/null; then
            warn "无法访问 REALITY 握手目标 https://${REALITY_SNI} ，Vless 可能全部不可用，请更换 SNI（菜单 3）"
        fi
    fi
    warn "请确认云厂商安全组已放行 TCP ${VLESS_PORT}（Vless）与 TCP/UDP ${SNELL_PORT}（Snell）"
    show_result
    return "$snell_failed"
}

# ---------------------------------------------------------------- 修改 / 增删 / 多用户
change_port() {
    local var=$1 other=$2 proto=$3 v old=${!var}
    read -rp "新端口: " v
    valid_port "$v" || { warn "端口无效"; pause; return; }
    v=$((10#$v))
    [[ $v == "$old" ]] && { ok "端口未改变"; pause; return; }
    [[ -n $other && $v == "$other" ]] && { warn "端口冲突"; pause; return; }
    port_in_use "$proto" "$v" && { warn "端口 $v 已被占用"; pause; return; }
    printf -v "$var" '%s' "$v"
    commit_change && { close_port "$old" "$proto"; open_port "$v" "$proto"; }
    pause
}

modify_snell() {
    snell_enabled || { warn "Snell 未安装"; pause; return; }
    local c old
    while :; do
        clear_screen; section_header "Snell" "配置"
        printf '  [1] 端口 %s  [2] PSK  [3] DNS %s  [4] 模式 %s  [5] IPv6 %s  [0] 返回\n\n' \
            "$SNELL_PORT" "$SNELL_DNS" "$SNELL_MODE" "$SNELL_IPV6_ENABLE"
        read -rp "请选择: " c
        case $c in
        1) change_port SNELL_PORT "$(vless_enabled && echo "$VLESS_PORT")" both ;;
        2)
            old=$SNELL_PSK
            local new_psk
            new_psk=$(ask "新 PSK（回车随机生成）" "")
            if [[ -z $new_psk ]]; then
                SNELL_PSK=$(gen_psk)
            elif check_psk_for_v6 "$new_psk"; then
                SNELL_PSK=$new_psk
            else
                pause; continue
            fi
            commit_change || { SNELL_PSK=$old; restore_snell_after_failed_commit; }
            pause
            ;;
        3)
            old=$SNELL_DNS; prompt_snell_dns "$old"
            commit_change || { SNELL_DNS=$old; restore_snell_after_failed_commit; }
            pause
            ;;
        4)
            old=$SNELL_MODE; select_snell_mode "$old"
            commit_change || { SNELL_MODE=$old; restore_snell_after_failed_commit; }
            pause
            ;;
        5)
            old=$SNELL_IPV6_ENABLE
            [[ $old == true ]] && SNELL_IPV6_ENABLE="false" || { snell_check_ipv6 && SNELL_IPV6_ENABLE="true" || SNELL_IPV6_ENABLE="false"; }
            commit_change || { SNELL_IPV6_ENABLE=$old; restore_snell_after_failed_commit; }
            pause
            ;;
        0 | "") return ;;
        esac
    done
}

modify_menu() {
    local c
    while :; do
        clear_screen; section_header "修改配置"
        printf '  %s[1]%s Vless (%s/tcp)    %s[2]%s Snell (%s/tcp+udp)    %s[0]%s 返回\n\n' \
            "$C_GREEN" "$C_END" "$VLESS_PORT" "$C_GREEN" "$C_END" "$SNELL_PORT" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in 1) modify_vless ;; 2) modify_snell ;; 0 | "") return ;; esac
    done
}

show_info() {
    echo "Vless: $(vless_state) (${VLESS_PORT}/tcp)"
    echo "Snell: $(snell_state) (${SNELL_PORT}/tcp+udp, ${SNELL_MODE})"
    echo "sing-box: ${SB_CORE_VER:-$(core_ver)}"
    [[ -f $SB_LINKS ]] || write_outputs
    show_result
    show_argo_result 2>/dev/null || true
}

regenerate() {
    vless_enabled || snell_enabled || { warn "没有可重新生成的配置"; pause; return; }
    confirm "重新生成 UUID/密钥/PSK 并重启？" || return
    refresh_ips || true
    vless_enabled && { VLESS_UUID=$(gen_uuid); gen_reality; REALITY_SID=$(gen_short_id); }
    snell_enabled && { snell_check_ipv6 || true; SNELL_PSK=$(gen_psk); }
    save_meta; apply_config && { ok "已重新生成"; show_result; } || warn "应用失败"
    pause
}

add_vless() {
    vless_enabled && { warn "Vless 已存在"; pause; return; }
    need_tty
    VLESS_PORT=$(ask_port "Vless 端口" "55201" "$(snell_enabled && echo "$SNELL_PORT")" tcp)
    REALITY_SNI=$(ask_domain "Vless SNI" "www.microsoft.com")
    [[ -x $SB_CORE ]] || install_core
    VLESS_UUID=$(gen_uuid); gen_reality; REALITY_SID=$(gen_short_id); VLESS_INSTALLED=1; save_meta
    install_vless && { write_outputs; ok "Vless 添加完成"; show_result; } || {
        remove_vless_files; VLESS_INSTALLED=0; VLESS_UUID=""; REALITY_PVK=""; REALITY_PBK=""; REALITY_SID=""; save_meta; write_outputs; warn "Vless 添加失败"; }
    pause
}

add_snell() {
    snell_enabled && { warn "Snell 已安装"; pause; return; }
    need_tty; refresh_ips || true
    SNELL_PORT=$(ask_port "Snell 端口" "55301" "$(vless_enabled && echo "$VLESS_PORT")" both)
    prompt_snell_params; SNELL_PSK=$(gen_psk); SNELL_INSTALLED=0; save_meta
    install_snell && { write_outputs; ok "Snell 安装完成"; show_result; } || { write_outputs 2>/dev/null || true; warn "Snell 安装失败"; }
    pause
}

remove_snell_files() {
    local u svc port
    SB_UNIT_BATCH=1; SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_SNELL_SERVICE"
    for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $u ]] || continue
        svc=${u##*/}; svc=${svc%.service}; unit_remove "$svc"
    done
    SB_UNIT_BATCH=0; unit_remove_flush
    kill_by_exe "$SB_SNELL_BIN" TERM; sleep 1; kill_by_exe "$SB_SNELL_BIN" KILL
    for u in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $u ]] || continue
        port=$(conf_port "$u"); [[ -n $port ]] && close_port "$port" both
    done
    rm -rf "$SB_SNELL_DIR" /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service.d 2>/dev/null || true
}

remove_snell() {
    snell_enabled || { warn "Snell 未安装"; pause; return; }
    confirm "删除 Snell 及全部多用户配置与服务？" || return
    remove_snell_files
    SNELL_INSTALLED=3; SNELL_PSK=""; save_meta; write_outputs
    ok "Snell 已删除"; pause
}

addremove_menu() {
    local c
    while :; do
        clear_screen; section_header "增删配置"
        printf '  %s[1]%s 添加 Vless  %s\n' "$C_GREEN" "$C_END" "$(vless_state)"
        printf '  %s[2]%s 添加 Snell  %s\n' "$C_GREEN" "$C_END" "$(snell_state)"
        printf '  %s[3]%s 删除 Vless\n  %s[4]%s 删除 Snell\n  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in 1) add_vless ;; 2) add_snell ;; 3) remove_vless ;; 4) remove_snell ;; 0 | "") return ;; esac
    done
}

snell_list_users() {
    echo; echo "=== 当前 Snell 用户 ==="
    local cf idx=0
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf ]] || continue
        if [[ $cf == "$SB_SNELL_CONF" ]]; then echo "主用户: 端口=$(conf_port "$cf") mode=$(get_conf_mode "$cf")"
        else idx=$((idx + 1)); echo "用户 ${idx}: 端口=$(conf_port "$cf") mode=$(get_conf_mode "$cf")"; fi
    done
}

snell_add_user() {
    snell_enabled || { warn "请先安装 Snell"; pause; return; }
    local port psk new_conf svc listen
    port=$(ask_port "新用户端口" "" "$VLESS_PORT" both)
    if [[ -f "${SB_SNELL_DIR}/snell-${port}.conf" || $port == "$SNELL_PORT" ]]; then
        warn "端口 $port 已被现有 Snell 用户占用"; pause; return
    fi
    psk=$(gen_psk)
    new_conf="${SB_SNELL_DIR}/snell-${port}.conf"
    svc="${SB_SNELL_SERVICE}-${port}"
    listen="0.0.0.0:${port}"
    [[ ${SNELL_IPV6_ENABLE:-false} == true && -n ${IPV6:-} ]] && listen="0.0.0.0:${port},[::]:${port}"
    write_snell_conf_file "$new_conf" "$listen" "$psk" "$SNELL_DNS" "$SNELL_MODE" "$SNELL_DNS_IP_PREFERENCE" || return
    write_snell_service_unit "$svc" "$new_conf" "sb3 Snell Proxy Service (Port ${port}, v6)"
    systemctl daemon-reload >/dev/null 2>&1; systemctl enable "${svc}.service" >/dev/null 2>&1 || true
    snell_restart_unit "$svc" || { unit_remove "$svc"; rm -f "$new_conf"; warn "启动失败"; pause; return; }
    open_port "$port" both; write_outputs
    ok "已添加用户 端口=${port} PSK=${psk}"; pause
}

snell_delete_user() {
    snell_list_users
    local p user_conf svc; read -rp "删除端口号: " p
    valid_port "$p" || { warn "无效端口"; pause; return; }
    [[ $p == "$SNELL_PORT" ]] && { warn "主用户请在「增删配置」中删除"; pause; return; }
    user_conf="${SB_SNELL_DIR}/snell-${p}.conf"
    [[ -f $user_conf ]] || { warn "用户不存在"; pause; return; }
    svc="${SB_SNELL_SERVICE}-${p}"
    unit_remove "$svc"; rm -f "$user_conf"
    close_port "$p" both; write_outputs; ok "已删除"; pause
}

snell_multi_user_menu() {
    local c
    while :; do
        clear_screen; section_header "Snell 多用户管理"
        printf '  %s[1]%s 查看用户  %s[2]%s 添加用户  %s[3]%s 删除用户  %s[0]%s 返回\n\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in 1) snell_list_users; pause ;; 2) snell_add_user ;; 3) snell_delete_user ;; 0 | "") return ;; esac
    done
}

# ---------------------------------------------------------------- 彻底卸载
delete_all() {
    local ans p svc
    echo -e "${C_RED}${C_BOLD}警告: 将彻底删除 sb3 脚本、服务、配置、防火墙放行与凭据。${C_END}"
    read -rp "确认删除? [y/N]: " ans
    [[ $ans == [yY] || $ans == [yY][eE][sS] || $ans == yes ]] || { echo "已取消"; return; }
    [[ -f $SB_META ]] && load_meta

    SB_UNIT_BATCH=1; SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_SERVICE"; unit_remove "$SB_SNELL_SERVICE"
    unit_remove "$SB_ARGO_SERVICE"; unit_remove "$SB_ARGO_NODE_SERVICE"
    for p in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $p ]] || continue
        svc=${p##*/}; svc=${svc%.service}; unit_remove "$svc"
    done
    SB_UNIT_BATCH=0; unit_remove_flush

    kill_by_exe "$SB_CORE" TERM; kill_by_exe "$SB_SNELL_BIN" TERM; kill_by_exe "$ARGO_BIN" TERM; sleep 1
    kill_by_exe "$SB_CORE" KILL; kill_by_exe "$SB_SNELL_BIN" KILL; kill_by_exe "$ARGO_BIN" KILL

    close_port "$VLESS_PORT" tcp; close_port "$SNELL_PORT" both
    rm -f "$SB_BIN" /usr/bin/sb3 /usr/local/bin/sb3.sh /etc/systemd/system/sb3*.service
    rm -rf /etc/systemd/system/sb3*.service.d "$SB_DIR" /var/log/sb3 \
        /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared /root/.config/cloudflared /usr/local/etc/cloudflared
    rm -rf "${TMPDIR:-/tmp}"/sb3.* 2>/dev/null || true
    remove_old_shortcuts
    [[ -f $SB_DIR/.fw_iptables_v4_created ]] && rm -f /etc/iptables/rules.v4
    [[ -f $SB_DIR/.fw_iptables_v6_created ]] && rm -f /etc/iptables/rules.v6
    [[ -f $SB_DIR/.fw_iptables_dir_created ]] && rmdir /etc/iptables 2>/dev/null || true
    local self; self=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]:-$0}")
    rm -f -- "$self" /root/sb3.sh /tmp/sb3.sh "$PWD/sb3.sh" 2>/dev/null || true
    ok "卸载完成"
    exit 0
}

# ---------------------------------------------------------------- 主菜单（左 1-4，右 5-7）
menu() {
    local c
    while :; do
        clear_screen
        printf '\n  %s%ssb3%s %s%s%s · sing-box %s\n' "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$SB_VER" "$C_END" "${SB_CORE_VER:-未知}"
        printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
        printf '  %s[1]%s 更新脚本        %s[5]%s 重新生成配置\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 配置信息        %s[6]%s Argo 管理\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 修改配置        %s[7]%s Snell 多用户\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[4]%s 增删配置\n' "$C_GREEN" "$C_END"
        printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
        printf '  %s[88]%s 删除脚本       %s[0]%s 退出脚本\n\n' "$C_RED" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) update_script; pause ;;
        2) show_info; pause ;;
        3) modify_menu ;;
        4) addremove_menu ;;
        5) regenerate ;;
        6) argo_menu ;;
        7) snell_multi_user_menu ;;
        88) delete_all ;;
        0 | "") echo "已退出"; return ;;
        esac
    done
}

main() {
    check_root
    case ${1:-} in
    -v | --version) echo "sb3 $SB_VER"; return ;;
    install | --install) do_install; return $? ;;
    esac

    if [[ ! -f $SB_META || ! -x $SB_CORE ]]; then
        do_install
        return $?
    fi

    detect_pm; detect_arch; detect_init
    load_meta
    install_self
    repair_snell_if_needed
    SB_CORE_VER=$(core_ver)
    if [[ (-n $IPV4 && -z $V4_COUNTRY) || (-n $IPV6 && -z $V6_COUNTRY) ]]; then
        refresh_ips && save_meta && write_outputs >/dev/null 2>&1 || true
    fi
    menu
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
