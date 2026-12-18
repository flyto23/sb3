# sb3

轻量级一体化代理脚本：**sing-box（Vless / REALITY）+ Snell v6 + Cloudflare Argo**。

sb3 以 sb2 为主干，合并了 my-snell 的 Snell v6 安装与管理能力，并做了统一：

- 一个脚本、一个快捷命令：`sb3` 直接进入主菜单
- 所有程序、配置、日志、证书、导出文件统一放在 `/etc/sb3`
- Vless 与 Snell 节点统一导出到同一份 `links.txt`、`sing-box.json`、`clash.yaml`
- 安装时依次询问 Vless 端口、Vless SNI、Snell 端口等必要参数，然后先创建 Vless，再创建 Snell
- 安装过程只显示简短结果（`Vless 安装完成`、`Snell 安装完成`），不再刷屏输出配置
- 创建 Snell 前检查 IPv6；不可用时提示 `IPv6 不可用，跳过 IPv6 节点创建`，只创建 IPv4 节点
- 菜单内置 Snell 多用户、修改配置、状态/重启、Argo 管理
- `88. 删除脚本` 会彻底清理脚本产生的服务、程序、配置、防火墙放行、系统用户、临时文件、快捷命令和脚本自身

## v2.2.4 修复后台 worker 自检误判（关键）

v2.2.2 / v2.2.3 出现了一个后台模式特有的逻辑错误：worker 启动后会写入自己的 PID 到 `install-worker.pid`，随后进入安装函数时又把该 PID 当作“已有另一个 worker 在运行”，于是直接返回成功但实际没有安装。这会导致 `sb3` 反复重新进入安装、反复询问 Snell 参数。

- **worker 跳过“已有后台进程”自检**：只有前台/普通 `sb3` 调用检查现有 worker，worker 自身（`SB_WORKER=1`）不会被自己的 PID 文件拦截
- **失败不再伪装成成功**：如果 Snell 安装失败（在支持 Snell 的 Debian/Ubuntu systemd 环境），安装函数现在返回非 0；后台 `install.exit` 会记录非 0，前台跟随日志会显示“后台安装失败（退出码 ...）”，不会再说“后台安装完成”
- **阶段名改为“安装流程结束”**：避免失败时仍出现“完成”字样
- 之前已经写入的 `/etc/sb3/meta.conf`、已下载的 `/etc/sb3/.cache` 都可以复用；升级到 v2.2.4 后重新运行即可正常续装

## v2.2.3 后台运行保护补充

- 后台 worker 仍在运行时，直接输入 `sb3`、`bash sb3.sh` 或 `sb3 --install` 都会先检测到现有 worker 并跟随日志，不会进入菜单误操作或启动第二份安装；`sb3 --doctor` 和 `sb3 --version` 始终可用

## v2.2.2 后台独立会话安装（防止 SSH / NAT 控制台断开导致安装被杀）

真实 NAT 机日志显示进度条已到 100%，随后出现 `[console disconnected]`，重连后安装状态仍是“尚未安装”——下载期间终端会话断开，前台进程被一起终止。

- **参数仍在前台交互收集**：端口、SNI、Snell DNS/模式/IPv6 等询问照旧，参数和公网 IP 会先写入 `/etc/sb3/meta.conf`
- **耗时安装自动转入独立后台会话**：参数收完后用 `setsid + nohup` 启动 `/etc/sb3/sb3.sh --install-worker`，标准输入输出全部重定向到日志，不再依附当前 SSH/网页控制台；前台只负责跟随显示后台日志，控制台断开不会影响下载与安装
- **断线重连后这样查看**

  ```bash
  tail -f /etc/sb3/log/install-console.log   # 后台实时输出（worker 中启用进度条）
  sb3 --doctor                               # 查看后台进程 PID、退出码、日志末尾及安装状态
  ```

  安装完成后直接输入 `sb3` 进入主菜单；如果后台进程失败，`install.exit` 与 `install-console.log` 会记录退出码和错误信息。
- **防止重复安装 / 配置竞争**：后台 worker 存活期间，重新运行 `sb3`、`bash sb3.sh`、`sb3 --install` 不会再次询问、进入菜单或覆盖配置，只会提示已有进程并跟随现有日志；重复启动守护在 `install-worker.pid` 上
- **断点仍在**：worker 被终止（OOM、宿主强制杀进程、整机重启）时，`/etc/sb3/.cache` 中已下载字节保留；重新运行同一命令即可续传
- **调试时可留前台**：`SB_FOREGROUND=1 bash sb3.sh --install` 可关闭自动后台化，让整个安装留在当前终端运行

> 如果 NAT 服务商在控制台断开时会直接暂停/销毁整台容器，而非只杀掉 SSH 会话，后台进程同样无法跨容器停机存活；重新连接后启动容器并再次运行安装命令，仍会从缓存断点继续。参数收集阶段（探测公网 IP、等待输入）尚未进入后台，若经常在此阶段掉线，建议改用稳定的 SSH 客户端连接后再执行。

## v2.2.1 下载阶段修复

针对真实 NAT 机的自检结果（Debian 13、systemd、128MB 内存、IPv4/IPv6、GitHub/Snell 源正常，但安装日志多次停在 sing-box 下载阶段且没有进度）：

- **下载优先走 IPv4 + HTTP/1.1**：部分 NAT / IPv6 隧道的 IPv6 出口慢速或 HTTP/2 连接卡顿，sing-box、Snell 安装包下载现优先 IPv4 与 HTTP/1.1；IPv4 完全不可达（curl 6/7）时自动回退到系统默认网络
- **终端实时进度条**：交互终端的下载使用 `curl --progress-bar`，可以直接看到已下载大小、百分比、速度和剩余时间；非交互重定向时保持安静，阶段仍写入 `install.log`
- **中断原因落日志**：Ctrl-C / SSH 断开（HUP）/ TERM 会向 `/etc/sb3/log/install.log` 写入“安装被中断，已保留下载断点；重新运行同一命令可继续”，不再出现无说明的静默退出；断点文件仍保留供续传（SIGKILL / OOM 无法被捕获，但日志会停在最后阶段）
- **自检直接测试真实安装包**：`--doctor` 现在会以 Range 请求实测 sing-box Release 资源域，显示 HTTP 状态、首段下载字节数、耗时和速度，不再只测试 `github.com` 首页连通性

如果上一次安装停在下载阶段：**直接重新运行 `SB_DOWNLOAD_TIMEOUT=1800 bash sb3.sh`**，不需要删除 `/etc/sb3/.cache`；脚本会优先 IPv4 续传并显示进度条。

> 当前内置的 sing-box v1.14.9 `linux-amd64` 安装包约 32MB。NAT 机带宽较小时下载需要几分钟是正常的，请以终端进度条显示的实时速度为准；即使本次没下完，下次重跑也会从断点继续。`--doctor` 的“sing-box 安装包实测”几秒钟就能测出当前线路的真实速度。

## v2.2.0 NAT / 弱网小机强化

- **安装不再像卡死**：只增加少量简短阶段提示（环境检查、下载、创建服务等），同时写入 `/etc/sb3/log/install.log`；即使 SSH 断开或进程被终止，也能从日志看到最后执行到哪一步
- **下载可断点续传**：sing-box 与 Snell 安装包下载到 `/etc/sb3/.cache`，遇到断网、超时或进程被终止时保留未完成文件；重新运行 `bash sb3.sh` 或 `sb3 --install` 会从已下载字节继续，不再从头重下
- **硬超时与低速保护**：所有下载都有总超时与连接超时；连续 30 秒速度低于约 512B/s 会自动中止并保留断点，避免无限挂起。可用环境变量调整：`SB_DOWNLOAD_TIMEOUT`（sing-box，默认 900 秒）、`SB_SNELL_DOWNLOAD_TIMEOUT`（Snell，默认 600 秒）
- **减少解压依赖**：Snell 压缩包优先用现有 `unzip`，没有时依次尝试 `python3` zipfile、`bsdtar`、`busybox unzip`，都没有才自动安装 `unzip`；不再为解压强制走一遍较重的装包流程
- **apt 不再无限等待**：自动安装依赖时会给 apt 设置锁等待上限与命令超时，并提示正在安装缺失依赖；apt 安装/更新分别可用 `SB_APT_TIMEOUT`（默认 300 秒）和 `SB_APT_UPDATE_TIMEOUT`（默认 180 秒）调整
- **低内存保护**：当检测到总内存低于 512MB 时，自动按内存的四分之一为 Go 版 `sing-box`（Vless 与 Argo 节点服务）设置 `GOMEMLIMIT`（下限 24MiB、上限 128MiB，例如 128MB 机器为 32MiB），降低运行中被 OOM 终止的概率；不会给 Snell 或其他进程强加内存限制
- **内置自检**：新增 `sb3 --doctor` / `bash sb3.sh --doctor`，不改动系统，输出系统/架构/初始化方式、内存、磁盘、解压与下载工具、GitHub / Snell 源连通性、IPv4 / IPv6 出口探测以及最近安装阶段日志
- 需要更安静的输出时可在命令前加 `SB_QUIET=1`：只隐藏阶段提示，最终安装结果和错误仍会显示，阶段日志仍会记录

## v2.1.0 性能优化（适配低配置 VPS）

- **IPv4 / IPv6 探测并行执行**，不再串行等待两组超时；本机没有全局 IPv6 地址时直接跳过 v6 外网探测，无 IPv6 的小机安装更快
- 公网 IP 与归属地解析改用纯 Bash 处理，去掉每次探测启动的多个 `sed` / `tr` / `head` 子进程
- Snell 版本查询开启 HTTP 压缩并缩短超时；版本筛选从“逐版本 fork 子进程 + 多次 sort”改为单次 `awk` 完成
- 解压 Snell 时直接从 zip 中取出 `snell-server`，省去先整包 `unzip -t` 再二次解压的重复磁盘读写
- 统一客户端导出增加 Snell 配置内存缓存：`links.txt`、`clash.yaml`、`surge.conf`、`sing-box.json` 一次读取、四次复用；每次重写输出时自动失效，修改配置后仍即时生效
- 主菜单缓存 sing-box 版本号，只在启动时读取一次；不再每次重绘菜单都执行 `sing-box version`
- 卸载 / 删除 Snell / 卸载 Argo 时批量清理 systemd 单元：同一批只执行一次 `daemon-reload` 与一次 `reset-failed`，并去掉重复的按端口 stop/disable 循环
- Vless 服务端日志级别从 `info` 降为 `warn`，减少小硬盘 VPS 的日志写入和磁盘占用；排障时可按需临时调回
- 删除未使用的函数（旧随机字符串函数、未使用的 IPv6 判断封装、旧版本排序键函数），合并重复的 Snell 修改失败回滚逻辑、重复的 Snell 单元回收循环

## 一键安装

需要 root 权限，并且需要能够交互输入。推荐下载后再执行：

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

如果已经是 root，可以直接 `bash sb3.sh`；否则使用 `sudo bash sb3.sh`。

安装完成后，在终端输入：

```bash
sb3
```

即可进入主菜单。脚本同时支持：

```bash
sb3 --version        # 查看脚本版本
sb3 --install        # 保留现有端口和凭据，修复 / 重装服务
sb3 --doctor         # 环境、网络连通性与最近安装阶段自检
```

> 如果服务器上还装有旧版 sb2 或 my-snell，请先用旧脚本自带的卸载功能清理旧版本，再安装 sb3。sb3 使用独立的 `/etc/sb3`、服务名 `sb3*` 和 `sb3` 命令，不会自动迁移或清理旧版本。

## 首次安装会问什么

脚本按以下顺序询问，直接回车使用括号中的默认值：

1. Vless 端口（默认 `55201`，TCP）
2. Vless SNI（默认 `www.microsoft.com`）
3. Snell 端口（默认 `55301`，TCP + UDP）
4. Snell DNS 服务器（逗号分隔，留空使用系统 DNS）
5. Snell 是否启用 IPv6 监听（检测到可用 IPv6 时询问，默认 `Y`）
6. Snell 加密模式：`default`（默认，推荐）/ `unshaped` / `unsafe-raw`
7. Snell DNS 解析偏好：`default`（默认）/ `prefer-ipv4` / `prefer-ipv6` / `ipv4-only` / `ipv6-only`

参数确认后会先创建 Vless，再创建 Snell。安装结束只显示：

```text
Vless 安装完成
Snell 安装完成
sb3 安装完成，输入 sb3 进入主菜单
```

完整分享链接、客户端文件和运行状态可在主菜单 `2. 配置信息` 查看。

## 主菜单

```text
1. 更新脚本        4. 增删配置
2. 配置信息        5. 重新生成配置
3. 修改配置        6. Argo 管理
7. Snell 多用户    8. 状态/重启
88. 删除脚本       0. 退出脚本
```

- **1. 更新脚本**：从 `flyto23/sb3` 拉取最新 `sb3.sh`，语法校验通过后才替换
- **2. 配置信息**：查看 Vless / Snell / Argo 状态、分享链接、客户端输出文件位置
- **3. 修改配置**
  - Vless：修改端口、UUID、REALITY SNI
  - Snell：修改主用户端口、PSK、DNS、加密模式，开关 IPv6 监听
  - Snell 修改失败时自动回滚配置并重启旧配置
- **4. 增删配置**：单独添加/删除 Vless，或添加/删除 Snell
  - 删除 Snell 会同时删除其全部多用户配置、服务、配置目录和脚本创建的 `snell` 系统用户
  - 两种协议都删除后，节点输出文件会被清理
- **5. 重新生成配置**：重新生成 Vless 的 UUID / REALITY 密钥以及 Snell 主用户的 PSK，端口不变；Snell 多用户各自的 PSK 不变
- **6. Argo 管理**：快速隧道、固定隧道、状态/启停、删除隧道、卸载 Argo
- **7. Snell 多用户**：查看用户、添加用户、删除用户、修改单个用户的端口/PSK/DNS/加密模式/IPv6 监听、查看用户详情
- **8. 状态/重启**：查看 Vless / Snell（含全部多用户）/ Argo 状态，重启全部或单个协议
- **88. 删除脚本**：确认后彻底卸载

## 统一目录与文件

不再使用分散的目录，所有内容都在 `/etc/sb3`：

| 路径 | 说明 |
| --- | --- |
| `/etc/sb3/sb3.sh` | 安装后的脚本本体，`/usr/local/bin/sb3` 指向它 |
| `/etc/sb3/bin/sing-box` | Vless / Argo 节点使用的 sing-box |
| `/etc/sb3/bin/snell-server` | Snell v6 服务端程序 |
| `/etc/sb3/bin/cloudflared` | Argo 使用的 cloudflared |
| `/etc/sb3/config.json` | Vless 服务端配置（sing-box） |
| `/etc/sb3/snell/snell-main.conf` | Snell 主用户服务端配置 |
| `/etc/sb3/snell/snell-<端口>.conf` | Snell 多用户各自的配置 |
| `/etc/sb3/meta.conf` | 端口、凭据、REALITY 密钥、公网 IP、Argo 状态等（600 权限） |
| `/etc/sb3/links.txt` | 统一分享链接：`vless://` 与 `snell://`，按 `#V4` / `#V6` 分组 |
| `/etc/sb3/sing-box.json` | sing-box 客户端配置，同一份 `outbounds` 同时包含 Vless 和 Snell |
| `/etc/sb3/clash.yaml` | mihomo / Clash Meta 客户端配置，同一份 `proxies` 同时包含 Vless 和 Snell |
| `/etc/sb3/surge.conf` | Surge 附赠导出，只列出 Snell 节点（Surge 语法与 YAML/JSON 不同） |
| `/etc/sb3/.cache/` | sing-box / Snell 安装包下载缓存与断点文件；安装成功自动删除，失败则保留供下次续传，卸载时随 `/etc/sb3` 一起清理 |
| `/etc/sb3/argo-node.json` | Argo 本地 WS 入站配置 |
| `/etc/sb3/argo.yml` | Argo 固定隧道配置（仅固定隧道模式） |
| `/etc/sb3/argo-links.txt` | Argo 节点分享链接（TLS 443 与非 TLS 80 备用） |
| `/etc/sb3/log/` | Vless / Argo 日志与最近的安装阶段记录 `install.log` |

快捷命令：`/usr/local/bin/sb3`（符号链接，指向 `/etc/sb3/sb3.sh`）。

服务名统一为：

| 服务 | 说明 |
| --- | --- |
| `sb3.service` | Vless（sing-box，root 运行） |
| `sb3-snell.service` | Snell 主用户（`snell` 系统用户运行） |
| `sb3-snell-<端口>.service` | Snell 多用户（每个用户独立服务，同一 `snell` 用户运行） |
| `sb3-argo.service` | Argo 固定隧道 |
| `sb3-argo-node.service` | Argo 本地 WS 节点 |

OpenRC 下 Vless / Argo 使用同名的 `/etc/init.d/sb3*` 服务脚本；Snell 仅支持 systemd。

## Vless 和 Snell 能放在同一个配置文件里吗？

可以，分格式说明：

- **sing-box JSON：可以。** `/etc/sb3/sing-box.json` 的 `outbounds` 里同时有 `"type": "vless"` 和 `"type": "snell"`、`"version": 6`、`"mode": ...` 节点，再由一个 `selector` 统一选择。sing-box 从 **1.14.0** 起支持 Snell v6 出站；客户端版本太旧可能无法识别 Snell 节点，升级客户端或只取用其中的 Vless 节点即可。
- **mihomo / Clash Meta YAML：可以。** `/etc/sb3/clash.yaml` 的 `proxies` 里同时有 `type: vless` 和 `type: snell`（`version: 6`、`mode: ...`）节点。需要使用支持 Snell v6 的 mihomo 版本；客户端 `mode` 必须与服务端一致。
- **JSON 与 YAML 不能写进同一个物理文件。** 所以 sb3 分别生成一份 `sing-box.json` 和一份 `clash.yaml`，但**每一种格式里都同时包含两种协议的节点**，不需要分开维护两个 JSON 或两个 YAML。
- `links.txt` 同样同时包含 `vless://` 与 `snell://` 两种分享链接。
- `surge.conf` 是单独的文本格式，只导出 Snell 节点，不影响 JSON/YAML 的统一导出。
- 只要客户端与服务端的 Snell `mode`（`default` / `unshaped` / `unsafe-raw`）一致即可连接；`unsafe-raw` 为明文传输，仅建议在完全可信的链路使用。

## 节点命名

主节点统一为：`国家码-协议-v4/v6`，国家码取公网 IP 归属地，小写；查询失败使用 `xx`：

```text
us-Vless-v4
jp-Vless-v6
us-Snell-v4
jp-Snell-v6
```

Snell 多用户节点在名称后追加端口，避免重名：

```text
us-Snell-v4-55302
jp-Snell-v6-55302
```

`links.txt`、`sing-box.json`、`clash.yaml`、`surge.conf` 使用同一套节点名称；Argo 节点仍单独保存在 `argo-links.txt`，非 TLS 备用链接名称带 `-80` 后缀。

## IPv6

- 安装时通过 IPv6 出口探测（回显服务）确认是否可用；同时分别查询 IPv4 / IPv6 的国家码
- 可用时默认为 Snell 同时监听 `0.0.0.0:端口,[::]:端口`，并导出 V4、V6 两类节点
- **不可用时**明确提示 `IPv6 不可用，跳过 IPv6 节点创建`，Snell 配置改为仅监听 IPv4，`links.txt` / `sing-box.json` / `clash.yaml` / `surge.conf` 均不生成任何 V6 节点；Vless 同样只保留 V4 节点
- 可用时也可以在安装交互中或 `3. 修改配置 → Snell → 5` 里关闭 Snell 的 IPv6 监听；关闭后只跳过 Snell 的 V6 节点，Vless 的 V6 节点不受影响
- 新增 Snell 多用户默认继承主用户的 IPv6 监听状态；每个用户可以在多用户菜单里单独开关
- 云厂商安全组 / 防火墙需要另行放行 IPv6 端口，脚本只能处理本机防火墙

## Snell v6 说明

- 仅保留 Snell v6，客户端必须使用 `version = 6`；v4 / v5 客户端无法连接
- 服务端 `mode` 与客户端 `mode` 必须一致
- PSK 长度要求 12 到 255 字节，默认生成 24 位随机字母数字 PSK；修改时不允许包含双引号或反斜杠，以保证 JSON/YAML 导出合法
- DNS 解析偏好可选 `default` / `prefer-ipv4` / `prefer-ipv6` / `ipv4-only` / `ipv6-only`
- Snell 服务以独立 `snell` 系统用户运行，systemd 单元启用 `NoNewPrivileges`、`ProtectSystem=strict`、`ProtectHome`、只读配置目录、能力集仅保留 `CAP_NET_BIND_SERVICE` 等限制
- 安装 Snell 时会自动匹配 `x86_64` / `aarch64`，优先从官方发布说明解析最新 v6 版本，失败时回退到 `v6.0.0`
- 脚本会在缺失时尝试自动安装 `unzip` 用来解压官方 Snell 压缩包

## 支持环境

| 项目 | 说明 |
| --- | --- |
| 系统 | Debian / Ubuntu（Vless、Snell、Argo 全功能）；其他带 systemd 或 OpenRC 的发行版仅 Vless / Argo |
| 初始化 | systemd（Snell 必须）；OpenRC（仅 Vless / Argo） |
| 架构 | `x86_64` / `amd64`、`aarch64` / `arm64`：全功能；`armv7`：仅 Vless / Argo |
| 权限 | root |
| 依赖 | bash、curl、tar；Snell 额外需要 systemd 与 unzip；脚本会尝试自动安装缺失依赖 |
| 客户端 | 使用 Snell v6 节点需要 sing-box ≥ 1.14.0 或支持 `version: 6` 的 mihomo；Vless 需要支持 REALITY 的客户端 |

> 在非 Debian / Ubuntu 系统或 OpenRC 环境下，首次安装仍会询问端口等参数，但创建 Snell 时会提示不支持并跳过，只创建 Vless；不会影响已经安装的 Vless / Argo。

## 防火墙

脚本会尽量自动处理本机防火墙，且安装过程不打印细碎日志：

- 检测到 `ufw` 且处于 active：放行 UFW 规则
- 检测到 `firewalld` 且正在运行：使用 `firewall-cmd` 永久放行并 reload
- 否则若存在 `iptables` / `ip6tables`：放行 INPUT 的对应端口并保存到 `/etc/iptables/rules.v4` / `rules.v6`
- 若存在 `nft` 且存在 input 链：在对应链插入 accept 规则，并在 `/etc/nftables.conf` 存在时保存；必要时启用 nftables 服务
- Vless 放行其 TCP 端口；Snell 同时放行 TCP 和 UDP 端口

云厂商控制台的「安全组 / 防火墙」脚本改不到，请自行放行。卸载时只会关闭并回收脚本自己放行的端口；由脚本新建的 `/etc/iptables/rules.v4`、`/etc/iptables/rules.v6` 会删除，原本未启用而由脚本临时启用的 nftables 服务会恢复为禁用；系统原有的规则文件和其他规则不会被整体删除。

## 更新脚本

- 主菜单 `1. 更新脚本`：从本仓库下载最新的 `sb3.sh`，通过 `bash -n` 语法检查后替换 `/etc/sb3/sb3.sh`
- 或者重新执行安装命令，或运行 `sb3 --install`：保留现有端口与凭据，重新写入配置并尝试修复服务
- 不建议用 `curl ... | bash` 方式运行：脚本需要交互读取终端输入；请先下载到文件再执行

## 彻底卸载（88）

在 `sb3` 主菜单选择 `88. 删除脚本`，输入 `y` 确认。会清理脚本产生的全部内容：

- 停止并删除服务：`sb3`、`sb3-snell`、所有 `sb3-snell-<端口>`、`sb3-argo`、`sb3-argo-node`，包括 systemd 单元、enable 软链接、drop-in、`reset-failed`，以及 OpenRC 服务脚本 / runlevel 链接
- 杀掉脚本安装的 `sing-box`、`snell-server`、`cloudflared` 残留进程
- 关闭并清理防火墙放行（Vless TCP、Snell 的 TCP+UDP、所有多用户端口）
- 删除 Vless / Snell / Argo 程序与配置：`/etc/sb3` 全部内容、`/var/log/sb3`
- 删除 Argo / cloudflared 登录与凭据：`/root/.cloudflared`、`/etc/cloudflared`、`/root/.cache/cloudflared`、`/root/.config/cloudflared`、`/usr/local/etc/cloudflared`
- 删除脚本自己创建的防火墙持久化文件（仅当安装前不存在、由本脚本新建时）和临时启用的 nftables 服务状态
- 删除脚本创建的 `snell` 系统用户、用户组及邮件文件（仅当它们由本脚本创建；安装前已有的同名账号不会删除）
- 删除 `/usr/local/bin/sb3`、`/usr/bin/sb3`、`/usr/local/bin/sb3.sh` 快捷命令/副本
- 删除 `/root/sb3.sh`、`/tmp/sb3.sh`、当前目录下的 `sb3.sh` 副本，以及正在运行的脚本自身（无论从哪个路径启动）
- 删除脚本产生的临时文件与安装中断残留：`/tmp/sb3.*`（包括下载/解压目录、更新临时文件）
- 最后检查目录、命令、服务单元、脚本、系统用户、端口等是否还有残留，并给出结果

> 只卸载 sb3。旧版 sb2 / my-snell 的文件、服务和命令不属于 sb3 产生的内容，不会被清理；如需清理请使用对应旧脚本。

## 常见问题

### 安装卡住、很慢或被终止怎么办

1. 另开一个 SSH 窗口查看安装到了哪一步：

   ```bash
   tail -n 30 /etc/sb3/log/install.log
   ```

   也可以先运行 `sb3 --doctor`（尚未安装时用 `bash sb3.sh --doctor`）查看内存、磁盘、解压工具、GitHub / Snell 源连通性和最近日志。
2. 如果停在下载：直接重新运行 `bash sb3.sh` 或 `sb3 --install`，会自动从 `/etc/sb3/.cache` 里保留的断点继续；已安装好的 sing-box / Snell 二进制会跳过，不会重复下载。网络特别慢时可用 `SB_DOWNLOAD_TIMEOUT=1800 bash sb3.sh` 放宽超时。
3. 如果提示 GitHub 或 Snell 源不通：先确认服务器能访问对应下载源（`sb3 --doctor`），或改善网络后重跑；脚本会保留已下载的字节。
4. 如果日志停在“安装缺失依赖”：通常是 apt 源慢或被其他 apt 进程占用。脚本已把锁等待限制在 60 秒并为安装/更新设置超时；也可以提前手动安装 `curl tar unzip ca-certificates iproute2` 后重跑。
5. 如果进程被系统直接 `Killed`：多为小内存 VPS 触发 OOM。v2.2.0 会对小于 512MB 内存的机器自动为 sing-box 启用 `GOMEMLIMIT`；如仍被杀，可先关闭其他占用内存的程序、增加 swap 或升级内存后再安装。

### Snell 启动失败怎么排查

```bash
systemctl status sb3-snell --no-pager
journalctl -u sb3-snell -n 80 --no-pager
```

Snell 多用户服务名为 `sb3-snell-<端口>`。常见原因是端口被占用、PSK 不符合 v6 要求、或客户端与服务端 `mode` 不一致。

### 修改端口后旧端口的防火墙规则没了吗

Vless 修改端口成功后会关闭旧端口的 TCP 放行并放行新端口；Snell 主用户和多用户修改端口成功后会关闭旧端口的 TCP/UDP 放行并放行新端口。失败时回滚到旧配置。

### 客户端导入后没有 Snell 节点

确认客户端支持 Snell v6：sing-box 需 1.14.0 或更高版本，mihomo 需要支持 `version: 6` 与 `mode` 的版本。不支持时可在客户端里只导入 Vless 节点，或升级客户端后重新导入 `sing-box.json` / `clash.yaml`。

### IPv6 节点不见了

如果服务器没有可用的 IPv6 出口，脚本会在安装 Snell 时提示 `IPv6 不可用，跳过 IPv6 节点创建`，只生成 V4 节点；可在 `3. 修改配置 → Snell → 5` 查看或切换 Snell 的 IPv6 监听。云厂商安全组也需要放行对应端口的 IPv6 流量。

## 免责声明

本项目仅供学习、研究与安全测试使用。请遵守所在地法律法规及服务提供商条款。使用本项目产生的任何后果由使用者自行承担。

## License

[GPL-3.0](LICENSE)

本项目以 sb2 为主干，合并了 my-snell 的 Snell v6 相关能力；感谢相关上游项目及作者。
