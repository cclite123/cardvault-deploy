# CardVault 一键部署

基于 Docker 成品镜像（`ghcr.io/cclite123/cardvault:latest`）的生产部署套件，适用于 1 核 1G 及以上的 Linux 服务器（需已安装 Docker 与 Docker Compose v2）。

## 一行命令安装（推荐）

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash
```

安装向导会自动完成：
1. 检查 Docker 与 Docker Compose 环境
2. 引导填写店铺名称、域名（可选内置 Caddy 自动申请 HTTPS 证书）、随机隐藏后台路径
3. 自动生成 64 位强加密主密钥 `APP_ENCRYPTION_KEY`、签名 Pepper 与强随机数据库密码（`.env` 自动锁为 `600` 权限）
4. 拉取 PostgreSQL 16、Redis 7 与 CardVault 镜像并启动
5. 自动初始化干净生产库（不含演示商品）并引导创建首任管理员

## 一键无痛升级

保留 `.env`、数据库、卡密与历史订单，仅更新应用镜像并幂等迁移表结构：

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --upgrade --dir /opt/cardvault
```

## 常用参数

```bash
# 自定义安装目录
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --dir /opt/my-shop

# 演示测试模式（附带示例商品，仅建议内网试用）
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --seed
```

## 已有 Nginx / 宝塔 / 1Panel / Caddy 反代

- Nginx / 宝塔 / 1Panel 参考：[nginx.conf.example](nginx.conf.example)
- Caddy 参考：[Caddyfile.example](Caddyfile.example)
- 手动编排文件参考：[docker-compose.yml](docker-compose.yml)

使用外部反向代理时，请在 `.env` 中确认：
- `APP_ORIGIN=https://你的域名`
- `TRUSTED_PROXY_MODE=single_proxy`（前端有 Cloudflare 时填 `cloudflare`）

## 上线前安全提醒

1. **立即开启 2FA**：首次登录隐藏后台后，在「安全设置」绑定 TOTP 两步验证（谷歌 / 微软验证器）。
2. **分离备份主密钥**：将 `/opt/cardvault/.env` 中的 `APP_ENCRYPTION_KEY` 单独离线备份，不要与数据库备份存放在一起；丢失主密钥将无法解密历史卡密。
3. **默认安全状态**：生产环境默认关闭沙箱支付（`ENABLE_SANDBOX_PAYMENT=false`），请勿在公网开启。
