# sb3

轻量级一体化代理脚本：**sing-box（Vless / REALITY）+ Snell v6 + Cloudflare Argo**。

## 安装

需要 root 权限与交互终端：

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

首次运行安装完成后，仅展示分享链接和文件位置，不自动进入主菜单。

## 常用命令

```bash
sb3              # 进入主菜单
sb3 --version    # 查看版本
sb3 --install    # 保留端口与凭据，修复/重装
```

## 主菜单

```text
1. 更新脚本        5. 重新生成配置
2. 配置信息        6. Argo 管理
3. 修改配置        7. Snell 多用户
4. 增删配置
88. 删除脚本       0. 退出脚本
```

## 文件位置

全部文件统一在 `/etc/sb3`：

- `links.txt`：Vless 与 Snell 分享链接
- `sing-box.json`：sing-box 客户端配置（含 Vless + Snell v6）
- `clash.yaml`：mihomo / Clash Meta 客户端配置（含 Vless + Snell v6）
- `surge.conf`：Surge 附赠配置（仅 Snell v6）
- `argo-links.txt`：Argo 节点分享链接
- `meta.conf`：端口、凭据与状态（600 权限）

## 说明

- 支持 Debian / Ubuntu（Vless、Snell、Argo 全功能）；其他 systemd / OpenRC 系统仅 Vless / Argo。
- 客户端使用 Snell v6 需 sing-box ≥ 1.14.0 或支持 `version: 6` 的 mihomo，且 `mode` 与服务端一致。
- 无可用 IPv6 时自动跳过 IPv6 节点创建。
- 选择 `88. 删除脚本` 可彻底清理程序、配置、服务、防火墙规则与脚本自身。

## License

[GPL-3.0](LICENSE)