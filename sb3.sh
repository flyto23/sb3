#!/usr/bin/env bash
# sb3 - 轻量 sing-box (Vless) + Snell v6 + Cloudflare Argo 管理脚本
# Author: flyto23
# License: GPL-3.0

SB_VER="v2.5.6"
SB_REPO="flyto23/sb3"
SB_RAW="https://raw.githubusercontent.com/${SB_REPO}/main/sb3.sh"
SB_API="https://api.github.com/repos/${SB_REPO}/contents/sb3.sh?ref=main"
SB_CORE_FALLBACK="v1.14.10"

normalize_sb_dir() {
    local d=$1 r=""
    if command -v realpath >/dev/null 2>&1; then
        r=$(realpath -m -- "$d" 2>/dev/null) || r=""
        if [[ -n $r ]]; then
            r=$(printf '%s' "$r" | tr -s '/')
            r=${r%/}
            [[ -n $r ]] || r=/
            printf '%s' "$r"; return 0
        fi
    fi
    [[ $d == /* ]] || return 1
    local -a segs=() sb_dir_parts=()
    local IFS=/ seg
    read -r -a segs <<<"$d"
    for seg in "${segs[@]}"; do
        case $seg in
        "" | .) continue ;;
        ..)
            ((${#sb_dir_parts[@]} > 0)) && sb_dir_parts=("${sb_dir_parts[@]:0:${#sb_dir_parts[@]}-1}")
            ;;
        *) sb_dir_parts+=("$seg") ;;
        esac
    done
    local path=""
    for seg in "${sb_dir_parts[@]}"; do path+="/$seg"; done
    [[ -n $path ]] || path="/"
    printf '%s' "$path"
}

validate_sb_dir() {
    local raw=${SB_DIR:-} d
    if [[ -z $raw ]]; then printf '%s\n' "错误: SB_DIR 不能为空" >&2; return 1; fi
    case $raw in
    *[[:space:]]*) printf '%s\n' "错误: SB_DIR 不能包含空白字符: $raw" >&2; return 1 ;;
    esac
    case $raw in
    /*) ;;
    *) printf '%s\n' "错误: SB_DIR 必须是绝对路径: $raw" >&2; return 1 ;;
    esac
    d=$(normalize_sb_dir "$raw") || { printf '%s\n' "错误: 无法规范化 SB_DIR: $raw" >&2; return 1; }
    case $d in
    "" | / | /etc | /usr | /bin | /sbin | /lib | /lib64 | /var | /root | /home | /tmp | /boot | /dev | /proc | /sys | /run | /opt)
        printf '%s\n' "错误: SB_DIR 不能设置为系统目录: $d" >&2; return 1 ;;
    esac
    SB_DIR=$d
    return 0
}

SB_DIR="${SB_DIR:-/etc/sb3}"
validate_sb_dir || exit 1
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
SB_SCRIPT_BAK="$SB_DIR/sb3.sh.bak"
SB_BIN="/usr/local/bin/sb3"
SB_SERVICE="sb3"
SB_SNELL_SERVICE="sb3-snell"
SB_ARGO_SERVICE="sb3-argo"
SB_ARGO_NODE_SERVICE="sb3-argo-node"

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

err() { echo -e "${C_RED}错误:${C_END} $*" >&2; exit 1; }
info() { echo -e "${C_CYAN}$*${C_END}"; }
ok() { echo -e "${C_GREEN}$*${C_END}"; }
warn() { echo -e "${C_YELLOW}$*${C_END}"; }

# 阶段提示只写入安装日志（不在终端刷屏）；被 OOM/断网终止后可据此定位
mark() {
    local msg="$*"
    if [[ -d $SB_LOG ]]; then
        printf '%s %s\n' "$(date '+%F %T')" "$msg" >>"$SB_INSTALL_LOG" 2>/dev/null || true
    fi
}

# install.log 超过上限时截断为最近 500 行，防止多次安装无限增长
trim_install_log() {
    local f=$SB_INSTALL_LOG max=${SB_INSTALL_LOG_MAX:-524288} size=""
    [[ -f $f ]] || return 0
    size=$(wc -c <"$f" 2>/dev/null | tr -d '[:space:]') || size=""
    [[ $size =~ ^[0-9]+$ ]] || return 0
    (( size > max )) || return 0
    local tmp
    tmp=$(new_secure_tmp "$f") || return 0
    if ! tail -n 500 "$f" >"$tmp" 2>/dev/null; then rm -f "$tmp"; return 0; fi
    mv -f "$tmp" "$f" || rm -f "$tmp"
}

ensure_sensitive_permissions() {
    local f
    for f in "$SB_META" "$SB_CONFIG" "$SB_LINKS" "$SB_CLASH" "$SB_CLIENT" "$SB_SURGE" "$ARGO_LINKS" "$ARGO_NODE_CONFIG"; do
        [[ -f $f ]] || continue
        chmod 600 "$f" 2>/dev/null || true
    done
}

sb_cleanup_tmp() {
    [[ ${BASHPID:-$$} == "$$" ]] || return 0
    rm -rf -- "$SB_TMP_ROOT" 2>/dev/null || true
}

pause() { echo; read -rp "按回车继续..." _; }
clear_screen() { [[ -t 1 ]] && clear 2>/dev/null; return 0; }
confirm() {
    local a
    read -rp "${1:-确认} [y/N]: " a
    [[ $a == [yY] || $a == [yY][eE][sS] ]]
}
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
tty_red() { local msg="${C_RED}$*${C_END}"; printf '%b\n' "$msg" >/dev/tty 2>/dev/null || printf '%b\n' "$msg" >&2; }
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
        if [[ -z $v ]]; then
            tty_red "  域名不能为空"
            continue
        fi
        v="${v#http://}"
        v="${v#https://}"
        v="${v%%/*}"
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
    [[ ${#need[@]} -gt 0 ]] && { pkg_install "${need[@]}" || err "依赖安装失败，请手动安装: ${need[*]}"; }
    command -v curl >/dev/null 2>&1 || err "缺少 curl"
    command -v tar >/dev/null 2>&1 || err "缺少 tar"
}

detect_arch() {
    case $(uname -m) in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64 | armv8*) ARCH=arm64 ;;
    armv7l | armv7) ARCH=armv7 ;;
    *) err "暂不支持此架构: $(uname -m)" ;;
    esac
}

# 按 /proc/self/cgroup 定位本进程 cgroup（cgroup namespace 下仍可用）；测试可覆盖路径
cgroup_mem_limit_bytes() {
    local root=${SB_CGROUP_ROOT:-/sys/fs/cgroup}
    local pcg=${SB_PROC_CGROUP:-/proc/self/cgroup}
    local line path dir val min=""
    if [[ -r $pcg ]]; then
        while IFS= read -r line; do
            [[ $line == 0::* ]] || continue
            path=${line#0::}
            dir="${root}${path%/}"
            [[ -d $dir ]] || dir=$root
            while :; do
                if [[ -r "$dir/memory.max" ]]; then
                    val=$(cat "$dir/memory.max" 2>/dev/null) || val=""
                    if [[ $val =~ ^[0-9]+$ ]]; then
                        if [[ -z $min ]] || ((val < min)); then min=$val; fi
                    fi
                fi
                [[ $dir == "$root" ]] && break
                [[ $dir == / ]] && break
                dir=${dir%/*}
                [[ -n $dir ]] || break
            done
            break
        done <"$pcg"
    fi
    if [[ -n $min ]]; then printf '%s' "$min"; return 0; fi
    if [[ -r "$root/memory.max" ]]; then
        val=$(cat "$root/memory.max" 2>/dev/null) || val=""
        if [[ $val =~ ^[0-9]+$ ]]; then printf '%s' "$val"; return 0; fi
    fi
    if [[ -r $pcg ]]; then
        while IFS=: read -r _ ctrls path; do
            case ",$ctrls," in
            *,memory,*) ;;
            *) continue ;;
            esac
            dir="${root}/memory${path%/}"
            [[ -r "$dir/memory.limit_in_bytes" ]] || dir="${root}/memory"
            if [[ -r "$dir/memory.limit_in_bytes" ]]; then
                val=$(cat "$dir/memory.limit_in_bytes" 2>/dev/null) || val=""
                if [[ $val =~ ^[0-9]+$ ]] && (( ${#val} <= 12 )); then
                    printf '%s' "$val"; return 0
                fi
            fi
        done <"$pcg"
    fi
    if [[ -r "$root/memory/memory.limit_in_bytes" ]]; then
        val=$(cat "$root/memory/memory.limit_in_bytes" 2>/dev/null) || val=""
        if [[ $val =~ ^[0-9]+$ ]] && (( ${#val} <= 12 )); then printf '%s' "$val"; return 0; fi
    fi
    return 1
}

cgroup_mem_current_bytes() {
    local root=${SB_CGROUP_ROOT:-/sys/fs/cgroup}
    local pcg=${SB_PROC_CGROUP:-/proc/self/cgroup}
    local line path dir
    if [[ -r $pcg ]]; then
        while IFS= read -r line; do
            [[ $line == 0::* ]] || continue
            path=${line#0::}
            dir="${root}${path%/}"
            [[ -r "$dir/memory.current" ]] && { cat "$dir/memory.current" 2>/dev/null; return 0; }
            break
        done <"$pcg"
    fi
    if [[ -r "$root/memory.current" ]]; then cat "$root/memory.current" 2>/dev/null; return 0; fi
    return 1
}

# 小于 512MB 内存的机器给 Go 版 sing-box 设置软内存上限，降低被 OOM 终止的概率
# 优先读取 cgroup 限额（容器里更准确），无限制时回退 /proc/meminfo
detect_memory_profile() {
    local meminfo="${1:-}" kb="" limit="" limit_bytes="" current_bytes="" total_mb=0
    SB_GOMEMLIMIT=""
    SB_MEM_TOTAL_MB=0
    SB_MEM_CURRENT_MB=""
    if [[ -z $meminfo ]]; then
        limit_bytes=$(cgroup_mem_limit_bytes 2>/dev/null) || limit_bytes=""
        current_bytes=$(cgroup_mem_current_bytes 2>/dev/null) || current_bytes=""
        if [[ $current_bytes =~ ^[0-9]+$ ]]; then
            SB_MEM_CURRENT_MB=$((current_bytes / 1024 / 1024))
        fi
        [[ -z $limit_bytes ]] && meminfo=/proc/meminfo
    fi
    if [[ $limit_bytes =~ ^[0-9]+$ ]]; then
        total_mb=$((limit_bytes / 1024 / 1024))
    else
        [[ -r $meminfo ]] || return 0
        kb=$(awk '/^MemTotal:/{print $2; exit}' "$meminfo" 2>/dev/null) || kb=""
        [[ $kb =~ ^[0-9]+$ ]] || return 0
        total_mb=$((kb / 1024))
    fi
    SB_MEM_TOTAL_MB=$total_mb
    if ((total_mb > 0 && total_mb < 512)); then
        limit=$((total_mb / 4))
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
# 小文件/短文本统一用 http_get；大文件（sing-box/Snell 安装包）统一走 download_file 续传
http_get() {
    local url=$1 out=${2:-}
    if [[ $out ]]; then
        curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time "${SB_DOWNLOAD_TIMEOUT:-900}" -o "$out" "$url"
    else
        curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time "${SB_DOWNLOAD_TIMEOUT:-900}" "$url"
    fi
}

fetch_script() {
    local out=$1
    if curl -fsSL --retry 2 --connect-timeout 15 \
        -H "Accept: application/vnd.github.raw" \
        -H "User-Agent: sb3-script" \
        "$SB_API" -o "$out"; then
        return 0
    fi
    curl -fsSL --retry 3 --connect-timeout 15 -o "$out" "${SB_RAW}?v=$(date +%s)"
}

# 带硬超时、低速保护、进度显示、失败保留断点的下载；重跑同一命令即可续传
download_file() {
    local url=$1 out=$2 label=$3 max_time=${4:-${SB_DOWNLOAD_TIMEOUT:-900}}
    local rc attempt_fresh=0 tty_progress=0 kill_retry=0 max_retries=${SB_DOWNLOAD_RETRIES:-10}
    [[ $max_retries =~ ^[0-9]+$ ]] || max_retries=10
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
        # 137/143 = 被 SIGKILL/SIGTERM 终止（常见于小内存机 OOM，或控制台断开发送信号）；稍等后断点续传重试
        if ((rc == 137 || rc == 143)) && ((kill_retry < max_retries)); then
            kill_retry=$((kill_retry + 1))
            warn "${label} 下载被系统终止，2 秒后重试（$kill_retry/$max_retries）..."
            sync 2>/dev/null || true
            sleep 2
            continue
        fi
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

core_install_version() {
    local ver=$1 tmp url libc="" newbin staged cache need_download=1 digest=""
    [[ $PM == apk ]] && libc="-musl"
    url="https://github.com/SagerNet/sing-box/releases/download/${ver}/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    cache="$SB_CACHE_DIR/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    mkdir -p "$SB_CACHE_DIR" || { warn "创建缓存目录失败"; return 1; }
    if [[ -s $cache ]] && tar -tzf "$cache" >/dev/null 2>&1; then
        need_download=0
        mark "复用已下载完整的 sing-box 安装包..."
    fi
    if ((need_download)) && ! download_file "$url" "$cache" "sing-box ${ver} (${ARCH}${libc})" "${SB_DOWNLOAD_TIMEOUT:-900}"; then
        warn "sing-box 下载失败；未完成文件已保留，重新运行脚本会尝试断点续传"
        return 1
    fi
    if command -v sha256sum >/dev/null 2>&1 || command -v openssl >/dev/null 2>&1; then
        digest=$(core_asset_digest "$ver" "${url##*/}" 2>/dev/null) || digest=""
        if [[ -n $digest ]]; then
            if ! verify_sha256_file "$cache" "$digest"; then
                rm -f "$cache"
                warn "sing-box 安装包 SHA256 校验失败，已删除缓存文件"
                return 1
            fi
            mark "sing-box 安装包 SHA256 校验通过"
        else
            warn "未能获取 sing-box 官方 SHA256，跳过校验"
        fi
    else
        warn "缺少 sha256sum/openssl，跳过 sing-box SHA256 校验"
    fi
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || { warn "mktemp 失败"; return 1; }
    if ! tar -xzf "$cache" -C "$tmp" --strip-components=1; then
        rm -rf "$tmp"; rm -f "$cache"; warn "解压 sing-box 失败"; return 1
    fi
    newbin="$tmp/sing-box"
    [[ -x $newbin ]] || { rm -rf "$tmp"; warn "解压后未找到 sing-box"; return 1; }
    mkdir -p "$SB_DIR/bin" || { rm -rf "$tmp"; return 1; }
    rm -f "$SB_CORE".new.* 2>/dev/null || true
    staged="$SB_CORE.new.$$"
    if ! install -m 755 "$newbin" "$staged"; then
        rm -rf "$tmp"; rm -f "$staged"; warn "安装 sing-box 失败"; return 1
    fi
    rm -rf "$tmp"
    # 先释放临时文件再执行校验，避免 /tmp 为 tmpfs 时在校验阶段额外占内存
    if ! "$staged" version >/dev/null 2>&1; then
        rm -f "$staged"; warn "新版本 sing-box 无法运行，未替换现有核心"; return 1
    fi
    if [[ ${SB_SKIP_CHECK:-0} != 1 && -f $SB_CONFIG ]] &&
        ! "$staged" check -c "$SB_CONFIG" >/dev/null 2>&1; then
        rm -f "$staged"; warn "新版本 sing-box 配置校验失败，未替换现有核心"; return 1
    fi
    if ! mv -f "$staged" "$SB_CORE"; then
        rm -f "$staged"; warn "替换 sing-box 失败"; return 1
    fi
    if [[ ${SB_KEEP_CACHE:-0} == 1 ]]; then
        mark "已保留 sing-box 安装包缓存: $cache"
    else
        rm -f "$cache"
        rmdir "$SB_CACHE_DIR" 2>/dev/null || true
    fi
    "$SB_CORE" version >/dev/null 2>&1
}

install_core() {
    core_install_version "$SB_CORE_FALLBACK" || err "sing-box 安装失败"
}

core_ver() {
    [[ -x $SB_CORE ]] || { echo "未安装"; return; }
    "$SB_CORE" version 2>/dev/null | head -n1 | awk '{print $3}'
}

core_supports_snell_v6() {
    local v=${SB_CORE_VER:-} major minor rest
    [[ -n $v ]] || v=$(core_ver)
    v=${v#v}
    IFS=. read -r major minor rest <<<"$v"
    [[ $major =~ ^[0-9]+$ && $minor =~ ^[0-9]+$ ]] || return 1
    ((major > 1 || (major == 1 && minor >= 14)))
}

core_latest_version() {
    local tag
    tag=$(curl -fsSL --connect-timeout 10 --max-time 20 -H 'User-Agent: sb3-script' \
        https://api.github.com/repos/SagerNet/sing-box/releases/latest 2>/dev/null |
        sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z]+)*$ ]] || return 1
    printf '%s' "$tag"
}

parse_asset_digest() {
    local asset=$1
    sed 's/},[[:space:]]*{/}\n{/g' |
        grep -F "\"name\":\"$asset\"" |
        sed -n 's/.*"digest":"sha256:\([0-9a-fA-F]\{64\}\)".*/\1/p' | head -n 1 |
        grep -E '^[0-9a-fA-F]{64}$'
}

core_asset_digest() {
    local ver=$1 asset=$2 json=""
    json=$(curl -fsSL --connect-timeout 10 --max-time 20 -H 'User-Agent: sb3-script' \
        "https://api.github.com/repos/SagerNet/sing-box/releases/tags/${ver}" 2>/dev/null) || return 1
    printf '%s' "$json" | parse_asset_digest "$asset"
}

verify_sha256_file() {
    local file=$1 want=${2,,} actual=""
    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum "$file" 2>/dev/null) || return 1
        actual=${actual%% *}
    elif command -v openssl >/dev/null 2>&1; then
        actual=$(openssl dgst -sha256 "$file" 2>/dev/null) || return 1
        actual=${actual##* }
    else
        return 2
    fi
    [[ -n $actual && ${actual,,} == "$want" ]]
}

check_core_update() {
    local cur latest
    cur=$(core_ver)
    latest=$(core_latest_version) || { warn "检查 sing-box 更新失败"; return 1; }
    info "当前 sing-box: ${cur:-未知}"
    info "最新 sing-box:  $latest"
    if [[ "v$cur" == "$latest" ]]; then
        ok "sing-box 已是最新版本"
    else
        warn "有新版本可用: v$cur -> $latest（使用 sb3 --update-core 更新）"
    fi
}

normalize_core_version() {
    local v=${1//[[:space:]]/}
    [[ $v == v* ]] || v="v$v"
    [[ $v =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z]+)*$ ]] || return 1
    printf '%s' "$v"
}

update_core() {
    local cur target=${1:-} backup="" failed=0
    cur=$(core_ver)
    if [[ -z $target ]]; then
        target=$(core_latest_version) || { warn "检查 sing-box 更新失败"; return 1; }
    else
        target=$(normalize_core_version "$target") || { warn "版本号格式无效: $1"; return 1; }
    fi
    if [[ "v$cur" == "$target" ]]; then ok "sing-box 已是 $target"; return 0; fi
    confirm "更新 sing-box：$cur -> $target，并重启相关服务？" || return 0
    if [[ -x $SB_CORE ]]; then
        backup="$SB_CORE.bak.$$"
        cp -a "$SB_CORE" "$backup" 2>/dev/null || { warn "无法备份当前核心，已取消升级"; return 1; }
    fi
    if ! core_install_version "$target"; then
        [[ -n $backup ]] && rm -f "$backup"
        warn "sing-box 更新失败，保留当前版本"
        return 1
    fi
    vless_enabled && { svc_restart || failed=1; }
    argo_node_enabled && { argo_node_restart || failed=1; }
    if ((failed)); then
        warn "新版本核心未能启动服务，回滚旧核心..."
        if [[ -n $backup && -f $backup ]]; then
            mv -f "$backup" "$SB_CORE"
            chmod 755 "$SB_CORE" 2>/dev/null || true
            vless_enabled && { svc_restart || true; }
            argo_node_enabled && { argo_node_restart || true; }
        fi
        return 1
    fi
    [[ -n $backup ]] && rm -f "$backup"
    SB_CORE_VER=$(core_ver)
    ok "sing-box 已更新: $cur -> $target"
}

core_update_menu() {
    local c v
    while :; do
        clear_screen
        section_header "更新 sing-box 核心"
        info "当前内核: ${SB_CORE_VER:-$(core_ver)}"
        printf '\n'
        printf '  %s[1]%s 指定版本\n' "$C_GREEN" "$C_END"
        printf '  %s[2]%s 最新稳定版\n' "$C_GREEN" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1)
            read -rp "输入 sing-box 版本（如 v1.14.10）: " v
            [[ -n $v ]] || continue
            with_write_lock update_core "$v" || true
            pause
            ;;
        2)
            with_write_lock update_core || true
            pause
            ;;
        0 | "") return ;;
        *) warn "无效选项"; pause ;;
        esac
    done
}

install_self() {
    local src="" tmp="" real
    if [[ -f $0 && $0 != /dev/fd/* && $0 != /proc/*/fd/* ]]; then
        src=$(readlink -f "$0" 2>/dev/null || echo "$0")
    else
        tmp=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || err "mktemp 失败"
        fetch_script "$tmp" || { rm -f "$tmp"; err "下载脚本失败: $SB_RAW"; }
        src=$tmp
    fi
    real=$(readlink -f "$SB_DIR/sb3.sh" 2>/dev/null || echo "$SB_DIR/sb3.sh")
    if [[ $src != "$real" && $src != "$SB_DIR/sb3.sh" ]]; then
        cp -f "$src" "$SB_DIR/sb3.sh" || err "写入脚本失败"
    fi
    chmod 755 "$SB_DIR/sb3.sh"
    mkdir -p /usr/local/bin
    [[ -d $SB_BIN && ! -L $SB_BIN ]] && err "$SB_BIN 是目录，请先处理"
    if [[ ! -L $SB_BIN || $(readlink "$SB_BIN" 2>/dev/null) != "$SB_DIR/sb3.sh" ]]; then
        rm -f "$SB_BIN"
        ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    fi
    [[ -n $tmp ]] && rm -f "$tmp"
    return 0
}

clean_alias_file() {
    [[ -f $1 ]] || return 0
    sed -i -E \
        -e '/^[[:space:]]*alias[[:space:]]+sb3=/d' \
        -e '/^[[:space:]]*alias[[:space:]]+(sing-box|suoha)=.*(sb3|suoha)/d' \
        "$1" 2>/dev/null
}

shortcut_is_sb3() {
    local f=$1 target
    if [[ -L $f ]]; then
        target=$(readlink -f "$f" 2>/dev/null) || return 1
        [[ -n $target && $target == "$SB_DIR/"* ]] && return 0
        f=$target
    fi
    [[ -f $f ]] || return 1
    grep -q 'SB_REPO="flyto23/sb3"' "$f" 2>/dev/null && return 0
    grep -q '^# sb3 - 轻量 sing-box' "$f" 2>/dev/null
}

remove_old_shortcuts() {
    local f
    for f in /usr/local/bin/sing-box /usr/bin/sing-box /usr/local/bin/suoha /usr/bin/suoha; do
        [[ -L $f || -f $f ]] || continue
        shortcut_is_sb3 "$f" && rm -f -- "$f"
    done
    for f in /root/.bashrc /root/.bash_profile /root/.bash_login /root/.profile /root/.zshrc; do
        clean_alias_file "$f"
    done
}

# ---------------------------------------------------------------- 公网 IP
valid_ipv4() {
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS=. a
    for a in $1; do ((10#$a >= 0 && 10#$a <= 255)) || return 1; done
}

valid_ipv6() {
    [[ $1 == *:* ]] || return 1
    [[ ${1,,} == fe80* || $1 == ::1 ]] && return 1
    valid_ipv6_addr "$1"
}

valid_ipv6_addr() {
    local addr=$1 g n=0 idx=0 total
    local -a groups=()
    [[ $addr == *:* && $addr != *[!0-9A-Fa-f:.]* ]] || return 1
    [[ $addr == *:::* ]] && return 1
    [[ $addr == :* && $addr != ::* ]] && return 1
    [[ $addr == *: && $addr != *:: ]] && return 1
    if [[ $addr == *::* ]]; then
        [[ ${addr#*::} == *::* ]] && return 1
        local left=${addr%%::*} right=${addr#*::}
        local -a lgroups=() rgroups=()
        [[ -n $left ]] && IFS=: read -r -a lgroups <<<"$left"
        [[ -n $right ]] && IFS=: read -r -a rgroups <<<"$right"
        groups=("${lgroups[@]}" "${rgroups[@]}")
    else
        IFS=: read -r -a groups <<<"$addr"
    fi
    total=${#groups[@]}
    for g in "${groups[@]}"; do
        idx=$((idx + 1))
        if [[ $g == *.* ]]; then
            [[ $idx -eq $total ]] || return 1
            valid_ipv4 "$g" || return 1
            n=$((n + 2))
        elif [[ $g =~ ^[0-9A-Fa-f]{1,4}$ ]]; then
            n=$((n + 1))
        else
            return 1
        fi
    done
    if [[ $addr == *::* ]]; then
        ((n < 8))
    else
        ((n == 8))
    fi
}

fetch_geo() {
    local v=$1 ip cc out u key val raw
    for u in https://www.cloudflare.com/cdn-cgi/trace https://one.one.one.one/cdn-cgi/trace; do
        out=$(curl -"$v" -fsS --connect-timeout 3 --max-time 5 "$u" 2>/dev/null) || continue
        ip="" cc=""
        while IFS='=' read -r key val; do
            case $key in
            ip) ip=${val//[[:space:]]/} ;;
            loc) cc=${val//[[:space:]]/} ;;
            esac
        done <<<"$out"
        cc=${cc,,}
        if [[ $v == 4 ]] && valid_ipv4 "$ip"; then
            [[ $cc =~ ^[a-z]{2}$ ]] || cc=""
            printf '%s %s' "$ip" "$cc"; return 0
        fi
        if [[ $v == 6 ]] && valid_ipv6 "$ip"; then
            [[ $cc =~ ^[a-z]{2}$ ]] || cc=""
            printf '%s %s' "${ip%%\%*}" "$cc"; return 0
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
    if command -v ip >/dev/null 2>&1; then
        v6addrs=$(ip -6 addr show scope global 2>/dev/null) || v6addrs=""
        [[ $v6addrs == *inet6* ]] || probe_v6=0
    fi
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    (fetch_geo 4 >"$tmp/v4") & p4=$!
    ((probe_v6)) && { (fetch_geo 6 >"$tmp/v6") & p6=$!; }
    wait "$p4" 2>/dev/null || true
    ((probe_v6)) && wait "$p6" 2>/dev/null || true
    geo=""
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

# 启动时若已有公网 IP 但缺国家码，自动补刷新一次；失败后冷却，避免每次启动都等超时。
maybe_refresh_geo() {
    local wait_file="$SB_DIR/.geo_retry" now last
    [[ -z ${IPV4:-} || -n ${V4_COUNTRY:-} ]] && [[ -z ${IPV6:-} || -n ${V6_COUNTRY:-} ]] && return 0
    now=$(date +%s 2>/dev/null) || now=0
    last=$(cat "$wait_file" 2>/dev/null) || last=0
    [[ $now =~ ^[0-9]+$ && $last =~ ^[0-9]+$ ]] || last=0
    if ((now > 0 && now >= last && now - last < ${GEO_RETRY_INTERVAL:-3600})); then
        return 0
    fi
    refresh_ips || true
    save_meta || true
    write_outputs >/dev/null 2>&1 || true
    if [[ -z ${IPV4:-} || -n ${V4_COUNTRY:-} ]] && [[ -z ${IPV6:-} || -n ${V6_COUNTRY:-} ]]; then
        rm -f "$wait_file" 2>/dev/null || true
    else
        printf '%s\n' "$now" >"$wait_file" 2>/dev/null || true
        chmod 600 "$wait_file" 2>/dev/null || true
    fi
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

gen_reality_sid() {
    local sid=""
    if [[ -r /dev/urandom ]] && command -v od >/dev/null 2>&1; then
        sid=$(od -An -N4 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    fi
    [[ $sid =~ ^[0-9a-fA-F]{8}$ ]] || sid=$(printf '%04x%04x' "$RANDOM" "$RANDOM")
    REALITY_SID=$sid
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
valid_dns_name() {
    local d=$1 label
    local IFS=.
    (( ${#d} >= 1 && ${#d} <= 253 )) || return 1
    [[ $d != .* && $d != *. && $d != *..* ]] || return 1
    for label in $d; do
        [[ $label =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || return 1
    done
    return 0
}

valid_domain() { [[ $1 == *.* ]] && valid_dns_name "$1"; }
valid_uuid() { [[ $1 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; }
vless_enabled() { [[ ${VLESS_INSTALLED:-1} == 1 ]]; }

write_config() {
    local tmp listen="0.0.0.0"
    [[ -n $IPV6 ]] && listen="::"
    mkdir -p "$SB_LOG"
    tmp=$(new_secure_tmp "$SB_CONFIG") || { warn "mktemp 失败"; return 1; }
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
        { "uuid": "$VLESS_UUID", "flow": "xtls-rprx-vision" }
      ],
      "tls": {
        "enabled": true,
        "server_name": "$REALITY_SNI",
        "reality": {
          "enabled": true,
          "handshake": { "server": "$REALITY_SNI", "server_port": 443 },
          "private_key": "$REALITY_PVK",
          "short_id": ["$REALITY_SID"]
        }
      }
    }
  ],
  "outbounds": [{ "type": "direct", "tag": "direct" }]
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
    [[ $ver == v4 ]] && cc=${V4_COUNTRY:-} || cc=${V6_COUNTRY:-}
    [[ -n $cc ]] || cc=xx
    printf '%s-%s-%s' "${cc,,}" "$proto" "$ver"
}

vless_link() {
    printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&type=tcp#%s\n' \
        "$VLESS_UUID" "$1" "$VLESS_PORT" "$REALITY_SNI" "$(urlencode "$REALITY_PBK")" "$REALITY_SID" "$2"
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
      short-id: "$REALITY_SID"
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
      "utls": { "enabled": true, "fingerprint": "chrome" },
      "reality": { "enabled": true, "public_key": "$REALITY_PBK", "short_id": "$REALITY_SID" }
    }
  }
EOF
}

join_commas() {
    local first=1 x
    for x in "$@"; do
        if ((first)); then printf '%s' "$x"; first=0; else printf ',\n%s' "$x"; fi
    done
}

pid_exe_is() {
    local pid=$1 exe=$2 real
    real=$(readlink "/proc/$pid/exe" 2>/dev/null) || return 1
    [[ ${real% (deleted)} == "$exe" ]]
}

proc_running() {
    local exe=$1 d pid
    for d in /proc/[0-9]*; do
        pid=${d##*/}
        pid_exe_is "$pid" "$exe" && return 0
    done
    return 1
}

kill_by_exe() {
    local exe=$1 sig=${2:-TERM} d pid
    for d in /proc/[0-9]*; do
        pid=${d##*/}
        [[ $pid == "$$" ]] && continue
        pid_exe_is "$pid" "$exe" && kill -s "$sig" "$pid" 2>/dev/null
    done
}

pattern_running() {
    local exe=$1 pat=$2 pid
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        pid_exe_is "$pid" "$exe" && return 0
    done
    return 1
}

kill_by_pattern() {
    local pat=$1 sig=${2:-TERM} exe=${1%% *} pid
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        [[ $pid == "$$" ]] && continue
        pid_exe_is "$pid" "$exe" || continue
        kill -s "$sig" "$pid" 2>/dev/null
    done
}

service_active() {
    local name=$1
    [[ $INIT == systemd ]] && systemctl is-active --quiet "${name}.service" 2>/dev/null && return 0
    [[ $INIT == openrc ]] && rc-service "$name" status >/dev/null 2>&1 && return 0
    return 1
}

service_mainpid() {
    [[ ${INIT:-} == systemd ]] || return 1
    local pid
    pid=$(systemctl show -p MainPID --value "$1.service" 2>/dev/null) || return 1
    [[ $pid =~ ^[0-9]+$ && $pid -gt 0 ]] || return 1
    printf '%s' "$pid"
}

unit_running() {
    local name=$1 exe=$2 pat=$3 pid
    service_active "$name" && return 0
    if pid=$(service_mainpid "$name"); then
        kill -0 "$pid" 2>/dev/null && return 0
    fi
    pattern_running "$exe" "$pat"
}

is_running() { unit_running "$SB_SERVICE" "$SB_CORE" "$SB_CORE run -c $SB_CONFIG"; }
argo_fixed_running() { unit_running "$SB_ARGO_SERVICE" "$ARGO_BIN" "$ARGO_BIN.*--config $ARGO_CFG"; }
argo_quick_pid_valid() {
    local pid=$1 cmd
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    pid_exe_is "$pid" "$ARGO_BIN" || return 1
    cmd=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null) || return 1
    [[ $cmd == *"tunnel"* && $cmd == *"--url"* ]]
}

argo_quick_running() {
    [[ -f $ARGO_PID ]] || return 1
    local pid; pid=$(cat "$ARGO_PID" 2>/dev/null)
    argo_quick_pid_valid "$pid"
}
argo_running() { argo_fixed_running || argo_quick_running; }
argo_node_running() { unit_running "$SB_ARGO_NODE_SERVICE" "$SB_CORE" "$SB_CORE run -c $ARGO_NODE_CONFIG"; }

wait_running() {
    local i
    for ((i = 0; i < 5; i++)); do is_running && return 0; sleep 1; done
    return 1
}

port_check_available() { command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1; }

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
    if ! port_check_available; then
        warn "缺少 ss/netstat，无法确认端口 $port 是否监听"
        return 0
    fi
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

unit_restart_or_start() {
    local name=$1 running_fn=$2
    if "$running_fn"; then
        unit_ctl restart "$name"
    else
        unit_ctl start "$name"
    fi
}

unit_wait_active() {
    local name=$1 i
    for ((i = 0; i < 10; i++)); do
        systemctl is-active --quiet "${name}.service" >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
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
            SB_UNIT_BATCH_DIRTY=1
        else
            systemctl reset-failed "${name}.service" >/dev/null 2>&1 || true
            systemctl daemon-reload >/dev/null 2>&1
        fi
        ;;
    openrc) rm -f "/etc/init.d/${name}" ;;
    esac
}

unit_remove_flush() {
    [[ ${SB_UNIT_BATCH_DIRTY:-0} == 1 ]] || return 0
    SB_UNIT_BATCH_DIRTY=0
    [[ ${INIT:-} == systemd ]] && {
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl reset-failed 'sb3*' >/dev/null 2>&1 || true
    }
    return 0
}

# write_systemd_unit <name> <description> <execstart> <after> <wants> <restart_sec> [extra_service_lines]
write_systemd_unit() {
    local name=$1 desc=$2 exec=$3 after=$4 wants=$5 restart=$6 extra=${7:-}
    {
        printf '[Unit]\nDescription=%s\nAfter=%s\n' "$desc" "$after"
        [[ -n $wants ]] && printf 'Wants=%s\n' "$wants"
        printf '\n[Service]\nType=simple\nUser=root\nExecStart=%s\nRestart=on-failure\nRestartSec=%s\n' "$exec" "$restart"
        [[ -n ${SB_GOMEMLIMIT:-} ]] && printf 'Environment=GOMEMLIMIT=%s\n' "$SB_GOMEMLIMIT"
        [[ -n $extra ]] && printf '%s\n' "$extra"
        printf '\n[Install]\nWantedBy=multi-user.target\n'
    } >"/etc/systemd/system/${name}.service"
}

# write_openrc_unit <name> <description> <command> <command_args> [output_log] [error_log]
write_openrc_unit() {
    local name=$1 desc=$2 command=$3 args=$4 out=${5:-} err=${6:-}
    {
        printf '#!/sbin/openrc-run\n'
        printf 'name="%s"\n' "$name"
        printf 'description="%s"\n' "$desc"
        printf 'command="%s"\n' "$command"
        printf 'command_args="%s"\n' "$args"
        printf 'command_background=true\n'
        printf 'pidfile="/run/%s.pid"\n' "$name"
        [[ -n ${SB_GOMEMLIMIT:-} ]] && printf 'export GOMEMLIMIT=%s\n' "$SB_GOMEMLIMIT"
        [[ -n $out ]] && printf 'output_log="%s"\n' "$out"
        [[ -n $err ]] && printf 'error_log="%s"\n' "$err"
        printf 'supervisor=supervise-daemon\n'
        printf 'depend() { need net; after firewall; }\n'
    } >"/etc/init.d/${name}"
    chmod +x "/etc/init.d/${name}"
}

install_systemd_unit() {
    local name=$1
    write_systemd_unit "$@" || return 1
    systemctl daemon-reload >/dev/null 2>&1 || return 1
    unit_ctl enable "$name"
}

install_openrc_unit() {
    local name=$1
    write_openrc_unit "$@" || return 1
    unit_ctl enable "$name"
}

install_vless_service() {
    case $INIT in
    systemd)
        install_systemd_unit "$SB_SERVICE" "sb3 (sing-box)" \
            "$SB_CORE run -c $SB_CONFIG" \
            "network-online.target nss-lookup.target" "network-online.target" 3 \
            $'LimitNOFILE=1048576\nNoNewPrivileges=true\nPrivateTmp=true' || return 1
        ;;
    openrc)
        install_openrc_unit "$SB_SERVICE" "sb3 (sing-box)" \
            "$SB_CORE" "run -c $SB_CONFIG" "$SB_LOG/access.log" "$SB_LOG/error.log" || return 1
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
        svc_start; return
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
}

update_script() {
    local tmp="$SB_DIR/.sb3.new"
    info "检查更新..."
    fetch_script "$tmp" || { rm -f "$tmp"; warn "下载失败，请检查网络"; return 1; }
    bash -n "$tmp" 2>/dev/null || { rm -f "$tmp"; warn "新脚本语法校验失败，已取消更新"; return 1; }
    cmp -s "$tmp" "$SB_DIR/sb3.sh" && { rm -f "$tmp"; ok "当前已是最新版本"; return 0; }
    chmod 755 "$tmp"
    cp -p "$SB_DIR/sb3.sh" "$SB_SCRIPT_BAK" || { rm -f "$tmp"; warn "备份当前脚本失败，已取消更新"; return 1; }
    mv -f "$tmp" "$SB_DIR/sb3.sh"
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN"
    remove_old_shortcuts
    ok "脚本已更新，重新输入 sb3 生效"
}

rollback_script() {
    [[ -f $SB_SCRIPT_BAK ]] || { warn "没有可回退的脚本备份: $SB_SCRIPT_BAK"; return 1; }
    bash -n "$SB_SCRIPT_BAK" 2>/dev/null || { warn "旧脚本备份语法校验失败，已取消回退"; return 1; }
    if ! cp -p "$SB_SCRIPT_BAK" "$SB_DIR/sb3.sh"; then
        warn "脚本回退失败"; return 1
    fi
    chmod 755 "$SB_DIR/sb3.sh" 2>/dev/null || true
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb3.sh" "$SB_BIN" 2>/dev/null || true
    remove_old_shortcuts
    ok "已回退到备份脚本，重新输入 sb3 生效"
}

change_uuid() {
    local v old=$VLESS_UUID; read -rp "新 UUID: " v
    valid_uuid "$v" || { warn "UUID 格式不正确"; pause; return; }
    VLESS_UUID=$v
    if ! commit_change; then VLESS_UUID=$old; restore_after_failed_commit; fi
    pause
}

change_vless_sni() {
    local v old=$REALITY_SNI; read -rp "新 REALITY SNI: " v
    valid_domain "$v" || { warn "域名格式不正确"; pause; return; }
    REALITY_SNI=$v
    if ! commit_change; then REALITY_SNI=$old; restore_after_failed_commit; fi
    pause
}

modify_vless() {
    vless_enabled || { warn "Vless 未安装，请先到「增删配置」中添加"; pause; return; }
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
        1) with_write_lock change_port VLESS_PORT tcp ;;
        2) with_write_lock change_uuid ;;
        3) with_write_lock change_vless_sni ;;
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
    vless_enabled || { warn "Vless 未安装"; pause; return; }
    confirm "删除 Vless 配置？" || return
    remove_vless_files
    VLESS_INSTALLED=0 VLESS_UUID="" REALITY_PVK="" REALITY_PBK="" REALITY_SID=""
    save_meta; write_outputs; ok "Vless 已删除"; pause
}

# ---------------------------------------------------------------- Argo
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
        rm -f "$ARGO_BIN"; warn "cloudflared 下载失败"; return 1
    }
    chmod 755 "$ARGO_BIN"
    "$ARGO_BIN" --version >/dev/null 2>&1 || { warn "cloudflared 无法运行"; return 1; }
}

argo_node_enabled() { [[ -n ${ARGO_NODE_PORT:-} && -n ${ARGO_NODE_UUID:-} && -n ${ARGO_NODE_PATH:-} ]]; }

argo_node_name() {
    local cc
    [[ ${ARGO_IP_VERSION:-4} == 6 ]] && cc=${V6_COUNTRY:-} || cc=${V4_COUNTRY:-}
    [[ -n $cc ]] || cc=xx
    printf '%s-Vless-v%s' "${cc,,}" "${ARGO_IP_VERSION:-4}"
}

pick_port() {
    local p i
    for ((i = 0; i < 50; i++)); do
        p=$((10000 + RANDOM % 50000))
        port_listening tcp "$p" && continue
        printf '%s' "$p"; return 0
    done
    printf '%s' "$((20000 + RANDOM % 20000))"
}

state_badge() {
    case $1 in
    missing) printf '%s○ 未安装%s' "$C_GREY" "$C_END" ;;
    running) printf '%s● 运行中%s' "$C_GREEN" "$C_END" ;;
    stopped) printf '%s● 已停止%s' "$C_RED" "$C_END" ;;
    esac
}

argo_state() {
    if [[ ! -x $ARGO_BIN ]]; then state_badge missing
    elif argo_running; then state_badge running
    else state_badge stopped; fi
}

argo_node_state() {
    if ! argo_node_enabled; then printf '%s○ 未配置%s' "$C_GREY" "$C_END"
    elif argo_node_running; then printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else printf '%s● 已停止%s' "$C_RED" "$C_END"; fi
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
    argo_node_enabled || { warn "Argo 节点未配置"; return 1; }
    local tmp
    mkdir -p "$SB_LOG"
    tmp=$(new_secure_tmp "$ARGO_NODE_CONFIG") || { warn "mktemp 失败"; return 1; }
    cat >"$tmp" <<EOF
{
  "log": { "level": "warn", "timestamp": true, "output": "$SB_LOG/argo-node.log" },
  "inbounds": [
    {
      "type": "vless",
      "tag": "argo-in",
      "listen": "127.0.0.1",
      "listen_port": $ARGO_NODE_PORT,
      "users": [{ "name": "sb3", "uuid": "$ARGO_NODE_UUID", "flow": "" }],
      "transport": { "type": "ws", "path": "$ARGO_NODE_PATH" }
    }
  ],
  "outbounds": [{ "type": "direct", "tag": "direct" }]
}
EOF
    if ! "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1; then
        tail -n 5 "$SB_DIR/.check.log"
        rm -f "$tmp" "$SB_DIR/.check.log"
        warn "Argo 节点配置校验失败"; return 1
    fi
    rm -f "$SB_DIR/.check.log"
    mv -f "$tmp" "$ARGO_NODE_CONFIG"
    chmod 600 "$ARGO_NODE_CONFIG"
}

install_argo_node_service() {
    case $INIT in
    systemd)
        install_systemd_unit "$SB_ARGO_NODE_SERVICE" "sb3 argo node (sing-box)" \
            "$SB_CORE run -c $ARGO_NODE_CONFIG" \
            "network-online.target nss-lookup.target" "network-online.target" 3 \
            $'LimitNOFILE=1048576\nNoNewPrivileges=true\nPrivateTmp=true' || return 1
        ;;
    openrc)
        install_openrc_unit "$SB_ARGO_NODE_SERVICE" "sb3 argo node (sing-box)" \
            "$SB_CORE" "run -c $ARGO_NODE_CONFIG" \
            "$SB_LOG/argo-node.out.log" "$SB_LOG/argo-node.err.log" || return 1
        ;;
    esac
}

argo_node_restart() {
    argo_node_enabled || { warn "Argo 节点未配置"; return 1; }
    unit_restart_or_start "$SB_ARGO_NODE_SERVICE" argo_node_running
    if ! wait_port tcp "$ARGO_NODE_PORT"; then
        warn "Argo 节点服务启动失败"
        [[ -f $SB_LOG/argo-node.log ]] && tail -n 10 "$SB_LOG/argo-node.log"
        return 1
    fi
}

argo_service() {
    case $INIT in
    systemd)
        install_systemd_unit "$SB_ARGO_SERVICE" "sb3 argo tunnel" \
            "$ARGO_BIN --edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run" \
            "network-online.target" "network-online.target" 5 || return 1
        ;;
    openrc)
        install_openrc_unit "$SB_ARGO_SERVICE" "sb3 argo tunnel" \
            "$ARGO_BIN" "--edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run" || return 1
        ;;
    esac
}

argo_svc_start() {
    [[ -f $ARGO_CFG ]] || { warn "固定隧道未配置"; return 1; }
    [[ -f $ARGO_NODE_CONFIG ]] && { argo_node_restart || return 1; }
    unit_restart_or_start "$SB_ARGO_SERVICE" argo_fixed_running
    sleep 2
    if ! argo_fixed_running; then
        warn "cloudflared 启动失败"
        [[ -f $ARGO_LOG ]] && tail -n 20 "$ARGO_LOG"
        return 1
    fi
}

argo_svc_stop() { unit_ctl stop "$SB_ARGO_SERVICE"; }

argo_quick_stop() {
    local pid
    if [[ -f $ARGO_PID ]]; then
        pid=$(cat "$ARGO_PID" 2>/dev/null)
        if argo_quick_pid_valid "$pid"; then
            kill "$pid" 2>/dev/null
        fi
        rm -f "$ARGO_PID"
    fi
    [[ -n ${ARGO_QUICK_HOST:-} ]] && { ARGO_QUICK_HOST=""; save_meta; }
}

choose_argo_ipver() {
    local v
    while :; do
        v=$(ask "Argo 边缘 IP 版本 [4/6]" "4")
        case $v in
        4) printf '4'; return 0 ;;
        6) [[ -n $IPV6 ]] && { printf '6'; return 0; }; tty_red "  IPv6 不可用，请选择 4" ;;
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
    [[ -n $ARGO_NODE_UUID ]] || { warn "生成 UUID 失败"; return 1; }
    ARGO_NODE_PATH="/${ARGO_NODE_UUID%%-*}"
    if [[ $ipver == 6 && -z $V6_COUNTRY ]]; then
        geo=$(fetch_geo 6) || geo=""; [[ -n $geo ]] && read -r _ V6_COUNTRY <<<"$geo"
    elif [[ $ipver == 4 && -z $V4_COUNTRY ]]; then
        geo=$(fetch_geo 4) || geo=""; [[ -n $geo ]] && read -r _ V4_COUNTRY <<<"$geo"
    fi
    write_argo_node_config || return 1
    install_argo_node_service
    argo_node_restart || return 1
    save_meta
}

argo_prepare_node() {
    ARGO_CHOSEN_IPVER=$(choose_argo_ipver) || return 1
    setup_argo_node "$ARGO_CHOSEN_IPVER" || return 1
}

vless_ws_link() {
    local name=$1 addr=$2 port=$3 host=$4 path=$5 security=$6 params
    params="encryption=none&security=$security&type=ws&host=$(urlencode "$host")&path=$(urlencode "$path")"
    [[ $security == tls ]] && params+="&sni=$(urlencode "$host")"
    printf 'vless://%s@%s:%s?%s#%s\n' "$ARGO_NODE_UUID" "$addr" "$port" "$params" "$(urlencode "$name")"
}

write_argo_links() {
    local host=$1 name
    [[ -n $host && -n $ARGO_NODE_UUID && -n $ARGO_NODE_PATH ]] || { warn "Argo 节点信息不完整"; return 1; }
    name=$(argo_node_name)
    {
        echo "# Argo 节点（Vless）"
        vless_ws_link "$name" "$host" 443 "$host" "$ARGO_NODE_PATH" tls
        vless_ws_link "${name}-80" "$host" 80 "$host" "$ARGO_NODE_PATH" none
        echo "# TLS 端口可改为 2053 2083 2087 2096 8443"
        echo "# 非 TLS 端口可改为 8080 8880 2052 2082 2086 2095（Cloudflare 需关闭 Always Use HTTPS）"
    } | atomic_write_file "$ARGO_LINKS" 600
}

show_argo_result() {
    [[ -s $ARGO_LINKS ]] || { warn "尚未生成 Argo 节点信息"; return 1; }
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
    argo_fixed_running && { warn "固定隧道正在运行，请先停止固定隧道"; return 1; }
    unit_remove "$SB_ARGO_SERVICE"
    rm -f "$ARGO_CFG" "$ARGO_LINKS"
    ARGO_DOMAIN=""; save_meta
    local host i url
    if argo_quick_running; then
        argo_quick_stop
        sleep 1
    fi
    ARGO_QUICK_HOST=""; save_meta
    argo_prepare_node || return 1
    local ipver=$ARGO_CHOSEN_IPVER
    nohup "$ARGO_BIN" tunnel --url "http://localhost:$ARGO_NODE_PORT" --no-autoupdate \
        --edge-ip-version "$ipver" --protocol http2 >"$ARGO_LOG" 2>&1 &
    echo $! >"$ARGO_PID"
    info "等待 Argo 分配地址..."
    for ((i = 0; i < 20; i++)); do
        url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$ARGO_LOG" 2>/dev/null | head -n1)
        [[ $url ]] && break
        sleep 1
    done
    [[ -n $url ]] || { warn "获取地址失败，查看日志: $ARGO_LOG"; return 1; }
    host=${url#https://}
    ARGO_QUICK_HOST=$host; save_meta
    write_argo_links "$host" || return 1
    ok "快速隧道已启动: https://$host"
    show_argo_result
    echo "注意：快速隧道在重启服务器或重新创建后失效"
}

argo_fixed() {
    section_header "固定隧道"
    argo_install || return 1
    argo_quick_running && { warn "检测到快速隧道正在运行，已停止快速隧道"; argo_quick_stop; }
    ARGO_QUICK_HOST=""; rm -f "$ARGO_LINKS"; save_meta
    local domain name tunnel_id
    if [[ ! -f /root/.cloudflared/cert.pem ]]; then
        info "首次使用，请按提示登录 Cloudflare..."
        "$ARGO_BIN" tunnel login || { warn "登录失败"; return 1; }
    fi
    "$ARGO_BIN" tunnel list 2>/dev/null; echo
    domain=$(ask_domain "绑定域名（如 sb.example.com）" "")
    [[ -n $domain ]] || { warn "域名不能为空"; return 1; }
    name="sb3-$(tr '[:upper:]' '[:lower:]' <<<"$domain" | tr '.' '-')"
    name=${name:0:40}; name=${name%-}
    if ! "$ARGO_BIN" tunnel list 2>/dev/null | awk '{print $2}' | grep -qx "$name"; then
        "$ARGO_BIN" tunnel create "$name" >/dev/null || { warn "创建隧道失败"; return 1; }
    fi
    tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    [[ $tunnel_id ]] || { warn "未找到隧道"; return 1; }
    if [[ ! -f /root/.cloudflared/$tunnel_id.json ]]; then
        "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel create "$name" >/dev/null || { warn "重建隧道失败"; return 1; }
        tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
        [[ $tunnel_id && -f /root/.cloudflared/$tunnel_id.json ]] || { warn "隧道凭据缺失"; return 1; }
    fi
    "$ARGO_BIN" tunnel route dns --overwrite-dns "$name" "$domain" >/dev/null 2>&1 || { warn "绑定域名失败"; return 1; }
    argo_prepare_node || return 1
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
        save_meta; write_argo_links "$domain" || return 1
        ok "固定隧道已启动: https://$domain"; show_argo_result
    else
        warn "固定隧道启动失败"; return 1
    fi
}

argo_status() {
    clear_screen
    section_header "Argo 状态"
    [[ -x $ARGO_BIN ]] || { warn "cloudflared 未安装"; pause; return; }
    printf '  cloudflared: %s\n' "$(argo_state)"
    printf '  Argo 节点: %s\n' "$(argo_node_state)"
    printf '  快速隧道: %s\n' "$(argo_quick_state)"
    printf '  固定隧道: %s\n\n' "$(argo_fixed_state)"
    "$ARGO_BIN" tunnel list 2>/dev/null
    printf '\n%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
    printf '  %s[1]%s 启动固定隧道  %s[2]%s 停止全部隧道  %s[3]%s 重启固定隧道\n' \
        "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
    printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
    local a; read -rp "请选择: " a
    case $a in
    1) argo_svc_start && ok "已启动" ;;
    2) argo_svc_stop; argo_quick_stop; ok "已停止" ;;
    3) argo_svc_stop; sleep 1; argo_svc_start && ok "已重启" ;;
    0 | "") return ;;
    esac
    [[ $a != 0 && $a != "" ]] && pause
}

argo_delete_tunnel() {
    clear_screen
    section_header "删除 Argo 隧道"
    [[ -x $ARGO_BIN ]] || { warn "cloudflared 未安装"; return; }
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
        argo_svc_stop; rm -f "$ARGO_CFG"; ARGO_DOMAIN=""; save_meta
        argo_quick_running || rm -f "$ARGO_LINKS"
    fi
    ok "已删除隧道: $name"
}

# 仅删除 sb3 固定隧道自己的凭据；~/.cloudflared 下其他 Tunnel 与 cert.pem 保持不动。
argo_remove_owned_credentials() {
    local id
    id=$(awk '/^tunnel:[[:space:]]*[^[:space:]]+/{print $2; exit}' "$ARGO_CFG" 2>/dev/null)
    if [[ $id =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        rm -f "/root/.cloudflared/${id}.json" 2>/dev/null || true
        rmdir /root/.cloudflared 2>/dev/null || true
    fi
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
    argo_remove_owned_credentials
    rm -f "$ARGO_BIN" "$ARGO_CFG" "$ARGO_LOG" "$ARGO_PID" "$ARGO_NODE_CONFIG" "$ARGO_LINKS" \
        "/run/${SB_ARGO_SERVICE}.pid" "/run/${SB_ARGO_NODE_SERVICE}.pid"
    ARGO_NODE_PORT="" ARGO_NODE_UUID="" ARGO_NODE_PATH="" ARGO_IP_VERSION="4" ARGO_QUICK_HOST="" ARGO_DOMAIN=""
    save_meta; ok "Argo 已卸载"
}

argo_menu() {
    local c
    while :; do
        clear_screen
        argo_header
        printf '  %s[1]%s 快速隧道        %s[4]%s 删除隧道\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 固定隧道        %s[5]%s 卸载 Argo\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 状态/启停\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回主菜单\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) with_write_lock argo_quick; pause ;;
        2) with_write_lock argo_fixed; pause ;;
        3) with_write_lock argo_status ;;
        4) with_write_lock argo_delete_tunnel; pause ;;
        5) with_write_lock argo_uninstall; pause ;;
        0 | "") return ;;
        esac
    done
}

vless_state() {
    if ! vless_enabled; then state_badge missing
    elif is_running; then state_badge running
    else state_badge stopped; fi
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
            printf 'REALITY_SID=%q\n' "$REALITY_SID"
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
    : "${VLESS_PORT:=55201}" "${SNELL_PORT:=55301}" "${REALITY_SNI:=www.microsoft.com}"
    : "${VLESS_UUID:=}" "${REALITY_PVK:=}" "${REALITY_PBK:=}" "${REALITY_SID:=}" "${VLESS_INSTALLED:=1}"
    : "${SNELL_PSK:=}" "${SNELL_DNS:=}" "${SNELL_MODE:=default}"
    : "${SNELL_DNS_IP_PREFERENCE:=default}" "${SNELL_IPV6_ENABLE:=true}" "${SNELL_INSTALLED:=0}"
    : "${IPV4:=}" "${IPV6:=}" "${V4_COUNTRY:=}" "${V6_COUNTRY:=}"
    : "${ARGO_NODE_PORT:=}" "${ARGO_NODE_UUID:=}" "${ARGO_NODE_PATH:=}"
    : "${ARGO_IP_VERSION:=4}" "${ARGO_QUICK_HOST:=}" "${ARGO_DOMAIN:=}"
}

# ================================================================ Snell 基础
snell_supported() {
    local id=""
    [[ -r /etc/os-release ]] && id=$(. /etc/os-release; echo "${ID:-}")
    [[ $id == debian || $id == ubuntu ]] && [[ ${INIT:-} == systemd ]] && command -v systemctl >/dev/null 2>&1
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

psk_safe_for_conf() {
    local psk=$1
    [[ $psk != *\"* && $psk != *\\* && $psk != *,* &&
        $psk != *$'\n'* && $psk != *$'\r'* && $psk != *$'\t'* ]]
}

check_psk_for_v6() {
    local psk="$1" len
    if ! psk_safe_for_conf "$psk"; then
        tty_red "  PSK 不能包含双引号、反斜杠、逗号或制表符/换行符"; return 1
    fi
    len=$(printf '%s' "$psk" | LC_ALL=C wc -c | tr -d ' ')
    ((len >= SNELL_PSK_MIN && len <= SNELL_PSK_MAX)) && return 0
    tty_red "  PSK 长度为 ${len} 字节，Snell v6 要求 ${SNELL_PSK_MIN}-${SNELL_PSK_MAX} 字节"
    return 1
}

fetch_snell_release_notes() {
    local notes=""
    notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 8 "$SNELL_RELEASE_NOTES_URL" 2>/dev/null) || notes=""
    [[ -z $notes ]] && notes=$(curl -fsSL --compressed --connect-timeout 4 --max-time 8 "$SNELL_RELEASE_NOTES_URL_ZH" 2>/dev/null) || notes=""
    printf '%s' "$notes"
}

get_latest_snell_v6_version() {
    local ver=""
    ver=$(fetch_snell_release_notes | grep -oE "snell-server-v6\.[0-9]+\.[0-9]+[a-zA-Z0-9]*" | awk '
        BEGIN { best = ""; bestv = "" }
        {
            v = $0; sub(/^snell-server-v/, "", v)
            ver = v; suffix = ""
            if (match(ver, /[a-zA-Z]+[0-9]*$/)) {
                suffix = tolower(substr(ver, RSTART)); ver = substr(ver, 1, RSTART - 1)
            }
            split(ver, part, ".")
            stage = 3; seq = 0
            if (suffix != "") {
                stage = (suffix ~ /^rc/) ? 2 : 1
                digits = suffix; gsub(/[^0-9]/, "", digits)
                if (digits != "") seq = digits + 0
            }
            key = sprintf("%03d.%03d.%03d.%d.%04d", part[1]+0, part[2]+0, part[3]+0, stage, seq)
            if (key > best) { best = key; bestv = v }
        }
        END { print bestv }
    ')
    [[ -n $ver ]] && printf 'v%s' "$ver" || printf '%s' "$SNELL_V6_FALLBACK"
}

snell_download_url_for() {
    local resolved_version="$1" arch; arch=$(uname -m)
    case $arch in
    x86_64 | amd64) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-amd64.zip' "$resolved_version" ;;
    i386 | i686) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-i386.zip' "$resolved_version" ;;
    aarch64 | arm64) printf 'https://dl.nssurge.com/snell/snell-server-%s-linux-aarch64.zip' "$resolved_version" ;;
    *) warn "Snell v6 不支持当前架构: ${arch}"; return 1 ;;
    esac
}

install_snell_binary() {
    local resolved url tmp_dir zip cache ver_out="" staged arch
    if [[ -x $SB_SNELL_BIN ]]; then
        ver_out=$("$SB_SNELL_BIN" --v 2>&1) || ver_out=""
        [[ ${ver_out,,} == *v6* ]] && return 0
    fi
    if ! command -v unzip >/dev/null 2>&1; then
        pkg_install unzip >/dev/null 2>&1 || { warn "缺少 unzip，无法解压 Snell"; return 1; }
        command -v unzip >/dev/null 2>&1 || { warn "缺少 unzip，无法解压 Snell"; return 1; }
    fi
    resolved=$(get_latest_snell_v6_version)
    url=$(snell_download_url_for "$resolved") || return 1
    arch=$(uname -m)
    cache="$SB_CACHE_DIR/snell-server-${resolved}-${arch}.zip"
    mkdir -p "$SB_CACHE_DIR" || { warn "创建缓存目录失败"; return 1; }
    tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/sb3.XXXXXX") || { warn "创建临时目录失败"; return 1; }
    zip="$cache"
    if [[ -s $zip ]] && unzip -t "$zip" >/dev/null 2>&1; then
        mark "复用已下载完整的 Snell 安装包..."
    elif ! download_file "$url" "$zip" "Snell v6 ${resolved} (${arch})" "${SB_SNELL_DOWNLOAD_TIMEOUT:-600}"; then
        rm -rf "$tmp_dir"; warn "Snell 下载失败；未完成文件已保留，重新运行可续传"; return 1
    fi
    if ! unzip -p "$zip" snell-server >"$tmp_dir/snell-server" 2>/dev/null || [[ ! -s $tmp_dir/snell-server ]]; then
        rm -rf "$tmp_dir"; rm -f "$zip"; warn "Snell 压缩包解压失败，已清理损坏缓存"; return 1
    fi
    # unzip -p 写出的文件没有执行位，校验前先补上
    chmod 755 "$tmp_dir/snell-server" || { rm -rf "$tmp_dir"; warn "Snell 程序权限设置失败"; return 1; }
    snell_binary_runnable "$tmp_dir/snell-server" || { rm -rf "$tmp_dir"; return 1; }
    mkdir -p "$SB_DIR/bin"
    staged="$SB_SNELL_BIN.new.$$"
    install -m 755 "$tmp_dir/snell-server" "$staged" || { rm -rf "$tmp_dir"; rm -f "$staged"; warn "写入 Snell 程序失败"; return 1; }
    if ! mv -f "$staged" "$SB_SNELL_BIN"; then
        rm -rf "$tmp_dir"; rm -f "$staged"; warn "替换 Snell 程序失败"; return 1
    fi
    rm -rf "$tmp_dir"
    rm -f "$cache"
    rmdir "$SB_CACHE_DIR" 2>/dev/null || true
    snell_binary_runnable || { warn "Snell 程序校验失败"; return 1; }
}

conf_value() {
    grep -E "^[[:space:]]*$2[[:space:]]*=" "$1" 2>/dev/null | head -n 1 |
        sed -e 's/^[^=]*=[[:space:]]*//' -e 's/[[:space:]]*$//'
}

conf_port() { conf_value "$1" listen | sed -n 's/.*:\([0-9][0-9]*\)$/\1/p'; }

atomic_write_file() {
    local target=$1 mode=${2:-600} validator=${3:-} tmp
    mkdir -p "$(dirname "$target")" 2>/dev/null || return 1
    tmp=$(umask 077; mktemp "${target}.XXXXXX") || return 1
    if ! cat >"$tmp"; then rm -f "$tmp"; return 1; fi
    if [[ -n $validator ]] && ! "$validator" "$tmp"; then rm -f "$tmp"; return 1; fi
    if [[ -f $target ]]; then
        chmod --reference="$target" "$tmp" 2>/dev/null || chmod "$mode" "$tmp" 2>/dev/null || true
        chown --reference="$target" "$tmp" 2>/dev/null || true
    else
        chmod "$mode" "$tmp" 2>/dev/null || true
        chown root:root "$tmp" 2>/dev/null || true
    fi
    mv -f "$tmp" "$target" || { rm -f "$tmp"; return 1; }
}

new_secure_tmp() {
    local target=$1
    (umask 077; mktemp "${target}.XXXXXX")
}

conf_set() {
    local tmp
    tmp=$(new_secure_tmp "$1") || return 1
    if ! awk -v k="$2" -v v="$3" '
        BEGIN { done = 0 }
        $0 ~ "^[[:space:]]*" k "[[:space:]]*=" && !done { print k " = " v; done = 1; next }
        { print }
        END { if (!done) print k " = " v }
    ' "$1" >"$tmp"; then
        rm -f "$tmp"; return 1
    fi
    if [[ -f $1 ]]; then
        chmod --reference="$1" "$tmp" 2>/dev/null || chmod 600 "$tmp" 2>/dev/null || true
        chown --reference="$1" "$tmp" 2>/dev/null || true
    fi
    mv -f "$tmp" "$1" || { rm -f "$tmp"; return 1; }
}

get_conf_mode() { local mode; mode=$(conf_value "$1" mode); printf '%s' "${mode:-default}"; }
conf_ipv6() { grep -Eq '^[[:space:]]*listen[[:space:]]*=.*(\[::\]|::0)' "$1" 2>/dev/null; }

build_snell_listen() {
    local port="$1" ipv6="${2:-${SNELL_IPV6_ENABLE:-false}}"
    [[ $ipv6 == true ]] && printf '0.0.0.0:%s,[::]:%s' "$port" "$port" || printf '0.0.0.0:%s' "$port"
}

listen_replace_port() {
    printf '%s\n' "$1" | awk -v o="$2" -v n="$3" 'BEGIN { FS = OFS = "," }
        { for (i = 1; i <= NF; i++) sub(":" o "[[:space:]]*$", ":" n, $i); print }'
}

write_snell_conf_file() {
    local conf_file="$1" listen="$2" psk="$3" dns="${4:-1.1.1.1,8.8.8.8}" mode="${5:-default}" pref="${6:-default}"
    mkdir -p "$(dirname "$conf_file")" || return 1
    {
        printf '[snell-server]\n'
        printf 'listen = %s\n' "$listen"
        printf 'psk = %s\n' "$psk"
        printf 'mode = %s\n' "$mode"
        printf 'dns-ip-preference = %s\n' "$pref"
        printf 'dns = %s\n' "$dns"
    } | atomic_write_file "$conf_file" 600
}

write_snell_main_config() {
    [[ -n $SNELL_PSK ]] || return 1
    [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
    [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
    [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    ensure_snell_config_dir || return 1
    [[ -z ${IPV6:-} || ${SNELL_IPV6_ENABLE:-false} != true ]] && SNELL_IPV6_ENABLE="false"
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
        [[ -n $system_dns ]] && { printf '%s' "$system_dns"; return 0; }
    fi
    printf '1.1.1.1,8.8.8.8'
}

validate_dns_host() {
    local host=$1
    if [[ $host =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        valid_ipv4 "$host"
        return $?
    fi
    if [[ $host == *:* ]]; then
        valid_ipv6_addr "$host"
        return $?
    fi
    valid_dns_name "$host"
}

validate_dns_input() {
    local dns_input="${1//[[:space:]]/}" item old_ifs
    [[ -n $dns_input ]] || return 1
    old_ifs="$IFS"; IFS=','
    for item in $dns_input; do
        validate_dns_host "$item" || { IFS="$old_ifs"; return 1; }
    done
    IFS="$old_ifs"
}

# ================================================================ Snell 服务
ensure_snell_config_dir() {
    mkdir -p "$SB_SNELL_DIR" || return 1
    chown root:root "$SB_SNELL_DIR" 2>/dev/null || true
    chmod 700 "$SB_SNELL_DIR" 2>/dev/null || true
}

snell_remove_service_user() {
    [[ -f $SB_DIR/.snell_user_created || -f $SB_DIR/.snell_group_created ]] || return 0
    if getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        pkill -u "$SB_SNELL_USER" >/dev/null 2>&1 || true
        [[ -f $SB_DIR/.snell_user_created ]] && userdel "$SB_SNELL_USER" >/dev/null 2>&1 || true
    fi
    if [[ -f $SB_DIR/.snell_group_created ]] && ! getent passwd "$SB_SNELL_USER" >/dev/null 2>&1; then
        getent group "$SB_SNELL_GROUP" >/dev/null 2>&1 && groupdel "$SB_SNELL_GROUP" >/dev/null 2>&1 || true
    fi
    [[ -f $SB_DIR/.snell_user_created ]] && rm -f "/var/mail/${SB_SNELL_USER}" "/var/spool/mail/${SB_SNELL_USER}" 2>/dev/null || true
}

snell_binary_runnable() {
    local bin=${1:-$SB_SNELL_BIN} out=""
    out=$("$bin" --v 2>&1) || { warn "Snell 程序无法运行${out:+: $out}"; return 1; }
    [[ ${out,,} == *v6* ]] || { warn "Snell 程序版本异常: ${out:-未知}"; return 1; }
}

snell_show_start_error() {
    command -v journalctl >/dev/null 2>&1 || return 0
    echo "  Snell 最近日志:"
    journalctl -u "${1}.service" -n 8 --no-pager 2>/dev/null | sed 's/^/    /' || true
}

write_snell_main_service() {
    ensure_snell_config_dir || return 1
    install_systemd_unit "$SB_SNELL_SERVICE" "sb3 Snell Proxy Service (v6)" \
        "${SB_SNELL_BIN} -c ${SB_SNELL_CONF}" "network.target" "" "2s" \
        $'WorkingDirectory=/\nLimitNOFILE=65536\nStandardOutput=journal\nStandardError=journal\nSyslogIdentifier=sb3-snell' || return 1
}

write_snell_user_service() {
    local port="$1" user_conf="$2" svc="${SB_SNELL_SERVICE}-${1}"
    local extra
    extra=$'WorkingDirectory=/\nLimitNOFILE=65536\nStandardOutput=journal\nStandardError=journal\nSyslogIdentifier=sb3-snell-'"${port}"
    write_systemd_unit "$svc" "sb3 Snell Proxy Service (Port ${port}, v6)" \
        "${SB_SNELL_BIN} -c ${user_conf}" "network.target" "" "2s" "$extra"
}

snell_restart_unit() {
    local svc=$1
    systemctl restart "${svc}.service" >/dev/null 2>&1 || return 1
    unit_wait_active "$svc"
}

# snell_apply_conf_key <conf> <svc> <key> <new_value> <label> [refresh_outputs]
# 修改单个 Snell 配置项并重启；重启失败则恢复原值并再次重启。
snell_apply_conf_key() {
    local conf=$1 svc=$2 key=$3 new=$4 label=$5 refresh=${6:-0} old
    old=$(conf_value "$conf" "$key")
    conf_set "$conf" "$key" "$new" || { warn "写入配置失败"; return 1; }
    if snell_restart_unit "$svc"; then
        [[ $refresh == 1 ]] && write_outputs
        return 0
    fi
    conf_set "$conf" "$key" "$old" || true
    snell_restart_unit "$svc" || true
    warn "重启失败，已回滚 ${label}"
    return 1
}

snell_main_running() { unit_running "$SB_SNELL_SERVICE" "$SB_SNELL_BIN" "$SB_SNELL_BIN -c $SB_SNELL_CONF"; }

snell_state() {
    if ! snell_enabled; then state_badge missing
    elif snell_main_running; then state_badge running
    else state_badge stopped; fi
}

repair_snell_if_needed() {
    [[ ${SNELL_INSTALLED:-0} == 1 && -f $SB_SNELL_CONF ]] || return 0
    local unit="/etc/systemd/system/${SB_SNELL_SERVICE}.service" need_repair=0
    if [[ ! -f $unit ]] || grep -Eq '^(User=snell|ProtectSystem=strict|ReadOnlyPaths=)' "$unit" 2>/dev/null || ! snell_main_running; then
        need_repair=1
    fi
    ((need_repair == 0)) && return 0
    warn "检测到 Snell 服务配置需要更新或当前已停止，正在自动修复..."
    if install_snell; then
        save_meta || true; write_outputs || true; ok "Snell 已恢复运行"
    else
        warn "Snell 修复失败，请查看: journalctl -u ${SB_SNELL_SERVICE} -n 30 --no-pager"
    fi
}

# ================================================================ 统一节点输出
has_nodes() { [[ -n ${IPV4:-} || -n ${IPV6:-} ]] && { vless_enabled || snell_enabled; }; }

snell_node_name() {
    local ver=$1 port=$2 base; base=$(node_name Snell "$ver")
    [[ $port == "$SNELL_PORT" ]] && printf '%s' "$base" || printf '%s-%s' "$base" "$port"
}

snell_link() {
    local addr=$1 port=$2 psk=$3 mode=$4 label=$5 host=$1
    [[ $host == *:* && $host != \[* ]] && host="[$host]"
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

SNELL_OUT_PORTS=()
SNELL_OUT_PSKS=()
SNELL_OUT_MODES=()
SNELL_OUT_V6=()
SNELL_OUT_READY=0

load_snell_cache() {
    [[ ${SNELL_OUT_READY:-0} == 1 ]] && return 0
    SNELL_OUT_PORTS=() SNELL_OUT_PSKS=() SNELL_OUT_MODES=() SNELL_OUT_V6=()
    local cf port psk mode v6
    while IFS= read -r cf; do
        port=$(conf_port "$cf")
        psk=$(conf_value "$cf" psk)
        mode=$(get_conf_mode "$cf")
        [[ -n $port && -n $psk ]] || continue
        v6=0; conf_ipv6 "$cf" && v6=1
        SNELL_OUT_PORTS+=("$port")
        SNELL_OUT_PSKS+=("$psk")
        SNELL_OUT_MODES+=("$mode")
        SNELL_OUT_V6+=("$v6")
    done < <(snell_conf_files)
    SNELL_OUT_READY=1
}

NODE_PROTO=()
NODE_VER=()
NODE_ADDR=()
NODE_PORT=()
NODE_NAME=()
NODE_SNELL_IDX=()

# 按当前配置生成统一的节点条目（V4 在前、V6 在后，顺序与原输出保持一致）。
build_node_list() {
    NODE_PROTO=() NODE_VER=() NODE_ADDR=() NODE_PORT=() NODE_NAME=() NODE_SNELL_IDX=()
    load_snell_cache
    local i
    if [[ -n ${IPV4:-} ]]; then
        if vless_enabled; then
            NODE_PROTO+=(vless); NODE_VER+=(v4); NODE_ADDR+=("$IPV4")
            NODE_PORT+=("$VLESS_PORT"); NODE_NAME+=("$(node_name Vless v4)"); NODE_SNELL_IDX+=("")
        fi
        if snell_enabled; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                NODE_PROTO+=(snell); NODE_VER+=(v4); NODE_ADDR+=("$IPV4")
                NODE_PORT+=("${SNELL_OUT_PORTS[i]}")
                NODE_NAME+=("$(snell_node_name v4 "${SNELL_OUT_PORTS[i]}")")
                NODE_SNELL_IDX+=("$i")
            done
        fi
    fi
    if [[ -n ${IPV6:-} ]]; then
        if vless_enabled; then
            NODE_PROTO+=(vless); NODE_VER+=(v6); NODE_ADDR+=("$IPV6")
            NODE_PORT+=("$VLESS_PORT"); NODE_NAME+=("$(node_name Vless v6)"); NODE_SNELL_IDX+=("")
        fi
        if snell_enabled; then
            for ((i = 0; i < ${#SNELL_OUT_PORTS[@]}; i++)); do
                ((SNELL_OUT_V6[i])) || continue
                NODE_PROTO+=(snell); NODE_VER+=(v6); NODE_ADDR+=("$IPV6")
                NODE_PORT+=("${SNELL_OUT_PORTS[i]}")
                NODE_NAME+=("$(snell_node_name v6 "${SNELL_OUT_PORTS[i]}")")
                NODE_SNELL_IDX+=("$i")
            done
        fi
    fi
}

json_check_file() {
    local f=$1
    if command -v python3 >/dev/null 2>&1; then
        python3 -m json.tool "$f" >/dev/null 2>&1
    elif command -v jq >/dev/null 2>&1; then
        jq empty "$f" >/dev/null 2>&1
    else
        warn "未安装 python3/jq，跳过 JSON 语法校验"
        return 0
    fi
}

write_links() {
    local i last_ver="" ver
    has_nodes || { rm -f "$SB_LINKS"; return 0; }
    build_node_list
    {
        for ((i = 0; i < ${#NODE_NAME[@]}; i++)); do
            ver=${NODE_VER[i]}
            if [[ $ver != "$last_ver" ]]; then
                [[ -n $last_ver ]] && printf '\n'
                printf '#%s\n' "${ver^^}"
                last_ver=$ver
            fi
            if [[ ${NODE_PROTO[i]} == vless ]]; then
                if [[ $ver == v6 ]]; then
                    vless_link "[${NODE_ADDR[i]}]" "${NODE_NAME[i]}"
                else
                    vless_link "${NODE_ADDR[i]}" "${NODE_NAME[i]}"
                fi
            else
                snell_link "${NODE_ADDR[i]}" "${NODE_PORT[i]}" \
                    "${SNELL_OUT_PSKS[${NODE_SNELL_IDX[i]}]}" \
                    "${SNELL_OUT_MODES[${NODE_SNELL_IDX[i]}]}" "${NODE_NAME[i]}"
            fi
        done
    } | atomic_write_file "$SB_LINKS" 600
}

write_clash() {
    local i nm names=() n
    has_nodes || { rm -f "$SB_CLASH"; return 0; }
    build_node_list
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
        for ((i = 0; i < ${#NODE_NAME[@]}; i++)); do
            nm=${NODE_NAME[i]}
            if [[ ${NODE_PROTO[i]} == vless ]]; then
                yaml_vless "$nm" "${NODE_ADDR[i]}"
            else
                yaml_snell "$nm" "${NODE_ADDR[i]}" "${NODE_PORT[i]}" \
                    "${SNELL_OUT_PSKS[${NODE_SNELL_IDX[i]}]}" "${SNELL_OUT_MODES[${NODE_SNELL_IDX[i]}]}"
            fi
            names+=("$nm")
        done
        printf 'proxy-groups:\n  - name: PROXY\n    type: select\n    proxies:\n'
        for n in "${names[@]}"; do printf '      - "%s"\n' "$n"; done
        printf '      - DIRECT\n\n'
        cat <<'EOF'
rules:
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
    } | atomic_write_file "$SB_CLASH" 600
}

write_surge() {
    local i nm addr psk mode
    if ! snell_enabled || [[ -z ${IPV4:-} && -z ${IPV6:-} ]]; then
        rm -f "$SB_SURGE"; return 0
    fi
    build_node_list
    {
        printf '# generated by sb3 (Snell)\n'
        for ((i = 0; i < ${#NODE_NAME[@]}; i++)); do
            [[ ${NODE_PROTO[i]} == snell ]] || continue
            nm=${NODE_NAME[i]}
            addr=${NODE_ADDR[i]}
            [[ ${NODE_VER[i]} == v6 ]] && addr="[${addr}]"
            psk=$(esc "${SNELL_OUT_PSKS[${NODE_SNELL_IDX[i]}]}")
            mode=$(esc "${SNELL_OUT_MODES[${NODE_SNELL_IDX[i]}]}")
            printf '%s = snell, %s, %s, psk = %s, version = 6, mode = %s, reuse = true, tfo = true\n' \
                "$nm" "$addr" "${NODE_PORT[i]}" "$psk" "$mode"
        done
    } | atomic_write_file "$SB_SURGE" 600
}

write_singbox_client() {
    local i nm CLIENT_NAMES=() CLIENT_NODES=() tags="" n nodes snell_ok=0
    build_node_list
    core_supports_snell_v6 && snell_ok=1
    for ((i = 0; i < ${#NODE_NAME[@]}; i++)); do
        if [[ ${NODE_PROTO[i]} == vless ]]; then
            nm=${NODE_NAME[i]}
            CLIENT_NAMES+=("$nm")
            CLIENT_NODES+=("$(json_vless "$nm" "${NODE_ADDR[i]}")")
        elif ((snell_ok)); then
            nm=${NODE_NAME[i]}
            CLIENT_NAMES+=("$nm")
            CLIENT_NODES+=("$(json_snell "$nm" "${NODE_ADDR[i]}" "${NODE_PORT[i]}" \
                "${SNELL_OUT_PSKS[${NODE_SNELL_IDX[i]}]}" "${SNELL_OUT_MODES[${NODE_SNELL_IDX[i]}]}")")
        fi
    done
    [[ ${#CLIENT_NAMES[@]} -eq 0 ]] && { rm -f "$SB_CLIENT"; return 0; }
    for n in "${CLIENT_NAMES[@]}"; do
        [[ -n $tags ]] && tags+=","
        tags+="\"$n\""
    done
    nodes=$(join_commas "${CLIENT_NODES[@]}")
    if ! cat <<EOF | atomic_write_file "$SB_CLIENT" 600 json_check_file; then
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
        warn "sing-box 客户端配置生成失败：JSON 校验未通过"
        return 1
    fi
}

write_outputs() {
    SNELL_OUT_READY=0
    write_links || return 1
    write_clash || return 1
    write_surge || return 1
    write_singbox_client || return 1
}

show_result() {
    [[ -s $SB_LINKS ]] || { warn "当前没有可用的节点配置"; return 0; }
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

# ================================================================ 防火墙
fw_protos() { case "$1" in tcp | udp) printf '%s' "$1" ;; *) printf 'tcp udp' ;; esac; }

fw_atomic_save() {
    local target=$1 tmp
    shift
    [[ -d $(dirname "$target") ]] || return 1
    tmp=$(mktemp "${target}.XXXXXX") || return 1
    if ! "$@" >"$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi
    if [[ -f $target ]]; then
        chmod --reference="$target" "$tmp" 2>/dev/null || chmod 600 "$tmp" 2>/dev/null || true
        chown --reference="$target" "$tmp" 2>/dev/null || true
    else
        chmod 600 "$tmp" 2>/dev/null || true
    fi
    mv -f "$tmp" "$target" || { rm -f "$tmp"; return 1; }
}

fw_owned_path() { printf '%s/.fw_owned/%s_%s_%s' "$SB_DIR" "$1" "$2" "$3"; }
fw_owned_mark() { mkdir -p "$SB_DIR/.fw_owned" 2>/dev/null && : >"$(fw_owned_path "$1" "$2" "$3")" 2>/dev/null || true; }
fw_owned_has() { [[ -f $(fw_owned_path "$1" "$2" "$3") ]]; }
fw_owned_clear() { rm -f "$(fw_owned_path "$1" "$2" "$3")" 2>/dev/null || true; }

fw_iptables_save() {
    command -v iptables-save >/dev/null 2>&1 || return 0
    if [[ ! -d /etc/iptables ]]; then
        mkdir -p /etc/iptables 2>/dev/null || return 0
        [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_dir_created"
    fi
    [[ ! -e /etc/iptables/rules.v4 && -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_v4_created"
    fw_atomic_save /etc/iptables/rules.v4 iptables-save || true
    if command -v ip6tables-save >/dev/null 2>&1; then
        [[ ! -e /etc/iptables/rules.v6 && -d $SB_DIR ]] && : >"$SB_DIR/.fw_iptables_v6_created"
        fw_atomic_save /etc/iptables/rules.v6 ip6tables-save || true
    fi
}

fw_iptables_open() {
    local port=$1 protos=$2 changed=false t p mark
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 && "$t" -L INPUT -n >/dev/null 2>&1 || continue
        for p in $protos; do
            mark="sb3-$port-$p"
            # 已有同端口放行规则（不论谁创建的）就不再添加；自己加的规则带 comment 标记
            "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT >/dev/null 2>&1 && continue
            "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT -m comment --comment "$mark" >/dev/null 2>&1 && continue
            "$t" -I INPUT -p "$p" --dport "$port" -j ACCEPT -m comment --comment "$mark" >/dev/null 2>&1 && changed=true
        done
    done
    [[ $changed == true ]] && fw_iptables_save
}

fw_iptables_close() {
    local port=$1 protos=$2 changed=false t p mark
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        for p in $protos; do
            mark="sb3-$port-$p"
            while "$t" -C INPUT -p "$p" --dport "$port" -j ACCEPT -m comment --comment "$mark" >/dev/null 2>&1; do
                "$t" -D INPUT -p "$p" --dport "$port" -j ACCEPT -m comment --comment "$mark" >/dev/null 2>&1 || break
                changed=true
            done
        done
    done
    [[ $changed == true ]] && fw_iptables_save
}

nft_conf_matches_last() {
    local last=$1 current=${2:-/etc/nftables.conf}
    [[ -f $last ]] && cmp -s "$current" "$last"
}

fw_nft_save() {
    command -v nft >/dev/null 2>&1 && [[ -f /etc/nftables.conf ]] || return 0
    if [[ -d $SB_DIR && ! -e $SB_DIR/.fw_nftables.conf.bak ]]; then
        (umask 077; cp -p /etc/nftables.conf "$SB_DIR/.fw_nftables.conf.bak") 2>/dev/null || true
    fi
    fw_atomic_save /etc/nftables.conf nft list ruleset || return 0
    if [[ -d $SB_DIR ]]; then
        (umask 077; cp -p /etc/nftables.conf "$SB_DIR/.fw_nftables.last") 2>/dev/null || true
    fi
    if command -v systemctl >/dev/null 2>&1 && ! systemctl is-enabled --quiet nftables >/dev/null 2>&1; then
        systemctl enable nftables >/dev/null 2>&1 && [[ -d $SB_DIR ]] && : >"$SB_DIR/.fw_nftables_enabled"
    fi
}

fw_nft_input_chains() {
    nft -a list ruleset 2>/dev/null | awk -v skip4="$1" -v skip6="$2" '
        $1 == "table" { family = $2; table = $3; gsub(/[{}]/, "", table) }
        $1 == "chain" { chain = $2; gsub(/[{}]/, "", chain); in_chain = 1; next }
        in_chain && /type filter/ && /hook input/ {
            if (!((skip4 == "1" && family == "ip") || (skip6 == "1" && family == "ip6")) || table != "filter") print family " " table " " chain
        }
        in_chain && /^[[:space:]]*}/ { in_chain = 0 }
    '
}

fw_nft_open() {
    command -v nft >/dev/null 2>&1 || return 0
    local port=$1 proto=$2 skip4=0 skip6=0 chains changed=false protos family table chain p
    command -v iptables >/dev/null 2>&1 && iptables -L INPUT -n >/dev/null 2>&1 && skip4=1
    command -v ip6tables >/dev/null 2>&1 && ip6tables -L INPUT -n >/dev/null 2>&1 && skip6=1
    chains=$(fw_nft_input_chains "$skip4" "$skip6")
    [[ -n $chains ]] || return 0
    protos=$(fw_protos "$proto")
    while read -r family table chain; do
        [[ -n $family ]] || continue
        for p in $protos; do
            nft list chain "$family" "$table" "$chain" 2>/dev/null | grep -q "$p dport $port .*accept" || {
                nft insert rule "$family" "$table" "$chain" "$p" dport "$port" accept comment "sb3-$port-$p" 2>/dev/null && changed=true
            }
        done
    done <<<"$chains"
    [[ $changed == true ]] && fw_nft_save
}

fw_nft_close() {
    command -v nft >/dev/null 2>&1 || return 0
    local port=$1 rules family table chain handle
    rules=$(nft -a list ruleset 2>/dev/null | awk -v port="$port" '
        $1 == "table" { family = $2; table = $3; gsub(/[{}]/, "", table) }
        $1 == "chain" { chain = $2; gsub(/[{}]/, "", chain) }
        ($0 ~ "(tcp|udp) dport " port " .*accept") && /# handle/ && $0 ~ "sb3-" port "-" { print family " " table " " chain " " $NF }
    ')
    [[ -n $rules ]] || return 0
    while read -r family table chain handle; do
        [[ -n $handle ]] && nft delete rule "$family" "$table" "$chain" handle "$handle" 2>/dev/null || true
    done <<<"$rules"
    fw_nft_save
}

open_port() {
    local port=$1 proto=${2:-tcp} protos p; protos=$(fw_protos "$proto")
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi 'Status: active'; then
        for p in $protos; do
            ufw status 2>/dev/null | grep -qE "^${port}/${p}[[:space:]]" && continue
            ufw allow "${port}/${p}" >/dev/null 2>&1 && fw_owned_mark ufw "$port" "$p"
        done
        return 0
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do
            firewall-cmd --permanent --query-port="${port}/${p}" >/dev/null 2>&1 && continue
            firewall-cmd --permanent --add-port="${port}/${p}" >/dev/null 2>&1 && fw_owned_mark firewalld "$port" "$p"
        done
        firewall-cmd --reload >/dev/null 2>&1 || true
        return 0
    fi
    fw_iptables_open "$port" "$protos"
    fw_nft_open "$port" "$proto"
}

close_port() {
    local port=$1 proto=${2:-tcp} protos p
    [[ -n $port ]] || return 0
    protos=$(fw_protos "$proto")
    if command -v ufw >/dev/null 2>&1; then
        for p in $protos; do
            fw_owned_has ufw "$port" "$p" || continue
            ufw delete allow "${port}/${p}" >/dev/null 2>&1 || true
            fw_owned_clear ufw "$port" "$p"
        done
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        for p in $protos; do
            fw_owned_has firewalld "$port" "$p" || continue
            firewall-cmd --permanent --remove-port="${port}/${p}" >/dev/null 2>&1 || true
            fw_owned_clear firewalld "$port" "$p"
        done
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    fw_iptables_close "$port" "$protos"
    fw_nft_close "$port"
}

port_in_use() {
    case $1 in
    tcp) port_listening tcp "$2" ;;
    udp) port_listening udp "$2" ;;
    *) port_listening tcp "$2" || port_listening udp "$2" ;;
    esac
}

# port_conflict <port> <proto> [skip]
# 端口已被其他用途登记或被监听时返回 0。
# skip: vless | snell | argo | conf:<path>，用于忽略被编辑角色自身的现有占用。
port_conflict() {
    local p=$1 proto=${2:-both} skip=${3:-} cf cport
    valid_port "$p" || return 0
    p=$((10#$p))
    if [[ $skip != vless ]] && vless_enabled && [[ $p == "$VLESS_PORT" ]]; then return 0; fi
    if [[ $skip != snell && $p == "${SNELL_PORT:-}" ]] &&
        { snell_enabled || [[ -f ${SB_SNELL_CONF:-} ]]; }; then return 0; fi
    if [[ $skip != argo && -n ${ARGO_NODE_PORT:-} && $p == "$ARGO_NODE_PORT" ]]; then return 0; fi
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf ]] || continue
        [[ $skip == snell && $cf == "$SB_SNELL_CONF" ]] && continue
        [[ $skip == "conf:$cf" ]] && continue
        cport=$(conf_port "$cf")
        [[ -n $cport && $cport == "$p" ]] && return 0
    done
    port_in_use "$proto" "$p"
}

# ================================================================ 交互参数
parse_port_input() {
    valid_port "$1" || return 1
    printf '%s' "$((10#$1))"
}

ask_port() {
    local label=$1 def=$2 proto=${3:-tcp} skip=${4:-} p
    while :; do
        p=$(ask "$label" "$def")
        p=$(parse_port_input "$p") || { tty_red "  端口无效（1-65535）"; continue; }
        if port_conflict "$p" "$proto" "$skip"; then
            tty_red "  端口 $p 已被占用或与其他配置冲突"
            continue
        fi
        printf '%s' "$p"; return 0
    done
}

prompt_snell_dns() {
    local default="${1:-}" v
    while :; do
        if [[ -n $default ]]; then v=$(ask "Snell DNS 服务器（逗号分隔）" "$default")
        else v=$(ask "Snell DNS 服务器（逗号分隔，直接回车使用系统 DNS）" ""); fi
        if [[ -z $v ]]; then
            SNELL_DNS=$(get_system_dns); tty_print "  → 使用系统 DNS: $SNELL_DNS"; return 0
        fi
        v="${v//[[:space:]]/}"
        validate_dns_input "$v" && { SNELL_DNS=$v; return 0; }
        tty_red "  DNS 地址格式无效，请输入 IPv4/IPv6 地址或域名（多个用英文逗号分隔）"
    done
}

select_snell_mode() {
    local current="${1:-}" default_choice="1" raw
    case "$current" in unshaped) default_choice="2" ;; unsafe-raw) default_choice="3" ;; esac
    printf '\n  Snell 加密模式（客户端必须与服务端一致）\n'
    printf '    1) default     混淆 + AES 加密（推荐）\n'
    printf '    2) unshaped    仅 AES 加密，无混淆\n'
    printf '    3) unsafe-raw  明文传输\n'
    while :; do
        raw=$(ask "请选择加密模式 [1-3]" "$default_choice")
        case "$raw" in
        1) SNELL_MODE="default"; return 0 ;;
        2) SNELL_MODE="unshaped"; return 0 ;;
        3)
            raw=$(ask "unsafe-raw 为明文传输，确认使用? [y/N]" "N")
            [[ $raw == [yY] || $raw == [yY][eE][sS] ]] && { SNELL_MODE="unsafe-raw"; return 0; }
            tty_red "  已取消，请重新选择"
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
        default) default_choice="1" ;; prefer-ipv4) default_choice="2" ;;
        prefer-ipv6) default_choice="3" ;; ipv4-only) default_choice="4" ;; ipv6-only) default_choice="5" ;;
        esac
    fi
    printf '\n  Snell DNS 解析偏好\n'
    printf '    1) default      跟随系统默认\n    2) prefer-ipv4  优先 IPv4\n'
    printf '    3) prefer-ipv6  优先 IPv6\n    4) ipv4-only    仅 IPv4\n    5) ipv6-only    仅 IPv6\n'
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
    if [[ -z ${IPV6:-} ]] || ! valid_ipv6 "$IPV6"; then
        SNELL_IPV6_ENABLE="false"; warn "IPv6 不可用，跳过 IPv6 节点创建"; return 0
    fi
    local v; v=$(ask "Snell 启用 IPv6 监听? [Y/n]" "Y")
    [[ $v == [nN] || $v == [nN][oO] ]] && SNELL_IPV6_ENABLE="false" || SNELL_IPV6_ENABLE="true"
}

prompt_snell_params() {
    prompt_snell_dns "${SNELL_DNS:-}"
    prompt_snell_ipv6_choice
    select_snell_mode "${SNELL_MODE:-default}"
    select_snell_dns_preference "${SNELL_DNS_IP_PREFERENCE:-}"
    echo
}

prompt_install_params() {
    need_tty; echo
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" tcp vless)
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    SNELL_PORT=$(ask_port "Snell 端口" "${SNELL_PORT:-55301}" both snell)
    echo
    prompt_snell_params
}

# ================================================================ 应用配置 / 安装
commit_change() {
    save_meta || { warn "保存配置失败"; return 1; }
    apply_config && { ok "已修改并重启"; return 0; }
    warn "应用失败，请检查配置或日志"; return 1
}

apply_config() {
    vless_enabled && { write_config || return 1; }
    snell_enabled && { write_snell_main_config || return 1; }
    write_outputs || return 1
    vless_enabled && { svc_restart || return 1; }
    snell_enabled && { snell_restart_unit "$SB_SNELL_SERVICE" || { warn "Snell 重启未就绪"; return 1; }; }
    return 0
}

restore_after_failed_commit() {
    save_meta >/dev/null 2>&1 || true
    vless_enabled && write_config >/dev/null 2>&1 || true
    snell_enabled && write_snell_main_config >/dev/null 2>&1 || true
    write_outputs >/dev/null 2>&1 || true
    vless_enabled && svc_restart >/dev/null 2>&1 || true
    snell_enabled && snell_restart_unit "$SB_SNELL_SERVICE" >/dev/null 2>&1 || true
}

install_snell() {
    local prev=${SNELL_INSTALLED:-0} plen started=0
    snell_supported || { warn "Snell 仅支持 Debian / Ubuntu + systemd，已跳过 Snell 安装"; return 1; }
    valid_port "${SNELL_PORT:-}" || { warn "Snell 端口无效"; return 1; }
    vless_enabled && [[ $SNELL_PORT == "$VLESS_PORT" ]] && { warn "Snell 端口不能与 Vless 端口相同"; return 1; }
    snell_check_ipv6 || true
    install_snell_binary || return 1
    ensure_snell_config_dir || return 1
    [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
    plen=$(printf '%s' "$SNELL_PSK" | LC_ALL=C wc -c | tr -d ' ')
    if ! psk_safe_for_conf "$SNELL_PSK" || ((plen < SNELL_PSK_MIN || plen > SNELL_PSK_MAX)); then
        SNELL_PSK=$(gen_psk)
    fi
    [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
    [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
    [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    write_snell_main_config || { warn "写入 Snell 配置失败"; return 1; }
    write_snell_main_service || { warn "写入 Snell 服务失败"; return 1; }
    open_port "$SNELL_PORT" both
    if snell_restart_unit "$SB_SNELL_SERVICE" && wait_port tcp "$SNELL_PORT"; then
        started=1
    elif [[ ${SNELL_IPV6_ENABLE:-false} == true ]]; then
        warn "Snell 首次启动失败，尝试回退为仅 IPv4 监听..."
        SNELL_IPV6_ENABLE="false"
        if write_snell_main_config && snell_restart_unit "$SB_SNELL_SERVICE" && wait_port tcp "$SNELL_PORT"; then
            warn "Snell 已回退为仅 IPv4 监听并成功启动"; started=1
        fi
    fi
    if ((started == 0)); then
        warn "Snell 服务启动失败"
        snell_show_start_error "$SB_SNELL_SERVICE"
        SNELL_INSTALLED=$prev; return 1
    fi
    SNELL_INSTALLED=1; save_meta || true
}

# 返回仍在运行的后台安装 worker PID；PID 文件或进程已失效时返回失败
running_worker_pid() {
    local pid="" cmd=""
    [[ -f $SB_LOG/install-worker.pid ]] || return 1
    pid=$(cat "$SB_LOG/install-worker.pid" 2>/dev/null) || return 1
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    if [[ -r /proc/$pid/cmdline ]]; then
        cmd=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null) || cmd=""
        [[ $cmd == *"sb3.sh"* && $cmd == *"--install-worker"* ]] || return 1
    fi
    printf '%s' "$pid"
}

# 前台跟随后台安装日志；控制台断开时跟随进程结束，独立会话里的 worker 不受影响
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
            show_result
        else
            warn "后台安装失败（退出码 $rc），请查看 $SB_LOG/install-console.log 与 $SB_INSTALL_LOG"
        fi
    elif kill -0 "$pid" 2>/dev/null; then
        info "前台跟随已结束，后台安装仍在运行（PID $pid）"
        echo "  查看进度: tail -f $log"
        echo "  阶段日志: tail -f $SB_INSTALL_LOG"
    fi
    return 0
}

write_lock_acquire() {
    local lockdir="$SB_DIR/.write.lock.d" owner=""
    if (( ${SB_LOCK_DEPTH:-0} > 0 )); then
        SB_LOCK_DEPTH=$((SB_LOCK_DEPTH + 1))
        return 0
    fi
    mkdir -p "$SB_DIR" 2>/dev/null || return 1
    if command -v flock >/dev/null 2>&1; then
        exec 9>"$SB_DIR/.write.lock" 2>/dev/null || return 1
        if ! flock -w 30 9; then exec 9>&-; return 1; fi
        SB_LOCK_MODE="flock"
    else
        if ! mkdir "$lockdir" 2>/dev/null; then
            owner=$(cat "$lockdir/owner" 2>/dev/null) || owner=""
            if [[ $owner =~ ^[0-9]+$ ]] && kill -0 "$owner" 2>/dev/null; then
                return 1
            fi
            rm -rf "$lockdir" 2>/dev/null || true
            mkdir "$lockdir" 2>/dev/null || return 1
        fi
        printf '%s\n' "$$" >"$lockdir/owner" 2>/dev/null || true
        SB_LOCK_MODE="mkdir"
    fi
    SB_LOCK_DEPTH=1
    return 0
}

write_lock_release() {
    local depth=${SB_LOCK_DEPTH:-0}
    ((depth > 0)) || return 0
    depth=$((depth - 1))
    SB_LOCK_DEPTH=$depth
    ((depth > 0)) && return 0
    if [[ ${SB_LOCK_MODE:-} == flock ]]; then
        exec 9>&-
    elif [[ ${SB_LOCK_MODE:-} == mkdir ]]; then
        rm -rf "$SB_DIR/.write.lock.d" 2>/dev/null || true
    fi
    SB_LOCK_MODE=""
}

with_write_lock() {
    if ! write_lock_acquire; then
        warn "另一个 sb3 操作正在进行，请稍后重试"
        return 1
    fi
    "$@"
    local rc=$?
    write_lock_release
    return $rc
}

install_lock_acquire() {
    local lock="$SB_LOG/.install.lock" owner=""
    mkdir -p "$SB_LOG" 2>/dev/null || return 1
    if mkdir "$lock" 2>/dev/null; then
        printf '%s\n' "$$" >"$lock/owner" 2>/dev/null || true
        return 0
    fi
    owner=$(cat "$lock/owner" 2>/dev/null) || owner=""
    if [[ $owner =~ ^[0-9]+$ ]] && kill -0 "$owner" 2>/dev/null; then
        return 1
    fi
    rm -rf "$lock" 2>/dev/null || true
    mkdir "$lock" 2>/dev/null || return 1
    printf '%s\n' "$$" >"$lock/owner" 2>/dev/null || true
    return 0
}

install_lock_release() {
    rm -rf "$SB_LOG/.install.lock" 2>/dev/null || true
}

launch_detached_install() {
    local script_path="$SB_DIR/sb3.sh" console_log="$SB_LOG/install-console.log" worker_pid old_pid=""
    [[ -f $script_path ]] || { warn "后台安装需要脚本副本: $script_path"; return 1; }
    if ! install_lock_acquire; then
        warn "另一个后台安装启动流程正在进行，请稍后重试"
        return 0
    fi
    old_pid=$(running_worker_pid) || old_pid=""
    if [[ -n $old_pid ]]; then
        install_lock_release
        trap - INT HUP TERM
        warn "已有后台安装进程在运行（PID $old_pid），不会重复启动"
        [[ -t 1 ]] && tail_follow_worker "$old_pid" "$console_log"
        return 0
    fi
    : >"$console_log" || { install_lock_release; warn "无法写入后台安装日志: $console_log"; return 1; }
    rm -f "$SB_LOG/install.exit" "$SB_LOG/install-worker.pid"
    if command -v setsid >/dev/null 2>&1; then
        SB_WORKER=1 SB_FORCE_PROGRESS=1 TMPDIR="${SB_TMP_BASE:-/tmp}" setsid nohup bash "$script_path" --install-worker >"$console_log" 2>&1 </dev/null &
    else
        SB_WORKER=1 SB_FORCE_PROGRESS=1 TMPDIR="${SB_TMP_BASE:-/tmp}" nohup bash "$script_path" --install-worker >"$console_log" 2>&1 </dev/null &
    fi
    worker_pid=$!
    printf '%s\n' "$worker_pid" >"$SB_LOG/install-worker.pid"
    disown "$worker_pid" 2>/dev/null || true
    # 已交接给独立会话，前台不再响应 HUP 去误报“安装被中断”
    trap - INT HUP TERM
    # setsid 在调用方是进程组长时会 fork，$! 可能只是中间进程；等待 worker 自己写入真实 PID
    local i real_pid=""
    for ((i = 0; i < 100; i++)); do
        real_pid=$(running_worker_pid) || real_pid=""
        [[ -n $real_pid ]] && break
        [[ -f $SB_LOG/install.exit ]] && break
        sleep 0.1
    done
    if [[ -n $real_pid ]]; then
        worker_pid=$real_pid
    elif [[ ! -f $SB_LOG/install.exit ]]; then
        warn "后台安装启动较慢或失败，可查看: $console_log"
    fi
    install_lock_release
    info "安装已转入后台（PID $worker_pid），控制台断开不会中断；日志: $console_log"
    if [[ -t 1 ]]; then
        tail_follow_worker "$worker_pid" "$console_log"
    fi
    return 0
}

# 前台负责交互收集参数并保存 meta 后交接后台；SB_WORKER=1 的 worker 只读 meta 并执行安装。
do_install() {
    local snell_failed=0
    check_root; detect_pm; detect_arch; detect_init; ensure_deps
    mkdir -p "$SB_DIR/bin" "$SB_LOG" || err "创建配置目录失败"
    chmod 711 "$SB_DIR" 2>/dev/null || true
    chmod 755 "$SB_DIR/bin" 2>/dev/null || true
    chmod 700 "$SB_LOG" 2>/dev/null || true
    install_self
    trim_install_log

    if [[ ${SB_WORKER:-0} != 1 ]]; then
        local existing_worker=""
        existing_worker=$(running_worker_pid) || existing_worker=""
        if [[ -n $existing_worker ]]; then
            warn "后台安装仍在运行（PID $existing_worker），不会重复启动"
            echo "  实时进度: tail -f $SB_LOG/install-console.log"
            [[ -t 1 ]] && tail_follow_worker "$existing_worker" "$SB_LOG/install-console.log"
            return 0
        fi
    fi
    mark "开始安装/修复 sb3（阶段进度记录在 ${SB_INSTALL_LOG}）..."
    trap 'mark "安装被中断（Ctrl-C/HUP），已保留下载断点；重新运行同一命令可继续"; exit 130' INT HUP
    trap 'mark "安装进程被终止（TERM），已保留下载断点；重新运行同一命令可继续"; exit 143' TERM
    detect_memory_profile
    if [[ -n $SB_GOMEMLIMIT ]]; then
        export GOMEMLIMIT="$SB_GOMEMLIMIT"
        mark "检测到约 ${SB_MEM_TOTAL_MB}MB 内存，已为 sing-box 启用 GOMEMLIMIT=$SB_GOMEMLIMIT"
    fi

    if [[ -f $SB_META ]]; then
        load_meta
        if [[ ${SB_WORKER:-0} != 1 ]]; then
            IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
            refresh_ips || true
            [[ -z $IPV4 && -z $IPV6 ]] && err "无法获取公网 IP，请检查网络"
            if [[ ${SNELL_INSTALLED:-0} != 1 && ${SNELL_INSTALLED:-0} != 3 ]]; then
                need_tty; echo
                local def=${SNELL_PORT:-55301}
                vless_enabled && [[ $def == "$VLESS_PORT" ]] && def=""
                SNELL_PORT=$(ask_port "Snell 端口" "$def" both snell)
                prompt_snell_params
            fi
        fi
    else
        IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
        refresh_ips || err "无法获取公网 IP，请检查网络"
        prompt_install_params
        SNELL_INSTALLED=0
    fi

    # 交互式前台：参数收集完成后保存状态，交给独立后台会话执行耗时安装，
    # 这样 SSH / NAT 网页控制台断开不会把下载和安装一起终止。
    if [[ ${SB_WORKER:-0} != 1 && ${SB_FOREGROUND:-0} != 1 ]]; then
        if [[ ${SB_FORCE_DETACH:-0} == 1 ]] || { [[ -t 0 ]] && [[ -t 1 ]]; }; then
            save_meta || err "保存配置失败"
            launch_detached_install || err "启动后台安装失败"
            return 0
        fi
    fi

    [[ -x $SB_CORE ]] || install_core
    if vless_enabled; then
        [[ -n $VLESS_UUID ]] || VLESS_UUID=$(gen_uuid)
        [[ -z $REALITY_PVK || -z $REALITY_PBK ]] && gen_reality
        [[ -n $REALITY_SID ]] || gen_reality_sid
    fi
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        [[ -n $SNELL_PSK ]] || SNELL_PSK=$(gen_psk)
        [[ -n $SNELL_DNS ]] || SNELL_DNS=$(get_system_dns)
        [[ -n $SNELL_MODE ]] || SNELL_MODE="default"
        [[ -n $SNELL_DNS_IP_PREFERENCE ]] || SNELL_DNS_IP_PREFERENCE="default"
    fi

    save_meta || err "保存配置失败"
    if vless_enabled; then
        mark "正在创建 Vless 服务..."
        install_vless || err "Vless 安装失败"
    fi
    if [[ ${SNELL_INSTALLED:-0} != 3 ]]; then
        mark "正在创建 Snell 服务..."
        if ! install_snell; then
            warn "Snell 安装失败，可稍后执行 sb3 --install 重试"
            snell_supported && snell_failed=1
        fi
    fi
    save_meta || true
    mark "正在生成客户端配置..."
    write_outputs || warn "客户端配置生成失败"
    remove_old_shortcuts
    mark "安装流程结束"
    trap - INT HUP TERM
    ((snell_failed)) && warn "sb3 安装未完全完成：Snell 启动失败"
    if [[ ${SB_WORKER:-0} != 1 ]]; then
        show_result
    fi
    return "$snell_failed"
}

# ================================================================ 修改配置
change_port() {
    local var=$1 proto=${2:-tcp} v old=${!1}
    read -rp "新端口: " v
    v=$(parse_port_input "$v") || { warn "端口无效"; pause; return; }
    [[ $v == "$old" ]] && { ok "端口未改变"; pause; return; }
    port_conflict "$v" "$proto" vless && { warn "端口 $v 已被占用或与其他配置冲突"; pause; return; }
    printf -v "$var" '%s' "$v"
    if commit_change; then
        close_port "$old" "$proto"; open_port "$v" "$proto"
    else
        printf -v "$var" '%s' "$old"
        restore_after_failed_commit
    fi
    pause
}

change_snell_port() {
    local old=$SNELL_PORT v
    read -rp "新端口: " v
    v=$(parse_port_input "$v") || { warn "端口无效"; pause; return; }
    [[ $v == "$old" ]] && { ok "端口未改变"; pause; return; }
    port_conflict "$v" both snell && { warn "端口 $v 已被占用或与其他配置冲突"; pause; return; }
    SNELL_PORT=$v
    if commit_change; then
        close_port "$old" both; open_port "$v" both
    else
        SNELL_PORT=$old
        restore_snell_after_failed_commit
    fi
    pause
}

restore_snell_after_failed_commit() {
    restore_after_failed_commit
}

change_snell_psk() {
    local old=$SNELL_PSK v
    read -rp "新 PSK（12-255 字节，直接回车随机生成）: " v
    [[ -n $v ]] || v=$(gen_psk)
    check_psk_for_v6 "$v" || { pause; return; }
    SNELL_PSK=$v
    commit_change || { SNELL_PSK=$old; restore_snell_after_failed_commit; }
    pause
}

change_snell_dns() {
    local old=$SNELL_DNS
    prompt_snell_dns "$old"
    [[ $SNELL_DNS == "$old" ]] && { ok "DNS 未改变"; pause; return; }
    commit_change || { SNELL_DNS=$old; restore_snell_after_failed_commit; }
    pause
}

change_snell_mode() {
    local old=$SNELL_MODE
    select_snell_mode "$old"
    [[ $SNELL_MODE == "$old" ]] && { ok "加密模式未改变"; pause; return; }
    commit_change || { SNELL_MODE=$old; restore_snell_after_failed_commit; }
    echo "  Snell 加密模式已设为 $SNELL_MODE，客户端 mode 需与服务端一致"
    pause
}

change_snell_ipv6() {
    local old=$SNELL_IPV6_ENABLE new="false"
    if snell_check_ipv6; then
        [[ $old == true ]] && new="false" || new="true"
    fi
    if [[ $new == "$old" ]]; then
        [[ $new == false ]] && warn "IPv6 不可用，无法开启 Snell IPv6 监听" || ok "IPv6 监听未改变"
        pause; return
    fi
    SNELL_IPV6_ENABLE=$new
    if commit_change; then
        [[ $new == true ]] && ok "Snell 已启用 IPv6 监听" || ok "Snell 已关闭 IPv6 监听"
    else
        SNELL_IPV6_ENABLE=$old; restore_snell_after_failed_commit
    fi
    pause
}

modify_snell() {
    snell_enabled || { warn "Snell 未安装，请先到「增删配置」中添加"; pause; return; }
    local c ipv6_text
    while :; do
        clear_screen
        section_header "Snell" "配置"
        [[ $SNELL_IPV6_ENABLE == true ]] && ipv6_text="IPv4 + IPv6" || ipv6_text="仅 IPv4"
        printf '  %s[1]%s 端口      %s/tcp+udp\n' "$C_GREEN" "$C_END" "$SNELL_PORT"
        printf '  %s[2]%s PSK       已设置（可重新生成）\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s DNS       %s\n' "$C_GREEN" "$C_END" "$SNELL_DNS"
        printf '  %s[4]%s 加密模式  %s\n' "$C_GREEN" "$C_END" "$SNELL_MODE"
        printf '  %s[5]%s 监听      %s\n' "$C_GREEN" "$C_END" "$ipv6_text"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) with_write_lock change_snell_port ;;
        2) with_write_lock change_snell_psk ;;
        3) with_write_lock change_snell_dns ;;
        4) with_write_lock change_snell_mode ;;
        5) with_write_lock change_snell_ipv6 ;;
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
    printf 'Vless 状态: %s\n' "$(vless_state)"
    if snell_enabled; then
        printf 'Snell 状态: %s  (%s/tcp+udp, 模式 %s)\n' "$(snell_state)" "$SNELL_PORT" "$SNELL_MODE"
    else
        printf 'Snell 状态: %s\n' "$(snell_state)"
    fi
    echo "sing-box: ${SB_CORE_VER:-$(core_ver)}"
    echo
    [[ -f $SB_LINKS ]] || write_outputs
    show_result
    [[ -s $ARGO_LINKS ]] && show_argo_result
}

doctor() {
    local f mode
    echo "========== sb3 doctor =========="
    echo "sb3: $SB_VER"
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        (. /etc/os-release; printf 'OS: %s\n' "${PRETTY_NAME:-unknown}")
    fi
    printf 'Kernel: %s\n' "$(uname -r 2>/dev/null || echo '?')"
    printf 'Arch: %s\n' "$(uname -m 2>/dev/null || echo '?')"
    if command -v systemctl >/dev/null 2>&1; then echo "Init: systemd"
    elif command -v rc-service >/dev/null 2>&1; then echo "Init: openrc"
    else echo "Init: unknown"; fi
    echo "SB_DIR: $SB_DIR"
    mode=$(stat -c %a -- "$SB_DIR" 2>/dev/null) || mode="?"
    echo "SB_DIR 权限: $mode"
    echo
    echo "--- 敏感文件权限 ---"
    for f in "$SB_META" "$SB_CONFIG" "$SB_LINKS" "$SB_CLASH" "$SB_CLIENT" "$SB_SURGE" "$ARGO_LINKS" "$ARGO_NODE_CONFIG"; do
        if [[ ! -e $f ]]; then printf '  --   %s (不存在)\n' "$f"; continue; fi
        mode=$(stat -c %a -- "$f" 2>/dev/null) || mode="?"
        if [[ $mode == 600 ]]; then
            printf '  OK   %s (%s)\n' "$f" "$mode"
        else
            printf '  WARN %s (%s，期望 600)\n' "$f" "${mode:-?}"
        fi
    done

    echo
    echo "--- 内存 ---"
    detect_memory_profile
    if ((SB_MEM_TOTAL_MB > 0)); then echo "检测内存: ${SB_MEM_TOTAL_MB}MiB"; else echo "检测内存: 未知"; fi
    [[ -n ${SB_MEM_CURRENT_MB:-} ]] && echo "cgroup 当前使用: ${SB_MEM_CURRENT_MB}MiB"
    [[ -n $SB_GOMEMLIMIT ]] && echo "GOMEMLIMIT: $SB_GOMEMLIMIT" || echo "GOMEMLIMIT: 未设置"

    echo
    echo "--- 依赖命令 ---"
    for f in curl tar unzip ss netstat python3 jq sha256sum flock openssl; do
        if command -v "$f" >/dev/null 2>&1; then echo "  OK   $f"; else echo "  --   $f"; fi
    done

    echo
    echo "--- 服务状态 ---"
    if [[ ! -f $SB_META ]]; then
        echo "  尚未安装（缺少 $SB_META）"
    else
        printf '  Vless: %s\n' "$(vless_state)"
        printf '  Snell: %s\n' "$(snell_state)"
        printf '  Argo: %s / 节点: %s\n' "$(argo_state)" "$(argo_node_state)"
        printf '  sing-box: %s\n' "${SB_CORE_VER:-$(core_ver)}"
        if port_check_available; then
            if port_listening tcp "$VLESS_PORT"; then echo "  端口 $VLESS_PORT/tcp: 监听中"; else echo "  端口 $VLESS_PORT/tcp: 未监听"; fi
            if snell_enabled; then
                if port_listening tcp "$SNELL_PORT"; then echo "  端口 $SNELL_PORT/tcp: 监听中"; else echo "  端口 $SNELL_PORT/tcp: 未监听"; fi
                if port_listening udp "$SNELL_PORT"; then echo "  端口 $SNELL_PORT/udp: 监听中"; else echo "  端口 $SNELL_PORT/udp: 未监听"; fi
            fi
        else
            echo "  端口监听状态: 缺少 ss/netstat，无法确认"
        fi
    fi

    echo
    echo "--- 防火墙 ---"
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi 'Status: active'; then echo "  ufw: active"; fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then echo "  firewalld: active"; fi
    command -v iptables >/dev/null 2>&1 && echo "  iptables: 可用"
    command -v nft >/dev/null 2>&1 && echo "  nft: 可用"

    echo
    echo "--- 配置 ---"
    if [[ -x $SB_CORE && -f $SB_CONFIG ]]; then
        if "$SB_CORE" check -c "$SB_CONFIG" >/dev/null 2>&1; then echo "  sing-box check: OK"; else echo "  sing-box check: 失败"; fi
    else
        echo "  sing-box check: 跳过（未安装核心或配置）"
    fi

    echo
    echo "--- 安装状态 ---"
    local active=""
    active=$(running_worker_pid) || active=""
    [[ -n $active ]] && echo "  后台安装运行中: PID $active"
    if [[ -f $SB_LOG/install.exit ]]; then
        echo "  上次安装退出码: $(cat "$SB_LOG/install.exit" 2>/dev/null)"
    else
        echo "  上次安装退出码: 无记录"
    fi
    if [[ -f $SB_INSTALL_LOG ]]; then
        echo "  install.log 最近 5 行:"
        tail -n 5 "$SB_INSTALL_LOG" | sed 's/^/    /'
    fi
    echo "=============================="
}

regenerate() {
    if ! vless_enabled && ! snell_enabled; then warn "没有可重新生成的配置"; pause; return; fi
    confirm "将重新生成密码/UUID/密钥并重启，端口保持不变，继续？" || return
    info "重新生成节点..."
    refresh_ips || true
    [[ -z $IPV4 && -z $IPV6 ]] && { warn "无法获取公网 IP"; pause; return; }
    snell_enabled && { snell_check_ipv6 || true; }
    local old_uuid=$VLESS_UUID old_pvk=$REALITY_PVK old_pbk=$REALITY_PBK old_sid=$REALITY_SID old_psk=$SNELL_PSK
    if vless_enabled; then
        VLESS_UUID=$(gen_uuid)
        [[ -n $VLESS_UUID ]] || { warn "生成 UUID 失败"; pause; return; }
        gen_reality
        gen_reality_sid
    fi
    snell_enabled && SNELL_PSK=$(gen_psk)
    if save_meta && apply_config; then
        ok "已重新生成"; show_result
    else
        VLESS_UUID=$old_uuid REALITY_PVK=$old_pvk REALITY_PBK=$old_pbk REALITY_SID=$old_sid
        SNELL_PSK=$old_psk
        restore_after_failed_commit
        warn "应用失败，已回滚"
    fi
    pause
}

add_vless() {
    vless_enabled && { warn "Vless 配置已存在"; pause; return; }
    need_tty
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" tcp vless)
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    [[ -x $SB_CORE ]] || install_core
    VLESS_UUID=$(gen_uuid); gen_reality; gen_reality_sid; VLESS_INSTALLED=1; save_meta
    if install_vless; then
        save_meta; write_outputs; ok "Vless 添加完成"; show_result
    else
        remove_vless_files
        VLESS_INSTALLED=0 VLESS_UUID="" REALITY_PVK="" REALITY_PBK="" REALITY_SID=""
        save_meta; write_outputs; warn "Vless 添加失败"
    fi
    pause
}

add_snell() {
    snell_enabled && { warn "Snell 已安装"; pause; return; }
    need_tty; echo
    refresh_ips || true
    [[ -z $IPV4 && -z $IPV6 ]] && { warn "无法获取公网 IP，请检查网络"; pause; return; }
    local def=${SNELL_PORT:-55301}
    vless_enabled && [[ $def == "$VLESS_PORT" ]] && def=""
    SNELL_PORT=$(ask_port "Snell 端口" "$def" both snell)
    prompt_snell_params
    SNELL_PSK=$(gen_psk); SNELL_INSTALLED=0; save_meta
    if install_snell; then
        save_meta; write_outputs; ok "Snell 安装完成"; show_result
    else
        save_meta; write_outputs 2>/dev/null || true; warn "Snell 安装失败"
    fi
    pause
}

# ================================================================ 增删配置
snell_collect_ports() {
    local cf port u
    if [[ -d $SB_SNELL_DIR ]]; then
        for cf in "$SB_SNELL_DIR"/snell-*.conf; do
            [[ -f $cf ]] || continue
            port=$(conf_port "$cf"); [[ -n $port ]] && printf '%s\n' "$port"
        done
    fi
    for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $u ]] || continue
        port=${u##*/}; port=${port#"${SB_SNELL_SERVICE}"-}; port=${port%.service}
        [[ $port =~ ^[0-9]+$ ]] && printf '%s\n' "$port"
    done
}

remove_snell_files() {
    local ports=() port svc u i prev_batch=${SB_UNIT_BATCH:-0}
    SB_UNIT_BATCH=1
    [[ $prev_batch == 1 ]] || SB_UNIT_BATCH_DIRTY=0
    mapfile -t ports < <(snell_collect_ports | sort -un)
    unit_remove "$SB_SNELL_SERVICE"
    for u in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service; do
        [[ -f $u ]] || continue
        svc=${u##*/}; svc=${svc%.service}; unit_remove "$svc"
    done
    kill_by_exe "$SB_SNELL_BIN" TERM
    for ((i = 0; i < 5; i++)); do proc_running "$SB_SNELL_BIN" || break; sleep 1; done
    kill_by_exe "$SB_SNELL_BIN" KILL
    for port in "${ports[@]}"; do close_port "$port" both; done
    rm -rf "$SB_SNELL_DIR" /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service.d 2>/dev/null || true
    SB_UNIT_BATCH=$prev_batch
    [[ $prev_batch == 1 ]] || unit_remove_flush
    snell_remove_service_user
}

remove_snell() {
    snell_enabled || { warn "Snell 未安装"; pause; return; }
    confirm "删除 Snell 及全部多用户配置、服务并回收 snell 用户？" || return
    remove_snell_files; SNELL_INSTALLED=3; SNELL_PSK=""
    save_meta; write_outputs; ok "Snell 已删除"; pause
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
        1) with_write_lock add_vless ;; 2) with_write_lock add_snell ;;
        3) with_write_lock remove_vless ;; 4) with_write_lock remove_snell ;;
        0 | "") return ;;
        esac
    done
}

# ================================================================ Snell 多用户
snell_ask_new_port() {
    local label=$1 skip=${2:-} p
    while :; do
        p=$(ask "$label" "")
        p=$(parse_port_input "$p") || { tty_red "  端口无效（1-65535）"; continue; }
        if port_conflict "$p" both "conf:$skip"; then
            tty_red "  端口 $p 已被占用或与其他配置冲突"
            continue
        fi
        printf '%s' "$p"; return 0
    done
}

snell_list_users() {
    echo; echo "=== 当前 Snell 用户 ==="
    [[ -f $SB_SNELL_CONF ]] || { echo "当前没有配置的 Snell 用户"; return 0; }
    local cf count=0 user_index=0 port psk mode name listen
    for cf in "$SB_SNELL_DIR"/snell-*.conf; do
        [[ -f $cf ]] || continue
        count=$((count + 1))
        port=$(conf_port "$cf"); psk=$(conf_value "$cf" psk); mode=$(get_conf_mode "$cf")
        listen="仅 IPv4"; conf_ipv6 "$cf" && listen="IPv4 + IPv6"
        if [[ $cf == "$SB_SNELL_CONF" ]]; then name="主用户"
        else user_index=$((user_index + 1)); name="用户 ${user_index}"; fi
        echo "${name}: 端口=${port}  PSK=${psk}  mode=${mode}  监听=${listen}"
        echo "  配置文件: ${cf}"
    done
    ((count == 0)) && echo "当前没有配置的 Snell 用户"
}

snell_add_user() {
    snell_enabled || { warn "请先安装 Snell"; pause; return; }
    local port psk new_conf svc
    local old_dns=$SNELL_DNS old_mode=$SNELL_MODE old_pref=$SNELL_DNS_IP_PREFERENCE old_ipv6=$SNELL_IPV6_ENABLE
    local new_dns new_mode new_pref new_ipv6="false"
    echo
    port=$(snell_ask_new_port "新用户端口（1-65535）")
    [[ -n $port ]] || return
    [[ -n ${IPV6:-} ]] && conf_ipv6 "$SB_SNELL_CONF" && new_ipv6="true"
    SNELL_IPV6_ENABLE=$new_ipv6
    prompt_snell_dns "$old_dns"; new_dns=$SNELL_DNS
    select_snell_mode "$old_mode"; new_mode=$SNELL_MODE
    select_snell_dns_preference "$(conf_value "$SB_SNELL_CONF" dns-ip-preference)"; new_pref=$SNELL_DNS_IP_PREFERENCE
    SNELL_DNS=$old_dns SNELL_MODE=$old_mode SNELL_DNS_IP_PREFERENCE=$old_pref SNELL_IPV6_ENABLE=$old_ipv6
    psk=$(gen_psk)
    ensure_snell_config_dir || { warn "创建 Snell 配置目录失败"; pause; return; }
    new_conf="${SB_SNELL_DIR}/snell-${port}.conf"
    svc="${SB_SNELL_SERVICE}-${port}"
    write_snell_conf_file "$new_conf" "$(build_snell_listen "$port" "$new_ipv6")" "$psk" "$new_dns" "$new_mode" "$new_pref" || {
        warn "写入用户配置失败"; pause; return
    }
    write_snell_user_service "$port" "$new_conf" || { rm -f "$new_conf"; warn "写入用户服务失败"; pause; return; }
    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable "${svc}.service" >/dev/null 2>&1 || true
    if ! snell_restart_unit "$svc"; then
        unit_remove "$svc"; rm -f "$new_conf"; warn "用户服务启动失败，已回收本次创建的配置"; pause; return
    fi
    open_port "$port" both; write_outputs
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
    valid_port "$del_port" || { warn "无效端口号"; pause; return; }
    [[ $del_port == "$SNELL_PORT" ]] && { warn "主用户请在「增删配置」中删除 Snell"; pause; return; }
    user_conf="${SB_SNELL_DIR}/snell-${del_port}.conf"
    [[ -f $user_conf ]] || { warn "未找到端口为 ${del_port} 的用户"; pause; return; }
    svc="${SB_SNELL_SERVICE}-${del_port}"
    unit_remove "$svc"
    kill_by_pattern "$SB_SNELL_BIN -c $user_conf" TERM; sleep 1
    kill_by_pattern "$SB_SNELL_BIN -c $user_conf" KILL
    rm -f "$user_conf"; close_port "$del_port" both; write_outputs
    ok "Snell 用户已删除"; pause
}

snell_edit_user_ipv6() {
    local conf=$1 svc=$2 port new_listen
    port=$(conf_port "$conf")
    [[ -n $port ]] || { warn "无法从配置中读取端口"; return 1; }
    if conf_ipv6 "$conf"; then
        new_listen="0.0.0.0:${port}"
    else
        [[ -n ${IPV6:-} ]] || { warn "IPv6 不可用，无法开启 IPv6 监听"; return 1; }
        new_listen="0.0.0.0:${port},[::]:${port}"
    fi
    snell_apply_conf_key "$conf" "$svc" listen "$new_listen" "监听配置" 1 || return 1
    conf_ipv6 "$conf" && ok "已启用 IPv6 监听，客户端配置已刷新" || ok "已关闭 IPv6 监听，客户端配置已刷新"
}

snell_change_user_port() {
    local port=$1 user_conf=$2 svc=$3 new_port new_conf new_svc old_listen new_listen backup
    while :; do
        read -rp "新端口号（1-65535）: " new_port
        new_port=$(parse_port_input "$new_port") || { warn "端口无效"; continue; }
        [[ $new_port == "$port" ]] && { ok "端口未改变"; return 0; }
        port_conflict "$new_port" both "conf:$user_conf" || break
        warn "端口 $new_port 已被占用或与其他配置冲突，请换一个"
    done
    backup=$(mktemp "${TMPDIR:-/tmp}/sb3.XXXXXX") || return 1
    cp -a "$user_conf" "$backup" || { rm -f "$backup"; return 1; }
    systemctl stop "${svc}.service" >/dev/null 2>&1 || true
    systemctl disable "${svc}.service" >/dev/null 2>&1 || true
    old_listen=$(conf_value "$user_conf" listen)
    new_listen=$(listen_replace_port "$old_listen" "$port" "$new_port")
    if ! conf_set "$user_conf" listen "$new_listen"; then
        warn "写入配置失败"; rm -f "$backup"; snell_restart_unit "$svc" || true; return 1
    fi
    new_conf="${SB_SNELL_DIR}/snell-${new_port}.conf"
    new_svc="${SB_SNELL_SERVICE}-${new_port}"
    mv -f "$user_conf" "$new_conf"
    unit_remove "$svc"
    if ! write_snell_user_service "$new_port" "$new_conf"; then
        warn "写入新服务失败，正在回滚"
        rm -f "/etc/systemd/system/${new_svc}.service"
        systemctl daemon-reload >/dev/null 2>&1 || true
        mv -f "$new_conf" "$user_conf"; cat "$backup" >"$user_conf"; rm -f "$backup"
        write_snell_user_service "$port" "$user_conf"
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl enable "${svc}.service" >/dev/null 2>&1 || true
        snell_restart_unit "$svc" || true; return 1
    fi
    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable "${new_svc}.service" >/dev/null 2>&1 || true
    if snell_restart_unit "$new_svc"; then
        close_port "$port" both; open_port "$new_port" both; rm -f "$backup"; write_outputs
        ok "用户端口修改成功: ${port} -> ${new_port}"; return 0
    fi
    warn "新端口服务启动失败，正在回滚到 ${port}"
    unit_remove "$new_svc"
    mv -f "$new_conf" "$user_conf"; cat "$backup" >"$user_conf"; rm -f "$backup"
    write_snell_user_service "$port" "$user_conf"
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable "${svc}.service" >/dev/null 2>&1 || true
    snell_restart_unit "$svc" || true; write_outputs || true; return 1
}

snell_modify_user() {
    snell_list_users
    local mod_port user_conf svc mod_choice new_psk old_dns old_mode new_mode saved_mode saved_dns new_dns
    read -rp "要修改的用户端口号: " mod_port
    valid_port "$mod_port" || { warn "无效端口号"; pause; return; }
    [[ $mod_port == "$SNELL_PORT" ]] && { warn "主用户请在「修改配置 -> Snell」中操作"; pause; return; }
    user_conf="${SB_SNELL_DIR}/snell-${mod_port}.conf"
    svc="${SB_SNELL_SERVICE}-${mod_port}"
    [[ -f $user_conf ]] || { warn "未找到端口为 ${mod_port} 的用户"; pause; return; }
    printf '  1) 修改端口  2) 重置 PSK  3) 修改 DNS  4) 修改加密模式  5) IPv6 监听  0) 返回\n'
    read -rp "请选择 [0-5]: " mod_choice
    case $mod_choice in
    1) snell_change_user_port "$mod_port" "$user_conf" "$svc" ;;
    2)
        new_psk=$(gen_psk)
        snell_apply_conf_key "$user_conf" "$svc" psk "$new_psk" "PSK" 1 &&
            ok "PSK 已重置为: $new_psk"
        ;;
    3)
        saved_dns=$SNELL_DNS; prompt_snell_dns "$(conf_value "$user_conf" dns)"; new_dns=$SNELL_DNS; SNELL_DNS=$saved_dns
        old_dns=$(conf_value "$user_conf" dns)
        [[ $new_dns == "$old_dns" ]] && { ok "DNS 未改变"; pause; return; }
        snell_apply_conf_key "$user_conf" "$svc" dns "$new_dns" "DNS" &&
            ok "DNS 修改成功"
        ;;
    4)
        old_mode=$(get_conf_mode "$user_conf"); saved_mode=$SNELL_MODE; select_snell_mode "$old_mode"
        new_mode=$SNELL_MODE; SNELL_MODE=$saved_mode
        [[ $new_mode == "$old_mode" ]] && { ok "加密模式未改变"; pause; return; }
        snell_apply_conf_key "$user_conf" "$svc" mode "$new_mode" "mode" 1 &&
            ok "mode 已改为 ${new_mode}（客户端需一致）"
        ;;
    5) snell_edit_user_ipv6 "$user_conf" "$svc" ;;
    0 | "") return 0 ;;
    *) warn "无效选项" ;;
    esac
    pause
}

snell_show_user_config() {
    snell_list_users
    local view_port user_conf port psk dns mode listen pref
    read -rp "要查看的用户端口号: " view_port
    valid_port "$view_port" || { warn "无效端口号"; pause; return; }
    [[ $view_port == "$SNELL_PORT" ]] && user_conf="$SB_SNELL_CONF" || user_conf="${SB_SNELL_DIR}/snell-${view_port}.conf"
    [[ -f $user_conf ]] || { warn "未找到端口为 ${view_port} 的用户"; pause; return; }
    port=$(conf_port "$user_conf"); psk=$(conf_value "$user_conf" psk); dns=$(conf_value "$user_conf" dns)
    mode=$(get_conf_mode "$user_conf"); listen=$(conf_value "$user_conf" listen); pref=$(conf_value "$user_conf" dns-ip-preference)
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
        2) with_write_lock snell_add_user ;;
        3) with_write_lock snell_delete_user ;;
        4) with_write_lock snell_modify_user ;;
        5) snell_show_user_config ;;
        0 | "") return 0 ;;
        *) warn "请输入 0-5"; pause ;;
        esac
    done
}

# ================================================================ 彻底卸载
remove_self() {
    local self p
    self=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]:-$0}")
    for p in "$self" "$SB_BIN" "$SB_DIR/sb3.sh" /usr/bin/sb3 /usr/local/bin/sb3.sh; do
        [[ -n $p ]] || continue
        case $p in /bin/bash | /bin/sh | /usr/bin/bash | /usr/bin/sh | /dev/* | /proc/* | /) continue ;; esac
        [[ -L $p || -f $p ]] || continue
        if [[ $p == "$self" || $p == "$SB_BIN" || $p == "$SB_DIR/sb3.sh" ]] ||
            grep -q 'SB_REPO="flyto23/sb3"' "$p" 2>/dev/null; then
            rm -f -- "$p" 2>/dev/null || true
        fi
    done
}

delete_all() {
    local i p left=() port svc snell_ports=()
    local fw_dir_created=0 fw_v4_created=0 fw_v6_created=0 fw_nft_enabled=0 fw_nft_backup=0
    local snell_user_created=0 snell_group_created=0 prev_unit_batch=${SB_UNIT_BATCH:-0}
    local keep_nft="/root/sb3-nftables.conf.bak"
    echo -e "${C_RED}${C_BOLD}警告: 将删除 sb3 脚本、Vless/Snell/Argo 的程序、服务、配置、日志、"
    echo -e "防火墙放行、cloudflared 登录文件、snell 系统用户以及脚本自身，且不可恢复。${C_END}"
    confirm "确认删除?" || { echo "已取消"; return; }

    [[ -f $SB_META ]] && load_meta
    mapfile -t snell_ports < <(snell_collect_ports | sort -un)

    info "停止并删除服务"
    SB_UNIT_BATCH=1; SB_UNIT_BATCH_DIRTY=0
    unit_remove "$SB_SERVICE"
    unit_remove "$SB_SNELL_SERVICE"
    unit_remove "$SB_ARGO_SERVICE"
    unit_remove "$SB_ARGO_NODE_SERVICE"
    for p in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service /etc/init.d/"${SB_SNELL_SERVICE}"-*; do
        [[ -f $p ]] || continue
        svc=${p##*/}; svc=${svc%.service}
        [[ $svc == "${SB_SNELL_SERVICE}-"* ]] && unit_remove "$svc"
    done
    SB_UNIT_BATCH=$prev_unit_batch
    [[ $prev_unit_batch == 1 ]] || unit_remove_flush

    kill_by_exe "$SB_CORE" TERM; kill_by_exe "$SB_SNELL_BIN" TERM; kill_by_exe "$ARGO_BIN" TERM
    for ((i = 0; i < 5; i++)); do
        ! proc_running "$SB_CORE" && ! proc_running "$SB_SNELL_BIN" && ! proc_running "$ARGO_BIN" && break
        sleep 1
    done
    kill_by_exe "$SB_CORE" KILL; kill_by_exe "$SB_SNELL_BIN" KILL; kill_by_exe "$ARGO_BIN" KILL
    sleep 1

    info "清理防火墙放行"
    (vless_enabled || [[ -f $SB_CONFIG ]]) && close_port "$VLESS_PORT" tcp
    for port in "${snell_ports[@]}"; do close_port "$port" both; done

    [[ -f $SB_DIR/.fw_iptables_dir_created ]] && fw_dir_created=1
    [[ -f $SB_DIR/.fw_iptables_v4_created ]] && fw_v4_created=1
    [[ -f $SB_DIR/.fw_iptables_v6_created ]] && fw_v6_created=1
    [[ -f $SB_DIR/.fw_nftables_enabled ]] && fw_nft_enabled=1
    [[ -f $SB_DIR/.fw_nftables.conf.bak ]] && fw_nft_backup=1
    [[ -f $SB_DIR/.snell_user_created ]] && snell_user_created=1
    [[ -f $SB_DIR/.snell_group_created ]] && snell_group_created=1

    ((snell_user_created || snell_group_created)) && snell_remove_service_user

    info "删除程序和配置"
    rm -f "$SB_BIN" /usr/bin/sb3 /usr/local/bin/sb3.sh
    rm -f "/etc/systemd/system/${SB_SERVICE}.service" "/etc/systemd/system/${SB_SNELL_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service" "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service"
    rm -rf "/etc/systemd/system/${SB_SERVICE}.service.d" "/etc/systemd/system/${SB_SNELL_SERVICE}.service.d" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service.d" "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service.d"
    rm -f /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service
    rm -rf /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service.d
    rm -f /etc/systemd/system/multi-user.target.wants/sb3*.service
    rm -f /etc/init.d/"${SB_SERVICE}" /etc/init.d/"${SB_SNELL_SERVICE}" \
        /etc/init.d/"${SB_ARGO_SERVICE}" /etc/init.d/"${SB_ARGO_NODE_SERVICE}"
    rm -f /etc/runlevels/*/sb3 /etc/runlevels/*/sb3-snell /etc/runlevels/*/sb3-argo \
        /etc/runlevels/*/sb3-argo-node /etc/runlevels/*/sb3-snell-* 2>/dev/null || true
    rm -f /run/"${SB_SERVICE}.pid" /run/"${SB_SNELL_SERVICE}.pid" /run/"${SB_SNELL_SERVICE}"-*.pid \
        /run/"${SB_ARGO_SERVICE}.pid" /run/"${SB_ARGO_NODE_SERVICE}.pid"
    argo_remove_owned_credentials
    if ((fw_nft_backup)); then
        if nft_conf_matches_last "$SB_DIR/.fw_nftables.last"; then
            if cp -p "$SB_DIR/.fw_nftables.conf.bak" /etc/nftables.conf 2>/dev/null; then
                info "已恢复原 /etc/nftables.conf"
            else
                left+=("nftables.conf 备份恢复失败: $SB_DIR/.fw_nftables.conf.bak")
            fi
        else
            [[ -e $keep_nft ]] && keep_nft="/root/sb3-nftables.conf.bak.$(date +%s)"
            if cp -p "$SB_DIR/.fw_nftables.conf.bak" "$keep_nft" 2>/dev/null; then
                warn "检测到 /etc/nftables.conf 在安装后被修改过，未自动恢复；原备份已保留: $keep_nft"
            else
                left+=("nftables.conf 备份未自动恢复（当前文件被修改过）: $SB_DIR/.fw_nftables.conf.bak")
            fi
        fi
    fi
    validate_sb_dir || err "SB_DIR 校验失败，已中止卸载: ${SB_DIR:-}"
    rm -rf "$SB_DIR" /var/log/sb3
    rm -rf "${SB_TMP_BASE:-${TMPDIR:-/tmp}}"/sb3.* 2>/dev/null || true
    remove_old_shortcuts

    ((fw_v4_created)) && rm -f /etc/iptables/rules.v4
    ((fw_v6_created)) && rm -f /etc/iptables/rules.v6
    ((fw_dir_created)) && rmdir /etc/iptables 2>/dev/null || true
    ((fw_nft_enabled)) && systemctl disable nftables >/dev/null 2>&1 || true

    info "删除脚本自身"
    remove_self
    hash -r 2>/dev/null || true

    for p in "$SB_DIR" "$SB_BIN" /usr/bin/sb3 /usr/local/bin/sb3.sh \
        "/etc/systemd/system/${SB_SERVICE}.service" "/etc/systemd/system/${SB_SNELL_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service" "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service" \
        /var/log/sb3; do
        [[ -e $p || -L $p ]] && left+=("$p")
    done
    for p in /etc/systemd/system/"${SB_SNELL_SERVICE}"-*.service /etc/init.d/"${SB_SNELL_SERVICE}"-*; do
        [[ -e $p || -L $p ]] && left+=("$p")
    done
    ((fw_dir_created)) && [[ -e /etc/iptables ]] && left+=("/etc/iptables")
    command -v sb3 >/dev/null 2>&1 && left+=("命令 sb3 仍在: $(command -v sb3)")
    ((fw_v4_created)) && [[ -e /etc/iptables/rules.v4 ]] && left+=("/etc/iptables/rules.v4")
    ((fw_v6_created)) && [[ -e /etc/iptables/rules.v6 ]] && left+=("/etc/iptables/rules.v6")
    ((snell_user_created)) && getent passwd "$SB_SNELL_USER" >/dev/null 2>&1 && left+=("系统用户 ${SB_SNELL_USER} 仍存在")
    ((snell_group_created)) && getent group "$SB_SNELL_GROUP" >/dev/null 2>&1 && left+=("系统用户组 ${SB_SNELL_GROUP} 仍存在")
    (vless_enabled || [[ -f $SB_CONFIG ]]) && port_listening tcp "$VLESS_PORT" && left+=("端口 $VLESS_PORT 仍被监听")
    for port in "${snell_ports[@]}"; do
        (port_listening tcp "$port" || port_listening udp "$port") && left+=("端口 $port 仍被监听")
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
        printf '  %s[1]%s 更新脚本        %s[5]%s 重新生成配置\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 配置信息        %s[6]%s Argo 管理\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 修改配置        %s[7]%s Snell 多用户\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[4]%s 增删配置        %s[8]%s 更新 sing-box 核心\n' "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[88]%s 删除脚本      %s[0]%s 退出脚本\n\n' "$C_RED" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) with_write_lock update_script; pause ;;
        2) show_info; pause ;;
        3) modify_menu ;;
        4) addremove_menu ;;
        5) with_write_lock regenerate ;;
        6) argo_menu ;;
        7) snell_multi_user_menu ;;
        8) core_update_menu ;;
        88) with_write_lock delete_all ;;
        0 | "") echo "已退出"; return ;;
        esac
    done
}

# ================================================================ 入口
main() {
    check_root
    detect_memory_profile
    if [[ -n $SB_GOMEMLIMIT ]]; then export GOMEMLIMIT="$SB_GOMEMLIMIT"; fi
    SB_TMP_BASE="${TMPDIR:-/tmp}"
    SB_TMP_ROOT=$(mktemp -d "$SB_TMP_BASE/sb3.$$.XXXXXX") || err "mktemp 失败"
    export TMPDIR="$SB_TMP_ROOT"
    trap sb_cleanup_tmp EXIT
    case ${1:-} in
    -v | --version) echo "sb3 $SB_VER"; return ;;
    install | --install)
        local running=""
        running=$(running_worker_pid) || running=""
        if [[ -n $running ]]; then
            warn "后台安装仍在运行（PID $running），请等待完成后重试"
            echo "  实时进度: tail -f $SB_LOG/install-console.log"
            [[ -t 1 ]] && tail_follow_worker "$running" "$SB_LOG/install-console.log"
            return 0
        fi
        with_write_lock do_install
        return $?
        ;;
    install-worker | --install-worker)
        SB_WORKER=1
        printf '%s\n' "$$" >"$SB_LOG/install-worker.pid" 2>/dev/null || true
        trap 'rc=$?; printf "%s\n" "$rc" >"$SB_LOG/install.exit" 2>/dev/null || true; sb_cleanup_tmp; exit "$rc"' EXIT
        do_install
        return
        ;;
    --doctor)
        [[ -f $SB_META ]] && load_meta
        if command -v systemctl >/dev/null 2>&1; then INIT=systemd
        elif command -v rc-service >/dev/null 2>&1; then INIT=openrc
        fi
        doctor
        return 0
        ;;
    --rollback-script)
        with_write_lock rollback_script
        return $?
        ;;
    --check-core) check_core_update; return $? ;;
    --update-core)
        detect_pm
        detect_arch
        detect_init
        [[ -f $SB_META ]] || err "尚未安装 sb3"
        load_meta
        with_write_lock update_core "${2:-}"
        return $?
        ;;
    esac
    local active_worker=""
    active_worker=$(running_worker_pid) || active_worker=""
    if [[ -n $active_worker ]]; then
        warn "后台安装仍在运行（PID $active_worker），请等待完成后再进入菜单"
        echo "  实时进度: tail -f $SB_LOG/install-console.log"
        [[ -t 1 ]] && tail_follow_worker "$active_worker" "$SB_LOG/install-console.log"
        return 0
    fi
    if [[ ! -f $SB_META || ! -x $SB_CORE ]]; then
        with_write_lock do_install
        return $?
    fi
    detect_pm
    detect_arch
    detect_init
    load_meta
    with_write_lock ensure_sensitive_permissions
    with_write_lock install_self
    with_write_lock repair_snell_if_needed
    SB_CORE_VER=$(core_ver)
    with_write_lock maybe_refresh_geo
    menu
}

[[ "${BASH_SOURCE[0]}" == "$0" ]] && main "$@"
