"""Emit a bounded local folder map. No file contents or absolute paths in the map."""

import argparse
from collections import deque
from contextlib import contextmanager
from itertools import islice
import json
import os
from pathlib import Path
import re
import stat
import sys


ENTRY_BUDGET = 10_000
DEMO = (
    "资料库", "制作中", "交付",
    "资料库/灵感", "资料库/参考", "制作中/脚本", "制作中/素材", "交付/预览", "交付/归档",
)
BLOCKED = {
    "appdata", "library", "system volume information", "windows", "programdata",
    "program files", "program files (x86)", "node_modules", "venv", "private keys",
    "user data", "login data", "browser profiles", "gnupg", "oauth", "1password",
    "bitwarden", "certificates", "certs", "keystore", "keychain access",
}
PRIVATE = re.compile(
    r"(?:^|[ ._-])(?:auth|creds?|credentials?|passwords?|passwds?|secrets?|tokens?|keys?|"
    r"keychains?|keyrings?|ssh|gpg|cookies?|wallets?|vaults?|api[-_ ]?keys?)(?:$|[ ._-])"
)
SYSTEM = {"/etc", "/bin", "/sbin", "/dev", "/sys", "/proc", "/usr", "/boot", "/root",
          "/system", "/applications", "/private/etc", "/private/var/db", "/var/db",
          "/private/var/log", "/private/var/run", "/var/log", "/var/run", "/var/lib", "/run"}
TOP = {"/users", "/volumes", "/home", "/mnt", "/media", "/opt", "/private", "/private/tmp",
       "/private/var", "/var", "/tmp", "/srv"}
UNSAFE_ATTRIBUTES = stat.FILE_ATTRIBUTE_REPARSE_POINT | stat.FILE_ATTRIBUTE_HIDDEN | stat.FILE_ATTRIBUTE_SYSTEM


def allowed(name):
    key = name.strip().casefold()
    return (key and not key.startswith(".") and name.isprintable() and
            not any(word in key for word in ("密钥", "凭据", "凭证", "密码", "令牌", "私钥")) and
            not any(c in name for c in "\\:") and key not in BLOCKED and not PRIVATE.search(key))


def ordinary(info):
    return (stat.S_ISDIR(info.st_mode) and
            not (getattr(info, "st_file_attributes", 0) & UNSAFE_ATTRIBUTES) and
            not (getattr(info, "st_flags", 0) & getattr(stat, "UF_HIDDEN", 0)))


def project_root(raw):
    if not raw.strip() or raw.startswith(("//", "\\\\")) or ".." in Path(raw).parts:
        raise ValueError
    path = Path(raw).expanduser()
    origin = path.lstat()
    if not ordinary(origin):
        raise ValueError
    root = path.resolve(strict=True)
    key = "/" + "/".join(root.parts[1:]).casefold()
    if (root.samefile(Path.home()) or os.path.ismount(root) or key in TOP or
            any(key == p or key.startswith(p + "/") for p in SYSTEM) or
            not all(allowed(part) for part in root.parts[1:])):
        raise ValueError
    return root, origin


@contextmanager
def entries(path, expected):
    """Pin the directory on systems supporting descriptor-based enumeration."""
    fd = None
    try:
        if os.scandir in os.supports_fd and hasattr(os, "O_NOFOLLOW"):
            fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        info = os.fstat(fd) if fd is not None else path.lstat()
        if not ordinary(info) or not os.path.samestat(info, expected):
            raise OSError
        with os.scandir(fd if fd is not None else path) as iterator:
            yield iterator
    finally:
        if fd is not None:
            os.close(fd)


def result(folders, truncated=False, skipped=0):
    return {"version": 1, "kind": "spider-folders", "folders": folders,
            "truncated": truncated, "skipped": skipped}


def scan(raw, depth=2, limit=60):
    if type(depth) is not int or type(limit) is not int or not (1 <= depth <= 5 and 1 <= limit <= 500):
        raise ValueError
    root, origin = project_root(os.fspath(raw))
    queue = deque([(root, origin, 0)])
    folders = []
    remaining, skipped, truncated = ENTRY_BUDGET, 0, False
    while queue:
        if len(folders) == limit:
            return result(folders, True, skipped + len(queue))
        path, expected, level = queue.popleft()
        children = []
        try:
            with entries(path, expected) as items:
                if level:
                    folders.append(path.relative_to(root).as_posix())
                for item in islice(items, remaining):
                    remaining -= 1
                    if remaining == 0:
                        truncated = True
                    try:
                        if item.is_symlink():
                            skipped += 1
                            continue
                        if not item.is_dir(follow_symlinks=False):
                            continue
                        info = item.stat(follow_symlinks=False)
                        if not ordinary(info) or info.st_dev != origin.st_dev or not allowed(item.name):
                            skipped += 1
                        elif level == depth:
                            truncated = True
                            skipped += 1
                        else:
                            children.append((path / item.name, info, level + 1))
                    except OSError:
                        skipped += 1
        except OSError:
            if level == 0:
                raise
            skipped += 1
        queue.extend(sorted(children, key=lambda child: child[0].name))
    return result(folders, truncated, skipped)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        # argparse normally echoes rejected arguments, including local paths.
        self.exit(2, "参数无效。请用 --help 查看用法。\n")


def main(argv=None):
    parser = Parser(prog="spider.py", description="仅列出本机项目的相对目录", allow_abbrev=False)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--demo", action="store_true", help="仅输出虚构样本")
    target.add_argument("root", nargs="?", help="已授权的本机项目目录")
    parser.add_argument("--depth", type=int, help="深度 1–5，默认 2")
    parser.add_argument("--limit", type=int, help="目录数 1–500，默认 60")
    args = parser.parse_args(argv)
    try:
        if args.demo:
            if args.depth is not None or args.limit is not None:
                parser.error("demo")
            data = result(list(DEMO))
        else:
            data = scan(args.root, args.depth if args.depth is not None else 2,
                        args.limit if args.limit is not None else 60)
        # Keep redirected JSON portable even in a non-UTF-8 terminal.
        utf8 = (sys.stdout.encoding or "").lower() in {"utf-8", "utf8"}
        print(json.dumps(data, ensure_ascii=not utf8))
        return 0
    except (OSError, ValueError, RuntimeError):
        print("无法生成目录地图，请检查项目范围、读取权限和数量限制。", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
