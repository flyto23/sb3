# sb3

轻量级一体化代理脚本：**sing-box（Vless / REALITY）+ Snell v6 + Cloudflare Argo**。

## 系统要求

- root 权限与交互终端。
- Debian / Ubuntu：Vless、Snell、Argo 全功能（Snell 仅支持 systemd）。
- 其他 systemd / OpenRC 系统：仅 Vless / Argo。
- 架构：Vless / Argo 支持 amd64、arm64、armv7；Snell v6 支持 amd64、aarch64。
- 依赖：curl、tar、unzip（安装 Snell 时）、ss 或 netstat（端口就绪检测）。

## 安装

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

首次运行安装完成后，仅展示分享链接和文件位置，不自动进入主菜单。

## 常用命令

```bash
sb3                  # 进入主菜单
sb3 --version        # 查看脚本版本
sb3 --install        # 保留端口与凭据，修复/重装
sb3 --check-core     # 检查 sing-box 核心是否有更新
sb3 --update-core    # 更新到最新稳定版（也可 sb3 --update-core v1.14.10）
sb3 --doctor         # 只读自检：权限/内存/依赖/服务/端口/防火墙/配置
sb3 --rollback-script # 回退到上次更新前的脚本备份
```

## 主菜单

```text
1. 更新脚本        5. 重新生成配置
2. 配置信息        6. Argo 管理
3. 修改配置        7. Snell 多用户
4. 增删配置        8. 更新 sing-box 核心
88. 删除脚本       0. 退出脚本
```

## 文件位置

全部文件统一在 `/etc/sb3`（可通过环境变量 `SB_DIR` 指定绝对路径）：

- `links.txt`：Vless 与 Snell 分享链接
- `sing-box.json`：sing-box 客户端配置（含 Vless + Snell v6）
- `clash.yaml`：mihomo / Clash Meta 客户端配置（含 Vless + Snell v6）
- `surge.conf`：Surge 附赠配置（仅 Snell v6）
- `argo-links.txt`：Argo 节点分享链接
- `meta.conf`：端口、凭据与状态（600 权限）
- `sb3.sh.bak`：菜单 `1` 更新脚本前的上一版备份

## 更新说明

- **更新 sb3 脚本**：菜单 `1`，只更新管理脚本本身；更新前会把旧脚本备份为 `sb3.sh.bak`，可用 `sb3 --rollback-script` 回退。
- **更新 sing-box 核心**：菜单 `8` 进入子菜单（`1` 指定版本 / `2` 最新稳定版），或 `sb3 --update-core [版本]`。核心默认安装 `SB_CORE_FALLBACK` 指定版本；`--check-core` 查询官方最新 release。下载后会使用 GitHub release API 提供的 SHA256 摘要校验安装包（需 `sha256sum` 或 `openssl`）；随后在临时目录校验二进制可运行、并通过现有配置的 `sing-box check`，通过后才替换；相关服务重启失败会回滚旧核心。
- **Snell 核心**：在安装/重装 Snell 时从 Surge 官方 release notes 解析 v6 版本并做运行校验后安装，没有单独命令。
- **cloudflared**：首次使用 Argo 时下载到 `/etc/sb3/bin/cloudflared`，与 sing-box / Snell 同样走断点续传下载。

## Argo 说明

- **快速隧道**：临时 `trycloudflare.com` 域名，无需登录；重启或重新创建后失效。
- **固定隧道**：需要 Cloudflare 登录（`/root/.cloudflared/cert.pem`）、自有域名与 Tunnel。
- 卸载 Argo 只删除 sb3 自己固定隧道的凭据（按 `argo.yml` 中的 tunnel id）；保留 `cert.pem`、其他 Tunnel 和全局 cloudflared 目录。

## 防火墙

- 按优先级尝试 ufw、firewalld、iptables、nftables 自动放行端口。
- iptables / nft 添加的规则带 `sb3-<port>-<proto>` 注释标记，卸载时只删除带该标记的规则；ufw / firewalld 的自有规则记录在 `/etc/sb3/.fw_owned`。
- iptables 持久化通过临时文件原子写入 `/etc/iptables/rules.v4|v6`；nft 仅在系统已有 `/etc/nftables.conf` 时保存，首次改写前会把原文件备份到 `/etc/sb3/.fw_nftables.conf.bak`。卸载时仅当当前文件仍等于脚本最后一次写入的内容才自动恢复；如果文件在安装后被手动改过，会保留备份到 `/root/sb3-nftables.conf.bak` 并提示手动处理。
- 若系统未检测到上述防火墙工具，脚本不会修改防火墙，请自行放行端口。

## 说明

- 支持 Debian / Ubuntu（Vless、Snell、Argo 全功能）；其他 systemd / OpenRC 系统仅 Vless / Argo。
- 客户端使用 Snell v6 需 sing-box ≥ 1.14.0 或支持 `version: 6` 的 mihomo，且 `mode` 与服务端一致。
- 当已安装的 sing-box 核心低于 1.14.0 时，该版本不支持 Snell 出站，生成的 `sing-box.json` 只包含 Vless 节点；`links.txt` / `clash.yaml` / `surge.conf` 中的 Snell 节点仍正常生成。
- 安装/重装需要收集 Snell 参数时：先询问 Vless 端口和 SNI，再检测系统是否支持 Snell；不支持则直接跳过 Snell（不询问参数也不报 Snell 安装失败），支持时先询问是否安装 Snell，选是才继续询问 Snell 参数。
- Vless REALITY 的 `short_id` 会在安装 / 重装 / 重新生成配置时自动生成 8 位十六进制值，并写入 `meta.conf`、`config.json` 及各客户端输出；升级后旧链接需要重新导入。
- 无可用 IPv6 时自动跳过 IPv6 节点创建；Snell 可独立开关 IPv4 / IPv6 监听。
- 选择 `88. 删除脚本` 可清理 sb3 的程序、配置、服务、自己添加的防火墙规则与脚本自身；不会删除不属于 sb3 的 Cloudflare 配置。

## 弱网 / NAT / 低内存机器

- 参数收集完成后，安装会自动转入独立后台会话（`setsid`/`nohup`），SSH 或 NAT 网页控制台断开不会中断安装；重新连接后运行 `sb3` 会自动跟随当前后台安装日志。
- 日志：实时控制台日志 `/etc/sb3/log/install-console.log`，阶段日志 `/etc/sb3/log/install.log`，可 `tail -f` 查看。
- 安装阶段细节只写日志，终端保留下载进度；安装完成后直接显示分享链接和文件位置。
- 下载 sing-box / Snell / cloudflared 时优先 IPv4 + HTTP/1.1，带进度显示和低速超时；sing-box / Snell 安装包缓存在 `/etc/sb3/.cache`，cloudflared 直接写入 `/etc/sb3/bin/cloudflared`，中断后重跑同一命令都会断点续传。下载进程被系统 SIGKILL/SIGTERM 终止时会自动续传重试，默认 10 次（`SB_DOWNLOAD_RETRIES` 可调）。安装成功后默认清理 sing-box / Snell 缓存，可用 `SB_KEEP_CACHE=1` 保留。下载超时可用 `SB_DOWNLOAD_TIMEOUT`（默认 900 秒）和 `SB_SNELL_DOWNLOAD_TIMEOUT`（默认 600 秒）调整。
- 内存小于 512MB 时，会按内存的 1/4 为 Go 版 sing-box 写入 `GOMEMLIMIT` 软上限（24–128MiB），降低 OOM 概率；内存大小优先取 cgroup 的 `memory.max` / `memory.limit_in_bytes`（按 `/proc/self/cgroup` 定位实际 cgroup 目录），无限制时再读 `/proc/meminfo`；`--doctor` 还会显示 cgroup 当前使用量。
- 想在前台安装（不转后台）用 `SB_FOREGROUND=1 bash sb3.sh --install`；强制转后台可用 `SB_FORCE_DETACH=1`。
- NAT 机检测到的是出口公网 IP；如果服务商的端口映射外部端口与脚本中配置的端口不同，需要自行把外部端口映射到脚本端口，并在客户端使用对应的入口地址和外部端口。

## 故障排查

先运行 `sb3 --doctor` 查看权限、内存、依赖、服务、端口、防火墙和配置校验汇总。

```bash
systemctl status sb3
journalctl -u sb3 -n 50 --no-pager
journalctl -u sb3-snell -n 50 --no-pager
ss -lntup
/etc/sb3/bin/sing-box check -c /etc/sb3/config.json
sb3 --version
```

- **安装失败**：查看 `/etc/sb3/log/install-console.log` 与 `/etc/sb3/log/install.log`；重新运行 `sb3` / `sb3 --install` 会继续未完成下载。
- **Vless 无法连接**：确认 `systemctl status sb3` 正在运行；重新导入最新分享链接（REALITY short_id 必须与服务端一致），并检查 SNI、端口和防火墙。
- **Snell 无法连接**：确认 `systemctl status sb3-snell`；客户端须支持 Snell v6 且 `mode` 与服务端一致。
- **IPv6 节点无法连接**：确认机器有可用的全局 IPv6 并已放行防火墙；脚本仅在外部探测成功后生成 IPv6 节点。
- **Argo 异常**：`systemctl status sb3-argo sb3-argo-node`，`journalctl -u sb3-argo -n 50 --no-pager`；固定隧道需有效的 Cloudflare 登录与域名配置。
- **更新核心失败**：脚本保留旧核心并自动回滚；可先 `sb3 --check-core` 检查网络 / API 是否正常。
- **卸载残留**：`88` 完成后会列出仍存在的文件，按提示手动处理。
- **菜单操作卡住 / 提示“另一个 sb3 操作正在进行”**：v2.5.8 已修复后台 `tail` 和 Argo 快速隧道继承写锁 FD 的问题；若从旧版本升级前已卡住，新开终端执行 `fuser -v /etc/sb3/.write.lock` 查看占用进程，停止对应的 sb3 / cloudflared / tail 进程后重试。v2.5.9 进一步修复了写锁打开时 `exec ... 2>/dev/null` 永久关闭 stderr、导致菜单“请选择”和确认提示不可见的问题。v2.5.11 兼容 BusyBox `flock`（不支持 `-w`，改为 `-n` 每秒轮询最多 30 秒）。

小内存机器（尤其 `/tmp` 为 tmpfs 的容器）若在更新/安装 sing-box 时被系统 SIGKILL（`Killed`），通常是 OOM。可先用 `dmesg -T | tail -30` 确认（容器内可能无权限）；脚本会自动断点续传重试，也可用 `SB_SKIP_CHECK=1 bash sb3.sh --install` 跳过配置校验后重试。

## 安全说明

- `meta.conf`、`config.json`、`links.txt`、`clash.yaml`、`sing-box.json`、`surge.conf`、`argo-links.txt` 含 UUID / PSK / 密钥，权限为 600；不要公开分享或提交到公开仓库。
- 写配置时使用 `umask 077` 的临时文件并原子替换；同一时间只允许一个写操作，避免并发修改互相覆盖。
- 核心升级失败会回滚旧二进制；nft 防火墙改动前会备份原 `/etc/nftables.conf`，仅在未被用户改动时自动恢复。
- 脚本自带测试：`bash tests/run-tests.sh`（CI 会执行 `bash -n`、`shellcheck -S warning` 和该测试）。

## License

[GPL-3.0](LICENSE)
