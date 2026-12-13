#!/usr/bin/env python3
# test-segment-stats.py —— segment-stats.py 的夹具测试（只读临时目录，不连真实机器）。
# 覆盖：正常一段、跨段接续、同包 ok 两次（白编分钟）、失败后重试成功、坏行/缺字段跳过、--json、--base、缺文件不崩溃。
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "segment-stats.py")
PASS = 0
FAIL = 0


def ok(name):
    global PASS
    PASS += 1
    print(f"ok {PASS + FAIL} - {name}")


def bad(name, detail=""):
    global FAIL
    FAIL += 1
    print(f"FAIL - {name} {detail}")


def chk(name, cond, detail=""):
    ok(name) if cond else bad(name, detail)


def write_jsonl(path, recs, bad_lines=()):
    with open(path, "w", encoding="utf-8") as f:
        for r in recs:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
        for line in bad_lines:
            f.write(line + "\n")


def run_tool(args):
    p = subprocess.run([sys.executable, TOOL, *args], capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def _main():
    root = tempfile.mkdtemp(prefix="test-segstats-")
    base = os.path.join(root, "base")
    os.makedirs(base)
    rev = "a" * 40
    state = [
        {"ts": "2026-12-12T17:00:10Z", "pkg": "pkg-a", "rev": rev, "status": "ok", "duration_s": 10},
        {"ts": "2026-12-12T17:01:20Z", "pkg": "pkg-b", "rev": rev, "status": "ok", "duration_s": 20},
        {"ts": "2026-12-12T17:02:05Z", "pkg": "pkg-c", "rev": rev, "status": "fail", "duration_s": 5},
        {"ts": "2026-12-12T23:30:10Z", "pkg": "pkg-a", "rev": rev, "status": "ok", "duration_s": 10},
        {"ts": "2026-12-12T23:31:20Z", "pkg": "pkg-b", "rev": rev, "status": "ok", "duration_s": 20},
        {"ts": "2026-12-12T23:32:07Z", "pkg": "pkg-c", "rev": rev, "status": "ok", "duration_s": 7},
        {"ts": "2026-12-12T23:40:30Z", "pkg": "pkg-d", "rev": rev, "status": "ok", "duration_s": 30},
        {"pkg": "no-ts", "rev": rev, "status": "ok"},  # 缺字段 → 跳过并计数
    ]
    segments = [
        {"segment": 1, "rev": rev, "ts_start": "2026-12-12T17:00:00Z", "ts_end": "2026-12-12T21:00:00Z",
         "attempted": 3, "ok": 2, "failed": 1, "remaining": 2},
        {"segment": 2, "rev": rev, "ts_start": "2026-12-12T23:30:00Z", "ts_end": "2026-12-13T03:00:00Z",
         "attempted": 3, "ok": 3, "failed": 0, "remaining": 0},
    ]
    queue = [{"pkg": p, "wave": "W", "order": i + 1}
             for i, p in enumerate(["pkg-a", "pkg-b", "pkg-c", "pkg-d"])]
    write_jsonl(os.path.join(base, "state.jsonl"), state, bad_lines=['{"broken json'])
    write_jsonl(os.path.join(base, "segments.jsonl"), segments)
    write_jsonl(os.path.join(base, "queue.jsonl"), queue, bad_lines=["not-json"])

    rc, out = run_tool(["--base", base])
    chk("T1 退出码 0", rc == 0, out[-300:])
    for sec in ("--- a. 按段 ---", "--- b. 每段耗时 Top N ---", "--- b2. 按包每次尝试", "--- c. 同一 rev", "--- d. 按日历日汇总"):
        chk(f"T1 段落在位：{sec}", sec in out, out[-800:])
    chk("T1 坏行/缺字段计数 = 3", "坏行跳过 3 行" in out, out[-800:])
    chk("T2 跨段接续：pkg-c 两次尝试（fail→ok）", "pkg-c" in out and out.count("pkg-c") >= 2, out[-1500:])
    chk("T3 同包 ok 两次：pkg-a、pkg-b 列出", "pkg-a" in out and "pkg-b" in out, out[-1500:])
    chk("T3b 白编合计 30s = 0.5 分钟", "合计 2 个包" in out and "0.5 分钟" in out, out[-1500:])

    rc2, out2 = run_tool(["--base", base, "--json"])
    chk("T4 --json 退出码 0", rc2 == 0, out2[:200])
    data = json.loads(out2.split("\n", 0)[0]) if False else json.loads(out2)
    chk("T4b JSON queue_total = 4", data.get("queue_total") == 4, str(data.get("queue_total")))
    chk("T4c JSON skipped_lines = 3", data.get("skipped_lines") == 3, str(data.get("skipped_lines")))
    chk("T4d JSON dup 包数 = 2", len(data.get("dup_ok_same_rev", [])) == 2, str(data.get("dup_ok_same_rev")))
    waste = sum(x["waste_s"] for x in data.get("dup_ok_same_rev", []))
    chk("T4e JSON 白编合计 = 30.0s", waste == 30.0, str(waste))
    seg1 = [s for s in data.get("segments", []) if s.get("segment") == 1][0]
    chk("T5 段 1 数字 = 3/2/1/2", (seg1.get("attempted"), seg1.get("ok"), seg1.get("failed"), seg1.get("remaining")) == (3, 2, 1, 2), str(seg1))
    day = data.get("by_day", {}).get("2026-12-12", {})
    chk("T6 按日汇总 2026-12-12 尝试 7/成功 6/失败 1", (day.get("attempted"), day.get("ok"), day.get("failed")) == (7, 6, 1), str(day))

    rc8, out8 = run_tool(["--base", base, "--rev", rev, "--json"])
    d8 = json.loads(out8)
    chk("T8 --rev 过滤：段只剩 2 条、dup 仍 2 个", rc8 == 0 and len(d8.get("segments", [])) == 2 and len(d8.get("dup_ok_same_rev", [])) == 2, str(d8.get("segments")))
    rc9, out9 = run_tool(["--base", base, "--rev", "b" * 40, "--json"])
    d9 = json.loads(out9)
    chk("T8b 不存在的 rev → 段 0、dup 0、不崩溃", rc9 == 0 and d9.get("segments") == [] and d9.get("dup_ok_same_rev") == [], out9[:200])

    rc3, out3 = run_tool(["--base", os.path.join(root, "missing")])
    chk("T7 文件不存在不崩溃、退出码 0", rc3 == 0, out3[-300:])
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(_main())
