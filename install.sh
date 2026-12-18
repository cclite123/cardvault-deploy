#!/usr/bin/env bash
set -euo pipefail

DEFAULT_IMAGE="ghcr.io/cclite123/cardvault:latest"
INSTALL_DIR="${CARDVAULT_DIR:-/opt/cardvault}"
IMAGE="${CARDVAULT_IMAGE:-$DEFAULT_IMAGE}"
MODE="install"
WITH_SEED="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --upgrade) MODE="upgrade"; shift ;;
    --seed) WITH_SEED="true"; shift ;;
    --dir) INSTALL_DIR="$2"; shift 2 ;;
    --image) IMAGE="$2"; shift 2 ;;
    -h|--help)
      cat <<'EOF'
CardVault 成品镜像一键部署脚本

用法:
  bash install.sh                  # 交互式全新安装
  bash install.sh --upgrade        # 拉取最新镜像并无痛升级（保留数据与 .env）
  bash install.sh --seed           # 全新安装并导入示例商品（仅建议演示/测试使用）
  bash install.sh --dir /opt/shop  # 指定安装目录（默认 /opt/cardvault）
  bash install.sh --image <镜像>   # 指定自定义镜像地址
EOF
      exit 0
      ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

info()  { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
ok()    { printf '\033[1;32m[OK]\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
error() { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; }

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    error "缺少必要命令: $1"
    return 1
  fi
}

rand_hex() {
  local bytes="${1:-32}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  else
    od -An -tx1 -N "$bytes" /dev/urandom | tr -d ' \n'
  fi
}

ask() {
  local prompt="$1" default="${2:-}" ans=""
  if [[ -r /dev/tty ]]; then
    if [[ -n "$default" ]]; then
      printf '%s [%s]: ' "$prompt" "$default" > /dev/tty
    else
      printf '%s: ' "$prompt" > /dev/tty
    fi
    IFS= read -r ans < /dev/tty || true
  fi
  printf '%s' "${ans:-$default}"
}

ask_secret() {
  local prompt="$1" ans=""
  if [[ -r /dev/tty ]]; then
    printf '%s: ' "$prompt" > /dev/tty
    IFS= read -rs ans < /dev/tty || true
    printf '\n' > /dev/tty
  fi
  printf '%s' "$ans"
}

check_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    error "未检测到 Docker。请先在服务器安装 Docker："
    echo "  curl -fsSL https://get.docker.com | sh"
    exit 1
  fi
  if ! docker compose version >/dev/null 2>&1; then
    error "未检测到 docker compose 插件（Docker Compose v2）。请升级 Docker 或安装 docker-compose-plugin。"
    exit 1
  fi
}

write_compose() {
  cat > "$INSTALL_DIR/docker-compose.yml" <<'YAML'
services:
  postgres:
    image: ${POSTGRES_IMAGE:-postgres:16-alpine}
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${POSTGRES_DB:-cardvault}
      POSTGRES_USER: ${POSTGRES_USER:-cardvault}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?请在 .env 中配置 POSTGRES_PASSWORD}
    volumes:
      - pg_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${POSTGRES_USER:-cardvault} -d ${POSTGRES_DB:-cardvault}"]
      interval: 5s
      timeout: 5s
      retries: 12

  redis:
    image: ${REDIS_IMAGE:-redis:7-alpine}
    restart: unless-stopped
    command: ["redis-server", "--appendonly", "yes", "--maxmemory", "256mb", "--maxmemory-policy", "noeviction"]
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 5s
      timeout: 3s
      retries: 12

  app:
    image: ${CARDVAULT_IMAGE:-ghcr.io/cclite123/cardvault:latest}
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
    ports:
      - "${APP_BIND_HOST:-0.0.0.0}:${APP_PORT:-3000}:3000"
    env_file:
      - .env
    environment:
      NODE_ENV: production
      DATABASE_URL: postgresql://${POSTGRES_USER:-cardvault}:${POSTGRES_PASSWORD}@postgres:5432/${POSTGRES_DB:-cardvault}
      REDIS_URL: redis://redis:6379
      USE_PGLITE: "false"

  worker:
    image: ${CARDVAULT_IMAGE:-ghcr.io/cclite123/cardvault:latest}
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
      app:
        condition: service_healthy
    command: ["npm", "run", "worker"]
    healthcheck:
      test: ["CMD-SHELL", "pidof node >/dev/null || exit 1"]
      interval: 15s
      timeout: 5s
      retries: 3
    env_file:
      - .env
    environment:
      NODE_ENV: production
      DATABASE_URL: postgresql://${POSTGRES_USER:-cardvault}:${POSTGRES_PASSWORD}@postgres:5432/${POSTGRES_DB:-cardvault}
      REDIS_URL: redis://redis:6379
      USE_PGLITE: "false"

  caddy:
    image: ${CADDY_IMAGE:-caddy:2-alpine}
    profiles: ["https"]
    restart: unless-stopped
    depends_on:
      app:
        condition: service_healthy
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config

volumes:
  pg_data:
  redis_data:
  caddy_data:
  caddy_config:
YAML
}

wait_app_healthy() {
  info "等待 CardVault 应用就绪..."
  for i in $(seq 1 30); do
    if docker compose exec -T app node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; then
      ok "应用健康检查通过"
      return 0
    fi
    sleep 2
  done
  error "应用在 60 秒内未就绪，请运行 docker compose logs app 排查。"
  exit 1
}

pull_images() {
  info "正在拉取镜像（$IMAGE）..."
  if ! docker compose pull; then
    error "镜像拉取失败！"
    echo "可能原因："
    echo "  1) 该 GHCR 镜像当前为私有状态：请先执行 docker login ghcr.io，或由发布者在 GitHub Packages 设为 Public"
    echo "  2) 当前服务器访问 ghcr.io / docker.io 网络受限：可在 .env 中调整镜像源或配置 Docker 代理"
    exit 1
  fi
}

do_upgrade() {
  check_docker
  if [[ ! -f "$INSTALL_DIR/.env" || ! -f "$INSTALL_DIR/docker-compose.yml" ]]; then
    error "未在 $INSTALL_DIR 找到现有部署（缺少 .env 或 docker-compose.yml）"
    exit 1
  fi
  cd "$INSTALL_DIR"
  pull_images
  info "正在重启服务..."
  docker compose up -d
  wait_app_healthy
  info "正在执行幂等数据库迁移..."
  docker compose exec -T app npm run db:migrate
  ok "CardVault 升级完成！原有配置、卡密与订单数据均已保留。"
}

do_install() {
  check_docker
  echo ""
  echo "=========================================="
  echo "     CardVault 成品镜像一键部署向导"
  echo "=========================================="
  echo ""

  INSTALL_DIR="$(ask '安装目录' "$INSTALL_DIR")"
  mkdir -p "$INSTALL_DIR"
  cd "$INSTALL_DIR"

  if [[ -f "$INSTALL_DIR/.env" ]]; then
    warn "检测到 $INSTALL_DIR/.env 已存在！为防止覆盖原有加密主密钥（导致旧卡密无法解密），脚本已中止。"
    echo "如需升级镜像，请运行："
    echo "  curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --upgrade --dir ${INSTALL_DIR}"
    exit 1
  fi

  local app_name app_port bind_host app_origin proxy_mode use_caddy domain admin_prefix compose_profiles
  app_name="$(ask '店铺名称' 'CardVault')"
  domain="$(ask '绑定域名（如 shop.example.com；若暂时用 IP 访问请直接回车）' '')"

  use_caddy="n"
  compose_profiles=""
  if [[ -n "$domain" ]]; then
    domain="${domain#https://}"
    domain="${domain#http://}"
    domain="${domain%%/*}"
    app_origin="https://${domain}"
    use_caddy="$(ask '是否启用内置 Caddy 自动申请 HTTPS 证书（需 80/443 端口空闲且域名已解析到本机）？(y/n)' 'y')"
    if [[ "$use_caddy" =~ ^[Yy]$ ]]; then
      app_port="3000"
      bind_host="127.0.0.1"
      proxy_mode="single_proxy"
      compose_profiles="https"
      cat > "$INSTALL_DIR/Caddyfile" <<EOF
${domain} {
    encode zstd gzip
    reverse_proxy app:3000
}
EOF
    else
      app_port="$(ask '本地监听端口（供外部 Nginx/宝塔/1Panel 反代）' '3000')"
      bind_host="127.0.0.1"
      proxy_mode="$(ask '反代模式（单层 Nginx/Caddy 填 single_proxy；前面套了 Cloudflare 填 cloudflare）' 'single_proxy')"
    fi
  else
    app_port="$(ask '对外访问端口' '3000')"
    bind_host="0.0.0.0"
    local guess_ip
    guess_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || echo '127.0.0.1')"
    app_origin="$(ask '访问地址（含协议与端口）' "http://${guess_ip}:${app_port}")"
    proxy_mode="none"
  fi

  local default_prefix="/manage-$(rand_hex 3)"
  while true; do
    admin_prefix="$(ask '自定义隐藏管理后台路径（不要用 /admin）' "$default_prefix")"
    if [[ "$admin_prefix" =~ ^/[a-zA-Z0-9_-]{3,40}$ && "$admin_prefix" != "/admin" ]]; then
      break
    fi
    warn "路径必须以 / 开头，长度 3-40，仅含字母数字横线，且不能为 /admin"
  done

  info "正在生成高强度随机密钥并写入 .env（权限 600）..."
  local db_pass enc_key pepper cron_secret
  db_pass="$(rand_hex 20)"
  enc_key="$(rand_hex 32)"
  pepper="$(rand_hex 32)"
  cron_secret="$(rand_hex 24)"

  (
    umask 077
    cat > "$INSTALL_DIR/.env" <<EOF
# ===== CardVault 生产环境配置（自动生成） =====
CARDVAULT_IMAGE=${IMAGE}
APP_BIND_HOST=${bind_host}
APP_PORT=${app_port}
COMPOSE_PROFILES=${compose_profiles}

NODE_ENV=production
APP_NAME=${app_name}
APP_ORIGIN=${app_origin}
ADMIN_ROUTE_PREFIX=${admin_prefix}

POSTGRES_DB=cardvault
POSTGRES_USER=cardvault
POSTGRES_PASSWORD=${db_pass}

# 安全主密钥：务必单独离线备份，丢失将无法解密已有卡密
APP_ENCRYPTION_KEY=${enc_key}
APP_ENCRYPTION_KEY_VERSION=1
HASH_PEPPER=${pepper}
INTERNAL_CRON_SECRET=${cron_secret}

# 风控与反代配置
TRUSTED_PROXY_MODE=${proxy_mode}
ENABLE_SANDBOX_PAYMENT=false
ALLOW_LOCAL_WEBHOOK_TEST=false

# 可选：SMTP 邮件发卡通知（可在需要时填写后重启生效）
SMTP_HOST=
SMTP_PORT=465
SMTP_SECURE=true
SMTP_USER=
SMTP_PASS=
SMTP_FROM="${app_name} <noreply@example.com>"
EOF
  )

  write_compose
  pull_images

  info "正在启动 PostgreSQL 16、Redis 7 与 CardVault 服务..."
  docker compose up -d
  wait_app_healthy

  info "正在初始化数据库表结构与默认系统配置..."
  docker compose exec -T app npm run db:migrate

  if [[ "$WITH_SEED" == "true" ]]; then
    warn "已指定 --seed，正在导入示例商品数据..."
    docker compose exec -T app npm run db:seed
  fi

  echo ""
  info "现在创建首任管理员账号："
  local admin_user admin_pass admin_pass2 auto_gen="false"
  while true; do
    admin_user="$(ask '管理员用户名（3-64 位字母数字）' 'vaultadmin')"
    if [[ "$admin_user" =~ ^[a-zA-Z0-9_.-]{3,64}$ ]]; then
      break
    fi
    warn "用户名格式不合法，请重新输入"
  done

  if [[ -r /dev/tty ]]; then
    while true; do
      admin_pass="$(ask_secret '管理员密码（12-128 位，直接回车自动生成随机强密码）')"
      if [[ -z "$admin_pass" ]]; then
        admin_pass="Cv!$(rand_hex 10)"
        auto_gen="true"
        break
      fi
      if [[ ${#admin_pass} -lt 12 || ${#admin_pass} -gt 128 ]]; then
        warn "密码长度需在 12-128 位之间"
        continue
      fi
      admin_pass2="$(ask_secret '再次输入管理员密码')"
      if [[ "$admin_pass" == "$admin_pass2" ]]; then
        break
      fi
      warn "两次密码不一致，请重试"
    done
  else
    admin_pass="Cv!$(rand_hex 10)"
    auto_gen="true"
  fi

  docker compose exec -T \
    -e ADMIN_USERNAME="$admin_user" \
    -e ADMIN_PASSWORD="$admin_pass" \
    app npm run admin:bootstrap

  echo ""
  echo "=========================================="
  ok "CardVault 部署完成！"
  echo "=========================================="
  echo "  安装目录：  $INSTALL_DIR"
  echo "  前台商店：  ${app_origin}/"
  echo "  订单查询：  ${app_origin}/lookup"
  echo "  管理后台：  ${app_origin}${admin_prefix}"
  echo "  管理员账号：${admin_user}"
  if [[ "$auto_gen" == "true" ]]; then
    echo "  初始密码：  ${admin_pass}  （仅展示一次，请立即保存！）"
  fi
  echo ""
  warn "上线前请务必完成以下 3 件事："
  echo "  1. 登录管理后台 → 安全设置，立即绑定 TOTP 2FA（谷歌/微软验证器）"
  echo "  2. 将 ${INSTALL_DIR}/.env 中的 APP_ENCRYPTION_KEY 离线备份到安全位置（与数据库分离）"
  echo "  3. 在后台配置真实支付通道并上架商品；后续一键升级执行："
  echo "     curl -fsSL https://raw.githubusercontent.com/cclite123/cardvault-deploy/main/install.sh | bash -s -- --upgrade --dir ${INSTALL_DIR}"
  echo ""
}

if [[ "$MODE" == "upgrade" ]]; then
  do_upgrade
else
  do_install
fi
