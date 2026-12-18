# CardVault Linux 桌面通知监听脚本（零 Hook）

本脚本通过 Linux 标准桌面通知总线 **D-Bus（`org.freedesktop.Notifications`）** 读取微信原生 Linux 客户端弹出的系统收款通知，**零 Hook、零内存注入、零 OCR 截屏**，并带 **HMAC-SHA256 签名**推送到 CardVault 实现自动发卡与掉线熔断。

## 核心能力

- **精准金额匹配**：配合 CardVault 智能尾数防撞（`9.50` / `9.51` / `9.52`），到账秒级自动锁卡发货。
- **心跳自动熔断**：每 30 秒检查目标进程存活并上报签名心跳；进程退出、脚本停止或心跳超时，CardVault 自动停用该渠道并发送掉线告警，杜绝掉线漏单。
- **零第三方依赖**：纯 Python 3 标准库 + Linux 系统自带 `dbus-monitor`。

---

## 快速上手（3 步）

### 1. 在 CardVault 管理后台完成配置
1. 进入管理后台 → **支付通道** → **微信个人码**（或 **支付宝个人码**）。
2. 本地上传你的个人收款码图片（浏览器会自动压缩加密存库）。
3. 点击 **生成密钥** 并复制 HMAC 密钥，顺便填好掉线告警邮箱或告警 Webhook（Bark / 飞书 / 钉钉 / 企业微信），勾选启用并保存。

### 2. 配置并运行测试打印模式（强烈建议先跑这一步）
在运行原生 Linux 微信的桌面环境（或 `Xvfb + noVNC` 容器桌面）里：
1. 在微信设置中开启：**新消息通知** + **显示消息详情**。
2. **重要安全操作**：把收款微信号设为**关闭陌生人添加好友**，防止有人通过好友聊天发送假文字“微信支付收款 9.51 元”。
3. 准备配置文件：
   ```bash
   cp watcher.env.example watcher.env
   chmod 600 watcher.env
   # 编辑 watcher.env，填入 CARDVAULT_URL 和刚刚生成的 CARDVAULT_WEBHOOK_SECRET
   ```
4. 先用 `--dry-run` 监听并自己给自己扫 `0.01` 元，观察终端打印出的通知原文和解析出的 `amountCents`：
   ```bash
   python3 watcher.py --env watcher.env --dry-run
   ```
   如果收款通知的标题关键字或金额文案和默认规则有细微差异，按实际打印调整 `watcher.env` 中的 `TITLE_KEYWORDS` 或 `AMOUNT_REGEX` 即可。

### 3. 正式启动与联调测试
确认匹配无误后，先测一次签名心跳与回调链路：
```bash
# 手工发送一笔测试回调（如 9.51 元）验证签名和网络连通
python3 watcher.py --env watcher.env --test-amount 9.51

# 正式常驻启动
python3 watcher.py --env watcher.env
```

如需开机自启守护，可参考同目录的 [cardvault-watcher.service](cardvault-watcher.service) 配置为 `systemd --user` 服务（确保与微信运行在同一个 `DBUS_SESSION_BUS_ADDRESS` 桌面会话中）。
