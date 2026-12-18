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
- `88. 删除脚本` 会彻底清理脚本产生的服务、程序、配置、防火墙放行、旧版遗留系统用户、临时文件、快捷命令和脚本自身

## v2.3.0 简洁快速与 Snell 启动修复

- **首次运行即完成全部流程**：安装完成后直接显示分享链接和文件位置，并自动进入主菜单，不需要再次输入 `sb3`
- **精简安装流程**：只保留必要的简短状态提示，全过程简洁快速
- **修复 Snell 启动失败**：Snell 改由最小化 systemd 服务以 root 直接运行，不再依赖 `snell` 系统用户、`ProtectSystem=strict`、`ProtectHome`、能力集等容易在 NAT 小机/容器上导致启动失败的沙箱选项；配置文件权限保持 `600`
- **启动校验与自动回退**：Snell 安装后会实际检查服务状态与端口监听；如果双栈监听启动失败，自动回退为仅 IPv4 监听并重试；仍失败时输出最近 8 行 journal 日志便于定位
- **自动修复旧服务**：如果检测到旧版遗留的 Snell 服务配置或 Snell 已停止，运行 `sb3` 时会自动重写服务配置并恢复运行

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

首次运行安装完成后，脚本会自动展示分享链接和文件位置，并直接进入主菜单，无需再次输入 `sb3`。之后需要管理时再在终端输入：

```bash
sb3
```

脚本同时支持：

```bash
sb3 --version        # 查看脚本版本
sb3 --install        # 保留现有端口和凭据，修复 / 重装服务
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

参数确认后会先创建 Vless，再创建 Snell。安装结束显示：

```text
Vless 安装完成
Snell 安装完成
sb3 安装完成
========== 分享链接 ==========
vless://...
snell://...
========== 文件位置 ==========
...
```

随后直接进入主菜单，无需再次输入 `sb3`；完整分享链接、客户端文件和运行状态也可随时在主菜单 `2. 配置信息` 查看。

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
  - 删除 Snell 会同时删除其全部多用户配置、服务与配置目录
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
| `/etc/sb3/argo-node.json` | Argo 本地 WS 入站配置 |
| `/etc/sb3/argo.yml` | Argo 固定隧道配置（仅固定隧道模式） |
| `/etc/sb3/argo-links.txt` | Argo 节点分享链接（TLS 443 与非 TLS 80 备用） |
| `/etc/sb3/log/` | Vless / Argo 日志 |

快捷命令：`/usr/local/bin/sb3`（符号链接，指向 `/etc/sb3/sb3.sh`）。

服务名统一为：

| 服务 | 说明 |
| --- | --- |
| `sb3.service` | Vless（sing-box，root 运行） |
| `sb3-snell.service` | Snell 主用户（最小化 systemd 服务，root 运行） |
| `sb3-snell-<端口>.service` | Snell 多用户（每个用户独立服务，root 运行） |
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
- Snell 服务由最小化 systemd 单元以 root 运行，配置目录 `/etc/sb3/snell` 权限 `700`、配置文件权限 `600`；这是为了兼容 NAT 小机/容器环境而优先保证可启动性，不再启用旧的 `snell` 用户与严格沙箱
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
- 清理旧版脚本曾创建的 `snell` 系统用户、用户组及邮件文件（仅当存在创建标记时；安装前已有的同名账号不会删除）
- 删除 `/usr/local/bin/sb3`、`/usr/bin/sb3`、`/usr/local/bin/sb3.sh` 快捷命令/副本
- 删除 `/root/sb3.sh`、`/tmp/sb3.sh`、当前目录下的 `sb3.sh` 副本，以及正在运行的脚本自身（无论从哪个路径启动）
- 删除脚本产生的临时文件与安装中断残留：`/tmp/sb3.*`（包括下载/解压目录、更新临时文件）
- 最后检查目录、命令、服务单元、脚本、系统用户、端口等是否还有残留，并给出结果

> 只卸载 sb3。旧版 sb2 / my-snell 的文件、服务和命令不属于 sb3 产生的内容，不会被清理；如需清理请使用对应旧脚本。

## 常见问题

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
