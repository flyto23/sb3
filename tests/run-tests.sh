#!/usr/bin/env bash
# shellcheck disable=SC2034
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
SRC="$ROOT/sb3.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sb3-tests.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
export SB_DIR="$WORK/sb3"
mkdir -p "$SB_DIR/log"

# shellcheck disable=SC1090
source "$SRC"

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }

# ---------------------------------------------------------------- 路径规范化 / 校验
got=$(normalize_sb_dir '/etc//sb3/../sb3/')
[[ $got == /etc/sb3 ]] && ok || bad "normalize realpath: $got"
# shellcheck disable=SC2123
got=$(PATH=/nonexistent-sb3-path; normalize_sb_dir '//etc//sb3/../sb3//')
[[ $got == /etc/sb3 ]] && ok || bad "normalize fallback: $got"

for p in '/etc//' '//etc' '/etc///' '/etc/.' '/etc/sb3/..' '/etc' '/' 'relative/dir' ''; do
    if (SB_DIR="$p"; validate_sb_dir) >/dev/null 2>&1; then
        bad "validate should reject: [$p]"
    else
        ok
    fi
done
for p in '/etc/sb3/' '/etc/sb3//' "$WORK/custom//" "$WORK/custom//sub/"; do
    if (SB_DIR="$p"; validate_sb_dir) >/dev/null 2>&1; then ok; else bad "validate should accept: [$p]"; fi
done

# ---------------------------------------------------------------- cgroup 内存检测
mkdir -p "$WORK/cg/kubepods/abc"
printf '134217728\n' > "$WORK/cg/kubepods/abc/memory.max"
printf '52428800\n' > "$WORK/cg/kubepods/abc/memory.current"
printf '536870912\n' > "$WORK/cg/kubepods/memory.max"
printf '0::/kubepods/abc\n' > "$WORK/self.cgroup"
SB_CGROUP_ROOT="$WORK/cg" SB_PROC_CGROUP="$WORK/self.cgroup" detect_memory_profile
[[ $SB_MEM_TOTAL_MB == 128 && $SB_GOMEMLIMIT == 32MiB && ${SB_MEM_CURRENT_MB:-} == 50 ]] &&
    ok || bad "cgroup v2 nested: total=$SB_MEM_TOTAL_MB limit=$SB_GOMEMLIMIT cur=${SB_MEM_CURRENT_MB:-}"

mkdir -p "$WORK/cg2/a/b"
printf 'max\n' > "$WORK/cg2/a/b/memory.max"
printf '268435456\n' > "$WORK/cg2/a/memory.max"
printf '0::/a/b\n' > "$WORK/self.cgroup2"
SB_CGROUP_ROOT="$WORK/cg2" SB_PROC_CGROUP="$WORK/self.cgroup2" detect_memory_profile
[[ $SB_MEM_TOTAL_MB == 256 && $SB_GOMEMLIMIT == 64MiB && -z ${SB_MEM_CURRENT_MB:-} ]] &&
    ok || bad "cgroup v2 ancestor limit: total=$SB_MEM_TOTAL_MB limit=$SB_GOMEMLIMIT"

mkdir -p "$WORK/cgv1/memory/docker/abc"
printf '268435456\n' > "$WORK/cgv1/memory/docker/abc/memory.limit_in_bytes"
printf '9:memory:/docker/abc\n' > "$WORK/self.v1"
SB_CGROUP_ROOT="$WORK/cgv1" SB_PROC_CGROUP="$WORK/self.v1" detect_memory_profile
[[ $SB_MEM_TOTAL_MB == 256 && $SB_GOMEMLIMIT == 64MiB ]] &&
    ok || bad "cgroup v1: total=$SB_MEM_TOTAL_MB limit=$SB_GOMEMLIMIT"

printf 'MemTotal:         131072 kB\n' > "$WORK/meminfo"
SB_CGROUP_ROOT=/nonexistent-sb3 SB_PROC_CGROUP=/nonexistent-sb3 detect_memory_profile "$WORK/meminfo"
[[ $SB_MEM_TOTAL_MB == 128 && $SB_GOMEMLIMIT == 32MiB ]] &&
    ok || bad "meminfo fallback: total=$SB_MEM_TOTAL_MB limit=$SB_GOMEMLIMIT"
unset SB_CGROUP_ROOT SB_PROC_CGROUP

# ---------------------------------------------------------------- digest / sha256
fixture="$ROOT/tests/fixtures/release.json"
digest=$(parse_asset_digest 'sing-box-1.0.0-linux-amd64.tar.gz' < "$fixture" 2>/dev/null)
want=$(printf 'a%.0s' {1..64})
[[ $digest == "$want" ]] && ok || bad "parse_asset_digest: $digest"
if parse_asset_digest 'no-such-asset.tar.gz' < "$fixture" >/dev/null 2>&1; then
    bad 'parse_asset_digest should fail for unknown asset'
else
    ok
fi

sha_file="$WORK/sha-test.txt"
printf 'hello sha\n' > "$sha_file"
want=$(sha256sum "$sha_file" | awk '{print $1}')
verify_sha256_file "$sha_file" "$want" && ok || bad 'verify_sha256_file should match'
verify_sha256_file "$sha_file" '0000000000000000000000000000000000000000000000000000000000000000' &&
    bad 'verify_sha256_file should detect mismatch' || ok

# ---------------------------------------------------------------- atomic write / permissions
target="$WORK/atomic-target"
printf 'original' > "$target"
if printf 'new-data' | atomic_write_file "$target" 600 false; then
    bad 'atomic validator should fail'
else
    ok
fi
[[ $(cat "$target") == original ]] && ok || bad 'atomic validator changed target'
left=$(find "$WORK" -maxdepth 1 -name 'atomic-target.??????' 2>/dev/null | wc -l | tr -d '[:space:]')
[[ $left == 0 ]] && ok || bad "atomic validator left temp files: $left"
printf 'new-data' | atomic_write_file "$target" 600 && ok || bad 'atomic write should succeed'
[[ $(cat "$target") == new-data ]] && ok || bad 'atomic write content mismatch'
newtarget="$WORK/atomic-new"
printf 'x' | atomic_write_file "$newtarget" 600 && ok || bad 'atomic new file should succeed'
if [[ $(uname -s) == Linux ]]; then
    mode=$(stat -c %a "$newtarget" 2>/dev/null) || mode=""
    [[ $mode == 600 ]] && ok || bad "atomic write mode: $mode"
fi

# ---------------------------------------------------------------- write lock
# exec with no command makes redirections permanent; acquiring the lock must not touch fd 2
fd2_before=$(readlink /proc/$$/fd/2 2>/dev/null || true)
write_lock_acquire
fd2_after=$(readlink /proc/$$/fd/2 2>/dev/null || true)
write_lock_release
if [[ -n $fd2_before && -n $fd2_after ]]; then
    [[ $fd2_before == "$fd2_after" ]] && ok || bad "write_lock_acquire changed stderr: $fd2_before -> $fd2_after"
fi

write_lock_acquire && ok || bad 'lock acquire'
write_lock_acquire && ((SB_LOCK_DEPTH == 2)) && ok || bad 'lock reentrant acquire'
write_lock_release
[[ ${SB_LOCK_DEPTH:-0} == 1 ]] && ok || bad 'lock nested release'
write_lock_release
[[ ${SB_LOCK_DEPTH:-0} == 0 ]] && ok || bad 'lock release'

if command -v flock >/dev/null 2>&1; then
    (exec 9>"$SB_DIR/.write.lock"; flock 9; sleep 1) &
    holder=$!
    sleep 0.2
    write_lock_acquire && ok || bad 'flock should wait for holder'
    write_lock_release
    wait "$holder" 2>/dev/null || true
else
    lockdir="$SB_DIR/.write.lock.d"
    mkdir -p "$lockdir"; printf '999999\n' > "$lockdir/owner"
    write_lock_acquire && ok || bad 'stale lock should be reclaimed'
    write_lock_release
    mkdir -p "$lockdir"; printf '%s\n' "$$" > "$lockdir/owner"
    write_lock_acquire && bad 'live fallback lock should be rejected' || ok
    rm -rf "$lockdir"
fi

# BusyBox flock supports -n but not -w; emulate one busy attempt to exercise the polling wait
flock() {
    if [[ $1 == -n ]]; then
        if [[ ! -e $WORK/flock_busy_once ]]; then
            : >"$WORK/flock_busy_once"
            return 1
        fi
        return 0
    fi
    printf 'flock: unsupported option: %s\n' "$1" >&2
    return 2
}
write_lock_acquire && ok || bad 'BusyBox-style flock busy retry'
[[ ${SB_LOCK_MODE:-} == flock ]] && ok || bad 'BusyBox-style flock mode'
write_lock_release
unset -f flock
grep -Fq -- 'flock -w' "$SRC" && bad 'flock -w is not portable' || ok

# ---------------------------------------------------------------- other helpers
[[ $(state_badge missing) == *未安装* ]] && ok || bad 'state_badge missing'
[[ $(state_badge running) == *运行中* ]] && ok || bad 'state_badge running'
[[ $(state_badge stopped) == *已停止* ]] && ok || bad 'state_badge stopped'

printf 'same\n' > "$WORK/nft.last"; printf 'same\n' > "$WORK/nft.current"
nft_conf_matches_last "$WORK/nft.last" "$WORK/nft.current" && ok || bad 'nft_conf_matches_last equal'
printf 'changed\n' > "$WORK/nft.current"
nft_conf_matches_last "$WORK/nft.last" "$WORK/nft.current" && bad 'nft_conf_matches_last should differ' || ok
rm -f "$WORK/nft.last"
nft_conf_matches_last "$WORK/nft.last" "$WORK/nft.current" && bad 'nft_conf_matches_last missing last' || ok

printf '%s\n' "$(seq 1 800)" > "$SB_INSTALL_LOG"
SB_INSTALL_LOG_MAX=10 trim_install_log
lines=$(wc -l <"$SB_INSTALL_LOG" | tr -d '[:space:]')
[[ $lines == 500 ]] && ok || bad "trim_install_log lines: $lines"

printf 'dummy\n' > "$SB_META"
chmod 644 "$SB_META" 2>/dev/null || true
ensure_sensitive_permissions
if [[ $(uname -s) == Linux ]]; then
    [[ $(stat -c %a "$SB_META") == 600 ]] && ok || bad 'ensure_sensitive_permissions mode'
fi
rm -f "$SB_META"

# ---------------------------------------------------------------- doctor smoke (no meta)
out=$(doctor 2>&1)
for marker in 'sb3 doctor' '敏感文件权限' '依赖命令' '安装状态'; do
    [[ $out == *"$marker"* ]] && ok || bad "doctor output missing: $marker"
done
doc_main=$( (check_root() { :; }; main --doctor) 2>&1 )
[[ $doc_main == *'sb3 doctor'* ]] && ok || bad 'main --doctor dispatch'

# ---------------------------------------------------------------- output generation
if command -v python3 >/dev/null 2>&1 && python3 -c 'import json' >/dev/null 2>&1; then
    VLESS_INSTALLED=1
    VLESS_PORT=55201
    VLESS_UUID=11111111-2222-3333-4444-555555555555
    REALITY_SNI=www.microsoft.com
    REALITY_PVK=privatekeyplaceholder
    REALITY_PBK=publickeyplaceholder
    REALITY_SID=abcd1234
    IPV4=192.0.2.10
    IPV6=""
    V4_COUNTRY=us
    V6_COUNTRY=""
    SNELL_INSTALLED=0
    SB_CORE_VER=1.14.10
    SB_SKIP_CHECK=1
    write_config && ok || bad 'write_config failed'
    python3 -m json.tool "$SB_CONFIG" >/dev/null 2>&1 && ok || bad 'config.json invalid'
    write_outputs && ok || bad 'write_outputs failed'
    grep -q '&sid=abcd1234&' "$SB_LINKS" && ok || bad 'sid missing from link'
    [[ -s $SB_CLIENT ]] && ok || bad 'sing-box.json missing'
    python3 -m json.tool "$SB_CLIENT" >/dev/null 2>&1 && ok || bad 'sing-box.json invalid'
    [[ ! -e $SB_SURGE ]] && ok || bad 'surge should be absent without snell'
else
    echo 'SKIP: working python3 not found; output generation tests skipped'
fi

# ---------------------------------------------------------------- update backup + rollback
mkdir -p "$WORK/fakebin"
SB_BIN="$WORK/fakebin/sb3"
remove_old_shortcuts() { :; }
printf '#!/usr/bin/env bash\necho old\n' > "$SB_DIR/sb3.sh"
printf '#!/usr/bin/env bash\necho new\n' > "$WORK/new-script.sh"
fetch_script() { cp "$WORK/new-script.sh" "$1"; }
update_script >/dev/null 2>&1 && ok || bad 'update_script failed (mocked fetch)'
cmp -s "$SB_DIR/sb3.sh" "$WORK/new-script.sh" && ok || bad 'update_script did not install new'
grep -q 'echo old' "$SB_SCRIPT_BAK" 2>/dev/null && ok || bad 'update_script did not keep backup'
rollback_script >/dev/null 2>&1 && ok || bad 'rollback_script failed'
grep -q 'echo old' "$SB_DIR/sb3.sh" && ok || bad 'rollback_script did not restore backup'

# ---------------------------------------------------------------- cloudflared via download_file
if declare -F http_get >/dev/null 2>&1 || declare -F install_lock_acquire >/dev/null 2>&1; then
    bad 'removed legacy helpers still defined'
else
    ok
fi

ARCH=amd64
ARGO_BIN="$WORK/cloudflared-test"
rm -f "$ARGO_BIN"
download_called="$WORK/argo-download-called"
download_file() {
    printf 'called\n' > "$download_called"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$2"
    chmod +x "$2"
    return 0
}
argo_install >/dev/null 2>&1 && ok || bad 'argo_install (mock download) failed'
[[ -f $download_called && -x $ARGO_BIN ]] && ok || bad 'argo_install did not use download_file'

rm -f "$ARGO_BIN"
download_file() {
    printf '#!/usr/bin/env bash\nexit 7\n' > "$2"
    return 0
}
if argo_install >/dev/null 2>&1; then
    bad 'argo_install should reject non-working binary'
else
    [[ ! -e $ARGO_BIN ]] && ok || bad 'invalid cloudflared should be removed'
fi

# background children must not inherit the write-lock FD 9
for pat in '(fetch_geo 4 >"$tmp/v4") 9>&- &' 'tail -n +1 -f "$log" 9>&- &' '--protocol http2 >"$ARGO_LOG" 2>&1 9>&- &'; do
    grep -Fq -- "$pat" "$SRC" && ok || bad "lock fd not closed for: $pat"
done

# ---------------------------------------------------------------- Snell install prompt flow
(
    snell_supported() { return 1; }
    ask() { : >"$WORK/unsupported_ask_called"; printf 'x'; }
    SNELL_INSTALLED=0
    prompt_snell_optional >/dev/null 2>&1
    [[ $SNELL_INSTALLED == 3 && ! -e $WORK/unsupported_ask_called ]]
) && ok || bad 'unsupported system should skip Snell without asking'

(
    snell_supported() { return 0; }
    ask() { printf 'n'; }
    SNELL_INSTALLED=0
    prompt_snell_optional >/dev/null 2>&1
    [[ $SNELL_INSTALLED == 3 ]]
) && ok || bad 'choosing no to Snell should set installed=3'

(
    snell_supported() { return 0; }
    ask() { printf 'y'; }
    ask_port() { printf '55123'; }
    prompt_snell_params() { printf 'called\n' > "$WORK/prompt_snell_params_called"; }
    VLESS_PORT=55201
    SNELL_PORT=55301
    SNELL_INSTALLED=3
    prompt_snell_optional >/dev/null 2>&1
    [[ $SNELL_INSTALLED == 0 && $SNELL_PORT == 55123 && -f "$WORK/prompt_snell_params_called" ]]
) && ok || bad 'choosing yes to Snell should ask params'

(
    order="$WORK/prompt_order.txt"
    : >"$order"
    need_tty() { :; }
    ask_port() { printf '%s\n' "$1" >> "$order"; printf '55201'; }
    ask_domain() { printf 'ask_domain\n' >> "$order"; printf 'www.example.com'; }
    snell_supported() { printf 'snell_supported\n' >> "$order"; return 1; }
    prompt_install_params >/dev/null 2>&1
    [[ $(sed -n '1p' "$order") == 'Vless 端口' &&
        $(sed -n '2p' "$order") == 'ask_domain' &&
        $(sed -n '3p' "$order") == 'snell_supported' ]]
) && ok || bad 'Vless params must be asked before checking Snell support'

echo "pass=$pass fail=$fail"
[[ $fail == 0 ]]
