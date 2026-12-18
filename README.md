# sb3

**sing-box（Vless / REALITY）+ Snell v6 + Cloudflare Argo** 一体化脚本，以 sb2 为主干，合并 my-snell 的 Snell v6 能力。

- 统一目录：`/etc/sb3`
- 快捷命令：`sb3`
- 首次运行：依次询问参数 → 创建 Vless → 创建 Snell → **只显示分享链接和文件位置，不自动进入主菜单**
- 之后输入 `sb3` 进入主菜单

## 安装

需 root 权限，可交互输入：

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

首次安装按以下顺序询问（回车使用默认值）：

1. Vless 端口，默认 `55201`
2. Vless SNI，默认 `www.microsoft.com`
3. Snell 端口，默认 `55301`
4. Snell DNS（逗号分隔，留空使用系统 DNS）
5. Snell 是否监听 IPv6（检测到可用 IPv6 时询问，默认 `Y`）
6. Snell 加密模式：`default` / `unshaped` / `unsafe-raw`
7. Snell DNS 解析偏好：`default` / `prefer-ipv4` / `prefer-ipv6` / `ipv4-only` / `ipv6-only`

安装过程只显示 `Vless 安装完成`、`Snell 安装完成` 等简短状态；结束后展示分享链接与文件位置后返回终端，不进入主菜单。

```bash
sb3                  # 已安装后进入主菜单
sb3 --install        # 保留端口和凭据，修复/重装服务
sb3 --version        # 版本
```

## 主菜单

```text
1. 更新脚本       5. 重新生成配置
2. 配置信息       6. Argo 管理
3. 修改配置       7. Snell 多用户
4. 增删配置
88. 删除脚本      0. 退出脚本
```

- **2. 配置信息**：查看 Vless / Snell / Argo 状态、分享链接和客户端文件
- **3. 修改配置**：修改 Vless 端口/UUID/SNI；修改 Snell 端口/PSK/DNS/模式/IPv6 监听
- **4. 增删配置**：单独添加/删除 Vless 或 Snell；删除 Snell 会同时清理全部多用户配置与服务
- **5. 重新生成配置**：重新生成 Vless UUID/REALITY 密钥和 Snell 主用户 PSK，端口不变
- **6. Argo 管理**：快速隧道、固定隧道、状态/启停、删除隧道、卸载 Argo
- **7. Snell 多用户**：查看/添加/删除用户，修改单个用户配置、查看详情
- **88. 删除脚本**：彻底卸载服务、程序、配置、防火墙放行、临时文件、快捷命令和脚本自身

## 文件与输出

| 路径 | 说明 |
| --- | --- |
| `/etc/sb3/meta.conf` | 端口、凭据、密钥等状态（600） |
| `/etc/sb3/links.txt` | Vless + Snell 分享链接（按 `#V4` / `#V6` 分组） |
| `/etc/sb3/sing-box.json` | sing-box 客户端配置，同一 `outbounds` 含两种协议 |
| `/etc/sb3/clash.yaml` | mihomo / Clash Meta 客户端配置，同一 `proxies` 含两种协议 |
| `/etc/sb3/surge.conf` | Surge 导出（仅 Snell 节点） |
| `/etc/sb3/config.json` | Vless 服务端配置 |
| `/etc/sb3/snell/snell-main.conf` | Snell 主用户配置 |
| `/etc/sb3/snell/snell-<端口>.conf` | Snell 多用户配置 |
| `/etc/sb3/bin/` | sing-box、snell-server、cloudflared |
| `/etc/sb3/log/` | 运行日志 |

服务：`sb3`（Vless）、`sb3-snell` / `sb3-snell-<端口>`（Snell）、`sb3-argo` / `sb3-argo-node`（Argo）。

节点名：`国家码-协议-v4/v6`，例如 `us-Vless-v4`、`jp-Snell-v6`；Snell 多用户追加端口，例如 `us-Snell-v4-55302`。

## 兼容性

- **同一份 sing-box JSON 可以放两种协议**；客户端 sing-box 需 ≥ 1.14.0 才支持 Snell v6。
- **同一份 mihomo YAML 可以放两种协议**（`type: vless` / `type: snell`，`version: 6`、`mode`）；需使用支持 Snell v6 的版本。
- JSON 与 YAML 不能写进同一个物理文件，所以分别生成，但每份都同时包含 Vless 与 Snell。
- Snell 客户端与服务端的 `mode` 必须一致；`unsafe-raw` 为明文，仅用于可信链路。

## 环境与注意事项

- 全功能：Debian / Ubuntu + systemd；Vless / Argo 也支持其他 systemd 或 OpenRC 发行版。
- 架构：amd64 / arm64 全功能；armv7 仅 Vless / Argo。
- Snell v6 以最小化 systemd 服务 root 运行；启动失败时自动回退为仅 IPv4 重试，并校验端口监听。
- 创建 Snell 前检测 IPv6；不可用时提示 `IPv6 不可用，跳过 IPv6 节点创建` 并跳过 V6 节点。
- 防火墙会自动尝试放行端口；云厂商安全组需自行放行。
- 升级或修复：`sb3 --install`。Snell 启动失败可查 `journalctl -u sb3-snell -n 50 --no-pager`。
- 更新脚本：主菜单 `1`。

## 卸载

主菜单 `88. 删除脚本`，输入 `y` 确认。会删除 `sb3*` 服务/进程、`/etc/sb3`、`/usr/local/bin/sb3`、`/var/log/sb3`、`cloudflared` 登录文件、防火墙放行、旧版遗留的 `snell` 用户（如有创建标记）、临时文件及脚本自身。

## License

[GPL-3.0](LICENSE)
