#!/usr/bin/env python3
"""segment-stats.py —— 夜间管线段统计（只读；不写任何文件）。

输入 state.jsonl / segments.jsonl / queue.jsonl（默认构建机路径，可用参数覆盖），
输出纯文本表格（--json 可选）：
  a. 按段：起止时间、时长、attempted/ok/failed/remaining；
  b. 按包：每次尝试的起止与耗时、状态；每段耗时 Top N；
  c. 同一 rev 下 ok 两次及以上的包：两次时间与耗时、白编分钟合计；
  d. 按日历日汇总：尝试/成功/失败/总耗时。
坏行/缺字段跳过并计数，不崩溃。仅标准库。
"""
import argparse
import collections
import datetime
import json
import sys

def parse_ts(v):
    if not isinstance(v, str) or not v:
        return None
    try:
        return datetime.datetime.fromisoformat(v.replace("Z", "+00:00"))
    except ValueError:
        return None

def load_jsonl(path):
    """逐行读 JSONL；坏行跳过并计数。返回 (records, bad_count)。"""
    out, bad = [], 0
    try:
        f = open(path, encoding="utf-8")
    except OSError as e:
        print(f"（无法读取 {path}: {e}）", file=sys.stderr)
        return [], 0
    with f:
        for i, line in enumerate(f, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            try:
                r = json.loads(line)
                if not isinstance(r, dict):
                    bad += 1
                    continue
                out.append(r)
            except json.JSONDecodeError:
                bad += 1
    return out, bad

def fmt_dur(sec):
    if sec is None:
        return "-"
    return f"{sec:.1f}s" if sec < 120 else f"{sec/60:.1f}m"

def main():
    ap = argparse.ArgumentParser(description="夜间管线段统计（只读）")
    ap.add_argument("--base", default=None, help="运行时目录（给了它会覆盖下面三个默认路径）")
    ap.add_argument("--state", default="/srv/unstable-build/state.jsonl")
    ap.add_argument("--segments", default="/srv/unstable-build/segments.jsonl")
    ap.add_argument("--queue", default="/srv/unstable-build/queue.jsonl")
    ap.add_argument("--json", action="store_true", help="输出 JSON 而非表格")
    ap.add_argument("--top", type=int, default=10, help="每段耗时 Top N（默认 10）")
    ap.add_argument("--rev", default=None, help="只看这个 rev：可给完整 40 位或 ≥6 位前缀（默认全部；核对 GC 根修复时指定当夜 rev）")
    args = ap.parse_args()
    if args.base:
        args.state = args.state if args.state != "/srv/unstable-build/state.jsonl" else f"{args.base}/state.jsonl"
        args.segments = args.segments if args.segments != "/srv/unstable-build/segments.jsonl" else f"{args.base}/segments.jsonl"
        args.queue = args.queue if args.queue != "/srv/unstable-build/queue.jsonl" else f"{args.base}/queue.jsonl"

    state, state_bad = load_jsonl(args.state)
    segments, seg_bad = load_jsonl(args.segments)
    queue, queue_bad = load_jsonl(args.queue)
    if args.rev:
        prefix = args.rev
        if len(prefix) < 6:
            print(f"✗ --rev 前缀太短（{len(prefix)} 位）：请给完整 40 位或至少 6 位前缀", file=sys.stderr)
            return 2
        revs = {str(r.get("rev")) for r in state + segments if isinstance(r.get("rev"), str) and r["rev"].startswith(prefix)}
        if not revs:
            print(f"✗ 没有匹配 rev 前缀 {prefix!r} 的记录（数据里没有这个 rev）："
                  f"不能据此判断有无重复构建，请给完整 40 位或正确前缀", file=sys.stderr)
            return 2
        if len(revs) > 1:
            print(f"✗ rev 前缀 {prefix!r} 有歧义，匹配到 {len(revs)} 个 rev：{', '.join(sorted(revs))}；请给更长前缀", file=sys.stderr)
            return 2
        full_rev = revs.pop()
        state = [r for r in state if r.get("rev") == full_rev]
        segments = [r for r in segments if r.get("rev") == full_rev]
    _valid = [r for r in state if r.get("pkg") and r.get("status") and parse_ts(r.get("ts"))]
    state_bad += len(state) - len(_valid)
    state = _valid
    skipped = state_bad + seg_bad + queue_bad

    q_total = len(queue)
    ok_key = lambda r: (r.get("pkg"), r.get("rev"), r.get("ts"))
    # 按包分组 ok 记录，找同 rev 的重复 ok
    ok_by_pkg_rev = collections.defaultdict(list)
    total_seconds = 0.0
    day_stats = collections.defaultdict(lambda: {"attempted": 0, "ok": 0, "failed": 0, "seconds": 0.0})
    for r in state:
        ts = parse_ts(r.get("ts"))
        st = r.get("status")
        dur = r.get("duration_s")
        dur = dur if isinstance(dur, (int, float)) else None
        day = ts.strftime("%Y-%m-%d") if ts else "unknown"
        if st == "ok":
            ok_by_pkg_rev[(r.get("pkg"), r.get("rev"))].append((ts, dur, r))
            if dur:
                total_seconds += dur
                day_stats[day]["seconds"] += dur
        if st in ("ok", "fail"):
            day_stats[day]["attempted"] += 1
            day_stats[day]["ok" if st == "ok" else "failed"] += 1
        elif st in ("skip", "skipped"):
            day_stats[day]["attempted"] += 1

    # c. 同 rev ok 两次及以上的包
    dup = []
    for (pkg, rev), lst in sorted(ok_by_pkg_rev.items()):
        if len(lst) < 2:
            continue
        lst.sort(key=lambda x: x[0] or datetime.datetime.min.replace(tzinfo=datetime.timezone.utc))
        durs = [d for _, d, _ in lst if d]
        # 白编 = 除第一次外的所有成功耗时合计
        waste = sum(durs[1:]) if len(durs) > 1 else 0.0
        dup.append({
            "pkg": pkg, "rev": (rev or "")[:10],
            "count": len(lst),
            "first_ts": lst[0][0].isoformat() if lst[0][0] else None,
            "first_dur": lst[0][1],
            "last_ts": lst[-1][0].isoformat() if lst[-1][0] else None,
            "last_dur": lst[-1][1],
            "waste_s": waste,
        })
    dup.sort(key=lambda x: -x["waste_s"])

    # 段表
    seg_rows = []
    for srec in segments:
        t0, t1 = parse_ts(srec.get("ts_start")), parse_ts(srec.get("ts_end"))
        dur_s = (t1 - t0).total_seconds() if t0 and t1 else None
        seg_rows.append({
            "segment": srec.get("segment"),
            "rev": (srec.get("rev") or "")[:10],
            "start": srec.get("ts_start"), "end": srec.get("ts_end"),
            "duration_s": dur_s,
            "attempted": srec.get("attempted"), "ok": srec.get("ok"),
            "failed": srec.get("failed"), "remaining": srec.get("remaining"),
        })

    # 每段耗时 Top N：按段的时间窗把 ok 记录分进去
    seg_top = []
    for srec in segments:
        t0, t1 = parse_ts(srec.get("ts_start")), parse_ts(srec.get("ts_end"))
        if not t0 or not t1:
            continue
        items = []
        for r in state:
            if r.get("status") != "ok":
                continue
            ts = parse_ts(r.get("ts"))
            if ts and t0 <= ts <= t1 and isinstance(r.get("duration_s"), (int, float)):
                items.append((r.get("pkg"), r["duration_s"]))
        items.sort(key=lambda x: -x[1])
        seg_top.append({"segment": srec.get("segment"), "top": items[: args.top]})

    if args.json:
        print(json.dumps({
            "queue_total": q_total, "skipped_lines": skipped,
            "rev_filter": args.rev, "rev_resolved": full_rev if args.rev else None,
            "total_ok_seconds": total_seconds,
            "segments": seg_rows, "seg_top": seg_top,
            "dup_ok_same_rev": dup,
            "by_day": {d: day_stats[d] for d in sorted(day_stats)},
        }, ensure_ascii=False, indent=2))
        return 0

    print(f"=== 夜间管线段统计（只读） ===")
    print(f"队列总数 {q_total}；坏行跳过 {skipped} 行（state {state_bad} / segments {seg_bad} / queue {queue_bad}）")
    print()
    print("--- a. 按段 ---")
    print(f"{'段':>3} {'rev':<10} {'起(UTC)':<20} {'止(UTC)':<20} {'时长':>8} {'尝试':>5} {'ok':>5} {'失败':>5} {'剩余':>5}")
    for r in seg_rows:
        d = fmt_dur(r["duration_s"])
        print(f"{str(r['segment']):>3} {r['rev']:<10} {str(r['start']):<20} {str(r['end']):<20} {d:>8} "
              f"{str(r['attempted']):>5} {str(r['ok']):>5} {str(r['failed']):>5} {str(r['remaining']):>5}")
    print()
    print("--- b. 每段耗时 Top N ---")
    for st in seg_top:
        print(f"段 {st['segment']}:")
        for pkg, d in st["top"]:
            print(f"  {pkg:<24} {fmt_dur(d):>9}")
    print()
    print("--- b2. 按包每次尝试（起止/耗时/状态） ---")
    by_pkg = collections.defaultdict(list)
    for r in state:
        by_pkg[r.get("pkg")].append(r)
    for pkg in sorted(by_pkg):
        for r in sorted(by_pkg[pkg], key=lambda x: parse_ts(x.get("ts")) or 0):
            ts = parse_ts(r.get("ts"))
            dur = r.get("duration_s")
            start = "-"
            if ts and isinstance(dur, (int, float)):
                start = (ts - datetime.timedelta(seconds=dur)).strftime("%Y-%m-%dT%H:%M:%SZ")
            print(f"  {pkg:<24} {start:<20} → {str(r.get('ts')):<20} {fmt_dur(dur):>8} {r.get('status')}")
    print()
    print("--- c. 同一 rev 下 ok 两次及以上的包（白编=第 2 次起耗时合计） ---")
    if not dup:
        print("（无——GC 根修复生效后的预期状态）")
    else:
        waste_all = sum(x["waste_s"] for x in dup)
        print(f"{'包':<24} {'次数':>4} {'首次(UTC)':<20} {'首耗时':>9} {'再次(UTC)':<20} {'再耗时':>9} {'白编':>9}")
        for x in dup:
            print(f"{x['pkg']:<24} {x['count']:>4} {str(x['first_ts'])[:19]:<20} {fmt_dur(x['first_dur']):>9} "
                  f"{str(x['last_ts'])[:19]:<20} {fmt_dur(x['last_dur']):>9} {fmt_dur(x['waste_s']):>9}")
        print(f"合计 {len(dup)} 个包，白编 {fmt_dur(waste_all)}（{waste_all/60:.1f} 分钟）")
        per_rev = collections.defaultdict(lambda: [0, 0.0])
        for x in dup:
            per_rev[x["rev"]][0] += 1
            per_rev[x["rev"]][1] += x["waste_s"]
        for rv in sorted(per_rev):
            n, w = per_rev[rv]
            print(f"  按 rev {rv}：{n} 个包，白编 {w/60:.1f} 分钟")
    print()
    print("--- d. 按日历日汇总 ---")
    print(f"{'日期':<12} {'尝试':>5} {'成功':>5} {'失败':>5} {'总耗时':>10}")
    for d in sorted(day_stats):
        st = day_stats[d]
        print(f"{d:<12} {st['attempted']:>5} {st['ok']:>5} {st['failed']:>5} {fmt_dur(st['seconds']):>10}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
