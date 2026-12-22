"""用一次性文件检查 Dot 能否读到当前项目。仅需 Python 3.9+。"""

import os
from pathlib import Path
import secrets
from tempfile import NamedTemporaryFile


def identity(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns,
            info.st_ctime_ns, info.st_nlink)


def check():
    project = Path.cwd()
    if project.is_mount() or project == Path.home().resolve():
        print("请先进入一个具体的项目目录。")
        return 2

    expected = secrets.token_hex(12)
    data = (expected + "\n").encode("ascii")
    with NamedTemporaryFile(dir=project, prefix="dot-probe-", suffix=".txt",
                            delete=False) as file:
        path = Path(file.name)
        file.write(data)
        file.flush()
        original = identity(os.fstat(file.fileno()))
        try:
            print("将占位符替换为当前项目目录的绝对路径，再把下一行发给 Dot。")
            print(f"请只读文件「<项目绝对路径>/{path.name}」，仅返回其中的一行原文，无法读取请直说。")
            answer = input("粘贴 Dot 的回答，直接回车取消 > ").strip()
        finally:
            # Read only our original handle, even if the name was replaced.
            file.seek(0)
            unchanged = file.read(len(data) + 1) == data
            file.close()
            if unchanged and identity(path.lstat()) == original:
                path.unlink()
            else:
                raise ValueError("changed")

    if not answer:
        print("已取消。")
        return 2
    if answer == expected:
        print("匹配。Dot 返回了本轮文件的原文。")
        return 0
    print("未匹配。请检查项目路径和读取权限。")
    return 1


def main():
    try:
        return check()
    except (EOFError, KeyboardInterrupt):
        print("\n已取消。")
    except (OSError, RuntimeError, ValueError):
        print("检查中止。请核对目录权限和文件变动，已修改或被替换的文件会保留。")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
