"""Pair a local Android installation over authorized USB, never over the LAN."""
import argparse
import base64
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import time


def identity(directory):
    token, cert, private = (directory / ("android-viewer." + ext) for ext in ("key", "crt", "pem"))
    if not any(path.exists() for path in (token, cert, private)):
        with tempfile.TemporaryDirectory(dir=directory) as staging:
            stage = Path(staging)
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:3072", "-sha256", "-days", "1095", "-nodes",
                            "-subj", "/CN=CineInsight paired desktop", "-keyout", str(stage / private.name), "-out", str(stage / cert.name)], check=True, stderr=subprocess.DEVNULL)
            (stage / token.name).write_text(secrets.token_hex(32))
            for path in (private, cert, token):
                os.link(stage / path.name, path)
    if any(path.is_symlink() or not path.is_file() for path in (token, cert, private)) or any(path.stat().st_mode & 0o077 for path in (private, token)):
        raise SystemExit("配对资料缺失或权限不安全；未覆盖已有身份。")
    pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).digest()
    return dict(key=token.read_text().strip(), cert_sha256=base64.b64encode(pin).decode())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, help="Mac 的局域网 IPv4 地址")
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--data-dir", type=Path, default=Path.home() / ".CineInsight")
    args = parser.parse_args()
    host = ipaddress.IPv4Address(args.host)
    if not any(host in ipaddress.IPv4Network(net) for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16")):
        parser.error("需要内网地址")
    with socket.socket() as probe:
        probe.bind((str(host), 0))
    os.umask(0o077)
    pair = dict(host=str(host), **identity(args.data_dir))
    if args.prepare_only:
        print("局域网服务身份已准备好。")
        return
    sdk = Path(os.getenv("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
    adb = shutil.which("adb") or str(sdk / "platform-tools/adb")
    def device(*args, **options):
        return subprocess.run([adb, "-d", *args], check=True, **options)
    device("get-state")
    device("install", "--no-incremental", "-r", str(Path(__file__).parent / "out/CineInsight.apk"))
    device("shell", "am", "force-stop", "com.cineinsight.viewer")
    device("shell", "content", "write", "--uri", "content://com.cineinsight.viewer.pairing/desktop", input=json.dumps(pair).encode())
    time.sleep(0.4)
    device("shell", "am", "start", "-W", "-n", "com.cineinsight.viewer/.ViewerActivity")


if __name__ == "__main__":
    main()
