#!/usr/bin/env python3
# W0 台账 signed 字段补记（#75，白砚观察 2）
#
# 背景：`signed` 字段是 #74 增量化改造才引入的；W0 八包（#73）在 M1 时是收尾一次性签名，
# 缓存里的 narinfo 本来就有 `loongarch64nix-unstable-cache-1` 签名，只是 state.jsonl 没记。
# 本脚本核对缓存里每条 ok 输出的 narinfo 签名，把 signed=True/sign_s=0.0/sign_backfill 写回台账；
# 先备份 state.jsonl，再原地更新（保持记录顺序与条数）。
import argparse
import json
import os
import shutil
import sys
import time

SIG_PREFIX = "Sig: loongarch64nix-unstable-cache-1"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--state", default="/srv/unstable-build/state.jsonl")
    ap.add_argument("--cache", default="/srv/loongarch64nix-cache-unstable")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    if not os.path.exists(args.state):
        print(f"state 不存在：{args.state}")
        return 1
    recs = []
    with open(args.state) as f:
        for line in f:
            line = line.strip()
            if line:
                recs.append(json.loads(line))

    changed = 0
    for r in recs:
        if r.get("status") != "ok" or "signed" in r:
            continue
        outs = r.get("out") or []
        if not outs:
            continue
        signed = True
        for p in outs:
            h = os.path.basename(p).split("-")[0]
            nf = os.path.join(args.cache, h + ".narinfo")
            if not os.path.exists(nf):
                signed = False
                break
            with open(nf, errors="ignore") as f:
                if not any(line.startswith(SIG_PREFIX) for line in f):
                    signed = False
                    break
        if signed:
            r["signed"] = True
            r["sign_s"] = 0.0
            r["sign_error"] = ""
            r["sign_backfill"] = "narinfo signature verified (#75)"
            changed += 1
            print(f"[backfill] {r.get('pkg')} -> signed=True")

    print(f"需补记 {changed} 条；总计 {len(recs)} 条")
    if args.dry_run or changed == 0:
        return 0
    bak = args.state + ".bak-" + time.strftime("%Y%m%d-%H%M%S")
    shutil.copy2(args.state, bak)
    with open(args.state, "w") as f:
        for r in recs:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(f"已写回（备份 {bak}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
