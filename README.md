# cfddns

Cloudflare 优选 IP + DDNS 一键脚本。测速选出延迟最低的 Cloudflare 节点，自动写入你的域名 A 记录，支持多域名、Telegram 推送、定时任务。

纯 POSIX sh 实现，OpenWrt / Debian / CentOS / Alpine 都能跑，不依赖 bash。

## 功能

- **优选测速**：用 [CloudflareSpeedTest](https://github.com/XIU2/CloudflareSpeedTest) 测速，按延迟排序
- **两种 IP 来源**：
  - `proxy`：反代 IP 池（从指定 URL 拉取，默认 `prip.zbs338.com`）
  - `official`：Cloudflare 官方 IPv4 段（`cloudflare.com/ips-v4`）
- **多域名 DDNS**：最多 10 个域名，每个域名写入多条 A 记录（轮询）
- **多端口**：13 个预设端口 + 自定义
- **Telegram 推送**：更新结果推送到 TG（可选）
- **定时任务**：cron 自动运行（默认每天 06:00）

## 安装

```bash
curl -sSL https://raw.githubusercontent.com/jane2003/cfddns/main/cfddns.sh | bash
```

脚本会自动复制到 `/root/cfddns.sh`，检测包管理器安装依赖（curl/jq/ca-certificates/tar/dig），并按架构下载 CloudflareSpeedTest 到 `/etc/cf_ddns/CloudflareST`。

## 使用

```bash
bash cfddns.sh           # 进入交互配置菜单
bash cfddns.sh run       # 非交互执行一次（crontab 调用）
bash cfddns.sh install   # 仅安装脚本 + 依赖
```

## 配置

配置文件：`/etc/cf_ddns/config.conf`

| 变量 | 说明 | 默认 |
|------|------|------|
| `CF_EMAIL` | Cloudflare 登录邮箱 | 空 |
| `CF_API_KEY` | Cloudflare Global API Key（账号页获取） | 空 |
| `CF_ZONE_ID` | Cloudflare 区域 ID | 空 |
| `DOMAINS` | 目标域名，多个空格分隔（最多 10 个） | `cf.example.com` |
| `IP_SOURCE_TYPE` | IP 来源：`proxy` 反代池 / `official` 官方段 | `proxy` |
| `PROXY_POOL_URL` | 反代 IP 池地址 | `prip.zbs338.com` |
| `SPEED_PORT` | 测速端口 | `443` |
| `MAX_IPS` | 每个域名写入的最优 IP 数 | `2` |
| `TG_BOT_TOKEN` | Telegram Bot Token（留空不推送） | 空 |
| `TG_CHAT_ID` | Telegram Chat ID | 空 |
| `CRON_TIME` | 定时任务 cron 表达式 | `0 6 * * *` |

## 工作流程

1. 获取待测 IP 列表（反代池或官方段）
2. CloudflareSpeedTest 测速（`-tp` 端口，延迟上限 280ms）
3. 提取延迟最低的 `MAX_IPS` 个 IP
4. 对每个域名：删除现有 A 记录 → 写入新 A 记录（`ttl=60`，`proxied=false`）
5. Telegram 推送更新结果

## 支持架构

`amd64` / `arm64` / `armv7` / `386`，自动识别。

## 依赖

脚本自动安装：`curl`、`jq`、`ca-certificates`、`tar`、`dig`（或 nslookup）、`cron`。

测速核心 CloudflareSpeedTest 从 XIU2 官方 release 自动下载。

## 注意事项

- CF API Token 需要该 Zone 的 **DNS 编辑权限**（Zone.DNS Edit）
- A 记录写入 `proxied=false`（DNS only，不经过 CF 代理）
- 反代 IP 池需要网络可达；不可达时脚本会尝试 DNS 解析该地址兜底
- 更新前会删除域名现有 A 记录，请勿在同一个域名上放其他 A 记录

## 卸载

菜单里选 `6`，或手动：

```bash
bash cfddns.sh
# 菜单选 6，确认后清理 crontab、配置、测速核心、脚本本体
```
