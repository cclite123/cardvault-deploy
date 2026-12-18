#!/usr/bin/env python3
"""
CardVault Linux 桌面通知（D-Bus）零 Hook 监听与心跳转发脚本

原理：
- 仅使用 Linux 标准桌面通知总线（dbus-monitor 监听 org.freedesktop.Notifications.Notify）
- 零 Hook、零注入、不读取或修改微信客户端进程内存
- 支持 --dry-run 测试模式（先打印收到的原始通知，确认匹配规则再上线）
- 后台每 30 秒检查目标进程存活并带 HMAC-SHA256 签名上报心跳；进程退出或本脚本退出时立刻上报 OFFLINE 触发 CardVault 自动熔断停用并发送掉线告警
"""

import argparse
import hashlib
import hmac
import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from decimal import Decimal, InvalidOperation


def load_env_file(path: str) -> None:
    if not path or not os.path.isfile(path):
        return
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            os.environ.setdefault(k, v)


def sign_request(secret: str, timestamp: str, raw_body: bytes) -> str:
    msg = (timestamp + "\n").encode("utf-8") + raw_body
    return hmac.new(secret.encode("utf-8"), msg, hashlib.sha256).hexdigest()


def post_signed_json(url: str, secret: str, payload: dict, timeout: int = 10) -> tuple[int, str]:
    raw_body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    ts = str(int(time.time()))
    sig = sign_request(secret, ts, raw_body)
    req = urllib.request.Request(
        url,
        data=raw_body,
        method="POST",
        headers={
            "Content-Type": "application/json; charset=utf-8",
            "X-Personal-Timestamp": ts,
            "X-Personal-Signature": sig,
            "User-Agent": "CardVault-Linux-Watcher/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", errors="replace")
    except Exception as e:
        return 0, str(e)


def parse_amount_cents(text: str, pattern: re.Pattern) -> int | None:
    m = pattern.search(text)
    if not m:
        return None
    raw = m.group(1).replace(",", "").strip()
    try:
        val = Decimal(raw)
        if val <= 0:
            return None
        cents = int((val * 100).quantize(Decimal("1")))
        return cents if cents > 0 else None
    except (InvalidOperation, ValueError):
        return None


def is_process_alive(proc_name: str) -> bool:
    if not proc_name:
        return True
    try:
        r = subprocess.run(
            ["pgrep", "-f", proc_name],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        return r.returncode == 0
    except FileNotFoundError:
        return True


def extract_dbus_strings(lines: list[str]) -> list[str]:
    """从 dbus-monitor 输出的一个 Notify 方法调用块中按顺序提取顶层 string 字段。
    org.freedesktop.Notifications.Notify 的前几个字符串参数顺序为：
      0: app_name, 1: app_icon, 2: summary(标题), 3: body(正文)
    """
    results: list[str] = []
    in_array = 0
    for ln in lines:
        s = ln.strip()
        if s.startswith("array ["):
            if not s.endswith("]"):
                in_array += 1
            continue
        if s == "]":
            in_array = max(0, in_array - 1)
            continue
        if in_array > 0:
            continue
        m = re.match(r'^string "(.*)"$', s)
        if m:
            val = m.group(1).replace('\\"', '"').replace("\\n", "\n")
            results.append(val)
    return results


def main() -> None:
    parser = argparse.ArgumentParser(description="CardVault Linux D-Bus 个人收款码监听与心跳转发脚本")
    parser.add_argument("--env", default=os.environ.get("WATCHER_ENV", ".env"), help="环境变量配置文件路径")
    parser.add_argument("--dry-run", action="store_true", help="仅打印监听到的桌面通知与解析结果，不发送正式入账回调")
    parser.add_argument("--test-amount", type=str, default="", help="手工发送一笔测试到账回调（如 9.51），用于联调验证")
    args = parser.parse_args()

    load_env_file(args.env)

    base_url = os.environ.get("CARDVAULT_URL", "").rstrip("/")
    provider = os.environ.get("CARDVAULT_PROVIDER", "wechat_qr").strip()
    secret = os.environ.get("CARDVAULT_WEBHOOK_SECRET", "").strip()
    heartbeat_interval = max(10, int(os.environ.get("HEARTBEAT_INTERVAL_SEC", "30")))
    proc_name = os.environ.get("CHECK_PROCESS_NAME", "wechat").strip()
    title_keywords = [
        k.strip()
        for k in os.environ.get("TITLE_KEYWORDS", "微信支付,微信收款助手,收款通知,支付宝").split(",")
        if k.strip()
    ]
    amount_regex = re.compile(
        os.environ.get("AMOUNT_REGEX", r"(?:收款|到账|付款)\s*[¥￥]?\s*(\d+(?:\.\d{1,2})?)\s*元?")
    )

    if not args.dry_run and (not base_url or not secret):
        print("[ERROR] 请先配置 CARDVAULT_URL 与 CARDVAULT_WEBHOOK_SECRET（或加 --dry-run 仅本地打印测试）", file=sys.stderr)
        sys.exit(1)

    webhook_url = f"{base_url}/api/payments/webhook/{provider}"
    heartbeat_url = f"{base_url}/api/payments/personal-qr/{provider}/heartbeat"

    if args.test_amount:
        cents = parse_amount_cents(f"收款{args.test_amount}元", amount_regex)
        if not cents:
            print("[ERROR] --test-amount 格式无效，例如 --test-amount 9.51", file=sys.stderr)
            sys.exit(1)
        payload = {
            "eventId": f"manual-test-{int(time.time())}-{cents}",
            "amountCents": cents,
            "rawNote": f"watcher manual test {args.test_amount}",
        }
        code, body = post_signed_json(webhook_url, secret, payload)
        print(f"[TEST CALLBACK] HTTP {code}: {body}")
        return

    stop_event = threading.Event()
    last_reported_online: list[bool | None] = [None]

    def send_heartbeat(status: str, note: str) -> None:
        if args.dry_run:
            print(f"[DRY-RUN HEARTBEAT] status={status} note={note}", flush=True)
            return
        code, body = post_signed_json(heartbeat_url, secret, {"status": status, "note": note})
        print(f"[HEARTBEAT] status={status} HTTP={code} resp={body[:160]}", flush=True)

    def heartbeat_loop() -> None:
        while not stop_event.is_set():
            alive = is_process_alive(proc_name)
            if alive:
                send_heartbeat("ONLINE", f"linux-dbus ok ({proc_name or 'no-proc-check'})")
                last_reported_online[0] = True
            else:
                if last_reported_online[0] is not False:
                    send_heartbeat("OFFLINE", f"未检测到目标进程: {proc_name}")
                    last_reported_online[0] = False
            stop_event.wait(heartbeat_interval)

    def handle_exit(signum, _frame) -> None:
        print(f"[INFO] 收到退出信号 {signum}，正在上报离线状态...", flush=True)
        stop_event.set()
        send_heartbeat("OFFLINE", "监听脚本已停止运行")

    signal.signal(signal.SIGTERM, handle_exit)
    signal.signal(signal.SIGINT, handle_exit)

    hb_thread = threading.Thread(target=heartbeat_loop, daemon=True)
    hb_thread.start()

    print(
        f"[INFO] CardVault Linux D-Bus 监听已启动 | provider={provider} | dry_run={args.dry_run} | proc={proc_name or 'disabled'}",
        flush=True,
    )

    cmd = [
        "dbus-monitor",
        "--session",
        "interface='org.freedesktop.Notifications',member='Notify'",
    ]
    if shutil.which("stdbuf"):
        cmd = ["stdbuf", "-oL", "-eL", *cmd]
    try:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
    except FileNotFoundError:
        print("[ERROR] 未找到 dbus-monitor 命令，请先安装: sudo apt-get install -y dbus", file=sys.stderr)
        stop_event.set()
        sys.exit(1)

    buffer_lines: list[str] = []
    recent_hashes: dict[str, float] = {}

    def flush_block(lines: list[str]) -> None:
        if not lines:
            return
        strs = extract_dbus_strings(lines)
        if len(strs) < 3:
            return
        app_name = strs[0]
        summary = strs[2] if len(strs) > 2 else ""
        body = strs[3] if len(strs) > 3 else ""
        combined = f"{summary} {body}".strip()
        if args.dry_run or os.environ.get("LOG_ALL_NOTIFY", "").lower() in ("1", "true", "yes"):
            print(f"[NOTIFY] app={app_name!r} summary={summary!r} body={body!r}", flush=True)

        if title_keywords and not any(kw in summary or kw in app_name for kw in title_keywords):
            return

        cents = parse_amount_cents(combined, amount_regex)
        if cents is None:
            return

        now = time.time()
        dedup_key = hashlib.sha256(f"{summary}|{body}|{cents}".encode("utf-8")).hexdigest()[:24]
        # 5 秒内完全相同的重复广播去重
        for k in list(recent_hashes.keys()):
            if now - recent_hashes[k] > 30:
                del recent_hashes[k]
        if dedup_key in recent_hashes and now - recent_hashes[dedup_key] < 5:
            return
        recent_hashes[dedup_key] = now

        event_id = f"dbus-{int(now * 1000)}-{dedup_key[:12]}"
        payload = {
            "eventId": event_id,
            "amountCents": cents,
            "rawNote": f"{summary}: {body}"[:200],
        }
        if args.dry_run:
            print(f"[DRY-RUN MATCHED] amountCents={cents} payload={payload}", flush=True)
            return

        code, resp = post_signed_json(webhook_url, secret, payload)
        print(f"[CALLBACK] amountCents={cents} eventId={event_id} HTTP={code} resp={resp[:200]}", flush=True)

    assert proc.stdout is not None
    line_queue: queue.Queue[str | None] = queue.Queue()

    def reader_loop() -> None:
        assert proc.stdout is not None
        try:
            for raw_line in proc.stdout:
                line_queue.put(raw_line)
        finally:
            line_queue.put(None)

    threading.Thread(target=reader_loop, daemon=True).start()

    try:
        while not stop_event.is_set():
            try:
                line = line_queue.get(timeout=0.3)
            except queue.Empty:
                if buffer_lines:
                    flush_block(buffer_lines)
                    buffer_lines = []
                if proc.poll() is not None:
                    break
                continue
            if line is None:
                break
            if line.startswith("method call ") and "member=Notify" in line:
                flush_block(buffer_lines)
                buffer_lines = [line]
            elif buffer_lines:
                if line.startswith(("method return ", "signal ", "error ")):
                    flush_block(buffer_lines)
                    buffer_lines = []
                else:
                    buffer_lines.append(line)
                    # org.freedesktop.Notifications.Notify 最后一个参数是 expire_timeout (int32)
                    if line.lstrip().startswith("int32 ") and len(extract_dbus_strings(buffer_lines)) >= 4:
                        flush_block(buffer_lines)
                        buffer_lines = []
        flush_block(buffer_lines)
    finally:
        stop_event.set()
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()


if __name__ == "__main__":
    main()
