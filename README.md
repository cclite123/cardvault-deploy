# CardVault 一键部署指南

本仓库提供 **CardVault** 的纯 Docker 成品镜像部署脚本与反代模板，无需源码、无需现场编译，适用于 **1 核 1G 及以上** 的 Linux 服务器。

## 环境要求

- Linux 服务器（Ubuntu / Debian / CentOS / Rocky 等）
- 已安装 **Docker** 和 **Docker Compose v2**（未安装可执行 `curl -fsSL https://get.docker.com | sh`）
- 若需自动配置 HTTPS 证书，请提前将域名解析到本机并确保 `80` / `443` 端口空闲

---

## 快速安装

在服务器终端执行一行命令，按中文提示回车即可：

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash
```

脚本会自动完成以下所有步骤：
1. 生成高强度随机主密钥（`APP_ENCRYPTION_KEY`）、签名盐值和随机数据库密码，写入 `.env`（权限自动锁为 `600`）
2. 引导设置店铺名称、访问域名（可选开启内置 Caddy 自动申请 HTTPS 证书）与隐藏后台路径
3. 拉取 PostgreSQL 16、Redis 7 与 CardVault 镜像并启动
4. 初始化干净的生产数据库（不含演示商品）并创建首任管理员账号

### 安装完成后的访问地址

| 页面 | 地址 |
|---|---|
| 前台商城 | `https://你的域名/` |
| 订单查询 | `https://你的域名/lookup` |
| 管理后台 | `https://你的域名/<安装时设置的隐藏路径>`（`/admin` 默认返回 404） |

### 上线前必做 3 件事

1. **开启两步验证**：登录后台 →「安全设置」→ 绑定 TOTP 2FA（谷歌 / 微软验证器）。
2. **离线备份主密钥**：把 `/opt/cardvault/.env` 中的 `APP_ENCRYPTION_KEY` 单独保存到安全位置（**不要和数据库备份放在一起**；丢失主密钥将无法解密历史卡密）。
3. **配置支付通道**：在后台「支付渠道」填写实际收款参数并启用，再上架商品和导入卡密。

---

## 日常运维

### 一键升级（保留所有数据与配置）

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --upgrade --dir /opt/cardvault
```

### 常用管理命令（在安装目录 `/opt/cardvault` 下执行）

```bash
# 查看运行状态与日志
docker compose ps
docker compose logs -f app

# 重启服务（修改 .env 后需要执行）
docker compose up -d

# 再创建一个管理员账号
docker compose exec -it app npm run admin:bootstrap

# 备份 PostgreSQL 数据库
docker compose exec -T postgres pg_dump -U cardvault cardvault > backup-$(date +%F).sql
```

### 可选安装参数

```bash
# 指定安装目录（默认 /opt/cardvault）
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --dir /opt/my-shop

# 演示测试模式（自动导入示例商品，仅建议内网测试）
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --seed
```

---

## 已有 Nginx / 宝塔 / 1Panel / Caddy 反向代理

如果服务器已经装了 Nginx、宝塔、1Panel 或独立的 Caddy，安装时选择**不启用内置 Caddy**，然后参考本仓库模板配置反向代理：

- Nginx / 宝塔 / 1Panel：[nginx.conf.example](nginx.conf.example)
- Caddy：[Caddyfile.example](Caddyfile.example)
- 手动编排参考：[docker-compose.yml](docker-compose.yml)

使用外部反代时，请核对 `/opt/cardvault/.env` 中这两项配置并重启：

```env
APP_ORIGIN=https://你的域名
TRUSTED_PROXY_MODE=single_proxy   # 如果前面还套了 Cloudflare，改为 cloudflare
```

---

## 常见问题排查

- **拉取镜像报错 `denied` / `unauthorized`**：检查发布者是否已将 GHCR 镜像 `cardvault` 设为 Public；若为私有镜像，需先执行 `docker login ghcr.io`。
- **端口冲突**：安装时换一个空闲端口，或在 `.env` 修改 `APP_PORT` 后执行 `docker compose up -d`。
- **忘记管理员密码或想新增账号**：执行 `docker compose exec -it app npm run admin:bootstrap` 创建新管理员，登录后台后再处理旧账号。
- **HTTPS 证书申请失败**：确认域名 A 记录已生效指向本机公网 IP，且云厂商安全组 / 防火墙已放行 `80` 和 `443` 端口。
