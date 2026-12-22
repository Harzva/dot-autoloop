#!/usr/bin/env python3
"""Read-only projections of a Chat AutoLoop plan. No worker or timer."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parent
LIVE = {"dispatching", "submitted", "running", "uncertain", "blocked_uncertain_dispatch"}
STATES = LIVE | {"pending", "verified", "failed", "blocked", "dependency_blocked", "paused"}
LABELS = {
    "pending": "待处理", "verified": "已核验", "failed": "失败", "blocked": "受阻",
    "dependency_blocked": "依赖受阻", "paused": "已暂停", "dispatching": "派发中",
    "submitted": "已提交", "running": "执行中", "uncertain": "需核对", "blocked_uncertain_dispatch": "需核对"
}
REASONS = {
    "dependencies": "等待依赖", "resource_conflict": "资源占用", "provider_capacity_unknown": "容量未知",
    "provider_capacity": "执行端已满", "task_capacity": "并发已满"
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def name(value):
    return isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}", value)


def label(value):
    return isinstance(value, str) and bool(value.strip()) and len(value) <= 160 and value.isprintable()


def validate(plan):
    require(isinstance(plan, dict) and plan.get("host") == "chat", "仅支持 host=chat 的计划")
    tasks = plan.get("tasks")
    require(isinstance(tasks, list) and 1 <= len(tasks) <= 256, "需要 1–256 个任务")
    limit, caps = plan.get("max_parallel_tasks", 3), plan.get("provider_capacity", {})
    require(type(limit) is int and 1 <= limit <= 8, "并发上限应为 1–8")
    require(isinstance(caps, dict) and all(name(k) and type(v) is int and 0 <= v <= 8
                                           for k, v in caps.items()), "执行端容量无效")
    index = {}
    for t in tasks:
        require(isinstance(t, dict) and name(t.get("id")) and t["id"] not in index, "任务 ID 无效或重复")
        key = t["id"]
        index[key] = t
        require(label(t.get("title", key)) and type(t.get("priority", 0)) is int, "标题或优先级无效")
        require(isinstance(t.get("state"), str) and t["state"] in STATES, "未知任务状态")
        deps, locks = t.get("deps", []), t.get("resources")
        require(isinstance(deps, list) and all(map(name, deps)) and len(set(deps)) == len(deps), "依赖格式无效")
        require(isinstance(locks, dict) and locks and all(name(k) and v in ("read", "write")
                                                        for k, v in locks.items()), "需要有效的资源声明")
        require(t.get("provider") is None or name(t["provider"]), "执行端名称无效")
        if t["state"] == "verified":
            require(label(t.get("evidence")), "已核验任务缺少证据摘要")
        if t["state"] in LIVE:
            require(label(t.get("request_id")), "在途任务缺少原始请求标识")
    seen = set()
    while len(seen) < len(tasks):
        ready = {k for k, t in index.items() if k not in seen and set(t.get("deps", [])) <= seen}
        require(ready, "依赖缺失或成环")
        seen.update(ready)
    for t in tasks:
        if t["state"] in LIVE | {"verified"}:
            require(all(index[d]["state"] == "verified" for d in t.get("deps", [])), "在途或已核验任务依赖未通过")
    return index


def conflicts(left, right):
    a, b = left["resources"], right["resources"]
    return any(a[key] == "write" or b[key] == "write" for key in a.keys() & b.keys())


def propose(plan):
    """Compute candidates only. The execution host owns reservations and receipts."""
    index = validate(plan)
    limit = plan.get("max_parallel_tasks", 3)
    caps = plan.get("provider_capacity", {})
    busy = [t for t in index.values() if t["state"] in LIVE]
    require(not any(conflicts(t, u) for i, t in enumerate(busy) for u in busy[:i]), "在途资源冲突，先对账")
    reserved = [t["id"] for t in busy]
    load = Counter(t["provider"] for t in busy if t.get("provider"))
    ready, waiting = [], []
    pending = [t for t in index.values() if t["state"] == "pending"]
    for t in sorted(pending, key=lambda item: -item.get("priority", 0)):
        deps = [k for k in t.get("deps", []) if index[k]["state"] != "verified"]
        owners = [u["id"] for u in busy if conflicts(t, u)]
        provider = t.get("provider")
        if deps:
            reason, owners = "dependencies", deps
        elif owners:
            reason = "resource_conflict"
        elif provider and provider not in caps:
            reason = "provider_capacity_unknown"
        elif provider and load[provider] >= caps[provider]:
            reason = "provider_capacity"
        elif len(busy) >= limit:
            reason = "task_capacity"
        else:
            ready.append(t["id"])
            busy.append(t)
            if provider:
                load[provider] += 1
            continue
        waiting.append({"id": t["id"], "reason": reason, "owners": owners})
    return {"host": "chat", "mode": "plan_only", "dispatched": False, "max_parallel_tasks": limit,
            "ready_batch": ready, "reserved": reserved, "waiting": waiting, "provider_load": dict(load)}


def compare_installed(plan, proposal):
    """Compare only scheduling fields. Never forward evidence, request IDs or command strings."""
    fields = ("id", "state", "deps", "resources", "provider", "priority")
    clean = {k: plan[k] for k in ("host", "max_parallel_tasks", "provider_capacity") if k in plan}
    clean["tasks"] = [{k: t[k] for k in fields if k in t} for t in plan["tasks"]]
    with TemporaryDirectory() as folder:
        path = Path(folder) / "plan.json"
        path.write_text(json.dumps(clean), encoding="utf8")
        result = subprocess.run(["autoloop", "chatgpt", "plan-ready", "--plan-file", str(path)],
                                capture_output=True, check=False, timeout=15)
    require(result.returncode == 0, "原版 AutoLoop 预检失败")
    other = json.loads(result.stdout)
    require(isinstance(other, dict) and other.get("dispatched") is False and
            all(json.dumps(other.get(k), sort_keys=True) == json.dumps(v, sort_keys=True)
                for k, v in proposal.items()), "原版 AutoLoop 结果不一致，请先核对")


def snapshot(plan, canonical=False):
    result = propose(plan)
    if canonical:
        compare_installed(plan, result)
    result["tasks"] = [{k: t[k] for k in ("id", "title", "state") if k in t} for t in plan["tasks"]]
    return result


def markdown(view):
    rows = view["tasks"]
    verified = sum(t["state"] == "verified" for t in rows)
    waiting = {t["id"]: REASONS[t["reason"]] for t in view["waiting"]}
    print(f"**按快照已核验 {verified}/{len(rows)}** · 仅预检，未派发\n")
    print("| 任务 | 状态 |\n| --- | --- |")
    for t in rows:
        key = t["id"]
        title = t.get("title", key).replace("|", "｜").replace("<", "＜").replace("[", "［")
        status = "可继续" if key in view["ready_batch"] else waiting.get(key, LABELS[t["state"]])
        print(f"| {title} | {status} |")
    if view["reserved"]:
        print("\n原请求仍占用资源，请按原标识核对。")
    if view["ready_batch"]:
        print("\n候选任务 " + "、".join(view["ready_batch"]))
    elif verified < len(rows):
        print("\n没有可直接执行的任务，先核对依赖、在途请求或阻塞原因。")


def demo():
    """A closed, read-only example with fixed checks, no general command runner."""
    plan = json.loads((ROOT / "examples/plan.json").read_text(encoding="utf8"))
    paths = {"inspect": ROOT / "README.md", "skill": ROOT / ".agents/skills/dot-autoloop/SKILL.md"}
    tokens = {"inspect": [b"Dot AutoLoop", b"probe.py"], "skill": ["检查点".encode(), "定时".encode()]}
    require([t["id"] for t in plan["tasks"]] == ["inspect", "skill", "verify"], "示例计划不匹配")
    seals = {}
    for i, t in enumerate(plan["tasks"], 1):
        key = t["id"]
        require(propose(plan)["ready_batch"] == [key], "示例计划尚未就绪")
        print(f"→ {key} · {t['title']}", flush=True)
        if key in paths:
            data = paths[key].read_bytes()
            require(all(word in data for word in tokens[key]), "入口或工作区指令缺失")
            seals[key] = hashlib.sha256(data).hexdigest()
            t["evidence"] = seals[key]
        else:
            require(all(hashlib.sha256(p.read_bytes()).hexdigest() == seals[k] for k, p in paths.items()),
                    "复核时文件已变化")
            t["evidence"] = "两个文件的摘要复核一致"
        t["state"] = "verified"
        print(f"✓ {i}/3 · {t['evidence']}", flush=True)
    require(not propose(plan)["ready_batch"], "仍有未完成示例")
    print("本机只读示例通过。未连接 Dot 或远端工作区。")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("demo", help="运行仓库内三个固定只读检查")
    check = sub.add_parser("next", help="只读建议，不启动任务")
    check.add_argument("plan", type=Path)
    check.add_argument("--canonical", action="store_true", help="与已安装的 AutoLoop CLI 交叉检查")
    check.add_argument("--json", action="store_true", help="输出可导入离线页面的快照")
    args = parser.parse_args()
    if args.cmd == "demo":
        demo()
        return
    with args.plan.open("rb") as stream:
        raw = stream.read(1024 * 1024 + 1)
    require(len(raw) <= 1024 * 1024, "计划文件过大")
    view = snapshot(json.loads(raw), args.canonical)
    if args.json:
        print(json.dumps(view, ensure_ascii=False, indent=2))
    else:
        markdown(view)


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.TimeoutExpired, UnicodeError, json.JSONDecodeError, RecursionError) as error:
        sys.exit(f"读取文件或调用预检失败，请检查路径、编码和依赖 ({type(error).__name__})")
    except ValueError as error:
        sys.exit(str(error))
