"""Read local project receipts and emit only the public comparison fields."""
import argparse
import hashlib
import json
import re
import statistics
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(root, rel):
    root = root.resolve(strict=True)
    target = (root / rel).resolve(strict=True)
    if not target.is_relative_to(root) or not target.is_file():
        raise ValueError("Invalid file reference")
    return target.read_bytes()


def check_aaai(root):
    source = read(root, "dot_aaai_checkpoint.md")
    stamps = re.findall(r"^## (2026-12-\d\d[ T]\d\d:\d\d)", source.decode(), re.M)
    times = [datetime.fromisoformat(t) for t in stamps]
    gaps = [int((b-a).total_seconds() / 60) for a,b in zip(times,times[1:])]
    if not gaps or min(gaps) <= 0:
        raise ValueError("Check timestamp order and time zone")
    manifest = read(root, "dot_fulltext_manifest.json")
    docs = json.loads(manifest)
    files = []
    for key, info in docs.items():
        if not re.fullmatch(r"[a-zA-Z0-9_.-]+", key) or info["stage"] != "fulltext_verified_unpublished":
            raise ValueError("Check record status")
        row = {}
        for kind, ext in [("markdown","md"), ("html","html")]:
            if info[kind] != f"drafts/{key}/article_cn_fulltext.{ext}":
                raise ValueError("Mismatched pair")
            data = read(root, info[kind])
            if not data.strip():
                raise ValueError("Empty draft")
            row[ext] = digest(data)
        files.append(row)
    return {
        "checkpoints": [t.isoformat(timespec="minutes")+"+08:00" for t in times],
        "minutes": sum(gaps), "medianGap": statistics.median(gaps), "maxGap": max(gaps),
        "pairs":len(files), "uniqueMarkdown":len({r["md"] for r in files}),
        "uniqueHtml":len({r["html"] for r in files}),
        "distinctDeclaredPdfHashes": len({r["pdf_sha256"] for r in docs.values()}),
        "checkpointSha256":digest(source), "manifestSha256":digest(manifest), "files":files
    }


def check_spider(root):
    lines = read(root,"CHECKPOINT.md").decode().splitlines()
    series = []
    for line in lines:
        ts = re.search(r"2026-12-1[78]T\d\d:\d\d:\d\d\+08:00",line)
        metrics = re.search(r"nodes=(\d+); checked=(\d+)|(\d+) cards, (\d+) checked",line)
        if ts and metrics and "2026-12-17T05:17:30" <= ts[0] <= "2026-12-18T17:45:12+08:00":
            cards, checked = [int(v) for v in metrics.groups() if v]
            series.append([ts[0], cards, checked])
    return series


def check_drills(root):
    raw = read(root,"evaluation-log/index.json")
    log = json.loads(raw)
    checks = []
    for i, r in enumerate(log["records"],1):
        if not r["drill"].startswith(f"{i:02d}-") or r["acceptance"] not in ("通过","阻塞"):
            raise ValueError("Check drill record")
        data = read(root,r["evidence"])
        if digest(data) != r["evidence_sha256"]:
            raise ValueError("Evidence has changed")
        checks.append([i,r["acceptance"],digest(data)])
    return {"at":log["checked_at"],"checks":checks, "sha256":digest(raw)}


def check_audio(root):
    daily = {}
    seen = set()
    for day in [12,13,14,15]:
        date = f"2026-12-{day}"
        raw = read(root,date+"-codebuddy.jsonl")
        n = 0
        for line in raw.splitlines():
            if not line.strip():
                continue
            r = json.loads(line)
            if (r.get("status")=="returned_synthetic_draft" and r.get("provider_model_verified") is True
                    and r.get("exit")==0 and r.get("answer_models")==["hy4-flash-free"]
                    and r.get("usage_models")==["hy4flash-free"] and r.get("cost_reported_usd")==0):
                if r["task"] in seen:
                    raise ValueError("Repeated audio job")
                seen.add(r["task"])
                n += 1
        daily[date] = {"count": n, "sha256": digest(raw)}
    raw = read(root,"catalog-candidate-20261217-043325/receipt.json")
    receipt = json.loads(raw)
    matched = sum(r["status"]=="verified_bytes_pending_provenance" and
                  r["declared_sha256"]==r["actual_sha256"] and bool(r["actual_sha256"])
                  for r in receipt["records"])
    return {"drafts":daily, "verified":matched, "promoted":receipt["promoted"],"receiptSha256":digest(raw)}


def compare_tokens(whole, short):
    import tiktoken
    enc = tiktoken.get_encoding("o200k_base")
    def count(data):
        return len(enc.encode_ordinary(data.decode("utf8").strip()))
    a,b = count(whole),count(short)
    return {"before":a,"after":b,"delta":a-b,"percent":round(100*(a-b)/a,1),
            "sourceSha256":digest(whole),"summarySha256":digest(short)}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ["aaai","spider","drills","audio"]:
        p.add_argument("--"+name, type=Path)
    p.add_argument("--tokens",action="store_true")
    args = p.parse_args()
    result = {}
    for name, reader in [("aaai",check_aaai),("spider",check_spider),("drills",check_drills),("audio",check_audio)]:
        if getattr(args,name):
            result[name] = reader(getattr(args,name))
    if args.tokens:
        result["chat"] = compare_tokens(read(HERE,"chat.txt"),read(HERE,"short.txt"))
        if args.aaai:
            result["handoff"] = compare_tokens(read(args.aaai,"dot_aaai_checkpoint.md"),read(HERE,"brief.txt"))
    if not result:
        p.error("Choose a project or --tokens")
    print(json.dumps(result,ensure_ascii=False,indent=2))
