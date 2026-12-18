<div align="center">

# 🍬 CardVault · 一键开店小助手

**不用拉源码、不用等编译，一行命令把安全自动发卡小店支棱起来 ✨**

[![Docker](https://img.shields.io/badge/Docker-Compose%20v2-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://www.docker.com/)
[![Server](https://img.shields.io/badge/Server-1C1G%2B%20Linux-10B981?style=for-the-badge&logo=linux&logoColor=white)](#)
[![HTTPS](https://img.shields.io/badge/HTTPS-Auto%20Caddy-0EA5E9?style=for-the-badge&logo=caddy&logoColor=white)](#-已经有-nginx--宝塔--1panel--caddy)

[⚡ 一行开装](#-一行命令马上安装) · [🎀 上线必做三件事](#-上线前必做的-3-件小事) · [🎈 一键升级与备份](#-日常照看小店) · [🌐 反代配置](#-已经有-nginx--宝塔--1panel--caddy) · [🩺 遇到小状况](#-遇到小状况怎么办)

</div>

---

## 🎒 出发前只需要准备

- 一台 **1 核 1G 及以上** 的 Linux 服务器（Ubuntu / Debian / CentOS / Rocky 都行）
- 装好了 **Docker** 和 **Docker Compose v2**（还没装？直接跑 `curl -fsSL https://get.docker.com | sh` 就搞定）
- 如果想顺手自动开 HTTPS 小绿锁，提前把域名解析到这台服务器，并让 `80`、`443` 端口保持空闲

---

## ⚡ 一行命令马上安装

连上你的服务器，粘贴下面这行命令，跟着中文提示一路回车就行 👇

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash
```

小助手会自动帮你包办所有苦活累活：
1. 🔑 自动生成 64 位高强度加密主密钥、签名盐值和随机数据库密码，写进 `.env` 并锁成 `600` 权限
2. 🏷️ 引导设置店铺名字、访问域名（可选内置 Caddy 一键白嫖自动续期 HTTPS 证书）和藏起来的专属后台路径
3. 🐳 拉取 PostgreSQL 16、Redis 7 和 CardVault 成品镜像并一键启动
4. 🌱 初始化干干净净的生产数据库（不乱塞假商品），顺手带你建好第一位管理员账号

### 🚪 装好之后怎么进店？

| 入口 | 地址 |
| :--- | :--- |
| 🛍️ **前台小店** | `https://你的域名/` |
| 🔍 **买家查单** | `https://你的域名/lookup` |
| 🔐 **隐藏后台** | `https://你的域名/<你刚刚设的隐藏路径>`（直接点 `/admin` 只会看到 404 哦 🙈） |

---

## 🎀 上线前必做的 3 件小事

> [!IMPORTANT]
> 这三步花不了 3 分钟，但能让你的卡密和钱包安安稳稳睡大觉！

1. **🔒 打开两步验证（2FA）**：进后台 →「安全设置」→ 绑定谷歌 / 微软验证器，密码就算不小心漏了也登不进去。
2. **🗝️ 单独藏好主密钥**：把 `/opt/cardvault/.env` 里的 `APP_ENCRYPTION_KEY` 抄一份存到别的离线安全位置（**别和数据库备份放在一起**，丢了它就解不开旧卡密啦）。
3. **💳 配上收款通道再上架**：在后台「支付渠道」填好收款配置并启用，然后就可以开开心心上架商品、导卡密营业了！

---

## 🎈 日常照看小店

### 一键升级到最新版（数据、卡密、配置全都在 ✨）

```bash
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --upgrade --dir /opt/cardvault
```

### 常用维护小命令（先 `cd /opt/cardvault`）

```bash
# 看看小店各容器是不是都健康在线
docker compose ps

# 翻翻实时日志
docker compose logs -f app

# 改完 .env 后重启生效
docker compose up -d

# 再添一位管理员
docker compose exec -it app npm run admin:bootstrap

# 给数据库拍张备份快照
docker compose exec -T postgres pg_dump -U cardvault cardvault > backup-$(date +%F).sql
```

<details>
<summary>🎛️ 点我展开：更多好用的安装参数（换目录 / 演示模式）</summary>

```bash
# 指定自己喜欢的安装目录（默认在 /opt/cardvault）
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --dir /opt/my-shop

# 演示试用模式（自动灌几个示例商品，只建议内网玩一玩）
curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --seed
```

</details>

---

## 🌐 已经有 Nginx / 宝塔 / 1Panel / Caddy？

安装向导问你“要不要开内置 Caddy”时选 **`n`** 就好，然后直接抄同仓库里的现成模板：

- 🟩 **Nginx / 宝塔 / 1Panel 模板**：[nginx.conf.example](nginx.conf.example)
- 🟦 **Caddy 模板**：[Caddyfile.example](Caddyfile.example)
- 🐳 **手动编排文件参考**：[docker-compose.yml](docker-compose.yml)

> [!TIP]
> 用自己的反代时，记得确认 `/opt/cardvault/.env` 里配了这两行，然后 `docker compose up -d` 重启一下：
> ```env
> APP_ORIGIN=https://你的域名
> TRUSTED_PROXY_MODE=single_proxy   # 前面如果还套了 Cloudflare，就改成 cloudflare
> ```

---

## 🩺 遇到小状况怎么办

<details>
<summary>点我展开常见小问题速查表</summary>

- **拉镜像提示 `denied` / `unauthorized`**：先确认镜像发布者已经把 GHCR 上的 `cardvault` 设为 Public；如果用的是私有镜像，先跑一遍 `docker login ghcr.io`。
- **端口被占用了**：安装时换个空闲端口，或者在 `.env` 里改一下 `APP_PORT` 再跑 `docker compose up -d`。
- **忘了管理员密码怎么办**：不用慌，直接跑 `docker compose exec -it app npm run admin:bootstrap` 新建一个管理员进去处理就行。
- **内置 Caddy 申请 HTTPS 失败**：确认域名 A 记录已经指向本机公网 IP，且云厂商安全组 / 防火墙放行了 `80` 和 `443` 端口。

</details>

---

<div align="center">

祝你小店开张大吉，单单顺滑，零超卖零翻车 🍀

</div>
