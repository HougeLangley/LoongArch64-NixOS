#!/usr/bin/env python3
# 7 天保留清理（#74，按 PMO 2026-12-03 决策）
#
# 规则：state.jsonl 里超过 N 天的 ok 构建，其输出路径从独立缓存中删除；
# 但**只删不被任何保留 narinfo 引用**的路径（依赖闭包完整性优先——被新包引用的旧依赖继续保留）。
# 删除 = 删 narinfo + 它指向的 nar 文件；随后可选 rsync --delete 让 VPS 一致（带安全门槛）。
import argparse
import datetime
import glob
import json
import os
import subprocess
import sys


def utcnow():
    return datetime.datetime.now(datetime.timezone.utc)


def parse_ts(value):
    for fmt in ("%Y-%m-%dT%H:%M:%SZ", "%Y-%m-%d %H:%M:%S"):
        try:
            return datetime.datetime.strptime(value, fmt).replace(tzinfo=datetime.timezone.utc)
        except (TypeError, ValueError):
            continue
    return None


def load_state(path):
    if not os.path.exists(path):
        return []
    out = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                out.append(json.loads(line))
            except json.JSONDecodeError:
                pass
    return out


def read_narinfo(path):
    info = {}
    try:
        with open(path) as f:
            for line in f:
                if ": " in line:
                    k, v = line.split(": ", 1)
                    info[k] = v.strip()
    except OSError:
        return None
    return info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--state", default="/srv/unstable-build/state.jsonl")
    ap.add_argument("--cache", default="/srv/loongarch64nix-cache-unstable")
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--rsync", action="store_true", help="清理后 rsync --delete 到 VPS（保留策略生效）")
    ap.add_argument("--vps", default="root@43.132.149.98")
    ap.add_argument("--vps-cache", default="/srv/http/cache-unstable/")
    ap.add_argument("--min-narinfo", type=int, default=50, help="本地 narinfo 少于该数时拒绝对 VPS --delete")
    args = ap.parse_args()

    if not os.path.isdir(args.cache):
        print(f"缓存目录不存在：{args.cache}")
        return 1

    cutoff = utcnow() - datetime.timedelta(days=args.days)
    recs = load_state(args.state)
    candidates = set()
    for r in recs:
        if r.get("status") != "ok":
            continue
        ts = parse_ts(r.get("ts", ""))
        if ts is None or ts >= cutoff:
            continue
        for p in r.get("out") or []:
            candidates.add(os.path.basename(p))

    narinfos = {}
    for path in glob.glob(os.path.join(args.cache, "*.narinfo")):
        info = read_narinfo(path)
        if info and info.get("StorePath"):
            narinfos[os.path.basename(info["StorePath"])] = (path, info)

    deletable = {c for c in candidates if c in narinfos}
    # 不动点：只要某候选被「不在删除集合里的 narinfo」引用，就保留它（依赖共享）
    changed = True
    while changed:
        changed = False
        referenced = set()
        for name, (_path, info) in narinfos.items():
            if name in deletable:
                continue
            for ref in (info.get("References") or "").split():
                referenced.add(os.path.basename(ref))
        for name in list(deletable):
            if name in referenced:
                deletable.discard(name)
                changed = True

    kept = len(narinfos) - len(deletable)
    print(f"state 记录 {len(recs)} 条；超过 {args.days} 天且仍在缓存里的输出 {len([c for c in candidates if c in narinfos])} 个；"
          f"可删 {len(deletable)} 个（被保留包引用而留下 {len([c for c in candidates if c in narinfos]) - len(deletable)} 个）")
    if args.dry_run:
        for name in sorted(deletable):
            print(f"[dry] 将删除 {name}")
        print(f"DRY_RUN 完成：保留 {kept} 条 narinfo")
        return 0

    removed = 0
    for name in sorted(deletable):
        path, info = narinfos[name]
        try:
            os.unlink(path)
        except OSError as e:
            print(f"删除 narinfo 失败 {path}: {e}")
            continue
        url = info.get("URL", "")
        if url:
            nar = os.path.join(args.cache, url)
            if os.path.abspath(nar).startswith(os.path.abspath(args.cache) + os.sep) and os.path.exists(nar):
                try:
                    os.unlink(nar)
                except OSError as e:
                    print(f"删除 nar 失败 {nar}: {e}")
        removed += 1
    print(f"已删除 {removed} 条旧路径（保留 {kept} 条 narinfo）")

    if args.rsync:
        n = len(glob.glob(os.path.join(args.cache, "*.narinfo")))
        if n < args.min_narinfo:
            print(f"本地仅 {n} 条 narinfo（< {args.min_narinfo}），跳过对 VPS 的 --delete（安全门槛）")
            return 0
        print(f"== rsync --delete → {args.vps}:{args.vps_cache} ==")
        subprocess.run(["rsync", "-aW", "--delete", "--bwlimit=450",
                        args.cache + "/", f"{args.vps}:{args.vps_cache}"], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
