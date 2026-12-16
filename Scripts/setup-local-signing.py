#!/usr/bin/python3
"""Create one non-exportable, local code signing identity for CatToolbox releases."""
import fcntl
import hashlib
import os
from pathlib import Path
import re
import secrets
import shlex
import ssl
import subprocess
import tempfile


def run(*args, data=None):
    return subprocess.run(args, input=data, check=True, capture_output=True, timeout=45).stdout


def setup():
    os.umask(0o077)
    security = "/usr/bin/security"
    directory = Path.home() / "Library/Application Support/CatToolbox/Signing"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if directory.is_symlink() or directory.stat().st_uid != os.getuid():
        raise SystemExit("无法确认本机签名目录的所有者，已停止。")
    lock = (directory / "setup.lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX)
    pin = directory / "release.sha1"
    keychains = shlex.split(run(security, "default-keychain", "-d", "user").decode())
    if len(keychains) != 1 or Path(keychains[0]) != Path.home() / "Library/Keychains/login.keychain-db":
        raise SystemExit("默认钥匙串不是当前用户的登录钥匙串，已停止。")
    keychain = keychains[0]

    def identities():
        listing = run(security, "find-identity", "-p", "codesigning", keychain).decode()
        return re.findall(r'\b([A-F0-9]{40})\s+"CatToolbox Local Release [a-f0-9]{12}"', listing)

    found = identities()
    if pin.is_symlink():
        raise SystemExit("签名指纹不能是符号链接。")
    if pin.exists():
        if pin.read_text().strip() not in found:
            raise SystemExit("已记录的签名身份不可用，未替换原身份。")
        print("已确认原有本机发布签名。")
        return
    if found:
        raise SystemExit("已有本机发布身份，缺少指纹文件。请先核对原签名，未生成新身份。")

    with tempfile.TemporaryDirectory() as tmp:
        config = Path(tmp) / "sign.cnf"
        pem = Path(tmp) / "public.pem"
        config.write_text(f"""[req]
prompt = no
distinguished_name = dn
x509_extensions = ext
[dn]
CN = CatToolbox Local Release {secrets.token_hex(6)}
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
""")
        # Only the public certificate is written to disk. No private key in
        # argv, environment, logs, build directories or release archives.
        key = run("/usr/bin/openssl", "req", "-new", "-x509", "-sha256",
                  "-newkey", "rsa:3072", "-days", "3650", "-config", config,
                  "-nodes", "-keyout", "/dev/stdout", "-out", pem)
        certificate = pem.read_bytes()
        # codesign accepts a SHA-1 certificate selector. The signature uses SHA-256.
        fingerprint = hashlib.sha1(ssl.PEM_cert_to_DER_cert(certificate.decode())).hexdigest().upper()
        run(security, "import", "/dev/stdin", "-f", "pemseq", "-k", keychain,
            "-x", "-T", "/usr/bin/codesign", data=key + certificate)
        del key
        if fingerprint not in identities():
            raise SystemExit("签名身份校验失败，未切换构建配置。")
        with pin.open("x") as output:
            output.write(fingerprint + "\n")
    print("已建立本机发布签名。仅保存公开指纹，未修改系统信任设置。")


if __name__ == "__main__":
    setup()
