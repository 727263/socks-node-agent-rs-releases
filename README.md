# SOCKS5 多机器人节点

适用于使用 systemd 的 Linux AMD64 和 ARM64 服务器。安装脚本自动识别架构、下载静态安装包，并用脚本中固定的 SHA-256 校验后安装。无需 GitHub 登录、Python 或 Rust。Xray 是独立的代理内核，首次安装需要联网。

## 一键安装或更新

在专用服务器上以 root 执行。安装会接管 Xray 配置并重启内核。如果已有业务，请先备份节点目录、数据库和 Xray 配置，并安排维护时间。

```bash
curl -fsSL https://raw.githubusercontent.com/727263/socks-node-agent-rs-releases/main/install.sh | bash
```

管道安装默认使用 XTLS 官方内核。首次安装要使用旧版 XUI 内核，可在命令末尾把 `bash` 改成 `bash -s -- --kernel xui`。迁移或更新时沿用原内核。安装需要 Bash、curl、tar、gzip 和 sha256sum。安装程序会尝试补齐系统工具、调整时区、启用 BBR 和配置防火墙。分别设置 `SKIP_TIMEZONE=1`、`SKIP_BBR=1`、`SKIP_FIREWALL=1` 可跳过相应步骤。

仅下载并检查安装包与脚本时，运行以下命令。此操作不需要 root，也不会启动服务。

```bash
curl -fsSL https://raw.githubusercontent.com/727263/socks-node-agent-rs-releases/main/install.sh | bash -s -- --verify
```

## 首次接入

安装结束后保存登录密码、节点地址和机器人 1 的访问令牌。后台为 `http://服务器IP:9100/panel`。请通过受保护的网络或 HTTPS 反向代理访问，安全组只允许管理员和机器人服务器访问管理端口。首次安装可将命令末尾的 `| bash` 改为 `| PANEL_ALLOW_IP="192.0.2.10,192.0.2.11" bash`，把示例 IP 替换为管理员和各机器人服务器的实际出口地址。未设置白名单时应用默认不限制来源。

| 配置 | 机器人 1 | 机器人 2 |
|---|---|---|
| 创建方式 | 默认创建 | 网页「机器人管理」内点击「添加机器人」 |
| 专属端口段（含两端） | 20000–30000 | 建议 30001–40000，可自行设置 |
| 节点地址 | `http://服务器IP:9100` | 同一个节点地址 |
| 访问令牌 | 安装时显示 | 添加时单独生成 |

在网页中点击「复制端口配置」，核对各机器人自己的起始和结束端口，并在云安全组放行实际使用的端口。各机器人的账号和权限相互隔离，共用服务器网卡总流量。停用、超额和到期仍占用原端口，删除或成功换端口后可复用。

## 迁移与维护

首次检测到 `/opt/socks-agent/agent.env` 时会停用旧服务，复制旧数据并将旧账号归入机器人 1。旧数据库保留。再次运行安装命令会更新 Rust 节点并沿用其数据。迁移后如需回退，执行 `bash /opt/socks-agent-rs/rollback.sh` 并按提示确认。**回退使用迁移前的旧库，Rust 期间新增账号、续期和流量变更不会合并。**

```bash
systemctl status socks-agent-rs xray
journalctl -u socks-agent-rs -n 100 --no-pager
bash /opt/socks-agent-rs/diagnose.sh
```

[正式版本下载](https://github.com/727263/socks-node-agent-rs-releases/releases/latest) 中的 `.tar.gz` 文件包含节点程序和所需脚本。首次安装请使用完整安装包。单独的 `socks-node-agent-linux-amd64` 和 `socks-node-agent-linux-arm64` 仅为静态节点程序。每个文件都配有同名 `.sha256`。
