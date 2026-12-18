# sb3

轻量级一体化脚本：**sing-box（Vless / REALITY）+ Snell v6 + Cloudflare Argo**。

- 统一目录：`/etc/sb3`（程序、配置、日志、导出文件）
- 快捷命令：`/usr/local/bin/sb3`
- 统一导出：`links.txt`、`sing-box.json`、`clash.yaml`、`surge.conf`（仅 Snell）
- IPv6 不可用时提示 `IPv6 不可用，跳过 IPv6 节点创建`，仅保留 IPv4
- 支持环境：Debian / Ubuntu + systemd 全功能；其他系统或 OpenRC 仅 Vless / Argo

## 安装与使用

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

首次运行安装完成后只展示分享链接和文件位置，不进入主菜单；之后输入 `sb3` 管理。

```bash
sb3 --version   # 查看版本
sb3 --install   # 保留端口与凭据重装/修复
```

## 主菜单

```text
1. 更新脚本        5. 重新生成配置
2. 配置信息        6. Argo 管理
3. 修改配置        7. Snell 多用户
4. 增删配置
------------------------------------------------
88. 删除脚本       0. 退出脚本
```

- **1. 更新脚本**：拉取最新 `sb3.sh`，`bash -n` 校验后替换
- **2. 配置信息**：查看状态、分享链接与文件路径
- **3. 修改配置**：调整 Vless / Snell 端口、密钥、SNI、DNS、模式与 IPv6 监听
- **4. 增删配置**：单独添加或删除 Vless / Snell（删 Snell 会连同多用户与服务一并清理）
- **5. 重新生成配置**：重置 Vless UUID/密钥与 Snell 主 PSK（端口不变）
- **6. Argo 管理**：快速/固定隧道、启停、删隧道、卸载
- **7. Snell 多用户**：增删改查多用户配置与端口
- **88. 删除脚本**：彻底清理服务、进程、防火墙规则、配置、凭据与脚本自身

## 核心文件与服务

- 文件：`/etc/sb3/sb3.sh`、`config.json`、`meta.conf`、`snell/snell-*.conf`、`links.txt`、`sing-box.json`、`clash.yaml`、`surge.conf`、`argo*.json/yml/txt`、`log/`
- 服务：`sb3.service`、`sb3-snell.service`、`sb3-snell-<端口>.service`、`sb3-argo.service`、`sb3-argo-node.service`

## 注意事项

- Snell v6 需客户端支持 `version = 6` 且 `mode` 一致；`unsafe-raw` 为明文传输。
- 云厂商安全组需手动放行对应 TCP/UDP 端口。
- 卸载（`88`）仅清理 sb3 自身内容，不触碰旧版 `sb2` / `my-snell`。

## 版本备注

- **v2.3.7**：按 bindv6only 只读选择监听（:: / dual / ipv4），启动失败逐级回退；仅在实际监听 [::] 时导出 Vless-v6；安装后检测 REALITY SNI 可达性并提示安全组。
- **v2.3.6**：Vless 固定监听 0.0.0.0 并在有 IPv6 时另绑 ::（必要时设置 bindv6only=1）；分享链接 pbk 不再 URL 编码（修复多数客户端无法导入/连接）；short_id 同时允许空与配置值；启动失败自动回退 IPv4；Snell IPv6 默认开启。
- **v2.3.5**：修复 Vless 在存在 IPv6 时只监听 `::` 导致 IPv4 不通（`bindv6only=1` 环境）；按内核 `bindv6only` 自动选择单双栈监听；客户端补充 `packet-encoding: xudp`。
- **v2.3.4**：统一各导出文件节点集合（Argo 节点同步写入 `clash.yaml` / `sing-box.json`，与 `links.txt` 一致）；`vless://` 节点名 URL 编码；`gen_short_id` 保证非空；修改 Snell 模式/DNS/IPv6 时同步所有多用户配置并重启对应服务，避免节点参数不一致。
- **v2.3.3**：`valid_domain()` 拦截纯 IP 地址防止误填 `REALITY_SNI`；`close_port()` 同步保存 `ip6tables-save` 到 `/etc/iptables/rules.v6`；新增 `REALITY_SID`（8 位十六进制 `short_id`）并在 `config.json`、`vless://`、`clash.yaml`、`sing-box.json` 中统一透出。
- **v2.3.2**：将默认 `sing-box` 内核回退版本（`SB_CORE_FALLBACK`）调整为 `v1.12.25`（`1.12.x` 维护补丁版），避免 `v1.14.9` 在部分容器 / overlay 环境下触发 `Segmentation fault`。

## License

[GPL-3.0](LICENSE)
