# sb3

轻量脚本：`sing-box`（Vless / REALITY）+ Snell v6 + Cloudflare Argo。

- 目录：`/etc/sb3` · 命令：`sb3`
- 导出：`links.txt` · `clash.yaml` · `sing-box.json` · `surge.conf`
- 环境：Debian / Ubuntu + systemd 全功能；其他系统仅 Vless / Argo

## 安装

```bash
curl -fsSL -o sb3.sh https://raw.githubusercontent.com/flyto23/sb3/main/sb3.sh
bash sb3.sh
```

首次安装只输出分享链接与文件路径。之后执行 `sb3` 进入菜单。

```bash
sb3 --version
sb3 --install   # 保留端口与凭据重装
```

## 菜单

```text
1. 更新脚本        5. 重新生成配置
2. 配置信息        6. Argo 管理
3. 修改配置        7. Snell 多用户
4. 增删配置
88. 删除脚本       0. 退出
```

## 注意

- Snell v6 需客户端 `version = 6`，`mode` 与服务端一致
- 云安全组需放行对应 TCP/UDP 端口
- 卸载只清理 sb3，不影响旧版 `sb2` / `my-snell`

## License

[GPL-3.0](LICENSE)
