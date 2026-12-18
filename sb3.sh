#!/usr/bin/env bash
# sb3 - 轻量 sing-box (Vless) + Snell v6 + Cloudflare Argo 管理脚本
# Author: flyto23
# License: GPL-3.0

SB_VER="v2.2.4"
SB_REPO="flyto23/sb3"
SB_RAW="https://raw.githubusercontent.com/${SB_REPO}/main/sb3.sh"
SB_API="https://api.github.com/repos/${SB_REPO}/contents/sb3.sh?ref=main"
SB_CORE_FALLBACK="v1.14.9"

# 所有程序、配置、日志、导出文件统一放在这个目录
SB_DIR="${SB_DIR:-/etc/sb3}"
SB_CORE="$SB_DIR/bin/sing-box"
SB_CONFIG="$SB_DIR/config.json"
SB_META="$SB_DIR/meta.conf"
SB_LINKS="$SB_DIR/links.txt"
SB_CLASH="$SB_DIR/clash.yaml"
SB_CLIENT="$SB_DIR/sing-box.json"
SB_SURGE="$SB_DIR/surge.conf"
SB_LOG="$SB_DIR/log"
SB_INSTALL_LOG="$SB_LOG/install.log"
SB_CACHE_DIR="$SB_DIR/.cache"
SB_BIN="/usr/local/bin/sb3"
SB_SERVICE="sb3"
SB_SNELL_SERVICE="sb3-snell"
SB_ARGO_SERVICE="sb3-argo"
SB_ARGO_NODE_SERVICE="sb3-argo-node"

# Snell
SB_SNELL_BIN="$SB_DIR/bin/snell-server"
SB_SNELL_DIR="$SB_DIR/snell"
SB_SNELL_CONF="$SB_SNELL_DIR/snell-main.conf"
SB_SNELL_USER="snell"
SB_SNELL_GROUP="snell"
SB_CORE_VER=""
SB_GOMEMLIMIT=""
SB_MEM_TOTAL_MB=0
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
    C_RED=$'\033[31m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_CYAN=$'\033[36m'
    C_GREY=$'\033[90m'
    C_BOLD=$'\033[1m'
    C_END=$'\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_CYAN='' C_GREY='' C_BOLD='' C_END=''
fi

err() {
    echo -e "${C_RED}错误:${C_END} $*" >&2
    exit 1
}

info() { echo -e "${C_CYAN}$*${C_END}"; }
ok() { echo -e "${C_GREEN}$*${C_END}"; }
warn() { echo -e "${C_YELLOW}$*${C_END}"; }

# 简短阶段提示同时写入安装日志；被 OOM/断网终止后可据此定位并续跑
mark() {
    local msg="$*"
    if [[ -d $SB_LOG ]]; then
        printf '%s %s\n' "$(date '+%F %T')" "$msg" >>"$SB_INSTALL_LOG" 2>/dev/null || true
    fi
    [[ ${SB_QUIET:-0} == 1 ]] || info "$msg"
}

pause() {
    echo
    read -rp "按回车继续..." _
}

clear_screen() {
    [[ -t 1 ]] && clear 2>/dev/null
    return 0
}

confirm() {
    local a
    read -rp "$1 [y/N]: " a
    [[ $a == [yY] || $a == yes ]]
}

check_root() {
    [[ ${EUID:-$(id -u)} -eq 0 ]] || err "请使用 root 运行"
}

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

tty_print() {
    printf '%s\n' "$*" >/dev/tty 2>/dev/null || printf '%s\n' "$*" >&2
}

tty_red() {
    local msg="${C_RED}$*${C_END}"
    printf '%b\n' "$msg" >/dev/tty 2>/dev/null || printf '%b\n' "$msg" >&2
}

need_tty() {
    [[ -r /dev/tty || -t 0 ]] || err "需要交互终端，请下载脚本后执行：bash sb3.sh"
}

ask() {
    local input def="${2:-}"
    input=$(read_tty "$1${def:+ [$def]}: ")
    if [[ -z $input && -n $def ]]; then
        tty_print "  → 已采用默认值：$def"
    fi
    printf '%s' "${input:-$def}"
}

ask_domain() {
    local v
    while :; do
        v=$(ask "$1" "$2")
        if [[ -z $v ]]; then
            tty_red "  域名不能为空"
            continue
        fi
        v="${v#http://}"
        v="${v#https://}"
        v="${v%%/*}"
        if valid_domain "$v"; then
            printf '%s' "$v"
            return 0
        fi
        tty_red "  请输入有效域名，例如 example.com"
    done
}

detect_pm() {
    PM=""
    local c
    for c in apt-get dnf yum zypper apk; do
        if command -v "$c" >/dev/null 2>&1; then
            PM=$c
            break
        fi
    done
}

run_with_timeout() {
    local seconds=$1
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$seconds" "$@"
    else
        "$@"
    fi
}

pkg_install() {
    [[ $PM ]] || err "未找到可用的包管理器"
    local apt_opts=(-o DPkg::Lock::Timeout=60 -o Dpkg::Use-Pty=0)
    local apt_env=(env DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none)
    case $PM in
    apt-get)
        if run_with_timeout "${SB_APT_TIMEOUT:-300}" "${apt_env[@]}" apt-get "${apt_opts[@]}" \
            install -y -qq --no-install-recommends "$@" >/dev/null 2>&1; then
            return 0
        fi
        mark "依赖安装未完成，正在更新软件源索引后重试..."
        run_with_timeout "${SB_APT_UPDATE_TIMEOUT:-180}" "${apt_env[@]}" apt-get "${apt_opts[@]}" \
            update -qq >/dev/null 2>&1 || return 1
        run_with_timeout "${SB_APT_TIMEOUT:-300}" "${apt_env[@]}" apt-get "${apt_opts[@]}" \
            install -y -qq --no-install-recommends "$@" >/dev/null 2>&1
        ;;
    dnf | yum)
        run_with_timeout "${SB_APT_TIMEOUT:-300}" "$PM" install -y "$@" >/dev/null 2>&1
        ;;
    zypper)
        run_with_timeout "${SB_APT_TIMEOUT:-300}" zypper --non-interactive install -y "$@" >/dev/null 2>&1
        ;;
    apk)
        run_with_timeout "${SB_APT_TIMEOUT:-300}" apk add "$@" >/dev/null 2>&1 && return 0
        run_with_timeout "${SB_APT_UPDATE_TIMEOUT:-180}" apk update >/dev/null 2>&1 || return 1
        run_with_timeout "${SB_APT_TIMEOUT:-300}" apk add "$@" >/dev/null 2>&1
        ;;
    esac
}

ensure_deps() {
    local need=() c
    for c in curl tar; do
        command -v "$c" >/dev/null 2>&1 || need+=("$c")
    done
    if ! command -v ss >/dev/null 2>&1 && ! command -v netstat >/dev/null 2>&1; then
        case $PM in
        apt-get | zypper | apk) need+=(iproute2) ;;
        dnf | yum) need+=(iproute) ;;
        esac
    fi
    if [[ ! -f /etc/ssl/certs/ca-certificates.crt && ! -f /etc/pki/tls/certs/ca-bundle.crt ]]; then
        need+=(ca-certificates)
    fi
    if [[ ${#need[@]} -gt 0 ]]; then
        mark "正在安装缺失依赖: ${need[*]}（可能需要几十秒）..."
        pkg_install "${need[@]}" || err "依赖安装失败，请手动安装: ${need[*]}"
    fi
    command -v curl >/dev/null 2>&1 || err "缺少 curl"
    command -v tar >/dev/null 2>&1 || err "缺少 tar"
}

detect_arch() {
    case $(uname -m) in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64 | armv8*) ARCH=arm64 ;;
    armv7l | armv7) ARCH=armv7 ;;
    *) err "暂不支持此架构: $(uname -m)（仅支持 amd64 / arm64 / armv7）" ;;
    esac
}

# 小于 512MB 内存的机器给 Go 版 sing-box 设置软内存上限，降低被 OOM 终止的概率
detect_memory_profile() {
    local meminfo="${1:-/proc/meminfo}" kb="" limit
    SB_GOMEMLIMIT=""
    SB_MEM_TOTAL_MB=0
    [[ -r $meminfo ]] || return 0
    kb=$(awk '/^MemTotal:/{print $2; exit}' "$meminfo" 2>/dev/null) || kb=""
    [[ $kb =~ ^[0-9]+$ ]] || return 0
    SB_MEM_TOTAL_MB=$((kb / 1024))
    if ((SB_MEM_TOTAL_MB > 0 && SB_MEM_TOTAL_MB < 512)); then
        limit=$((SB_MEM_TOTAL_MB / 4))
        ((limit < 24)) && limit=24
        ((limit > 128)) && limit=128
        SB_GOMEMLIMIT="${limit}MiB"
    fi
    return 0
}

detect_init() {
    if command -v systemctl >/dev/null 2>&1; then
        INIT=systemd
    elif command -v rc-service >/dev/null 2>&1; then
        INIT=openrc
    else
        err "需要 systemd 或 OpenRC"
    fi
}

# ---------------------------------------------------------------- 下载 / 安装
http_get() {
    local url=$1 out=${2:-}
    local opts=(--retry 2 --retry-delay 2 --connect-timeout 10 --max-time "${SB_DOWNLOAD_TIMEOUT:-900}" --speed-time 30 --speed-limit 512)
    if [[ $out ]]; then
        curl -fsSL "${opts[@]}" -o "$out" "$url"
    else
        curl -fsSL "${opts[@]}" "$url"
    fi
}

fetch_script() {
    local out=$1
    if curl -fsSL --compressed --retry 2 --retry-delay 2 --connect-timeout 8 --max-time 60 \
        -H "Accept: application/vnd.github.raw" \
        -H "User-Agent: sb3-script" \
        "$SB_API" -o "$out"; then
        return 0
    fi
    curl -fsSL --compressed --retry 2 --retry-delay 2 --connect-timeout 8 --max-time 60 \
        -o "$out" "${SB_RAW}?v=$(date +%s)"
}

# 带硬超时、低速保护、失败保留断点的下载；重跑同一命令即可续传
download_file() {
    local url=$1 out=$2 label=$3 max_time=${4:-${SB_DOWNLOAD_TIMEOUT:-900}}
    local rc attempt_fresh=0 tty_progress=0
    local -a resume_args=()
    local -a net_args=(-4)
    local -a progress_args=(--no-progress-meter)
    if [[ -t 2 || ${SB_FORCE_PROGRESS:-0} == 1 ]]; then
        tty_progress=1
        progress_args=(--progress-bar)
    fi
    mkdir -p "$(dirname "$out")" || return 1
    while :; do
        resume_args=()
        if [[ -s $out ]]; then
            resume_args=(-C -)
            mark "检测到未完成的${label}下载，正在断点续传..."
        else
            mark "正在下载${label}（超时 ${max_time}s；中断后重跑可续传）..."
        fi
        # 优先 IPv4 + HTTP/1.1，避开部分 NAT/隧道 IPv6 慢速或 HTTP/2 卡顿
        local -a curl_args=(-fL --http1.1 --retry 3 --retry-delay 2 --retry-max-time "$max_time"
            --connect-timeout 10 --max-time "$max_time" --speed-time 30 --speed-limit 512
            "${net_args[@]}" "${progress_args[@]}" "${resume_args[@]}" -o "$out" "$url")
        if ((tty_progress)); then
            curl "${curl_args[@]}" >/dev/null
        else
            curl "${curl_args[@]}" >/dev/null 2>&1
        fi
        rc=$?
        ((rc == 0)) && return 0
        # 6/7 通常是 IPv4 不可达；自动回退到系统默认网络（含纯 IPv6 环境）
        if ((rc == 6 || rc == 7)) && ((${#net_args[@]} > 0)); then
            warn "IPv4 下载连接失败，改走系统默认网络重试..."
            net_args=()
            continue
        fi
        # 33/36 表示服务器不支持该 Range 续传，删除残余后本次从头重下一次
        if ((${#resume_args[@]} > 0)) && ((rc == 33 || rc == 36)) && ((attempt_fresh == 0)); then
            warn "${label} 的断点续传不被服务器支持，改为重新下载..."
            rm -f "$out"
            attempt_fresh=1
            continue
        fi
        return 1
    done
}

install_core() {
    local ver tmp url libc="" cache="" need_download=1
    ver=$SB_CORE_FALLBACK
    [[ $PM == apk ]] && libc="-musl"
    url="https://github.com/SagerNet/sing-box/releases/download/${ver}/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    cache="$SB_CACHE_DIR/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    if [[ -s $cache ]] && tar -tzf "$cache" >/dev/null 2>&1; then
        need_download=0
        mark "复用已下载完整的 sing-box 安装包..."
    fi
    if ((need_download)) && ! download_file "$url" "$cache" "sing-box ${ver} (${ARCH}${libc})" "${SB_DOWNLOAD_TIMEOUT:-900}"; then
        err "sing-box 下载失败；未完成文件已保留，重新运行脚本会尝试断点续传"
    fi
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || err "mktemp 失败"
    if ! tar -xzf "$cache" -C "$tmp" --strip-components=1; then
        rm -rf "$tmp"
        rm -f "$cache"
        err "解压 sing-box 失败，已清理损坏的缓存，请重新运行"
    fi
    mkdir -p "$SB_DIR/bin"
    mv -f "$tmp/sing-box" "$SB_CORE" || {
        rm -rf "$tmp"
        err "安装 sing-box 失败"
    }
    chmod 755 "$SB_CORE"
    rm -rf "$tmp"
    rm -f "$cache"
    rmdir "$SB_CACHE_DIR" 2>/dev/null || true
    "$SB_CORE" version >/dev/null 2>&1 || err "sing-box 无法运行"
}

core_ver() {
    [[ -x $SB_CORE ]] || {
        echo "未安装"
        return
    }
    "$SB_CORE" version 2>/dev/null | head -n1 | awk '{print $3}'
}

install_self() {
    local src="" tmp="" real
    if [[ -f $0 && $0 != /dev/fd/* && $0 != /proc/*/fd/* ]]; then
        src=$(readlink -f "$0" 2>/dev/null || echo "$0")
    else
        tmp=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || err "mktemp 失败"
        fetch_script "$tmp" || {
            rm -f "$tmp"
            err "下载脚本失败: $SB_RAW"
        }
        src=$tmp
    fi
    real=$(readlink -f "$SB_DIR/sb3.sh" 2>/dev/null || echo "$SB_DIR/sb3.sh")
    if [[ $src != "$real" && $src != "$SB_DIR/sb3.sh" ]]; then
        cp -f "$src" "$SB_DIR/sb3.sh" || err "写入脚本失败"
    fi
    chmod 755 "$SB_DIR/sb3.sh"
    mkdir -p /usr/local/bin
    [[ -d $SB_BIN && ! -L $SB_BIN ]] && err "$SB_BIN 是目录，请先处理"
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    [[ -n $tmp ]] && rm -f "$tmp"
    return 0
}

clean_alias_file() {
    local f=$1
    [[ -f $f ]] || return 0
    sed -i \
        -e '/^[[:space:]]*alias[[:space:]]\+sb3=/d' \
        -e '/^[[:space:]]*alias[[:space:]]\+sing-box=/d' \
        -e '/^[[:space:]]*alias[[:space:]]\+suoha=/d' \
        "$f" 2>/dev/null
}

remove_old_shortcuts() {
    local f
    for f in /usr/local/bin/sing-box /usr/bin/sing-box /usr/local/bin/suoha /usr/bin/suoha; do
        [[ -L $f ]] && rm -f "$f" && continue
        if [[ -f $f ]] && head -c 2 "$f" 2>/dev/null | grep -q '^#!'; then
            rm -f "$f"
        fi
    done
    for f in /root/.bashrc /root/.bash_profile /root/.bash_login /root/.profile /root/.zshrc; do
        clean_alias_file "$f"
    done
}

# ---------------------------------------------------------------- 公网 IP
valid_ipv4() {
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS=. a
    for a in $1; do
        ((10#$a >= 0 && 10#$a <= 255)) || return 1
    done
    return 0
}

valid_ipv6() {
    [[ $1 == *:* ]] || return 1
    [[ $1 =~ ^[0-9a-fA-F:]+$ ]] || return 1
    [[ $1 == fe80* || $1 == ::1 ]] && return 1
    return 0
}

fetch_geo() {
    local v=$1 ip cc out u key val raw
    for u in https://www.cloudflare.com/cdn-cgi/trace https://one.one.one.one/cdn-cgi/trace; do
        out=$(curl -"$v" -fsS --connect-timeout 3 --max-time 5 "$u" 2>/dev/null) || continue
        ip="" cc=""
        # trace 响应逐行 key=value，纯 Bash 解析，避免为每次探测启动 sed/tr/head
        while IFS='=' read -r key val; do
            case $key in
            ip) ip=${val//[[:space:]]/} ;;
            loc) cc=${val//[[:space:]]/} ;;
            esac
        done <<<"$out"
        cc=${cc,,}
        if [[ $v == 4 ]] && valid_ipv4 "$ip"; then
            [[ $cc =~ ^[a-z]{2}$ ]] || cc=""
            printf '%s %s' "$ip" "$cc"
            return 0
        fi
        if [[ $v == 6 ]] && valid_ipv6 "$ip"; then
            [[ $cc =~ ^[a-z]{2}$ ]] || cc=""
            printf '%s %s' "${ip%%\%*}" "$cc"
            return 0
        fi
    done
    if [[ $v == 4 ]]; then
        raw=$(curl -4 -fsS --connect-timeout 3 --max-time 5 https://api.ipify.org 2>/dev/null) || raw=""
        ip=${raw//[[:space:]]/}
        valid_ipv4 "$ip" && printf '%s xx' "$ip"
    else
        raw=$(curl -6 -fsS --connect-timeout 3 --max-time 5 https://api6.ipify.org 2>/dev/null) || raw=""
        ip=${raw//[[:space:]]/}
        valid_ipv6 "$ip" && printf '%s xx' "${ip%%\%*}"
    fi
}

refresh_ips() {
    local tmp p4 p6 geo probe_v6=1 v6addrs=""
    IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
    mark "正在探测公网 IP（IPv4 / IPv6 并行）..."
    # 本机根本没有全局 IPv6 地址时直接跳过 v6 外网探测，不浪费超时等待
    if command -v ip >/dev/null 2>&1; then
        v6addrs=$(ip -6 addr show scope global 2>/dev/null) || v6addrs=""
        [[ $v6addrs == *inet6* ]] || probe_v6=0
    fi
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    # IPv4 与 IPv6 并行探测，低配小机不必串行等两个超时
    (fetch_geo 4 >"$tmp/v4") &
    p4=$!
    if ((probe_v6)); then
        (fetch_geo 6 >"$tmp/v6") &
        p6=$!
    fi
    wait "$p4" 2>/dev/null || true
    if ((probe_v6)); then
        wait "$p6" 2>/dev/null || true
    fi
    geo=""
    IFS= read -r geo <"$tmp/v4" 2>/dev/null || true
    if [[ -n $geo ]]; then
        read -r IPV4 V4_COUNTRY <<<"$geo"
    fi
    if ((probe_v6)); then
        geo=""
        IFS= read -r geo <"$tmp/v6" 2>/dev/null || true
        if [[ -n $geo ]]; then
            read -r IPV6 V6_COUNTRY <<<"$geo"
        fi
    fi
    rm -rf "$tmp"
    [[ -z ${IPV4:-} && -z ${IPV6:-} ]] && return 1
    return 0
}

gen_uuid() {
    if [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    else
        "$SB_CORE" generate uuid
    fi
}

gen_reality() {
    local out
    out=$("$SB_CORE" generate reality-keypair) || err "生成 REALITY 密钥失败"
    REALITY_PVK=$(sed -n 's/^PrivateKey:[[:space:]]*//p' <<<"$out")
    REALITY_PBK=$(sed -n 's/^PublicKey:[[:space:]]*//p' <<<"$out")
    [[ -n $REALITY_PVK && -n $REALITY_PBK ]] || err "解析 REALITY 密钥失败"
}

esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

urlencode() {
    local s="$1" i c out="" LC_ALL=C
    for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        case "$c" in
        [a-zA-Z0-9.~_-]) out+="$c" ;;
        *)
            printf -v c '%%%02X' "'$c"
            out+="$c"
            ;;
        esac
    done
    printf '%s' "$out"
}

valid_port() {
    [[ $1 =~ ^[0-9]+$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535))
}

valid_domain() {
    [[ $1 =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $1 == *.* ]]
}

valid_uuid() {
    [[ $1 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}

vless_enabled() {
    [[ ${VLESS_INSTALLED:-1} == 1 ]]
}

write_config() {
    local tmp="$SB_CONFIG.tmp" listen="0.0.0.0"
    [[ -n $IPV6 ]] && listen="::"
    mkdir -p "$SB_LOG"
    cat >"$tmp" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true,
    "output": "$SB_LOG/access.log"
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless",
      "listen": "$listen",
      "listen_port": $VLESS_PORT,
      "users": [
        {
          "uuid": "$VLESS_UUID",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "$REALITY_SNI",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "$REALITY_SNI",
            "server_port": 443
          },
          "private_key": "$REALITY_PVK",
          "short_id": [""]
        }
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
    if [[ ${SB_SKIP_CHECK:-0} != 1 ]]; then
        if ! "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1; then
            cat "$SB_DIR/.check.log" >&2
            rm -f "$tmp" "$SB_DIR/.check.log"
            err "sing-box 配置校验失败"
        fi
        rm -f "$SB_DIR/.check.log"
    fi
    mv -f "$tmp" "$SB_CONFIG"
    chmod 600 "$SB_CONFIG"
}

node_name() {
    local proto=$1 ver=$2 cc
    if [[ $ver == v4 ]]; then
        cc=${V4_COUNTRY:-}
    else
        cc=${V6_COUNTRY:-}
    fi
    [[ -n $cc ]] || cc=xx
    printf '%s-%s-%s' "$(printf '%s' "$cc" | tr '[:upper:]' '[:lower:]')" "$proto" "$ver"
}

vless_link() {
    printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&type=tcp#%s\n' \
        "$VLESS_UUID" "$1" "$VLESS_PORT" "$REALITY_SNI" "$(urlencode "$REALITY_PBK")" "$2"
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
    reality-opts:
      public-key: "$REALITY_PBK"
      short-id: ""
EOF
}

json_vless() {
    cat <<EOF
  {
    "type": "vless",
    "tag": "$1",
    "server": "$2",
    "server_port": $VLESS_PORT,
    "uuid": "$VLESS_UUID",
    "flow": "xtls-rprx-vision",
    "tls": {
      "enabled": true,
      "server_name": "$REALITY_SNI",
      "utls": {
        "enabled": true,
        "fingerprint": "chrome"
      },
      "reality": {
        "enabled": true,
        "public_key": "$REALITY_PBK",
        "short_id": ""
      }
    }
  }
EOF
}

join_commas() {
    local first=1 x
    for x in "$@"; do
        if ((first)); then
            printf '%s' "$x"
            first=0
        else
            printf ',\n%s' "$x"
        fi
    done
}

proc_running() {
    local exe=$1 pid real
    for pid in $(pgrep -f "$exe" 2>/dev/null); do
        [[ -d /proc/$pid ]] || continue
        real=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
        real=${real% (deleted)}
        [[ $real == "$exe" ]] && return 0
    done
    return 1
}

kill_by_exe() {
    local exe=$1 sig=${2:-TERM} pid real
    for pid in $(pgrep -f "$exe" 2>/dev/null); do
        [[ -d /proc/$pid ]] || continue
        real=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
        real=${real% (deleted)}
        [[ $real == "$exe" ]] && kill -s "$sig" "$pid" 2>/dev/null
    done
}

kill_by_pattern() {
    local pat=$1 sig=${2:-TERM} pid
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        kill -s "$sig" "$pid" 2>/dev/null
    done
}

service_active() {
    local name=$1
    if [[ $INIT == systemd ]] && systemctl is-active --quiet "${name}.service" 2>/dev/null; then
        return 0
    fi
    if [[ $INIT == openrc ]] && rc-service "$name" status >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

is_running() {
    service_active "$SB_SERVICE" || pgrep -f "$SB_CORE run -c $SB_CONFIG" >/dev/null 2>&1
}

argo_fixed_running() {
    service_active "$SB_ARGO_SERVICE" || pgrep -f "$ARGO_BIN.*--config $ARGO_CFG" >/dev/null 2>&1
}

argo_quick_running() {
    [[ -f $ARGO_PID ]] || return 1
    local pid
    pid=$(cat "$ARGO_PID" 2>/dev/null)
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null
}

argo_running() {
    argo_fixed_running || argo_quick_running
}

argo_node_running() {
    service_active "$SB_ARGO_NODE_SERVICE" || pgrep -f "$SB_CORE run -c $ARGO_NODE_CONFIG" >/dev/null 2>&1
}

wait_running() {
    local i
    for ((i = 0; i < 5; i++)); do
        is_running && return 0
        sleep 1
    done
    return 1
}

port_check_available() {
    command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1
}

port_listening() {
    local proto=$1 port=$2 flag
    [[ $proto == udp ]] && flag="-lun" || flag="-ltn"
    if command -v ss >/dev/null 2>&1; then
        ss "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    elif command -v netstat >/dev/null 2>&1; then
        netstat "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    else
        return 1
    fi
}

wait_port() {
    local proto=$1 port=$2 i
    port_check_available || return 0
    for ((i = 0; i < 10; i++)); do
        port_listening "$proto" "$port" && return 0
        sleep 1
    done
    return 1
}

unit_ctl() {
    local action=$1 name=$2
    case $INIT in
    systemd)
        systemctl "$action" "${name}.service" >/dev/null 2>&1
        ;;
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
        if [[ ${SB_UNIT_BATCH:-0} == 1 ]]; then
            # 批量卸载时只删单元文件，最后统一 daemon-reload / reset-failed
            SB_UNIT_BATCH_DIRTY=1
        else
            systemctl reset-failed "${name}.service" >/dev/null 2>&1 || true
            systemctl daemon-reload >/dev/null 2>&1
        fi
        ;;
    openrc)
        rm -f "/etc/init.d/${name}"
        ;;
    esac
}

unit_remove_flush() {
    [[ ${SB_UNIT_BATCH_DIRTY:-0} == 1 ]] || return 0
    SB_UNIT_BATCH_DIRTY=0
    if [[ ${INIT:-} == systemd ]]; then
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl reset-failed 'sb3*' >/dev/null 2>&1 || true
    fi
    return 0
}

install_vless_service() {
    detect_memory_profile
    local goenv="" goenv_rc=""
    if [[ -n $SB_GOMEMLIMIT ]]; then
        goenv="Environment=GOMEMLIMIT=$SB_GOMEMLIMIT"
        goenv_rc="export GOMEMLIMIT=$SB_GOMEMLIMIT"
    fi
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
${goenv}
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
description="sb3 (sing-box)"
${goenv_rc}

command="$SB_CORE"
command_args="run -c $SB_CONFIG"
command_background=true
pidfile="/run/${SB_SERVICE}.pid"
output_log="$SB_LOG/access.log"
error_log="$SB_LOG/error.log"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_SERVICE}"
        unit_ctl enable "$SB_SERVICE"
        ;;
    esac
}

svc_start() {
    unit_ctl start "$SB_SERVICE"
    if ! wait_running || ! wait_port tcp "$VLESS_PORT"; then
        warn "sing-box 启动未就绪"
        [[ -f $SB_LOG/access.log ]] && tail -n 20 "$SB_LOG/access.log"
        [[ $INIT == systemd ]] && journalctl -u "${SB_SERVICE}.service" -n 20 --no-pager 2>/dev/null
        return 1
    fi
}

svc_restart() {
    if is_running; then
        unit_ctl restart "$SB_SERVICE"
    else
        svc_start
        return
    fi
    if ! wait_running || ! wait_port tcp "$VLESS_PORT"; then
        warn "sing-box 重启未就绪"
        [[ -f $SB_LOG/access.log ]] && tail -n 20 "$SB_LOG/access.log"
        return 1
    fi
}

install_vless() {
    write_config || return 1
    install_vless_service
    open_port "$VLESS_PORT" tcp
    svc_restart || return 1
    return 0
}

update_script() {
    local tmp="$SB_DIR/.sb3.new"
    info "检查更新..."
    if ! fetch_script "$tmp"; then
        rm -f "$tmp"
        warn "下载失败，请检查网络"
        return 1
    fi
    if ! bash -n "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        warn "新脚本语法校验失败，已取消更新"
        return 1
    fi
    if cmp -s "$tmp" "$SB_DIR/sb3.sh"; then
        rm -f "$tmp"
        ok "当前已是最新版本"
        return 0
    fi
    chmod 755 "$tmp"
    mv -f "$tmp" "$SB_DIR/sb3.sh"
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    remove_old_shortcuts
    ok "脚本已更新，重新输入 sb3 生效"
}

change_uuid() {
    local v
    read -rp "新 UUID: " v
    if ! valid_uuid "$v"; then
        warn "UUID 格式不正确"
        pause
        return
    fi
    VLESS_UUID=$v
    commit_change
    pause
}

change_vless_sni() {
    local v
    read -rp "新 REALITY SNI: " v
    if ! valid_domain "$v"; then
        warn "域名格式不正确"
        pause
        return
    fi
    REALITY_SNI=$v
    commit_change
    pause
}

modify_vless() {
    if ! vless_enabled; then
        warn "Vless 未安装，请先到「增删配置」中添加"
        pause
        return
    fi
    local c
    while :; do
        clear_screen
        section_header "Vless" "配置"
        printf '  %s[1]%s 端口  %s/tcp\n' "$C_GREEN" "$C_END" "$VLESS_PORT"
        printf '  %s[2]%s UUID\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s SNI   %s\n' "$C_GREEN" "$C_END" "$REALITY_SNI"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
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
    kill_by_pattern "$SB_CORE run -c $SB_CONFIG" TERM
    sleep 1
    kill_by_pattern "$SB_CORE run -c $SB_CONFIG" KILL
    close_port "$VLESS_PORT" tcp
    rm -f "$SB_CONFIG" "$SB_DIR/.check.log"
}

remove_vless() {
    if ! vless_enabled; then
        warn "Vless 未安装"
        pause
        return
    fi
    confirm "删除 Vless 配置？" || return
    remove_vless_files
    VLESS_INSTALLED=0
    VLESS_UUID=""
    REALITY_PVK=""
    REALITY_PBK=""
    save_meta
    write_outputs
    ok "Vless 已删除"
    pause
}

argo_install() {
    [[ -x $ARGO_BIN ]] && return 0
    local a
    case $ARCH in
    amd64) a=amd64 ;;
    arm64) a=arm64 ;;
    armv7) a=arm ;;
    *) warn "Argo 不支持此架构"; return 1 ;;
    esac
    mkdir -p "$SB_DIR/bin"
    info "下载 cloudflared..."
    http_get "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${a}" "$ARGO_BIN" || {
        rm -f "$ARGO_BIN"
        warn "cloudflared 下载失败"
        return 1
    }
    chmod 755 "$ARGO_BIN"
    "$ARGO_BIN" --version >/dev/null 2>&1 || {
        warn "cloudflared 无法运行"
        return 1
    }
}

argo_node_enabled() {
    [[ -n ${ARGO_NODE_PORT:-} && -n ${ARGO_NODE_UUID:-} && -n ${ARGO_NODE_PATH:-} ]]
}

argo_node_name() {
    local cc
    if [[ ${ARGO_IP_VERSION:-4} == 6 ]]; then
        cc=${V6_COUNTRY:-}
    else
        cc=${V4_COUNTRY:-}
    fi
    [[ -n $cc ]] || cc=xx
    printf '%s-Vless-v%s' "$(printf '%s' "$cc" | tr '[:upper:]' '[:lower:]')" "${ARGO_IP_VERSION:-4}"
}

pick_port() {
    local p i
    for ((i = 0; i < 50; i++)); do
        p=$((10000 + RANDOM % 50000))
        port_listening tcp "$p" && continue
        printf '%s' "$p"
        return 0
    done
    printf '%s' "$((20000 + RANDOM % 20000))"
}

argo_state() {
    if [[ ! -x $ARGO_BIN ]]; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif argo_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

argo_node_state() {
    if ! argo_node_enabled; then
        printf '%s○ 未配置%s' "$C_GREY" "$C_END"
    elif argo_node_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

argo_quick_state() {
    if argo_quick_running && [[ -n ${ARGO_QUICK_HOST:-} ]]; then
        printf '%s%s%s' "$C_GREEN" "$ARGO_QUICK_HOST" "$C_END"
    else
        printf '%s未运行%s' "$C_GREY" "$C_END"
    fi
}

argo_domain() {
    local d=${ARGO_DOMAIN:-}
    if [[ -z $d && -f $ARGO_CFG ]]; then
        d=$(awk '/^[[:space:]]*-[[:space:]]*hostname:/{print $3; exit}' "$ARGO_CFG")
    fi
    printf '%s' "${d:-未配置}"
}

argo_fixed_state() {
    local d
    d=$(argo_domain)
    if [[ $d == 未配置 ]]; then
        printf '%s%s%s' "$C_GREY" "$d" "$C_END"
    elif argo_fixed_running; then
        printf '%s%s%s' "$C_GREEN" "$d" "$C_END"
    else
        printf '%s%s%s' "$C_YELLOW" "$d" "$C_END"
    fi
}

argo_header() {
    printf '\n  %s%ssb3%s  %s·%s  %s%sArgo%s\n' \
        "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$C_END" "$C_BOLD" "$C_CYAN" "$C_END"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
    printf '  cloudflared   %s\n' "$(argo_state)"
    printf '  节点服务      %s\n' "$(argo_node_state)"
    printf '  快速隧道      %s\n' "$(argo_quick_state)"
    printf '  固定隧道      %s\n' "$(argo_fixed_state)"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
}

write_argo_node_config() {
    if ! argo_node_enabled; then
        warn "Argo 节点未配置"
        return 1
    fi
    local tmp="$ARGO_NODE_CONFIG.tmp"
    mkdir -p "$SB_LOG"
    cat >"$tmp" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true,
    "output": "$SB_LOG/argo-node.log"
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "argo-in",
      "listen": "127.0.0.1",
      "listen_port": $ARGO_NODE_PORT,
      "users": [
        {
          "name": "sb3",
          "uuid": "$ARGO_NODE_UUID",
          "flow": ""
        }
      ],
      "transport": {
        "type": "ws",
        "path": "$ARGO_NODE_PATH"
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
    if ! "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1; then
        tail -n 5 "$SB_DIR/.check.log"
        rm -f "$tmp" "$SB_DIR/.check.log"
        warn "Argo 节点配置校验失败"
        return 1
    fi
    rm -f "$SB_DIR/.check.log"
    mv -f "$tmp" "$ARGO_NODE_CONFIG"
    chmod 600 "$ARGO_NODE_CONFIG"
}

install_argo_node_service() {
    detect_memory_profile
    local goenv="" goenv_rc=""
    if [[ -n $SB_GOMEMLIMIT ]]; then
        goenv="Environment=GOMEMLIMIT=$SB_GOMEMLIMIT"
        goenv_rc="export GOMEMLIMIT=$SB_GOMEMLIMIT"
    fi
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
${goenv}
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
description="sb3 argo node (sing-box)"
${goenv_rc}

command="$SB_CORE"
command_args="run -c $ARGO_NODE_CONFIG"
command_background=true
pidfile="/run/${SB_ARGO_NODE_SERVICE}.pid"
output_log="$SB_LOG/argo-node.out.log"
error_log="$SB_LOG/argo-node.err.log"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_ARGO_NODE_SERVICE}"
        unit_ctl enable "$SB_ARGO_NODE_SERVICE"
        ;;
    esac
}

argo_node_restart() {
    if ! argo_node_enabled; then
        warn "Argo 节点未配置"
        return 1
    fi
    if argo_node_running; then
        unit_ctl restart "$SB_ARGO_NODE_SERVICE"
    else
        unit_ctl start "$SB_ARGO_NODE_SERVICE"
    fi
    if ! wait_port tcp "$ARGO_NODE_PORT"; then
        warn "Argo 节点服务启动失败"
        [[ -f $SB_LOG/argo-node.log ]] && tail -n 10 "$SB_LOG/argo-node.log"
        return 1
    fi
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
description="sb3 argo tunnel"

command="$ARGO_BIN"
command_args="--edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run"
command_background=true
pidfile="/run/${SB_ARGO_SERVICE}.pid"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_ARGO_SERVICE}"
        unit_ctl enable "$SB_ARGO_SERVICE"
        ;;
    esac
}

argo_svc_start() {
    if [[ ! -f $ARGO_CFG ]]; then
        warn "固定隧道未配置"
        return 1
    fi
    if [[ -f $ARGO_NODE_CONFIG ]]; then
        argo_node_restart || return 1
    fi
    if argo_fixed_running; then
        unit_ctl restart "$SB_ARGO_SERVICE"
    else
        unit_ctl start "$SB_ARGO_SERVICE"
    fi
    sleep 2
    if ! argo_fixed_running; then
        warn "cloudflared 启动失败"
        [[ -f $ARGO_LOG ]] && tail -n 20 "$ARGO_LOG"
        return 1
    fi
}

argo_svc_stop() {
    unit_ctl stop "$SB_ARGO_SERVICE"
}

argo_quick_stop() {
    local pid
    if argo_quick_running; then
        pid=$(cat "$ARGO_PID" 2>/dev/null)
        kill "$pid" 2>/dev/null
        rm -f "$ARGO_PID"
    fi
    if [[ -n ${ARGO_QUICK_HOST:-} ]]; then
        ARGO_QUICK_HOST=""
        save_meta
    fi
}

choose_argo_ipver() {
    local v
    while :; do
        v=$(ask "Argo 边缘 IP 版本 [4/6]" "4")
        case $v in
        4)
            printf '4'
            return 0
            ;;
        6)
            if [[ -z $IPV6 ]]; then
                tty_red "  IPv6 不可用，请选择 4"
                continue
            fi
            printf '6'
            return 0
            ;;
        *) tty_red "  请输入 4 或 6" ;;
        esac
    done
}

setup_argo_node() {
    local ipver=$1 geo
    [[ -x $SB_CORE ]] || {
        warn "sing-box 未安装"
        return 1
    }
    ARGO_IP_VERSION=$ipver
    ARGO_NODE_PORT=$(pick_port)
    ARGO_NODE_UUID=$(gen_uuid)
    [[ -n $ARGO_NODE_UUID ]] || {
        warn "生成 UUID 失败"
        return 1
    }
    ARGO_NODE_PATH="/${ARGO_NODE_UUID%%-*}"
    if [[ $ipver == 6 ]]; then
        if [[ -z $V6_COUNTRY ]]; then
            geo=$(fetch_geo 6) || geo=""
            [[ -n $geo ]] && read -r _ V6_COUNTRY <<<"$geo"
        fi
    else
        if [[ -z $V4_COUNTRY ]]; then
            geo=$(fetch_geo 4) || geo=""
            [[ -n $geo ]] && read -r _ V4_COUNTRY <<<"$geo"
        fi
    fi
    write_argo_node_config || return 1
    install_argo_node_service
    argo_node_restart || return 1
    save_meta
    return 0
}

vless_ws_link() {
    local name=$1 addr=$2 port=$3 host=$4 path=$5 security=$6 params
    params="encryption=none&security=$security&type=ws&host=$(urlencode "$host")&path=$(urlencode "$path")"
    [[ $security == tls ]] && params+="&sni=$(urlencode "$host")"
    printf 'vless://%s@%s:%s?%s#%s\n' "$ARGO_NODE_UUID" "$addr" "$port" "$params" "$(urlencode "$name")"
}

write_argo_links() {
    local host=$1 name tmp="$ARGO_LINKS.tmp"
    if [[ -z $host || -z $ARGO_NODE_UUID || -z $ARGO_NODE_PATH ]]; then
        warn "Argo 节点信息不完整"
        return 1
    fi
    name=$(argo_node_name)
    {
        echo "# Argo 节点（Vless）"
        vless_ws_link "$name" "$host" 443 "$host" "$ARGO_NODE_PATH" tls
        vless_ws_link "${name}-80" "$host" 80 "$host" "$ARGO_NODE_PATH" none
        echo "# TLS 端口可改为 2053 2083 2087 2096 8443"
        echo "# 非 TLS 端口可改为 8080 8880 2052 2082 2086 2095（Cloudflare 需关闭 Always Use HTTPS）"
    } >"$tmp"
    mv -f "$tmp" "$ARGO_LINKS"
    chmod 600 "$ARGO_LINKS"
}

show_argo_result() {
    if [[ ! -s $ARGO_LINKS ]]; then
        warn "尚未生成 Argo 节点信息"
        return 1
    fi
    echo
    echo "========== Argo 节点信息 =========="
    cat "$ARGO_LINKS"
    echo
    echo "节点文件: $ARGO_LINKS"
    echo "本地入站: 127.0.0.1:$ARGO_NODE_PORT"
    echo "=================================="
    echo
}

argo_quick() {
    section_header "快速隧道"
    argo_install || return 1
    if argo_fixed_running; then
        warn "固定隧道正在运行，请先在「状态/启停」中停止固定隧道"
        return 1
    fi
    unit_remove "$SB_ARGO_SERVICE"
    rm -f "$ARGO_CFG"
    ARGO_DOMAIN=""
    save_meta
    rm -f "$ARGO_LINKS"
    local ipver host i url
    ipver=$(choose_argo_ipver) || return 1
    if argo_quick_running; then
        kill "$(cat "$ARGO_PID")" 2>/dev/null
        rm -f "$ARGO_PID"
        sleep 1
    fi
    ARGO_QUICK_HOST=""
    save_meta
    setup_argo_node "$ipver" || return 1
    nohup "$ARGO_BIN" tunnel --url "http://localhost:$ARGO_NODE_PORT" --no-autoupdate \
        --edge-ip-version "$ipver" --protocol http2 >"$ARGO_LOG" 2>&1 &
    echo $! >"$ARGO_PID"
    info "等待 Argo 分配地址..."
    for ((i = 0; i < 20; i++)); do
        url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$ARGO_LOG" 2>/dev/null | head -n1)
        [[ $url ]] && break
        sleep 1
    done
    if [[ -z $url ]]; then
        warn "获取地址失败，查看日志: $ARGO_LOG"
        return 1
    fi
    host=${url#https://}
    ARGO_QUICK_HOST=$host
    save_meta
    write_argo_links "$host" || return 1
    ok "快速隧道已启动: https://$host"
    show_argo_result
    echo "注意：快速隧道在重启服务器或重新创建后失效"
}

argo_fixed() {
    section_header "固定隧道"
    argo_install || return 1
    if argo_quick_running; then
        warn "检测到快速隧道正在运行，已停止快速隧道"
        argo_quick_stop
    fi
    ARGO_QUICK_HOST=""
    rm -f "$ARGO_LINKS"
    save_meta
    local domain name tunnel_id ipver
    ipver=$(choose_argo_ipver) || return 1
    [[ -f /root/.cloudflared/cert.pem ]] || {
        info "首次使用，请按提示登录 Cloudflare..."
        "$ARGO_BIN" tunnel login || {
            warn "登录失败"
            return 1
        }
    }
    "$ARGO_BIN" tunnel list 2>/dev/null
    echo
    domain=$(ask_domain "绑定域名（如 sb.example.com）" "")
    [[ -n $domain ]] || {
        warn "域名不能为空"
        return 1
    }
    name="sb3-$(tr '[:upper:]' '[:lower:]' <<<"$domain" | tr '.' '-')"
    name=${name:0:40}
    name=${name%-}
    if ! "$ARGO_BIN" tunnel list 2>/dev/null | awk '{print $2}' | grep -qx "$name"; then
        "$ARGO_BIN" tunnel create "$name" >/dev/null || {
            warn "创建隧道失败"
            return 1
        }
    fi
    tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    [[ $tunnel_id ]] || {
        warn "未找到隧道"
        return 1
    }
    if [[ ! -f /root/.cloudflared/$tunnel_id.json ]]; then
        "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel create "$name" >/dev/null || {
            warn "重建隧道失败"
            return 1
        }
        tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
        [[ $tunnel_id ]] || {
            warn "重建隧道失败"
            return 1
        }
        [[ -f /root/.cloudflared/$tunnel_id.json ]] || {
            warn "隧道凭据缺失"
            return 1
        }
    fi
    "$ARGO_BIN" tunnel route dns --overwrite-dns "$name" "$domain" >/dev/null 2>&1 || {
        warn "绑定域名失败"
        return 1
    }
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
    if argo_svc_start; then
        save_meta
        write_argo_links "$domain" || return 1
        ok "固定隧道已启动: https://$domain"
        show_argo_result
    else
        warn "固定隧道启动失败"
        return 1
    fi
}

argo_status() {
    clear_screen
    section_header "Argo 状态"
    if [[ ! -x $ARGO_BIN ]]; then
        warn "cloudflared 未安装"
        pause
        return
    fi
    printf '  cloudflared: %s\n' "$(argo_state)"
    printf '  Argo 节点: %s\n' "$(argo_node_state)"
    printf '  快速隧道: %s\n' "$(argo_quick_state)"
    printf '  固定隧道: %s\n\n' "$(argo_fixed_state)"
    "$ARGO_BIN" tunnel list 2>/dev/null
    printf '\n%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
    printf '  %s[1]%s 启动固定隧道  %s[2]%s 停止全部隧道  %s[3]%s 重启固定隧道\n' \
        "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
    printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
    local a
    read -rp "请选择: " a
    case $a in
    1)
        if argo_svc_start; then ok "已启动"; fi
        ;;
    2)
        argo_svc_stop
        argo_quick_stop
        ok "已停止"
        ;;
    3)
        argo_svc_stop
        sleep 1
        if argo_svc_start; then ok "已重启"; fi
        ;;
    0 | "") return ;;
    esac
    [[ $a != 0 && $a != "" ]] && pause
}

argo_delete_tunnel() {
    clear_screen
    section_header "删除 Argo 隧道"
    if [[ ! -x $ARGO_BIN ]]; then
        warn "cloudflared 未安装"
        return
    fi
    "$ARGO_BIN" tunnel list 2>/dev/null
    local name current_id del_id
    read -rp "要删除的隧道名称: " name
    [[ -n $name ]] || return
    confirm "确认删除隧道 $name？" || return
    current_id=$(awk '/^tunnel:/{print $2; exit}' "$ARGO_CFG" 2>/dev/null)
    del_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
    "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
    if [[ -n $current_id && $current_id == "$del_id" ]]; then
        argo_svc_stop
        rm -f "$ARGO_CFG"
        ARGO_DOMAIN=""
        save_meta
        if ! argo_quick_running; then
            rm -f "$ARGO_LINKS"
        fi
    fi
    ok "已删除隧道: $name"
}

argo_uninstall() {
    local prev_batch=${SB_UNIT_BATCH:-0}
    clear_screen
    section_header "卸载 Argo"
    confirm "卸载 Argo（保留 Vless 与 Snell 主节点）？" || return
    SB_UNIT_BATCH=1
    [[ $prev_batch == 1 ]] || SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_ARGO_SERVICE"
    unit_remove "$SB_ARGO_NODE_SERVICE"
    SB_UNIT_BATCH=$prev_batch
    [[ $prev_batch == 1 ]] || unit_remove_flush
    kill_by_exe "$ARGO_BIN" TERM
    kill_by_pattern "$SB_CORE run -c $ARGO_NODE_CONFIG" TERM
    sleep 1
    kill_by_exe "$ARGO_BIN" KILL
    kill_by_pattern "$SB_CORE run -c $ARGO_NODE_CONFIG" KILL
    rm -f "$ARGO_BIN" "$ARGO_CFG" "$ARGO_LOG" "$ARGO_PID" "$ARGO_NODE_CONFIG" "$ARGO_LINKS" \
        "/run/${SB_ARGO_SERVICE}.pid" "/run/${SB_ARGO_NODE_SERVICE}.pid"
    rm -rf /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared
    ARGO_NODE_PORT=""
    ARGO_NODE_UUID=""
    ARGO_NODE_PATH=""
    ARGO_IP_VERSION="4"
    ARGO_QUICK_HOST=""
    ARGO_DOMAIN=""
    save_meta
    ok "Argo 已卸载"
}

argo_menu() {
    local c
    while :; do
        clear_screen
        argo_header
        printf '  %s[1]%s 快速隧道        %s[4]%s 删除隧道\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 固定隧道        %s[5]%s 卸载 Argo\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 状态/启停\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回主菜单\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) argo_quick; pause ;;
        2) argo_fixed; pause ;;
        3) argo_status ;;
        4) argo_delete_tunnel; pause ;;
        5) argo_uninstall; pause ;;
        0 | "") return ;;
        esac
    done
}

# ---------------------------------------------------------------- 删除
vless_state() {
    if ! vless_enabled; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif is_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

section_header() {
    local title=$1 sub=${2:-}
    printf '\n%s------------------------------------------------%s\n' "$C_CYAN" "$C_END"
    printf '  %s%s%s' "$C_BOLD" "$title" "$C_END"
    [[ -n $sub ]] && printf '  %s%s%s' "$C_GREY" "$sub" "$C_END"
    printf '\n%s------------------------------------------------%s\n' "$C_CYAN" "$C_END"
}

# ================================================================ 状态
save_meta() {
    mkdir -p "$SB_DIR" || return 1
    (
        umask 077
        {
            printf 'VLESS_PORT=%q\n' "$VLESS_PORT"
            printf 'VLESS_UUID=%q\n' "$VLESS_UUID"
            printf 'REALITY_SNI=%q\n' "$REALITY_SNI"
            printf 'REALITY_PVK=%q\n' "$REALITY_PVK"
            printf 'REALITY_PBK=%q\n' "$REALITY_PBK"
            printf 'VLESS_INSTALLED=%q\n' "$VLESS_INSTALLED"
            printf 'SNELL_PORT=%q\n' "$SNELL_PORT"
            printf 'SNELL_PSK=%q\n' "$SNELL_PSK"
            printf 'SNELL_DNS=%q\n' "$SNELL_DNS"
            printf 'SNELL_MODE=%q\n' "$SNELL_MODE"
            printf 'SNELL_DNS_IP_PREFERENCE=%q\n' "$SNELL_DNS_IP_PREFERENCE"
            printf 'SNELL_IPV6_ENABLE=%q\n' "$SNELL_IPV6_ENABLE"
            printf 'SNELL_INSTALLED=%q\n' "$SNELL_INSTALLED"
            printf 'IPV4=%q\n' "$IPV4"
            printf 'IPV6=%q\n' "$IPV6"
            printf 'V4_COUNTRY=%q\n' "$V4_COUNTRY"
            printf 'V6_COUNTRY=%q\n' "$V6_COUNTRY"
            printf 'ARGO_NODE_PORT=%q\n' "$ARGO_NODE_PORT"
            printf 'ARGO_NODE_UUID=%q\n' "$ARGO_NODE_UUID"
            printf 'ARGO_NODE_PATH=%q\n' "$ARGO_NODE_PATH"
            printf 'ARGO_IP_VERSION=%q\n' "$ARGO_IP_VERSION"
            printf 'ARGO_QUICK_HOST=%q\n' "$ARGO_QUICK_HOST"
            printf 'ARGO_DOMAIN=%q\n' "$ARGO_DOMAIN"
        } >"$SB_META.tmp"
    ) || return 1
    mv -f "$SB_META.tmp" "$SB_META"
    chmod 600 "$SB_META"
}

load_meta() {
    [[ -f $SB_META ]] || err "配置文件不存在: $SB_META"
    # shellcheck disable=SC1090
    . "$SB_META"
    : "${VLESS_PORT:=55201}" "${SNELL_PORT:=55301}"
    : "${REALITY_SNI:=www.microsoft.com}"
    : "${VLESS_UUID:=}" "${REALITY_PVK:=}" "${REALITY_PBK:=}"
    : "${VLESS_INSTALLED:=1}"
    : "${SNELL_PSK:=}" "${SNELL_DNS:=}" "${SNELL_MODE:=default}"
    : "${SNELL_DNS_IP_PREFERENCE:=default}" "${SNELL_IPV6_ENABLE:=false}"
    : "${SNELL_INSTALLED:=0}"
    : "${IPV4:=}" "${IPV6:=}" "${V4_COUNTRY:=}" "${V6_COUNTRY:=}"
    : "${ARGO_NODE_PORT:=}" "${ARGO_NODE_UUID:=}" "${ARGO_NODE_PATH:=}"
    : "${ARGO_IP_VERSION:=4}" "${ARGO_QUICK_HOST:=}" "${ARGO_DOMAIN:=}"
}

# ================================================================ Snell 基础
snell_supported() {
    local id=""
    [[ -r /etc/os-release ]] && id=$(. /etc/os-release; echo "${ID:-}")
    case $id in
    debian | ubuntu) ;;
    *) return 1 ;;
    esac
    [[ ${INIT:-} == systemd ]] || return 1
    command -v systemctl >/dev/null 2>&1 || return 1
    return 0
}

snell_enabled() {
    [[ ${SNELL_INSTALLED:-0} == 1 && -f $SB_SNELL_CONF && -x $SB_SNELL_BIN ]]
}

snell_check_ipv6() {
    if [[ -n ${IPV6:-} ]] && valid_ipv6 "$IPV6"; then
        return 0
    fi
    IPV6="" V6_COUNTRY=""
    if [[ ${SNELL_IPV6_ENABLE:-true} == true ]]; then
        SNELL_IPV6_ENABLE="false"
        warn "IPv6 不可用，跳过 IPv6 节点创建"
    fi
    return 1
}

gen_psk() {
    local p=""
    if command -v openssl >/dev/null 2>&1; then
        p=$(openssl rand -base64 48 2>/dev/null | tr -dc 'A-Za-z0-9' | head -c 24)
    fi
    if [[ ${#p} -lt 24 ]]; then
        p=$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | head -c 24)
    fi
    printf '%s' "$p"
}

check_psk_for_v6() {
    local psk="$1" len
    if [[ $psk == *\"* || $psk == *\\* ]]; then
        tty_red "  PSK 不能包含双引号或反斜杠（会影响客户端配置导出）"
        return 1
    fi
    len=$(printf '%s' "$psk" | LC_ALL=C wc -c | tr -d ' ')
    if ((len >= SNELL_PSK_MIN && len <= SNELL_PSK_MAX)); then
        return 0
    fi
    tty_red "  PSK 长度为 ${len} 字节，Snell v6 要求 ${SNELL_PSK_MIN}-${SNELL_PSK_MAX} 字节"
    return 1
}

fetch_snell_release_notes() {
    local notes=""
    notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 8 "$SNELL_RELEASE_NOTES_URL" 2>/dev/null) || notes=""
    if [[ -z $notes ]]; then
        notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 8 "$SNELL_RELEASE_NOTES_URL_ZH" 2>/dev/null) || notes=""
    fi
    printf '%s' "$notes"
}

get_latest_snell_v6_version() {
    local ver=""
    # 一次 awk 完成提取、版本排序键计算和取最大值，去掉逐版本 fork 的子进程
    ver=$(fetch_snell_release_notes | grep -oE "snell-server-v6\.[0-9]+\.[0-9]+[a-zA-Z0-9]*" | awk '
        {
            v = $0
            sub(/^snell-server-v/, "", v)
            ver = v
            suffix = ""
            if (match(ver, /[a-zA-Z]+[0-9]*$/)) {
                suffix = tolower(substr(ver, RSTART))
                ver = substr(ver, 1, RSTART - 1)
            }
            split(ver, part, ".")
            stage = 3
            seq = 0
            if (suffix != "") {
                stage = (suffix ~ /^rc/) ? 2 : 1
                digits = suffix
                gsub(/[^0-9]/, "", digits)
                if (digits != "") seq = digits + 0
            }
            key = sprintf("%03d.%03d.%03d.%d.%04d", part[1], part[2], part[3], stage, seq)
            if (key > best) {
                best = key
                bestv = v
            }
        }
        END { print bestv }
    ')
    if [[ -n $ver ]]; then
        printf 'v%s' "$ver"
    else
        printf '%s' "$SNELL_V6_FALLBACK"
    fi
}

snell_download_url_for() {
    local resolved_version="$1" arch
    arch=$(uname -m)
    case $arch in
    x86_64 | amd64) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-amd64.zip' "$resolved_version" ;;
    i386 | i686) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-i386.zip' "$resolved_version" ;;
    aarch64 | arm64) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-aarch64.zip' "$resolved_version" ;;
    *)
        warn "Snell v6 不支持当前架构: ${arch}"
        return 1
        ;;
    esac
}

# 低配机尽量不装包：已有 unzip / Python / bsdtar / busybox 时直接解压
snell_has_extractor() {
    command -v unzip >/dev/null 2>&1 && return 0
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import zipfile' >/dev/null 2>&1; then
        return 0
    fi
    command -v bsdtar >/dev/null 2>&1 && return 0
    if command -v busybox >/dev/null 2>&1 && busybox --list 2>/dev/null | grep -qx unzip; then
        return 0
    fi
    return 1
}

snell_extract_binary() {
    local zip=$1 out=$2
    if command -v unzip >/dev/null 2>&1; then
        unzip -p "$zip" snell-server >"$out" 2>/dev/null
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import sys, zipfile, shutil; src = zipfile.ZipFile(sys.argv[1]).open("snell-server"); shutil.copyfileobj(src, sys.stdout.buffer, 262144)' \
            "$zip" >"$out" 2>/dev/null
    elif command -v bsdtar >/dev/null 2>&1; then
        bsdtar -xOf "$zip" snell-server >"$out" 2>/dev/null
    elif command -v busybox >/dev/null 2>&1; then
        busybox unzip -p "$zip" snell-server >"$out" 2>/dev/null
    else
        return 127
    fi
}

install_snell_binary() {
    local resolved url tmp_dir zip cache ver_out="" arch
    if [[ -x $SB_SNELL_BIN ]]; then
        ver_out=$("$SB_SNELL_BIN" --v 2>&1) || ver_out=""
        [[ ${ver_out,,} == *v6* ]] && return 0
    fi
    if ! snell_has_extractor; then
        mark "缺少解压工具，正在安装 unzip（也可预先安装 python3/busybox 避免装包）..."
        pkg_install unzip >/dev/null 2>&1 || {
            warn "缺少 unzip，无法解压 Snell"
            return 1
        }
    fi
    if ! snell_has_extractor; then
        warn "缺少解压工具（unzip/python3/bsdtar/busybox），无法解压 Snell"
        return 1
    fi
    resolved=$(get_latest_snell_v6_version)
    url=$(snell_download_url_for "$resolved") || return 1
    arch=$(uname -m)
    cache="$SB_CACHE_DIR/snell-server-${resolved}-${arch}.zip"
    tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || {
        warn "创建临时目录失败"
        return 1
    }
    # 上次已下载完但未安装的完整压缩包可直接复用；残缺包交给 download_file 续传
    if [[ -s $cache ]] && snell_extract_binary "$cache" "$tmp_dir/snell-server" &&
        [[ -s $tmp_dir/snell-server ]]; then
        mark "复用已下载完整的 Snell 安装包..."
    else
        rm -f "$tmp_dir/snell-server"
        if ! download_file "$url" "$cache" "Snell v6 ${resolved} (${arch})" "${SB_SNELL_DOWNLOAD_TIMEOUT:-600}"; then
            rm -rf "$tmp_dir"
            warn "Snell 下载失败；未完成文件已保留，重新运行可续传"
            return 1
        fi
        # 直接从压缩包解出 snell-server，少做一次整包校验/写入
        if ! snell_extract_binary "$cache" "$tmp_dir/snell-server"; then
            rm -rf "$tmp_dir"
            rm -f "$cache"
            warn "Snell 压缩包解压失败，已清理损坏的缓存"
            return 1
        fi
    fi
    if [[ ! -s $tmp_dir/snell-server ]]; then
        rm -rf "$tmp_dir"
        rm -f "$cache"
        warn "Snell 压缩包中缺少可执行文件"
        return 1
    fi
    mkdir -p "$SB_DIR/bin"
    if ! install -m 755 "$tmp_dir/snell-server" "$SB_SNELL_BIN"; then
        rm -rf "$tmp_dir"
        warn "写入 Snell 程序失败"
        return 1
    fi
    rm -rf "$tmp_dir"
    rm -f "$cache"
    rmdir "$SB_CACHE_DIR" 2>/dev/null || true
    return 0
}

conf_value() {
    grep -E "^[[:space:]]*$2[[:space:]]*=" "$1" 2>/dev/null | head -n 1 |
        sed -e 's/^[^=]*=[[:space:]]*//' -e 's/[[:space:]]*$//'
}

conf_port() {
    conf_value "$1" listen | sed -n 's/.*:\([0-9][0-9]*\)$/\1/p'
}

conf_set() {
    local tmp rc
    tmp=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    awk -v k="$2" -v v="$3" '
        BEGIN { done = 0 }
        $0 ~ "^[[:space:]]*" k "[[:space:]]*=" && !done { print k " = " v; done = 1; next }
        { print }
        END { if (!done) print k " = " v }
    ' "$1" >"$tmp" && cat "$tmp" >"$1"
    rc=$?
    rm -f "$tmp"
    return $rc
}

get_conf_mode() {
    local mode
    mode=$(conf_value "$1" mode)
    [[ -n $mode ]] || mode="default"
    printf '%s' "$mode"
}

conf_ipv6() {
    grep -Eq '^[[:space:]]*listen[[:space:]]*=.*(\[::\]|::0)' "$1" 2>/dev/null
}

build_snell_listen() {
    local port="$1" ipv6="${2:-${SNELL_IPV6_ENABLE:-false}}"
    if [[ $ipv6 == true ]]; then
        printf '0.0.0.0:%s,[::]:%s' "$port" "$port"
    else
        printf '0.0.0.0:%s' "$port"
    fi
}

listen_replace_port() {
    printf '%s\n' "$1" | awk -v o="$2" -v n="$3" 'BEGIN { FS = OFS = "," }
        { for (i = 1; i <= NF; i++) sub(":" o "[[:space:]]*$", ":" n, $i); print }'
}

write_snell_conf_file() {
    local conf_file="$1" listen="$2" psk="$3" dns="$4" mode="$5" pref="$6"
    [[ -n $mode ]] || mode="default"
    [[ -n $pref ]] || pref="default"
    [[ -n $dns ]] || dns="1.1.1.1,8.8.8.8"
    mkdir -p "$(dirname "$conf_file")" || return 1
    {
        printf '[snell-server]\n'
        printf 'listen = %s\n' "$listen"
        printf 'psk = %s\n' "$psk"
        printf 'mode = %s\n' "$mode"
        printf 'dns-ip-preference = %s\n' "$pref"
        printf 'dns = %s\n' "$dns"
    } >"$conf_file" || return 1
    chmod 600 "$conf_file" 2>/dev/null || true
    if getent passwd "$SB_SNELL_USER" >/dev/null 2>&1 && getent group "$SB_SNELL_GROUP" >/dev/null 2>&1; then
        chown "${SB_SNELL_USER}:${SB_SNELL_GROUP}" "$conf_file" 2>/dev/null || true
    fi
    return 0
}

write_snell_main_config() {
    [[ -n $SNELL_PSK ]] || return 1
    [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
    [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
    [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    ensure_snell_config_dir || return 1
    if [[ ${IPV6:-} == "" || ${SNELL_IPV6_ENABLE:-false} != true ]]; then
        SNELL_IPV6_ENABLE="false"
    fi
    write_snell_conf_file "$SB_SNELL_CONF" "$(build_snell_listen "$SNELL_PORT" "$SNELL_IPV6_ENABLE")" \
        "$SNELL_PSK" "$SNELL_DNS" "$SNELL_MODE" "$SNELL_DNS_IP_PREFERENCE"
}

snell_conf_files() {
    local f
    [[ -f $SB_SNELL_CONF ]] && printf '%s\n' "$SB_SNELL_CONF"
    for f in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $f && $f != "$SB_SNELL_CONF" ]] || continue
        printf '%s\n' "$f"
    done
}

get_system_dns() {
    local system_dns=""
    if [[ -f /etc/resolv.conf ]]; then
        system_dns=$(grep -E '^nameserver' /etc/resolv.conf | awk '{print $2}' | tr '\n' ',' | sed 's/,$//')
        if [[ -n $system_dns ]]; then
            printf '%s' "$system_dns"
            return 0
        fi
    fi
    printf '1.1.1.1,8.8.8.8'
}

validate_dns_host() {
    local host="$1" seg old_ifs
    if [[ $host =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        old_ifs="$IFS"
        IFS='.'
        for seg in $host; do
            if (($seg > 255)); then
                IFS="$old_ifs"
                return 1
            fi
        done
        IFS="$old_ifs"
        return 0
    fi
    if [[ $host == *:* && $host =~ ^[0-9A-Fa-f:.]+$ ]]; then
        return 0
    fi
    if [[ $host =~ ^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$ ]]; then
        return 0
    fi
    return 1
}

validate_dns_input() {
    local dns_input="$1" item old_ifs
    dns_input="${dns_input//[[:space:]]/}"
    [[ -n $dns_input ]] || return 1
    old_ifs="$IFS"
    IFS=','
    for item in $dns_input; do
        if ! validate_dns_host "$item"; then
            IFS="$old_ifs"
            return 1
        fi
    done
    IFS="$old_ifs"
    return 0
}

# ================================================================ Snell 用户与服务
ensure_snell_service_user() {
    if ! getent group "$SB_SNELL_GROUP" >/dev/null 2>&1; then
        if groupadd --system "$SB_SNELL_GROUP" >/dev/null 2>&1; then
            [[ -d $SB_DIR ]] && : >"$SB_DIR/.snell_group_created"
        fi
    fi
    if ! getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        if useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin \
            --gid "$SB_SNELL_GROUP" "$SB_SNELL_USER" >/dev/null 2>&1 ||
            useradd -r -M -s /usr/sbin/nologin -g "$SB_SNELL_GROUP" "$SB_SNELL_USER" >/dev/null 2>&1; then
            [[ -d $SB_DIR ]] && : >"$SB_DIR/.snell_user_created"
        fi
    fi
    getent group "$SB_SNELL_GROUP" >/dev/null 2>&1 && getent passwd "$SB_SNELL_USER" >/dev/null 2>&1
}

ensure_snell_config_dir() {
    ensure_snell_service_user || {
        warn "创建 Snell 运行用户失败"
        return 1
    }
    mkdir -p "$SB_SNELL_DIR" || return 1
    chown "${SB_SNELL_USER}:${SB_SNELL_GROUP}" "$SB_SNELL_DIR" 2>/dev/null || true
    chmod 750 "$SB_SNELL_DIR" 2>/dev/null || true
    return 0
}

snell_remove_service_user() {
    # 只回收本脚本实际创建的用户/用户组，避免误删系统里原有的同名账号
    [[ -f $SB_DIR/.snell_user_created || -f $SB_DIR/.snell_group_created ]] || return 0
    if getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        pkill -u "$SB_SNELL_USER" >/dev/null 2>&1 || true
        if [[ -f $SB_DIR/.snell_user_created ]]; then
            userdel "$SB_SNELL_USER" >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f $SB_DIR/.snell_group_created ]] && getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        return 0
    fi
    if [[ -f $SB_DIR/.snell_group_created ]] && getent group "$SB_SNELL_GROUP" >/dev/null 2>&1; then
        groupdel "$SB_SNELL_GROUP" >/dev/null 2>&1 || true
    fi
    if [[ -f $SB_DIR/.snell_user_created ]]; then
        rm -f "/var/mail/${SB_SNELL_USER}" "/var/spool/mail/${SB_SNELL_USER}" 2>/dev/null || true
    fi
    return 0
}

write_snell_main_service() {
    ensure_snell_config_dir || return 1
    cat >"/etc/systemd/system/${SB_SNELL_SERVICE}.service" <<EOF || return 1
[Unit]
Description=sb3 Snell Proxy Service (v6)
After=network.target

[Service]
Type=simple
User=${SB_SNELL_USER}
Group=${SB_SNELL_GROUP}
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
ProtectKernelModules=yes
ReadOnlyPaths=${SB_SNELL_DIR}
LimitNOFILE=32768
ExecStart=${SB_SNELL_BIN} -c ${SB_SNELL_CONF}
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=2s
StandardOutput=journal
StandardError=journal
SyslogIdentifier=sb3-snell

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload >/dev/null 2>&1 || return 1
    systemctl enable "${SB_SNELL_SERVICE}.service" >/dev/null 2>&1 || true
    return 0
}

write_snell_user_service() {
    local port="$1" user_conf="$2" svc="${SB_SNELL_SERVICE}-${1}"
    cat >"/etc/systemd/system/${svc}.service" <<EOF || return 1
[Unit]
Description=sb3 Snell Proxy Service (Port ${port}, v6)
After=network.target

[Service]
Type=simple
User=${SB_SNELL_USER}
Group=${SB_SNELL_GROUP}
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
ProtectKernelModules=yes
ReadOnlyPaths=${SB_SNELL_DIR}
LimitNOFILE=32768
ExecStart=${SB_SNELL_BIN} -c ${user_conf}
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=2s
StandardOutput=journal
StandardError=journal
SyslogIdentifier=sb3-snell-${port}

[Install]
WantedBy=multi-user.target
EOF
    return 0
}

snell_unit_active() {
    local svc=$1
    systemctl is-active --quiet "${svc}.service" >/dev/null 2>&1
}

snell_restart_unit() {
    local svc=$1 i
    systemctl restart "${svc}.service" >/dev/null 2>&1 || return 1
    for ((i = 0; i < 10; i++)); do
        snell_unit_active "$svc" && return 0
        sleep 1
    done
    return 1
}

snell_main_running() {
    service_active "$SB_SNELL_SERVICE" || pgrep -f "$SB_SNELL_BIN -c $SB_SNELL_CONF" >/dev/null 2>&1
}

snell_state() {
    if ! snell_enabled; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif snell_main_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

# ================================================================ 统一节点输出
has_nodes() {
    [[ -n ${IPV4:-} || -n ${IPV6:-} ]] && { vless_enabled || snell_enabled; }
}

snell_node_name() {
    local ver=$1 port=$2 base
    base=$(node_name Snell "$ver")
    if [[ $port == "$SNELL_PORT" ]]; then
        printf '%s' "$base"
    else
        printf '%s-%s' "$base" "$port"
    fi
}

snell_link() {
    local addr=$1 port=$2 psk=$3 mode=$4 label=$5 host=$1
    if [[ $host == *:* && $host != \[* ]]; then
        host="[$host]"
    fi
    printf 'snell://%s@%s:%s?version=6&mode=%s#%s\n' \
        "$(urlencode "$psk")" "$host" "$port" "$(urlencode "$mode")" "$(urlencode "$label")"
}

yaml_snell() {
    cat <<EOF
  - name: "$1"
    type: snell
    server: "$2"
    port: $3
    psk: "$(esc "$4")"
    version: 6
    mode: "$(esc "$5")"
    udp: true
EOF
}

json_snell() {
    cat <<EOF
  {
    "type": "snell",
    "tag": "$1",
    "server": "$2",
    "server_port": $3,
    "psk": "$(esc "$4")",
    "version": 6,
    "mode": "$(esc "$5")"
  }
EOF
}

# Snell 配置一次读取，四种导出共用内存缓存，避免每个用户重复 fork grep/sed
SNELL_OUT_PORTS=()
SNELL_OUT_PSKS=()
SNELL_OUT_MODES=()
SNELL_OUT_V6=()
SNELL_OUT_READY=0

load_snell_cache() {
    [[ ${SNELL_OUT_READY:-0} == 1 ]] && return 0
    SNELL_OUT_PORTS=()
    SNELL_OUT_PSKS=()
    SNELL_OUT_MODES=()
    SNELL_OUT_V6=()
    local cf port psk mode v6
    while IFS= read -r cf; do
        port=$(conf_port "$cf")
        psk=$(conf_value "$cf" psk)
        mode=$(get_conf_mode "$cf")
        [[ -n $port && -n $psk ]] || continue
        v6=0
        conf_ipv6 "$cf" && v6=1
        SNELL_OUT_PORTS+=("$port")
        SNELL_OUT_PSKS+=("$psk")
        SNELL_OUT_MODES+=("$mode")
        SNELL_OUT_V6+=("$v6")
    done < <(snell_conf_files)
    SNELL_OUT_READY=1
    return 0
}

write_links() {
    local tmp="$SB_LINKS.tmp" i port psk mode
    if ! has_nodes; then
        rm -f "$SB_LINKS"
        return 0
    fi
    load_snell_cache
    {
        if [[ -n ${IPV4:-} ]]; then
            printf '#V4\n'
            if vless_enabled; then
                vless_link "$IPV4" "$(node_name Vless v4)"
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    port=${SNELL_OUT_PORTS[i]}
                    psk=${SNELL_OUT_PSKS[i]}
                    mode=${SNELL_OUT_MODES[i]}
                    snell_link "$IPV4" "$port" "$psk" "$mode" "$(snell_node_name v4 "$port")"
                done
            fi
        fi
        if [[ -n ${IPV6:-} ]]; then
            [[ -n ${IPV4:-} ]] && printf '\n'
            printf '#V6\n'
            if vless_enabled; then
                vless_link "[$IPV6]" "$(node_name Vless v6)"
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    ((SNELL_OUT_V6[i])) || continue
                    port=${SNELL_OUT_PORTS[i]}
                    psk=${SNELL_OUT_PSKS[i]}
                    mode=${SNELL_OUT_MODES[i]}
                    snell_link "$IPV6" "$port" "$psk" "$mode" "$(snell_node_name v6 "$port")"
                done
            fi
        fi
    } >"$tmp" || return 1
    mv -f "$tmp" "$SB_LINKS"
    chmod 600 "$SB_LINKS"
}

# Vless 与 Snell 都兼容 mihomo / Clash Meta 的 proxies 列表，统一放在这一个 YAML
write_clash() {
    local tmp="$SB_CLASH.tmp" i port psk mode nm
    local names=() n
    if [[ -z ${IPV4:-} && -z ${IPV6:-} ]] || { ! vless_enabled && ! snell_enabled; }; then
        rm -f "$SB_CLASH"
        return 0
    fi
    load_snell_cache
    {
        cat <<'EOF'
# generated by sb3
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true
dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query
  fake-ip-filter:
    - "+.lan"
    - "+.local"
proxies:
EOF
        if [[ -n ${IPV4:-} ]]; then
            if vless_enabled; then
                yaml_vless "$(node_name Vless v4)" "$IPV4"
                names+=("$(node_name Vless v4)")
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    port=${SNELL_OUT_PORTS[i]}
                    psk=${SNELL_OUT_PSKS[i]}
                    mode=${SNELL_OUT_MODES[i]}
                    nm=$(snell_node_name v4 "$port")
                    yaml_snell "$nm" "$IPV4" "$port" "$psk" "$mode"
                    names+=("$nm")
                done
            fi
        fi
        if [[ -n ${IPV6:-} ]]; then
            if vless_enabled; then
                yaml_vless "$(node_name Vless v6)" "$IPV6"
                names+=("$(node_name Vless v6)")
            fi
            if snell_enabled; then
                for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                    ((SNELL_OUT_V6[i])) || continue
                    port=${SNELL_OUT_PORTS[i]}
                    psk=${SNELL_OUT_PSKS[i]}
                    mode=${SNELL_OUT_MODES[i]}
                    nm=$(snell_node_name v6 "$port")
                    yaml_snell "$nm" "$IPV6" "$port" "$psk" "$mode"
                    names+=("$nm")
                done
            fi
        fi
        printf 'proxy-groups:\n'
        printf '  - name: PROXY\n'
        printf '    type: select\n'
        printf '    proxies:\n'
        for n in "${names[@]}"; do
            printf '      - "%s"\n' "$n"
        done
        printf '      - DIRECT\n\n'
        cat <<'EOF'
rules:
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
    } >"$tmp" || return 1
    mv -f "$tmp" "$SB_CLASH"
    chmod 600 "$SB_CLASH"
}

# Surge 无法使用这里的 Vless 出站格式，所以该文件只列出 Snell 节点作为附赠导出
write_surge() {
    local tmp="$SB_SURGE.tmp" i port psk mode nm
    if ! snell_enabled || [[ -z ${IPV4:-} && -z ${IPV6:-} ]]; then
        rm -f "$SB_SURGE"
        return 0
    fi
    load_snell_cache
    {
        printf '# generated by sb3 (Snell)\n'
        if [[ -n ${IPV4:-} ]]; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                port=${SNELL_OUT_PORTS[i]}
                psk=${SNELL_OUT_PSKS[i]}
                mode=${SNELL_OUT_MODES[i]}
                nm=$(snell_node_name v4 "$port")
                printf '%s = snell, %s, %s, psk = %s, version = 6, mode = %s, reuse = true, tfo = true\n' \
                    "$nm" "$IPV4" "$port" "$psk" "$mode"
            done
        fi
        if [[ -n ${IPV6:-} ]]; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                ((SNELL_OUT_V6[i])) || continue
                port=${SNELL_OUT_PORTS[i]}
                psk=${SNELL_OUT_PSKS[i]}
                mode=${SNELL_OUT_MODES[i]}
                nm=$(snell_node_name v6 "$port")
                printf '%s = snell, [%s], %s, psk = %s, version = 6, mode = %s, reuse = true, tfo = true\n' \
                    "$nm" "$IPV6" "$port" "$psk" "$mode"
            done
        fi
    } >"$tmp" || return 1
    mv -f "$tmp" "$SB_SURGE"
    chmod 600 "$SB_SURGE"
}

build_client_nodes() {
    CLIENT_NAMES=()
    CLIENT_NODES=()
    local i port psk mode nm
    load_snell_cache
    if [[ -n ${IPV4:-} ]]; then
        if vless_enabled; then
            nm=$(node_name Vless v4)
            CLIENT_NAMES+=("$nm")
            CLIENT_NODES+=("$(json_vless "$nm" "$IPV4")")
        fi
        if snell_enabled; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                port=${SNELL_OUT_PORTS[i]}
                psk=${SNELL_OUT_PSKS[i]}
                mode=${SNELL_OUT_MODES[i]}
                nm=$(snell_node_name v4 "$port")
                CLIENT_NAMES+=("$nm")
                CLIENT_NODES+=("$(json_snell "$nm" "$IPV4" "$port" "$psk" "$mode")")
            done
        fi
    fi
    if [[ -n ${IPV6:-} ]]; then
        if vless_enabled; then
            nm=$(node_name Vless v6)
            CLIENT_NAMES+=("$nm")
            CLIENT_NODES+=("$(json_vless "$nm" "$IPV6")")
        fi
        if snell_enabled; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                ((SNELL_OUT_V6[i])) || continue
                port=${SNELL_OUT_PORTS[i]}
                psk=${SNELL_OUT_PSKS[i]}
                mode=${SNELL_OUT_MODES[i]}
                nm=$(snell_node_name v6 "$port")
                CLIENT_NAMES+=("$nm")
                CLIENT_NODES+=("$(json_snell "$nm" "$IPV6" "$port" "$psk" "$mode")")
            done
        fi
    fi
}

write_singbox_client() {
    build_client_nodes
    if [[ ${#CLIENT_NAMES[@]} -eq 0 ]]; then
        rm -f "$SB_CLIENT"
        return 0
    fi
    local tmp="$SB_CLIENT.tmp" tags="" n nodes
    for n in "${CLIENT_NAMES[@]}"; do
        [[ -n $tags ]] && tags+=","
        tags+="\"$n\""
    done
    nodes=$(join_commas "${CLIENT_NODES[@]}")
    cat >"$tmp" <<EOF
{
  "log": { "level": "info", "timestamp": true },
  "dns": {
    "servers": [
      { "tag": "remote", "type": "tls", "server": "8.8.8.8" },
      { "tag": "local", "type": "udp", "server": "223.5.5.5" }
    ],
    "final": "remote"
  },
  "inbounds": [
    { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }
  ],
  "outbounds": [
    {
      "type": "selector",
      "tag": "PROXY",
      "outbounds": [$tags],
      "default": "${CLIENT_NAMES[0]}"
    },
$nodes,
    { "type": "direct", "tag": "direct" }
  ],
  "route": {
    "rules": [
      { "action": "sniff" },
      { "protocol": "dns", "action": "hijack-dns" },
      { "ip_is_private": true, "outbound": "direct" }
    ],
    "final": "PROXY",
    "auto_detect_interface": true,
    "default_domain_resolver": "local"
  }
}
EOF
    mv -f "$tmp" "$SB_CLIENT"
    chmod 600 "$SB_CLIENT"
}

write_outputs() {
    SNELL_OUT_READY=0
    load_snell_cache
    write_links || return 1
    write_clash || return 1
    write_surge || return 1
    write_singbox_client || return 1
    return 0
}

show_result() {
    if [[ ! -s $SB_LINKS ]]; then
        warn "当前没有可用的节点配置"
        return 0
    fi
    echo
    echo "========== 分享链接 =========="
    cat "$SB_LINKS"
    echo
    echo "========== 文件位置 =========="
    echo "分享链接: $SB_LINKS"
    [[ -f $SB_CLASH ]] && echo "Clash YAML: $SB_CLASH"
    [[ -f $SB_CLIENT ]] && echo "sing-box JSON: $SB_CLIENT"
    [[ -f $SB_SURGE ]] && echo "Surge(Snell): $SB_SURGE"
    [[ -s $ARGO_LINKS ]] && echo "Argo 节点: $ARGO_LINKS"
    echo "配置目录: $SB_DIR"
    echo "=============================="
    echo
}

# ================================================================ 防火墙（统一放行/回收）
fw_protos() {
    case "$1" in
    tcp | udp) printf '%s' "$1" ;;
    *) printf 'tcp udp' ;;
    esac
}

fw_iptables_save() {
    command -v iptables-save >/dev/null 2>&1 || return 0
    if [[ ! -d /etc/iptables ]]; then
        mkdir -p /etc/iptables 2>/dev/null || return 0
        [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_dir_created"
    fi
    if [[ ! -e /etc/iptables/rules.v4 ]]; then
        [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_v4_created"
    fi
    iptables-save >/etc/iptables/rules.v4 2>/dev/null || true
    if command -v ip6tables-save >/dev/null 2>&1; then
        if [[ ! -e /etc/iptables/rules.v6 ]]; then
            [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_v6_created"
        fi
        ip6tables-save >/etc/iptables/rules.v6 2>/dev/null || true
    fi
    return 0
}

fw_iptables_open() {
    local port=$1 protos=$2 changed=false t p
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        "$t" -L INPUT -n >/dev/null 2>&1 || continue
        for p in $protos; do
            if ! "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
                "$t" -I INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 && changed=true
            fi
        done
    done
    [[ $changed == true ]] && fw_iptables_save
    return 0
}

fw_iptables_close() {
    local port=$1 protos=$2 changed=false t p
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        for p in $protos; do
            while "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1; do
                "$t" -D INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 || break
                changed=true
            done
        done
    done
    [[ $changed == true ]] && fw_iptables_save
    return 0
}

fw_nft_save() {
    command -v nft >/dev/null 2>&1 || return 0
    [[ -f /etc/nftables.conf ]] || return 0
    nft list ruleset >/etc/nftables.conf 2>/dev/null || true
    if command -v systemctl >/dev/null 2>&1 && ! systemctl is-enabled --quiet nftables >/dev/null 2>&1; then
        if systemctl enable nftables >/dev/null 2>&1; then
            [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_nftables_enabled"
        fi
    fi
    return 0
}

fw_nft_input_chains() {
    nft -a list ruleset 2>/dev/null | awk -v skip_ipt="$1" '
        $1 == "table" { family = $2; table = $3; gsub(/[{}]/, "", table) }
        $1 == "chain" { chain = $2; gsub(/[{}]/, "", chain); in_chain = 1; next }
        in_chain && /type filter/ && /hook input/ {
            if (!(skip_ipt == "1" && (family == "ip" || family == "ip6") && table == "filter")) print family " " table " " chain
        }
        in_chain && /^[[:space:]]*}/ { in_chain = 0 }
    '
}

fw_nft_open() {
    command -v nft >/dev/null 2>&1 || return 0
    local port=$1 proto=$2 skip=0 chains changed=false protos family table chain p
    command -v iptables >/dev/null 2>&1 && skip=1
    chains=$(fw_nft_input_chains "$skip")
    [[ -n $chains ]] || return 0
    protos=$(fw_protos "$proto")
    while read -r family table chain; do
        [[ -n $family ]] || continue
        for p in $protos; do
            if ! nft list chain "$family" "$table" "$chain" 2>/dev/null | grep -q "$p dport $port .*accept"; then
                nft insert rule "$family" "$table" "$chain" "$p" dport "$port" accept 2>/dev/null && changed=true
            fi
        done
    done <<EOF
$chains
EOF
    [[ $changed == true ]] && fw_nft_save
    return 0
}

fw_nft_close() {
    command -v nft >/dev/null 2>&1 || return 0
    local port=$1 rules family table chain handle
    rules=$(nft -a list ruleset 2>/dev/null | awk -v port="$port" '
        $1 == "table" { family = $2; table = $3; gsub(/[{}]/, "", table) }
        $1 == "chain" { chain = $2; gsub(/[{}]/, "", chain) }
        ($0 ~ "(tcp|udp) dport " port " .*accept") && /# handle/ { print family " " table " " chain " " $NF }
    ')
    [[ -n $rules ]] || return 0
    while read -r family table chain handle; do
        [[ -n $handle ]] || continue
        nft delete rule "$family" "$table" "$chain" handle "$handle" 2>/dev/null || true
    done <<EOF
$rules
EOF
    fw_nft_save
    return 0
}

open_port() {
    local port=$1 proto=${2:-tcp} protos p
    protos=$(fw_protos "$proto")
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi 'Status: active'; then
        for p in $protos; do
            ufw allow "${port}/${p}" >/dev/null 2>&1 || true
        done
        return 0
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do
            firewall-cmd --permanent --add-port="${port}/${p}" >/dev/null 2>&1 || true
        done
        firewall-cmd --reload >/dev/null 2>&1 || true
        return 0
    fi
    fw_iptables_open "$port" "$protos"
    fw_nft_open "$port" "$proto"
    return 0
}

close_port() {
    local port=$1 proto=${2:-tcp} protos p
    [[ -n $port ]] || return 0
    protos=$(fw_protos "$proto")
    if command -v ufw >/dev/null 2>&1; then
        for p in $protos; do
            ufw delete allow "${port}/${p}" >/dev/null 2>&1 || true
        done
        if [[ $proto != tcp && $proto != udp ]]; then
            ufw delete allow "$port" >/dev/null 2>&1 || true
        fi
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do
            firewall-cmd --permanent --remove-port="${port}/${p}" >/dev/null 2>&1 || true
        done
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    fw_iptables_close "$port" "$protos"
    fw_nft_close "$port"
    return 0
}

port_in_use() {
    local proto=$1 port=$2
    case $proto in
    tcp) port_listening tcp "$port" ;;
    udp) port_listening udp "$port" ;;
    *) port_listening tcp "$port" || port_listening udp "$port" ;;
    esac
}

# ================================================================ 交互参数
ask_port() {
    local label=$1 def=$2 other=${3:-} proto=${4:-tcp} p
    while :; do
        p=$(ask "$label" "$def")
        if ! valid_port "$p"; then
            tty_red "  端口无效（1-65535）"
            continue
        fi
        p=$((10#$p))
        if [[ -n $other && $p == "$other" ]]; then
            tty_red "  端口不能与其他协议相同"
        elif port_in_use "$proto" "$p"; then
            tty_red "  端口 $p 已被占用"
        else
            printf '%s' "$p"
            return 0
        fi
    done
}

prompt_snell_dns() {
    local default="${1:-}" v
    while :; do
        if [[ -n $default ]]; then
            v=$(ask "Snell DNS 服务器（逗号分隔）" "$default")
        else
            v=$(ask "Snell DNS 服务器（逗号分隔，直接回车使用系统 DNS）" "")
        fi
        if [[ -z $v ]]; then
            SNELL_DNS=$(get_system_dns)
            tty_print "  → 使用系统 DNS: $SNELL_DNS"
            return 0
        fi
        v="${v//[[:space:]]/}"
        if validate_dns_input "$v"; then
            SNELL_DNS=$v
            return 0
        fi
        tty_red "  DNS 地址格式无效，请输入 IPv4/IPv6 地址或域名（多个用英文逗号分隔）"
    done
}

select_snell_mode() {
    local current="${1:-}" default_choice="1" raw
    case "$current" in
    unshaped) default_choice="2" ;;
    unsafe-raw) default_choice="3" ;;
    esac
    printf '\n  Snell 加密模式（客户端必须与服务端一致）\n'
    printf '    1) default     混淆 + AES 加密（推荐）\n'
    printf '    2) unshaped    仅 AES 加密，无混淆\n'
    printf '    3) unsafe-raw  明文传输\n'
    while :; do
        raw=$(ask "请选择加密模式 [1-3]" "$default_choice")
        case "$raw" in
        1)
            SNELL_MODE="default"
            return 0
            ;;
        2)
            SNELL_MODE="unshaped"
            return 0
            ;;
        3)
            raw=$(ask "unsafe-raw 为明文传输，确认使用? [y/N]" "N")
            case "$raw" in
            [yY] | [yY][eE][sS])
                SNELL_MODE="unsafe-raw"
                return 0
                ;;
            *) tty_red "  已取消，请重新选择" ;;
            esac
            ;;
        *) tty_red "  请输入 1-3" ;;
        esac
    done
}

select_snell_dns_preference() {
    local current="${1:-}" default_choice="1" v
    if [[ -z $current ]]; then
        [[ ${SNELL_IPV6_ENABLE:-false} == false ]] && default_choice="4"
    else
        case "$current" in
        default) default_choice="1" ;;
        prefer-ipv4) default_choice="2" ;;
        prefer-ipv6) default_choice="3" ;;
        ipv4-only) default_choice="4" ;;
        ipv6-only) default_choice="5" ;;
        esac
    fi
    printf '\n  Snell DNS 解析偏好\n'
    printf '    1) default      跟随系统默认\n'
    printf '    2) prefer-ipv4  优先 IPv4\n'
    printf '    3) prefer-ipv6  优先 IPv6\n'
    printf '    4) ipv4-only    仅 IPv4\n'
    printf '    5) ipv6-only    仅 IPv6\n'
    while :; do
        v=$(ask "请选择 DNS 解析偏好 [1-5]" "$default_choice")
        case "$v" in
        1) SNELL_DNS_IP_PREFERENCE="default"; return 0 ;;
        2) SNELL_DNS_IP_PREFERENCE="prefer-ipv4"; return 0 ;;
        3) SNELL_DNS_IP_PREFERENCE="prefer-ipv6"; return 0 ;;
        4) SNELL_DNS_IP_PREFERENCE="ipv4-only"; return 0 ;;
        5) SNELL_DNS_IP_PREFERENCE="ipv6-only"; return 0 ;;
        *) tty_red "  请输入 1-5" ;;
        esac
    done
}

prompt_snell_ipv6_choice() {
    local v
    if [[ -z ${IPV6:-} ]] || ! valid_ipv6 "$IPV6"; then
        SNELL_IPV6_ENABLE="false"
        warn "IPv6 不可用，跳过 IPv6 节点创建"
        return 0
    fi
    v=$(ask "Snell 启用 IPv6 监听? [Y/n]" "Y")
    case "$v" in
    [nN] | [nN][oO]) SNELL_IPV6_ENABLE="false" ;;
    *) SNELL_IPV6_ENABLE="true" ;;
    esac
}

prompt_snell_params() {
    prompt_snell_dns "${SNELL_DNS:-}"
    prompt_snell_ipv6_choice
    select_snell_mode "${SNELL_MODE:-default}"
    select_snell_dns_preference "${SNELL_DNS_IP_PREFERENCE:-}"
    echo
}

prompt_install_params() {
    need_tty
    echo
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" "" tcp)
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    SNELL_PORT=$(ask_port "Snell 端口" "${SNELL_PORT:-55301}" "$VLESS_PORT" both)
    echo
    prompt_snell_params
}

# ================================================================ 应用配置 / 安装
commit_change() {
    save_meta || {
        warn "保存配置失败"
        return 1
    }
    if apply_config; then
        ok "已修改并重启"
        return 0
    fi
    warn "应用失败，请检查配置或日志"
    return 1
}

apply_config() {
    if vless_enabled; then
        write_config || return 1
    fi
    if snell_enabled; then
        write_snell_main_config || return 1
    fi
    write_outputs || return 1
    if vless_enabled; then
        svc_restart || return 1
    fi
    if snell_enabled; then
        if ! snell_restart_unit "$SB_SNELL_SERVICE"; then
            warn "Snell 重启未就绪"
            return 1
        fi
    fi
    return 0
}

install_snell() {
    local prev=${SNELL_INSTALLED:-0} plen
    if ! snell_supported; then
        warn "Snell 仅支持 Debian / Ubuntu + systemd，已跳过 Snell 安装"
        return 1
    fi
    if [[ -z $SNELL_PORT ]] || ! valid_port "$SNELL_PORT"; then
        warn "Snell 端口无效"
        return 1
    fi
    if vless_enabled && [[ $SNELL_PORT == "$VLESS_PORT" ]]; then
        warn "Snell 端口不能与 Vless 端口相同"
        return 1
    fi
    # 创建 Snell 前再次检查 IPv6：不可用则提示并仅创建 IPv4 节点
    snell_check_ipv6 || true
    if ! install_snell_binary; then
        return 1
    fi
    if ! ensure_snell_config_dir; then
        return 1
    fi
    [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
    plen=$(printf '%s' "$SNELL_PSK" | LC_ALL=C wc -c | tr -d ' ')
    if [[ $SNELL_PSK == *\"* || $SNELL_PSK == *\\* ]] || ((plen < SNELL_PSK_MIN || plen > SNELL_PSK_MAX)); then
        SNELL_PSK=$(gen_psk)
    fi
    [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
    [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
    [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    if ! write_snell_main_config; then
        warn "写入 Snell 配置失败"
        return 1
    fi
    if ! write_snell_main_service; then
        warn "写入 Snell 服务失败"
        return 1
    fi
    open_port "$SNELL_PORT" both
    if ! snell_restart_unit "$SB_SNELL_SERVICE"; then
        warn "Snell 服务启动失败"
        SNELL_INSTALLED=$prev
        return 1
    fi
    SNELL_INSTALLED=1
    save_meta || true
    return 0
}

# 返回仍在运行的后台安装 worker PID；PID 文件或进程已失效时返回失败
running_worker_pid() {
    local pid="" cmd=""
    [[ -f $SB_LOG/install-worker.pid ]] || return 1
    pid=$(cat "$SB_LOG/install-worker.pid" 2>/dev/null) || return 1
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    if [[ -r /proc/$pid/cmdline ]]; then
        cmd=$(tr '\0' ' ' </proc/"$pid"/cmdline 2>/dev/null) || cmd=""
        [[ $cmd == *"sb3.sh"* && $cmd == *"--install-worker"* ]] || return 1
    fi
    printf '%s' "$pid"
}

# 前台跟随后台安装日志；若控制台断开，跟随进程结束但独立会话中的 worker 不受影响
tail_follow_worker() {
    local pid=$1 log=$2 tail_pid="" rc="?" i
    if [[ -f $SB_LOG/install.exit ]]; then
        cat "$log" 2>/dev/null || true
    elif command -v tail >/dev/null 2>&1; then
        tail -n +1 -f "$log" &
        tail_pid=$!
        for ((i = 0; i < 86400; i++)); do
            [[ -f $SB_LOG/install.exit ]] && break
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
        sleep 0.2
        kill "$tail_pid" 2>/dev/null || true
        wait "$tail_pid" 2>/dev/null || true
    fi
    if [[ -f $SB_LOG/install.exit ]]; then
        rc=$(cat "$SB_LOG/install.exit" 2>/dev/null) || rc="?"
        if [[ $rc == 0 ]]; then
            ok "后台安装完成，输入 sb3 进入主菜单"
        else
            warn "后台安装失败（退出码 $rc），请查看 $SB_LOG/install-console.log 与 $SB_INSTALL_LOG"
        fi
    elif kill -0 "$pid" 2>/dev/null; then
        info "前台跟随已结束，后台安装仍在运行（PID $pid）"
        echo "  查看进度: tail -f $log"
        echo "  查看状态: sb3 --doctor"
    fi
    return 0
}

launch_detached_install() {
    local script_path="$SB_DIR/sb3.sh" console_log="$SB_LOG/install-console.log" worker_pid old_pid=""
    [[ -f $script_path ]] || {
        warn "后台安装需要脚本副本: $script_path"
        return 1
    }
    old_pid=$(running_worker_pid) || old_pid=""
    if [[ -n $old_pid ]]; then
        trap - INT HUP TERM
        warn "已有后台安装进程在运行（PID $old_pid），不会重复启动"
        echo "  实时进度: tail -f $console_log"
        [[ -t 1 ]] && tail_follow_worker "$old_pid" "$console_log"
        return 0
    fi
    : >"$console_log" || {
        warn "无法写入后台安装日志: $console_log"
        return 1
    }
    rm -f "$SB_LOG/install.exit" "$SB_LOG/install-worker.pid"
    if command -v setsid >/dev/null 2>&1; then
        SB_WORKER=1 SB_FORCE_PROGRESS=1 setsid nohup bash "$script_path" --install-worker >"$console_log" 2>&1 </dev/null &
    else
        SB_WORKER=1 SB_FORCE_PROGRESS=1 nohup bash "$script_path" --install-worker >"$console_log" 2>&1 </dev/null &
    fi
    worker_pid=$!
    printf '%s\n' "$worker_pid" >"$SB_LOG/install-worker.pid"
    disown "$worker_pid" 2>/dev/null || true
    # 已交接给独立会话，前台不再响应 HUP 去误报“安装被中断”
    trap - INT HUP TERM
    ok "参数已保存，安装已转入独立后台会话（PID $worker_pid），控制台断开不会中断"
    echo "  实时进度: tail -f $console_log"
    echo "  阶段日志: tail -f $SB_INSTALL_LOG"
    echo "  重新连接后查看: sb3 --doctor"
    echo "  调试时想留在前台: SB_FOREGROUND=1 bash sb3.sh --install"
    if [[ -t 1 ]]; then
        tail_follow_worker "$worker_pid" "$console_log"
    fi
    return 0
}

do_install() {
    check_root
    detect_pm
    detect_arch
    detect_init
    mkdir -p "$SB_DIR/bin" "$SB_LOG" || err "创建配置目录失败"
    chmod 711 "$SB_DIR" 2>/dev/null || true
    chmod 755 "$SB_DIR/bin" 2>/dev/null || true
    chmod 700 "$SB_LOG" 2>/dev/null || true
    # 注意：worker 自身也会执行 do_install，且此时 pid 文件里就是它自己的 PID，
    # 不能把它误判成“已有另一个 worker 在运行”而直接成功退出。
    if [[ ${SB_WORKER:-0} != 1 ]]; then
        local existing_worker=""
        existing_worker=$(running_worker_pid) || existing_worker=""
        if [[ -n $existing_worker ]]; then
            warn "后台安装仍在运行（PID $existing_worker），不会重复启动或覆盖配置"
            echo "  实时进度: tail -f $SB_LOG/install-console.log"
            echo "  查看状态: sb3 --doctor"
            [[ -t 1 ]] && tail_follow_worker "$existing_worker" "$SB_LOG/install-console.log"
            return 0
        fi
    fi
    mark "开始安装/修复 sb3（阶段进度记录在 ${SB_INSTALL_LOG}）..."
    trap 'mark "安装被中断（Ctrl-C/HUP），已保留下载断点；重新运行同一命令可继续"; exit 130' INT HUP
    trap 'mark "安装进程被终止（TERM），已保留下载断点；重新运行同一命令可继续"; exit 143' TERM
    ensure_deps
    detect_memory_profile
    if [[ -n $SB_GOMEMLIMIT ]]; then
        mark "检测到约 ${SB_MEM_TOTAL_MB}MB 内存，已为 sing-box 启用 GOMEMLIMIT=$SB_GOMEMLIMIT"
    fi
    install_self

    if [[ -f $SB_META ]]; then
        load_meta
        # 后台 worker 直接使用前台已保存的参数与 IP，不再重复探测/询问
        if [[ ${SB_WORKER:-0} != 1 ]]; then
            IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
            refresh_ips || true
            [[ -z $IPV4 && -z $IPV6 ]] && err "无法获取公网 IP，请检查网络"
            if [[ ${SNELL_INSTALLED:-0} != 1 && ${SNELL_INSTALLED:-0} != 3 ]]; then
                need_tty
                echo
                local other="" def
                vless_enabled && other=$VLESS_PORT
                def=${SNELL_PORT:-55301}
                [[ -n $other && $def == "$other" ]] && def=""
                SNELL_PORT=$(ask_port "Snell 端口" "$def" "$other" both)
                prompt_snell_params
            fi
        fi
    else
        IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
        refresh_ips || err "无法获取公网 IP，请检查网络"
        prompt_install_params
        SNELL_INSTALLED=0
    fi

    # 交互式前台：参数收集完成后保存状态，交给独立会话的后台 worker 执行耗时安装。
    # 这样 SSH / NAT 网页控制台断开不会把下载和安装一起终止。
    local want_detach=0
    if [[ ${SB_WORKER:-0} != 1 && ${SB_FOREGROUND:-0} != 1 ]]; then
        if [[ ${SB_FORCE_DETACH:-0} == 1 ]] || { [[ -t 0 ]] && [[ -t 1 ]]; }; then
            want_detach=1
        fi
    fi
    if ((want_detach)); then
        save_meta || err "保存配置失败"
        launch_detached_install || err "启动后台安装失败"
        return 0
    fi

    [[ -x $SB_CORE ]] || install_core
    if vless_enabled; then
        [[ -n $VLESS_UUID ]] || VLESS_UUID=$(gen_uuid)
        if [[ -z $REALITY_PVK || -z $REALITY_PBK ]]; then
            gen_reality
        fi
    fi
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
        [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
        [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
        [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    fi

    save_meta || err "保存配置失败"
    local install_failed=0
    if vless_enabled; then
        mark "正在创建 Vless 服务..."
        if install_vless; then
            ok "Vless 安装完成"
        else
            err "Vless 安装失败"
        fi
    fi
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        mark "正在创建 Snell 服务..."
        if install_snell; then
            ok "Snell 安装完成"
        else
            warn "Snell 安装失败，可稍后执行 sb3 --install 重试"
            if snell_supported; then
                install_failed=1
            fi
        fi
    fi
    save_meta || true
    mark "正在生成客户端配置..."
    write_outputs || warn "客户端配置生成失败"
    remove_old_shortcuts
    mark "安装流程结束"
    trap - INT HUP TERM
    if ((install_failed)); then
        warn "sb3 安装未完全完成：Snell 安装失败，请查看 ${SB_LOG}/install-console.log"
        return 1
    fi
    ok "sb3 安装完成，输入 sb3 进入主菜单"
    return 0
}

# ================================================================ 修改配置
change_port() {
    local var=$1 other=$2 proto=$3 v old
    old=${!var}
    read -rp "新端口: " v
    if ! valid_port "$v"; then
        warn "端口无效"
        pause
        return
    fi
    v=$((10#$v))
    if [[ $v == "$old" ]]; then
        ok "端口未改变"
        pause
        return
    fi
    if [[ -n $other && $v == "$other" ]]; then
        warn "端口不能与其他协议相同"
        pause
        return
    fi
    if port_in_use "$proto" "$v"; then
        warn "端口 $v 已被占用"
        pause
        return
    fi
    printf -v "$var" '%s' "$v"
    if commit_change; then
        close_port "$old" "$proto"
        open_port "$v" "$proto"
    fi
    pause
}

change_snell_port() {
    local old=$SNELL_PORT v cf cport
    read -rp "新端口: " v
    if ! valid_port "$v"; then
        warn "端口无效"
        pause
        return
    fi
    v=$((10#$v))
    if [[ $v == "$old" ]]; then
        ok "端口未改变"
        pause
        return
    fi
    if vless_enabled && [[ $v == "$VLESS_PORT" ]]; then
        warn "端口不能与 Vless 相同"
        pause
        return
    fi
    if [[ -n ${ARGO_NODE_PORT:-} && $v == "$ARGO_NODE_PORT" ]]; then
        warn "端口已被 Argo 节点服务使用"
        pause
        return
    fi
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf && $cf != "$SB_SNELL_CONF" ]] || continue
        cport=$(conf_port "$cf")
        if [[ $cport == "$v" ]]; then
            warn "端口 $v 已被其他 Snell 用户使用"
            pause
            return
        fi
    done
    if port_in_use both "$v"; then
        warn "端口 $v 已被占用"
        pause
        return
    fi
    SNELL_PORT=$v
    if commit_change; then
        close_port "$old" both
        open_port "$v" both
    fi
    pause
}

# 修改主配置失败时统一回滚：恢复旧值后重写配置、重启并刷新导出
restore_snell_after_failed_commit() {
    save_meta >/dev/null 2>&1 || true
    write_snell_main_config >/dev/null 2>&1 || true
    snell_restart_unit "$SB_SNELL_SERVICE" || true
    write_outputs >/dev/null 2>&1 || true
}

change_snell_psk() {
    local old=$SNELL_PSK v
    read -rp "新 PSK（12-255 字节，直接回车随机生成）: " v
    [[ -n $v ]] || v=$(gen_psk)
    if ! check_psk_for_v6 "$v"; then
        pause
        return
    fi
    SNELL_PSK=$v
    if ! commit_change; then
        SNELL_PSK=$old
        restore_snell_after_failed_commit
    fi
    pause
}

change_snell_dns() {
    local old=$SNELL_DNS
    prompt_snell_dns "$old"
    if [[ $SNELL_DNS == "$old" ]]; then
        ok "DNS 未改变"
        pause
        return
    fi
    if ! commit_change; then
        SNELL_DNS=$old
        restore_snell_after_failed_commit
    fi
    pause
}

change_snell_mode() {
    local old=$SNELL_MODE
    select_snell_mode "$old"
    if [[ $SNELL_MODE == "$old" ]]; then
        ok "加密模式未改变"
        pause
        return
    fi
    if ! commit_change; then
        SNELL_MODE=$old
        restore_snell_after_failed_commit
    fi
    echo "  Snell 加密模式已设为 $SNELL_MODE，客户端 mode 需与服务端一致"
    pause
}

change_snell_ipv6() {
    local old=$SNELL_IPV6_ENABLE new
    if snell_check_ipv6; then
        if [[ $old == true ]]; then
            new="false"
        else
            new="true"
        fi
    else
        new="false"
    fi
    if [[ $new == "$old" ]]; then
        if [[ $new == false ]]; then
            warn "IPv6 不可用，无法开启 Snell IPv6 监听"
        else
            ok "IPv6 监听未改变"
        fi
        pause
        return
    fi
    SNELL_IPV6_ENABLE=$new
    if commit_change; then
        if [[ $new == true ]]; then
            ok "Snell 已启用 IPv6 监听"
        else
            ok "Snell 已关闭 IPv6 监听"
        fi
    else
        SNELL_IPV6_ENABLE=$old
        restore_snell_after_failed_commit
    fi
    pause
}

modify_snell() {
    if ! snell_enabled; then
        warn "Snell 未安装，请先到「增删配置」中添加"
        pause
        return
    fi
    local c ipv6_text
    while :; do
        clear_screen
        section_header "Snell" "配置"
        if [[ $SNELL_IPV6_ENABLE == true ]]; then ipv6_text="IPv4 + IPv6"; else ipv6_text="仅 IPv4"; fi
        printf '  %s[1]%s 端口      %s/tcp+udp\n' "$C_GREEN" "$C_END" "$SNELL_PORT"
        printf '  %s[2]%s PSK       已设置（可重新生成）\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s DNS       %s\n' "$C_GREEN" "$C_END" "$SNELL_DNS"
        printf '  %s[4]%s 加密模式  %s\n' "$C_GREEN" "$C_END" "$SNELL_MODE"
        printf '  %s[5]%s 监听      %s\n' "$C_GREEN" "$C_END" "$ipv6_text"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) change_snell_port ;;
        2) change_snell_psk ;;
        3) change_snell_dns ;;
        4) change_snell_mode ;;
        5) change_snell_ipv6 ;;
        0 | "") return ;;
        esac
    done
}

modify_menu() {
    local c
    while :; do
        clear_screen
        section_header "修改配置"
        printf '  %s[1]%s Vless  %s/tcp\n' "$C_GREEN" "$C_END" "$VLESS_PORT"
        printf '  %s[2]%s Snell  %s/tcp+udp\n' "$C_GREEN" "$C_END" "$SNELL_PORT"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) modify_vless ;;
        2) modify_snell ;;
        0 | "") return ;;
        esac
    done
}

show_info() {
    local st
    if vless_enabled; then
        if is_running; then st="${C_GREEN}运行中${C_END}"; else st="${C_RED}已停止${C_END}"; fi
        echo "Vless 状态: $st"
    else
        echo "Vless 状态: ${C_GREY}未安装${C_END}"
    fi
    if snell_enabled; then
        if snell_main_running; then st="${C_GREEN}运行中${C_END}"; else st="${C_RED}已停止${C_END}"; fi
        echo "Snell 状态: $st  (${SNELL_PORT}/tcp+udp, 模式 ${SNELL_MODE})"
    else
        echo "Snell 状态: ${C_GREY}未安装${C_END}"
    fi
    echo "sing-box: ${SB_CORE_VER:-$(core_ver)}"
    echo
    [[ -f $SB_LINKS ]] || write_outputs
    show_result
    if [[ -s $ARGO_LINKS ]]; then
        show_argo_result
    fi
}

regenerate() {
    if ! vless_enabled && ! snell_enabled; then
        warn "没有可重新生成的配置"
        pause
        return
    fi
    if ! confirm "将重新生成密码/UUID/密钥并重启，端口保持不变，继续？"; then
        return
    fi
    info "重新生成节点..."
    refresh_ips || true
    if [[ -z $IPV4 && -z $IPV6 ]]; then
        warn "无法获取公网 IP"
        pause
        return
    fi
    if snell_enabled; then
        snell_check_ipv6 || true
    fi
    if vless_enabled; then
        VLESS_UUID=$(gen_uuid)
        [[ -n $VLESS_UUID ]] || {
            warn "生成 UUID 失败"
            pause
            return
        }
        gen_reality
    fi
    if snell_enabled; then
        SNELL_PSK=$(gen_psk)
    fi
    save_meta
    if apply_config; then
        ok "已重新生成"
        show_result
    else
        warn "应用失败"
    fi
    pause
}

add_vless() {
    if vless_enabled; then
        warn "Vless 配置已存在"
        pause
        return
    fi
    need_tty
    local other=""
    snell_enabled && other=$SNELL_PORT
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" "$other" tcp)
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    [[ -x $SB_CORE ]] || install_core
    VLESS_UUID=$(gen_uuid)
    gen_reality
    VLESS_INSTALLED=1
    save_meta
    if install_vless; then
        save_meta
        write_outputs
        ok "Vless 添加完成"
        show_result
    else
        remove_vless_files
        VLESS_INSTALLED=0
        VLESS_UUID=""
        REALITY_PVK=""
        REALITY_PBK=""
        save_meta
        write_outputs
        warn "Vless 添加失败"
    fi
    pause
}

add_snell() {
    if snell_enabled; then
        warn "Snell 已安装"
        pause
        return
    fi
    need_tty
    echo
    refresh_ips || true
    if [[ -z $IPV4 && -z $IPV6 ]]; then
        warn "无法获取公网 IP，请检查网络"
        pause
        return
    fi
    local other="" def
    vless_enabled && other=$VLESS_PORT
    def=${SNELL_PORT:-55301}
    [[ -n $other && $def == "$other" ]] && def=""
    SNELL_PORT=$(ask_port "Snell 端口" "$def" "$other" both)
    prompt_snell_params
    SNELL_PSK=$(gen_psk)
    SNELL_INSTALLED=0
    save_meta
    if install_snell; then
        save_meta
        write_outputs
        ok "Snell 安装完成"
        show_result
    else
        save_meta
        write_outputs 2>/dev/null || true
        warn "Snell 安装失败"
    fi
    pause
}

# ================================================================ 增删配置
snell_collect_ports() {
    local cf port u
    if [[ -d $SB_SNELL_DIR ]]; then
        for cf in "$SB_SNELL_DIR"/snell-*.conf; do
            [[ -f $cf ]] || continue
            port=$(conf_port "$cf")
            [[ -n $port ]] && printf '%s\n' "$port"
        done
    fi
    for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $u ]] || continue
        port=${u##*/}
        port=${port#"${SB_SNELL_SERVICE}"-}
        port=${port%.service}
        [[ $port =~ ^[0-9]+$ ]] && printf '%s\n' "$port"
    done
    return 0
}

remove_snell_files() {
    local ports=() port svc u i prev_batch=${SB_UNIT_BATCH:-0}
    SB_UNIT_BATCH=1
    [[ $prev_batch == 1 ]] || SB_UNIT_BATCH_DIRTY=0
    mapfile -t ports < <(snell_collect_ports | sort -un)
    unit_remove "$SB_SNELL_SERVICE"
    # 多用户单元按文件统一收集，避免按端口再重复 stop/disable 一次
    for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $u ]] || continue
        svc=${u##*/}
        svc=${svc%.service}
        unit_remove "$svc"
    done
    kill_by_exe "$SB_SNELL_BIN" TERM
    for ((i = 0; i < 5; i++)); do
        proc_running "$SB_SNELL_BIN" || break
        sleep 1
    done
    kill_by_exe "$SB_SNELL_BIN" KILL
    for port in "${ports[@]}"; do
        close_port "$port" both
    done
    rm -rf "$SB_SNELL_DIR"
    rm -rf /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service.d 2>/dev/null || true
    SB_UNIT_BATCH=$prev_batch
    [[ $prev_batch == 1 ]] || unit_remove_flush
    snell_remove_service_user
    return 0
}

remove_snell() {
    if ! snell_enabled; then
        warn "Snell 未安装"
        pause
        return
    fi
    confirm "删除 Snell 及全部多用户配置、服务并回收 snell 用户？" || return
    remove_snell_files
    SNELL_INSTALLED=3
    SNELL_PSK=""
    save_meta
    write_outputs
    ok "Snell 已删除"
    pause
}

addremove_menu() {
    local c
    while :; do
        clear_screen
        section_header "增删配置"
        printf '  %s[1]%s 添加 Vless    %s\n' "$C_GREEN" "$C_END" "$(vless_state)"
        printf '  %s[2]%s 添加 Snell    %s\n' "$C_GREEN" "$C_END" "$(snell_state)"
        printf '  %s[3]%s 删除 Vless\n' "$C_GREEN" "$C_END"
        printf '  %s[4]%s 删除 Snell\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) add_vless ;;
        2) add_snell ;;
        3) remove_vless ;;
        4) remove_snell ;;
        0 | "") return ;;
        esac
    done
}

# ================================================================ Snell 多用户
snell_port_available() {
    local p=$1 skip=${2:-} cf cport
    valid_port "$p" || return 1
    if vless_enabled && [[ $p == "$VLESS_PORT" ]]; then
        return 1
    fi
    if [[ -n ${ARGO_NODE_PORT:-} && $p == "$ARGO_NODE_PORT" ]]; then
        return 1
    fi
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf && $cf != "$skip" ]] || continue
        cport=$(conf_port "$cf")
        [[ $cport == "$p" ]] && return 1
    done
    port_in_use tcp "$p" && return 1
    port_in_use udp "$p" && return 1
    return 0
}

snell_ask_new_port() {
    local label=$1 skip=${2:-} p
    while :; do
        p=$(ask "$label" "")
        if ! valid_port "$p"; then
            tty_red "  端口无效（1-65535）"
            continue
        fi
        p=$((10#$p))
        if ! snell_port_available "$p" "$skip"; then
            tty_red "  端口 $p 已被占用或与其他配置冲突"
            continue
        fi
        printf '%s' "$p"
        return 0
    done
}

snell_list_users() {
    echo
    echo "=== 当前 Snell 用户 ==="
    if [[ ! -f $SB_SNELL_CONF ]]; then
        echo "当前没有配置的 Snell 用户"
        return 0
    fi
    local cf count=0 user_index=0 port psk mode name listen
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf ]] || continue
        count=$((count + 1))
        port=$(conf_port "$cf")
        psk=$(conf_value "$cf" psk)
        mode=$(get_conf_mode "$cf")
        listen="仅 IPv4"
        conf_ipv6 "$cf" && listen="IPv4 + IPv6"
        if [[ $cf == "$SB_SNELL_CONF" ]]; then
            name="主用户"
        else
            user_index=$((user_index + 1))
            name="用户 ${user_index}"
        fi
        echo "${name}: 端口=${port}  PSK=${psk}  mode=${mode}  监听=${listen}"
        echo "  配置文件: ${cf}"
    done
    ((count == 0)) && echo "当前没有配置的 Snell 用户"
    return 0
}

snell_add_user() {
    if ! snell_enabled; then
        warn "请先安装 Snell"
        pause
        return
    fi
    local port psk new_conf svc i
    local old_dns=$SNELL_DNS old_mode=$SNELL_MODE old_pref=$SNELL_DNS_IP_PREFERENCE old_ipv6=$SNELL_IPV6_ENABLE
    local new_dns new_mode new_pref new_ipv6="false"
    echo
    port=$(snell_ask_new_port "新用户端口（1-65535）")
    [[ -n $port ]] || return
    if [[ -n ${IPV6:-} ]] && conf_ipv6 "$SB_SNELL_CONF"; then
        new_ipv6="true"
    fi
    SNELL_IPV6_ENABLE=$new_ipv6
    prompt_snell_dns "$old_dns"
    new_dns=$SNELL_DNS
    select_snell_mode "$old_mode"
    new_mode=$SNELL_MODE
    select_snell_dns_preference "$(conf_value "$SB_SNELL_CONF" dns-ip-preference)"
    new_pref=$SNELL_DNS_IP_PREFERENCE
    SNELL_DNS=$old_dns
    SNELL_MODE=$old_mode
    SNELL_DNS_IP_PREFERENCE=$old_pref
    SNELL_IPV6_ENABLE=$old_ipv6
    psk=$(gen_psk)
    ensure_snell_config_dir || {
        warn "创建 Snell 配置目录失败"
        pause
        return
    }
    new_conf="${SB_SNELL_DIR}/snell-${port}.conf"
    svc="${SB_SNELL_SERVICE}-${port}"
    write_snell_conf_file "$new_conf" "$(build_snell_listen "$port" "$new_ipv6")" "$psk" "$new_dns" "$new_mode" "$new_pref" || {
        warn "写入用户配置失败"
        pause
        return
    }
    write_snell_user_service "$port" "$new_conf" || {
        rm -f "$new_conf"
        warn "写入用户服务失败"
        pause
        return
    }
    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable "${svc}.service" >/dev/null 2>&1 || true
    if ! snell_restart_unit "$svc"; then
        unit_remove "$svc"
        rm -f "$new_conf"
        warn "用户服务启动失败，已回收本次创建的配置"
        pause
        return
    fi
    open_port "$port" both
    write_outputs
    ok "Snell 用户添加完成"
    echo "  端口: $port"
    echo "  PSK: $psk"
    echo "  节点已同步到: $SB_LINKS"
    echo "  客户端配置: $SB_CLIENT / $SB_CLASH"
    pause
}

snell_delete_user() {
    snell_list_users
    local del_port user_conf svc
    read -rp "要删除的用户端口号: " del_port
    if [[ ! $del_port =~ ^[0-9]+$ ]] || ((10#$del_port < 1 || 10#$del_port > 65535)); then
        warn "无效端口号"
        pause
        return
    fi
    if [[ $del_port == "$SNELL_PORT" ]]; then
        warn "主用户请在「增删配置」中删除 Snell"
        pause
        return
    fi
    user_conf="${SB_SNELL_DIR}/snell-${del_port}.conf"
    if [[ ! -f $user_conf ]]; then
        warn "未找到端口为 ${del_port} 的用户"
        pause
        return
    fi
    svc="${SB_SNELL_SERVICE}-${del_port}"
    unit_remove "$svc"
    kill_by_pattern "$SB_SNELL_BIN -c $user_conf" TERM
    sleep 1
    kill_by_pattern "$SB_SNELL_BIN -c $user_conf" KILL
    rm -f "$user_conf"
    close_port "$del_port" both
    write_outputs
    ok "Snell 用户已删除"
    pause
}

snell_edit_user_ipv6() {
    local conf=$1 svc=$2 port old_listen new_listen
    port=$(conf_port "$conf")
    if [[ -z $port ]]; then
        warn "无法从配置中读取端口"
        return 1
    fi
    old_listen=$(conf_value "$conf" listen)
    if conf_ipv6 "$conf"; then
        new_listen="0.0.0.0:${port}"
    else
        if [[ -z ${IPV6:-} ]]; then
            warn "IPv6 不可用，无法开启 IPv6 监听"
            return 1
        fi
        new_listen="0.0.0.0:${port},[::]:${port}"
    fi
    conf_set "$conf" listen "$new_listen" || {
        warn "写入配置失败"
        return 1
    }
    if ! snell_restart_unit "$svc"; then
        conf_set "$conf" listen "$old_listen" || true
        snell_restart_unit "$svc" || true
        warn "重启失败，已回滚监听配置"
        return 1
    fi
    write_outputs
    if conf_ipv6 "$conf"; then
        ok "已启用 IPv6 监听，客户端配置已刷新"
    else
        ok "已关闭 IPv6 监听，客户端配置已刷新"
    fi
    return 0
}

snell_change_user_port() {
    local port=$1 user_conf=$2 svc=$3 new_port new_conf new_svc old_listen new_listen backup
    while :; do
        read -rp "新端口号（1-65535）: " new_port
        if ! valid_port "$new_port"; then
            warn "端口无效"
            continue
        fi
        new_port=$((10#$new_port))
        if [[ $new_port == "$port" ]]; then
            ok "端口未改变"
            return 0
        fi
        if snell_port_available "$new_port" "$user_conf"; then
            break
        fi
        warn "端口 $new_port 已被占用或与其他配置冲突，请换一个"
    done
    backup=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    cp -a "$user_conf" "$backup" || {
        rm -f "$backup"
        return 1
    }
    systemctl stop "${svc}.service" >/dev/null 2>&1 || true
    systemctl disable "${svc}.service" >/dev/null 2>&1 || true
    old_listen=$(conf_value "$user_conf" listen)
    new_listen=$(listen_replace_port "$old_listen" "$port" "$new_port")
    if ! conf_set "$user_conf" listen "$new_listen"; then
        warn "写入配置失败"
        rm -f "$backup"
        snell_restart_unit "$svc" || true
        return 1
    fi
    new_conf="${SB_SNELL_DIR}/snell-${new_port}.conf"
    new_svc="${SB_SNELL_SERVICE}-${new_port}"
    mv -f "$user_conf" "$new_conf"
    unit_remove "$svc"
    write_snell_user_service "$new_port" "$new_conf" || {
        warn "写入新服务失败，正在回滚"
        rm -f "/etc/systemd/system/${new_svc}.service"
        systemctl daemon-reload >/dev/null 2>&1 || true
        mv -f "$new_conf" "$user_conf"
        cat "$backup" >"$user_conf"
        rm -f "$backup"
        write_snell_user_service "$port" "$user_conf"
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl enable "${svc}.service" >/dev/null 2>&1 || true
        snell_restart_unit "$svc" || true
        return 1
    }
    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable "${new_svc}.service" >/dev/null 2>&1 || true
    if snell_restart_unit "$new_svc"; then
        close_port "$port" both
        open_port "$new_port" both
        rm -f "$backup"
        write_outputs
        ok "用户端口修改成功: ${port} -> ${new_port}"
        return 0
    fi
    warn "新端口服务启动失败，正在回滚到 ${port}"
    unit_remove "$new_svc"
    mv -f "$new_conf" "$user_conf"
    cat "$backup" >"$user_conf"
    rm -f "$backup"
    write_snell_user_service "$port" "$user_conf"
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable "${svc}.service" >/dev/null 2>&1 || true
    snell_restart_unit "$svc" || true
    write_outputs || true
    return 1
}

snell_modify_user() {
    snell_list_users
    local mod_port user_conf svc mod_choice new_psk old_psk old_dns old_mode new_mode saved_mode
    local saved_dns new_dns
    read -rp "要修改的用户端口号: " mod_port
    if [[ ! $mod_port =~ ^[0-9]+$ ]] || ((10#$mod_port < 1 || 10#$mod_port > 65535)); then
        warn "无效端口号"
        pause
        return
    fi
    if [[ $mod_port == "$SNELL_PORT" ]]; then
        warn "主用户请在「修改配置 -> Snell」中操作"
        pause
        return
    fi
    user_conf="${SB_SNELL_DIR}/snell-${mod_port}.conf"
    svc="${SB_SNELL_SERVICE}-${mod_port}"
    if [[ ! -f $user_conf ]]; then
        warn "未找到端口为 ${mod_port} 的用户"
        pause
        return
    fi
    printf '  1) 修改端口  2) 重置 PSK  3) 修改 DNS  4) 修改加密模式  5) IPv6 监听  0) 返回\n'
    read -rp "请选择 [0-5]: " mod_choice
    case $mod_choice in
    1)
        snell_change_user_port "$mod_port" "$user_conf" "$svc"
        ;;
    2)
        old_psk=$(conf_value "$user_conf" psk)
        new_psk=$(gen_psk)
        conf_set "$user_conf" psk "$new_psk" || {
            warn "写入配置失败"
            pause
            return
        }
        if snell_restart_unit "$svc"; then
            write_outputs
            ok "PSK 已重置为: $new_psk"
        else
            conf_set "$user_conf" psk "$old_psk" || true
            snell_restart_unit "$svc" || true
            warn "重启失败，已回滚 PSK"
        fi
        ;;
    3)
        saved_dns=$SNELL_DNS
        prompt_snell_dns "$(conf_value "$user_conf" dns)"
        new_dns=$SNELL_DNS
        SNELL_DNS=$saved_dns
        old_dns=$(conf_value "$user_conf" dns)
        if [[ $new_dns == "$old_dns" ]]; then
            ok "DNS 未改变"
            pause
            return
        fi
        conf_set "$user_conf" dns "$new_dns" || {
            warn "写入配置失败"
            pause
            return
        }
        if snell_restart_unit "$svc"; then
            ok "DNS 修改成功"
        else
            conf_set "$user_conf" dns "$old_dns" || true
            snell_restart_unit "$svc" || true
            warn "重启失败，已回滚 DNS"
        fi
        ;;
    4)
        old_mode=$(get_conf_mode "$user_conf")
        saved_mode=$SNELL_MODE
        select_snell_mode "$old_mode"
        new_mode=$SNELL_MODE
        SNELL_MODE=$saved_mode
        if [[ $new_mode == "$old_mode" ]]; then
            ok "加密模式未改变"
            pause
            return
        fi
        conf_set "$user_conf" mode "$new_mode" || {
            warn "写入配置失败"
            pause
            return
        }
        if snell_restart_unit "$svc"; then
            write_outputs
            ok "mode 已改为 ${new_mode}（客户端需一致）"
        else
            conf_set "$user_conf" mode "$old_mode" || true
            snell_restart_unit "$svc" || true
            warn "重启失败，已回滚 mode"
        fi
        ;;
    5)
        snell_edit_user_ipv6 "$user_conf" "$svc"
        ;;
    0 | "") return 0 ;;
    *) warn "无效选项" ;;
    esac
    pause
}

snell_show_user_config() {
    snell_list_users
    local view_port user_conf port psk dns mode listen pref
    read -rp "要查看的用户端口号: " view_port
    if [[ ! $view_port =~ ^[0-9]+$ ]] || ((10#$view_port < 1 || 10#$view_port > 65535)); then
        warn "无效端口号"
        pause
        return
    fi
    if [[ $view_port == "$SNELL_PORT" ]]; then
        user_conf="$SB_SNELL_CONF"
    else
        user_conf="${SB_SNELL_DIR}/snell-${view_port}.conf"
    fi
    if [[ ! -f $user_conf ]]; then
        warn "未找到端口为 ${view_port} 的用户"
        pause
        return
    fi
    port=$(conf_port "$user_conf")
    psk=$(conf_value "$user_conf" psk)
    dns=$(conf_value "$user_conf" dns)
    mode=$(get_conf_mode "$user_conf")
    listen=$(conf_value "$user_conf" listen)
    pref=$(conf_value "$user_conf" dns-ip-preference)
    echo
    echo "========== Snell 用户配置详情 =========="
    echo "端口: $port"
    echo "监听: $listen"
    echo "PSK: $psk"
    echo "mode: $mode"
    echo "DNS 偏好: ${pref:-default}"
    echo "DNS: $dns"
    echo "节点名称: $(snell_node_name v4 "$port") / $(snell_node_name v6 "$port")"
    echo "配置文件: $user_conf"
    echo "分享链接: $SB_LINKS"
    echo "========================================"
    pause
}

snell_multi_user_menu() {
    local choice
    while :; do
        clear_screen
        section_header "Snell 多用户管理"
        printf '  %s[1]%s 查看所有用户\n' "$C_GREEN" "$C_END"
        printf '  %s[2]%s 添加新用户\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s 删除用户\n' "$C_GREEN" "$C_END"
        printf '  %s[4]%s 修改用户配置\n' "$C_GREEN" "$C_END"
        printf '  %s[5]%s 查看用户详细配置\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回主菜单\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " choice || return 0
        case "$choice" in
        1) snell_list_users; pause ;;
        2) snell_add_user ;;
        3) snell_delete_user ;;
        4) snell_modify_user ;;
        5) snell_show_user_config ;;
        0 | "") return 0 ;;
        *) warn "请输入 0-5"; pause ;;
        esac
    done
}

# ================================================================ 状态 / 重启
snell_restart_all() {
    local cf port svc bad=0
    if ! snell_enabled; then
        warn "Snell 未安装"
        return 1
    fi
    if snell_restart_unit "$SB_SNELL_SERVICE"; then
        :
    else
        warn "Snell 主服务重启失败"
        bad=1
    fi
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf && $cf != "$SB_SNELL_CONF" ]] || continue
        port=$(conf_port "$cf")
        [[ -n $port ]] || continue
        svc="${SB_SNELL_SERVICE}-${port}"
        if ! snell_restart_unit "$svc"; then
            warn "Snell 用户 ${port} 重启失败"
            bad=1
        fi
    done
    return $bad
}

restart_all_services() {
    local bad=0
    if vless_enabled; then
        if svc_restart; then
            ok "Vless 已重启"
        else
            warn "Vless 重启失败"
            bad=1
        fi
    fi
    if snell_enabled; then
        if snell_restart_all; then
            ok "Snell 已重启"
        else
            warn "Snell 重启存在失败项"
            bad=1
        fi
    fi
    return $bad
}

show_service_status() {
    local st cf port svc snell_running=0 snell_total=0
    section_header "服务状态"
    if vless_enabled; then
        if is_running; then st="${C_GREEN}运行中${C_END}"; else st="${C_RED}已停止${C_END}"; fi
    else
        st="${C_GREY}未安装${C_END}"
    fi
    printf '  %-10s %-12s %s\n' "Vless" "${VLESS_PORT}/tcp" "$st"
    if snell_enabled; then
        snell_total=1
        if snell_unit_active "$SB_SNELL_SERVICE"; then
            st="${C_GREEN}运行中${C_END}"
            snell_running=$((snell_running + 1))
        else
            st="${C_RED}已停止${C_END}"
        fi
        printf '  %-10s %-12s %s  (mode=%s)\n' "Snell 主" "${SNELL_PORT}/tcp+udp" "$st" "$SNELL_MODE"
        for cf in "$SB_SNELL_DIR"/snell-*.conf; do
            [[ -f $cf && $cf != "$SB_SNELL_CONF" ]] || continue
            port=$(conf_port "$cf")
            [[ -n $port ]] || continue
            svc="${SB_SNELL_SERVICE}-${port}"
            snell_total=$((snell_total + 1))
            if snell_unit_active "$svc"; then
                st="${C_GREEN}运行中${C_END}"
                snell_running=$((snell_running + 1))
            else
                st="${C_RED}已停止${C_END}"
            fi
            printf '  %-10s %-12s %s\n' "Snell 用户" "${port}/tcp+udp" "$st"
        done
        echo "  Snell 运行中: ${snell_running}/${snell_total}"
        if [[ $SNELL_IPV6_ENABLE == true ]]; then echo "  Snell 监听: IPv4 + IPv6"; else echo "  Snell 监听: 仅 IPv4"; fi
    else
        echo "  Snell 状态: ${C_GREY}未安装${C_END}"
    fi
    echo "  sing-box: ${SB_CORE_VER:-$(core_ver)}"
    if [[ -x $ARGO_BIN ]]; then
        printf '  Argo: %s\n' "$(argo_state)"
    fi
    echo
}

service_menu() {
    local c
    while :; do
        clear_screen
        show_service_status
        printf '  %s[1]%s 重启全部服务   %s[2]%s 仅重启 Vless\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 仅重启 Snell     %s[0]%s 返回\n\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1)
            restart_all_services
            pause
            ;;
        2)
            if vless_enabled; then
                if svc_restart; then ok "Vless 已重启"; else warn "Vless 重启失败"; fi
            else
                warn "Vless 未安装"
            fi
            pause
            ;;
        3)
            if snell_enabled; then
                if snell_restart_all; then ok "Snell 已重启"; else warn "Snell 重启存在失败项"; fi
            else
                warn "Snell 未安装"
            fi
            pause
            ;;
        0 | "") return ;;
        esac
    done
}

# ================================================================ 彻底卸载
remove_self() {
    local self p
    self=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]:-$0}")
    for p in "$self" "$SB_BIN" "$SB_DIR/sb3.sh" /usr/bin/sb3 /usr/local/bin/sb3.sh \
        /root/sb3.sh /tmp/sb3.sh "$PWD/sb3.sh" "${HOME:-/root}/sb3.sh"; do
        [[ -n $p ]] || continue
        case $p in
        /bin/bash | /bin/sh | /usr/bin/bash | /usr/bin/sh | /dev/* | /proc/* | /) continue ;;
        esac
        [[ -L $p || -f $p ]] || continue
        if [[ $p == "$self" || $p == "$SB_BIN" || $p == "$SB_DIR/sb3.sh" ]] ||
            grep -q 'SB_REPO="flyto23/sb3"' "$p" 2>/dev/null; then
            rm -f -- "$p" 2>/dev/null || true
        fi
    done
}

delete_all() {
    local ans i p left=() port svc
    local snell_ports=()
    local fw_dir_created=0 fw_v4_created=0 fw_v6_created=0 fw_nft_enabled=0
    local snell_user_created=0 snell_group_created=0
    local prev_unit_batch=${SB_UNIT_BATCH:-0}
    echo -e "${C_RED}${C_BOLD}警告: 将删除 sb3 脚本、Vless/Snell/Argo 的程序、服务、配置、日志、"
    echo -e "防火墙放行、cloudflared 登录文件、snell 系统用户以及脚本自身，且不可恢复。${C_END}"
    read -rp "确认删除? [y/N]: " ans
    [[ $ans == [yY] || $ans == [yY][eE][sS] || $ans == yes ]] || {
        echo "已取消"
        return
    }

    if [[ -f $SB_META ]]; then
        load_meta
    fi
    mapfile -t snell_ports < <(snell_collect_ports | sort -un)

    info "停止并删除服务"
    SB_UNIT_BATCH=1
    SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_SERVICE"
    unit_remove "$SB_SNELL_SERVICE"
    unit_remove "$SB_ARGO_SERVICE"
    unit_remove "$SB_ARGO_NODE_SERVICE"
    # 清掉任何残留的 sb3-snell-<port> 单元（例如配置已丢失的孤儿单元）
    for p in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service /etc/init.d/"${SB_SNELL_SERVICE}"-*; do
        [[ -f $p ]] || continue
        svc=${p##*/}
        svc=${svc%.service}
        [[ $svc == "${SB_SNELL_SERVICE}-"* ]] && unit_remove "$svc"
    done
    SB_UNIT_BATCH=$prev_unit_batch
    [[ $prev_unit_batch == 1 ]] || unit_remove_flush

    kill_by_exe "$SB_CORE" TERM
    kill_by_exe "$SB_SNELL_BIN" TERM
    kill_by_exe "$ARGO_BIN" TERM
    for ((i = 0; i < 5; i++)); do
        if ! proc_running "$SB_CORE" && ! proc_running "$SB_SNELL_BIN" && ! proc_running "$ARGO_BIN"; then
            break
        fi
        sleep 1
    done
    kill_by_exe "$SB_CORE" KILL
    kill_by_exe "$SB_SNELL_BIN" KILL
    kill_by_exe "$ARGO_BIN" KILL
    sleep 1

    info "清理防火墙放行"
    if vless_enabled || [[ -f $SB_CONFIG ]]; then
        close_port "$VLESS_PORT" tcp
    fi
    for port in "${snell_ports[@]}"; do
        close_port "$port" both
    done

    # 记录防火墙保存文件/服务是否是本脚本创建的，卸载时一并回收
    [[ -f $SB_DIR/.fw_iptables_dir_created ]] && fw_dir_created=1
    [[ -f $SB_DIR/.fw_iptables_v4_created ]] && fw_v4_created=1
    [[ -f $SB_DIR/.fw_iptables_v6_created ]] && fw_v6_created=1
    [[ -f $SB_DIR/.fw_nftables_enabled ]] && fw_nft_enabled=1
    [[ -f $SB_DIR/.snell_user_created ]] && snell_user_created=1
    [[ -f $SB_DIR/.snell_group_created ]] && snell_group_created=1

    # 先删除服务用户（依赖 /etc/sb3 里的创建标记），再删目录
    if ((snell_user_created)) || ((snell_group_created)); then
        snell_remove_service_user
    fi

    info "删除程序和配置"
    rm -f "$SB_BIN" /usr/bin/sb3 /usr/local/bin/sb3.sh
    rm -f "/etc/systemd/system/${SB_SERVICE}.service" \
        "/etc/systemd/system/${SB_SNELL_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service"
    rm -rf "/etc/systemd/system/${SB_SERVICE}.service.d" \
        "/etc/systemd/system/${SB_SNELL_SERVICE}.service.d" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service.d" \
        "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service.d"
    rm -f /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service
    rm -rf /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service.d
    rm -f /etc/systemd/system/multi-user.target.wants/sb3*.service
    rm -f /etc/init.d/"${SB_SERVICE}" /etc/init.d/"${SB_SNELL_SERVICE}" \
        /etc/init.d/"${SB_ARGO_SERVICE}" /etc/init.d/"${SB_ARGO_NODE_SERVICE}"
    rm -f /etc/runlevels/*/sb3 /etc/runlevels/*/sb3-snell /etc/runlevels/*/sb3-argo \
        /etc/runlevels/*/sb3-argo-node /etc/runlevels/*/sb3-snell-* 2>/dev/null || true
    rm -f /run/"${SB_SERVICE}.pid" /run/"${SB_SNELL_SERVICE}.pid" /run/"${SB_SNELL_SERVICE}"-*.pid \
        /run/"${SB_ARGO_SERVICE}.pid" /run/"${SB_ARGO_NODE_SERVICE}.pid"
    rm -rf "$SB_DIR" /var/log/sb3
    rm -rf /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared \
        /root/.config/cloudflared /usr/local/etc/cloudflared
    rm -rf "${TMPDIR:-/tmp}"/sb3.* 2>/dev/null || true
    remove_old_shortcuts

    # 回收脚本自己创建的防火墙持久化文件/服务状态
    ((fw_v4_created)) && rm -f /etc/iptables/rules.v4
    ((fw_v6_created)) && rm -f /etc/iptables/rules.v6
    ((fw_dir_created)) && rmdir /etc/iptables 2>/dev/null || true
    if ((fw_nft_enabled)); then
        systemctl disable nftables >/dev/null 2>&1 || true
    fi

    info "删除脚本自身"
    remove_self
    hash -r 2>/dev/null || true

    for p in "$SB_DIR" "$SB_BIN" /usr/bin/sb3 /usr/local/bin/sb3.sh /root/sb3.sh /tmp/sb3.sh \
        "/etc/systemd/system/${SB_SERVICE}.service" "/etc/systemd/system/${SB_SNELL_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service" "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service" \
        /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared /var/log/sb3; do
        if [[ -e $p || -L $p ]]; then
            left+=("$p")
        fi
    done
    for p in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service /etc/init.d/"${SB_SNELL_SERVICE}"-*; do
        [[ -e $p || -L $p ]] && left+=("$p")
    done
    ((fw_dir_created)) && [[ -e /etc/iptables ]] && left+=("/etc/iptables")
    command -v sb3 >/dev/null 2>&1 && left+=("命令 sb3 仍在: $(command -v sb3)")
    if ((fw_v4_created)) && [[ -e /etc/iptables/rules.v4 ]]; then left+=("/etc/iptables/rules.v4"); fi
    if ((fw_v6_created)) && [[ -e /etc/iptables/rules.v6 ]]; then left+=("/etc/iptables/rules.v6"); fi
    if ((snell_user_created)) && getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        left+=("系统用户 ${SB_SNELL_USER} 仍存在")
    fi
    if ((snell_group_created)) && getent group "$SB_SNELL_GROUP" >/dev/null 2>&1; then
        left+=("系统用户组 ${SB_SNELL_GROUP} 仍存在")
    fi
    if vless_enabled || [[ -f $SB_CONFIG ]]; then
        port_listening tcp "$VLESS_PORT" && left+=("端口 $VLESS_PORT 仍被监听")
    fi
    for port in "${snell_ports[@]}"; do
        if port_listening tcp "$port" || port_listening udp "$port"; then
            left+=("端口 $port 仍被监听")
        fi
    done

    echo
    if [[ ${#left[@]} -eq 0 ]]; then
        ok "卸载完成，已无残留"
    else
        warn "卸载完成，但以下内容仍在，需手动处理："
        printf '  - %s\n' "${left[@]}"
    fi
    exit 0
}

# ================================================================ 主菜单
menu_header() {
    printf '\n  %s%ssb3%s %s%s%s  %s·%s  %ssing-box %s%s\n' \
        "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$SB_VER" "$C_END" "$C_GREY" "$C_END" "$C_GREY" "${SB_CORE_VER:-未知}" "$C_END"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
    printf '  %-10s %s%-13s%s  %s\n' "Vless" "$C_GREY" "${VLESS_PORT}/tcp" "$C_END" "$(vless_state)"
    printf '  %-10s %s%-13s%s  %s\n' "Snell" "$C_GREY" "${SNELL_PORT}/tcp+udp" "$C_END" "$(snell_state)"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
}

menu() {
    local c
    while :; do
        clear_screen
        menu_header
        printf '  %s[1]%s 更新脚本        %s[4]%s 增删配置\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 配置信息        %s[5]%s 重新生成配置\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 修改配置        %s[6]%s Argo 管理\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[7]%s Snell 多用户    %s[8]%s 状态/重启\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[88]%s 删除脚本      %s[0]%s 退出脚本\n\n' \
            "$C_RED" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) update_script; pause ;;
        2) show_info; pause ;;
        3) modify_menu ;;
        4) addremove_menu ;;
        5) regenerate ;;
        6) argo_menu ;;
        7) snell_multi_user_menu ;;
        8) service_menu ;;
        88) delete_all ;;
        0 | "")
            echo "已退出"
            return
            ;;
        esac
    done
}

# ================================================================ 自检
doctor() {
    local pretty="" init_label="" avail_kb="" g4="" g6="" local_v6=0 c
    local probe_dir="${SB_DIR:-/etc/sb3}"
    local asset_arch="" libc="" asset_url="" asset_probe=""
    local worker_pid="" worker_rc=""
    [[ -d $probe_dir ]] || probe_dir="/"
    echo "========== sb3 $SB_VER 环境自检 =========="
    if [[ -r /etc/os-release ]]; then
        pretty=$(. /etc/os-release; echo "${PRETTY_NAME:-${ID:-未知}}")
    fi
    echo "系统: ${pretty:-未知}   内核: $(uname -r)   架构: $(uname -m)"
    if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
        init_label="systemd"
    elif command -v rc-service >/dev/null 2>&1; then
        init_label="OpenRC"
    elif command -v systemctl >/dev/null 2>&1; then
        init_label="systemctl 存在但 systemd 未运行（可能是容器/NAT）"
    else
        init_label="未找到 systemd/OpenRC"
    fi
    echo "初始化系统: $init_label"
    detect_memory_profile
    if [[ -r /proc/meminfo ]]; then
        avail_kb=$(awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null)
    fi
    echo "内存: 总计 ${SB_MEM_TOTAL_MB:-未知}MB，可用约 $((${avail_kb:-0} / 1024))MB   低内存保护: ${SB_GOMEMLIMIT:-未启用}"
    if command -v df >/dev/null 2>&1; then
        echo "磁盘: $(df -Pm "$probe_dir" 2>/dev/null | awk 'NR==2{print "已用 "$3"MB，剩余 "$4"MB，使用率 "$5}')"
    fi
    for c in curl tar unzip python3 bsdtar busybox ip ss timeout; do
        if command -v "$c" >/dev/null 2>&1; then printf '  %-8s OK\n' "$c"; else printf '  %-8s 缺失\n' "$c"; fi
    done
    if command -v curl >/dev/null 2>&1; then
        if curl -4 -fsSI -o /dev/null --connect-timeout 5 --max-time 12 https://github.com >/dev/null 2>&1; then
            echo "GitHub 连通性: 正常"
        else
            echo "GitHub 连通性: 失败（sing-box 下载可能卡住，可换网络或使用可用代理后重试）"
        fi
        if curl -4 -fsSI -o /dev/null --connect-timeout 5 --max-time 12 "$SNELL_RELEASE_NOTES_URL" >/dev/null 2>&1; then
            echo "Snell 版本源: 正常"
        else
            echo "Snell 版本源: 失败（将使用内置回退版本，可能较慢）"
        fi
        case $(uname -m) in
        x86_64 | amd64) asset_arch="amd64" ;;
        aarch64 | arm64) asset_arch="arm64" ;;
        armv7l | armv7) asset_arch="armv7" ;;
        esac
        [[ -f /etc/alpine-release ]] && libc="-musl"
        if [[ -n $asset_arch ]]; then
            asset_url="https://github.com/SagerNet/sing-box/releases/download/${SB_CORE_FALLBACK}/sing-box-${SB_CORE_FALLBACK#v}-linux-${asset_arch}${libc}.tar.gz"
            asset_probe=$(curl -4 -sSL --http1.1 -r 0-262143 -o /dev/null --connect-timeout 5 --max-time 20 \
                -w 'HTTP %{http_code}，首段 %{size_download}B，用时 %{time_total}s，速度 %{speed_download}B/s' \
                "$asset_url" 2>/dev/null) || asset_probe=""
            echo "sing-box 安装包实测: ${asset_probe:-探测失败（Release 下载域可能不可达，可换网络或使用可用代理）}"
        fi
        g4=$(fetch_geo 4 2>/dev/null) || g4=""
        echo "IPv4 出口探测: ${g4:-失败}"
        if command -v ip >/dev/null 2>&1 && ip -6 addr show scope global 2>/dev/null | grep -q inet6; then
            local_v6=1
        fi
        if ((local_v6)); then
            g6=$(fetch_geo 6 2>/dev/null) || g6=""
            echo "IPv6 出口探测: ${g6:-失败/不可用（将跳过 v6 节点）}"
        else
            echo "IPv6 出口探测: 本机无全局 IPv6 地址，已跳过（正常，不影响 IPv4 安装）"
        fi
    fi
    if [[ -f $SB_META ]]; then echo "安装状态: 已存在 $SB_META"; else echo "安装状态: 尚未安装"; fi
    if [[ -f $SB_LOG/install-worker.pid ]]; then
        worker_pid=$(cat "$SB_LOG/install-worker.pid" 2>/dev/null) || worker_pid=""
        if [[ -f $SB_LOG/install.exit ]]; then
            worker_rc=$(cat "$SB_LOG/install.exit" 2>/dev/null) || worker_rc="?"
            echo "后台安装进程: 已结束，退出码 $worker_rc"
        elif [[ $worker_pid =~ ^[0-9]+$ ]] && kill -0 "$worker_pid" 2>/dev/null; then
            echo "后台安装进程: 运行中（PID $worker_pid）"
        else
            echo "后台安装进程: 未在运行（日志可能停在最后阶段，可重新运行 sb3 --install 续传）"
        fi
    fi
    if [[ -s $SB_LOG/install-console.log ]]; then
        echo "---------- 后台安装输出末尾 ----------"
        tr '\r' '\n' <"$SB_LOG/install-console.log" 2>/dev/null | tail -n 8
    fi
    if [[ -f $SB_INSTALL_LOG ]]; then
        echo "---------- 最近安装阶段 ----------"
        tail -n 20 "$SB_INSTALL_LOG"
    fi
    echo "=========================================="
}

# ================================================================ 入口
main() {
    check_root
    case ${1:-} in
    -v | --version)
        echo "sb3 $SB_VER"
        return
        ;;
    install | --install)
        do_install
        return
        ;;
    install-worker | --install-worker)
        SB_WORKER=1
        trap 'printf "%s\n" "$?" >"$SB_LOG/install.exit"' EXIT
        do_install
        return
        ;;
    doctor | --doctor)
        doctor
        return
        ;;
    esac
    local active_worker=""
    active_worker=$(running_worker_pid) || active_worker=""
    if [[ -n $active_worker ]]; then
        warn "后台安装仍在运行（PID $active_worker），请等待完成后再进入菜单或修改配置"
        echo "  实时进度: tail -f $SB_LOG/install-console.log"
        echo "  查看状态: sb3 --doctor"
        [[ -t 1 ]] && tail_follow_worker "$active_worker" "$SB_LOG/install-console.log"
        return 0
    fi
    if [[ ! -f $SB_META || ! -x $SB_CORE ]]; then
        do_install
        return
    fi
    detect_pm
    detect_arch
    detect_init
    detect_memory_profile
    load_meta
    # 只在启动时读取一次内核版本，菜单每次重绘不再执行 sing-box 进程
    SB_CORE_VER=$(core_ver)
    if [[ -n $IPV4 && -z $V4_COUNTRY ]] || [[ -n $IPV6 && -z $V6_COUNTRY ]]; then
        refresh_ips
        save_meta
        write_outputs >/dev/null 2>&1 || true
    fi
    menu
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
