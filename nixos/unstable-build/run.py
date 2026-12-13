#!/usr/bin/env python3
# LoongArch64 NixOS unstable 批构管线（设计见 docs/15-unstable.md §15.6）
#
# 职责：读 queue.jsonl → 逐包构建（断点续跑）→ 每包追加 state.jsonl → 刷新 progress.md/status.json
# 用法：
#   ./run.py --rev <nixpkgs-rev> [--dry-run] [--max N] [--allow-unfree] [--retry]
# 断点续跑：同一 (pkg, rev) 已有 status=ok 记录且输出路径仍在 store 时跳过；失败项记录退出码与错误首行。
import argparse
import datetime
import fcntl
import hashlib
import json
import os
import subprocess
import sys
import time

BASE = os.environ.get("UNSTABLE_BASE", "/srv/unstable-build")
QUEUE = os.path.join(BASE, "queue.jsonl")
STATE = os.path.join(BASE, "state.jsonl")
SEGMENTS = os.path.join(BASE, "segments.jsonl")
LOGDIR = os.path.join(BASE, "logs")
PROGRESS = os.path.join(BASE, "progress.md")
STATUS = os.path.join(BASE, "status.json")
LOCK = os.path.join(BASE, "lock")
FLAKE = "github:loongson-community/nixpkgs/{rev}"
SUBS = " ".join([
    "https://cache.nixos.org/",
    "https://cache.nix4loong.cn",
    "https://mirrors.nju.edu.cn/nix4loong/store",
    "https://loongarch64nix.homebrewloongarch64.site/cache",
])
KEYS = " ".join([
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=",
    "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk=",
    "loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=",
])
# 增量化发布：每包构建成功后立刻签名写入独立缓存；UNSTABLE_NO_SIGN=1 可关闭（测试用）
CACHE = os.environ.get("UNSTABLE_CACHE", "/srv/loongarch64nix-cache-unstable")
KEY = os.environ.get("UNSTABLE_KEY", "/etc/nix/loongarch64nix-unstable.secret")
NO_SIGN = os.environ.get("UNSTABLE_NO_SIGN", "0") == "1"
# 输出路径前缀（夹具测试可覆盖；真实运行勿改）
STORE_PREFIX = os.environ.get("UNSTABLE_STORE_PREFIX", "/nix/store")
# 构建产物要撑过周日 05:00 的 loongarch64nix-gc（它先删旧代次再回收所有无根路径）：
# 成功的输出在 gcroots 下建直接根，避免下一段或下一次运行时发现「输出已被回收」而重编。
GC_ROOT_DIR = os.environ.get("UNSTABLE_GC_ROOT_DIR", "/nix/var/nix/gcroots/unstable-build")
GC_ROOT_MAX_AGE_DAYS = int(os.environ.get("UNSTABLE_GC_ROOT_MAX_AGE_DAYS", "30"))

# 发布纪律：这些错误重试也不会好，记为 permanent，默认不再重试
PERMANENT_PATTERNS = [
    "not available on the requested hostPlatform",
    "has been removed",
    "no chromium Rosetta Stone entry",
    "unfree license",
    "Refusing to evaluate package",
]



def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def load_queue():
    items = []
    with open(QUEUE) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            items.append(json.loads(line))
    return items


def load_state():
    recs = []
    if os.path.exists(STATE):
        with open(STATE) as f:
            for line in f:
                line = line.strip()
                if line:
                    try:
                        recs.append(json.loads(line))
                    except json.JSONDecodeError:
                        pass
    return recs


def append_state(rec):
    with open(STATE, "a") as f:
        f.write(json.dumps(rec, ensure_ascii=False) + "\n")


def add_gc_roots(pkg, rev, outs):
    """为成功构建的输出创建 GC 根（gcroots 下的符号链接），避免被管线 GC 回收后重编。"""
    if not outs:
        return
    try:
        os.makedirs(GC_ROOT_DIR, exist_ok=True)
    except OSError:
        return
    for i, pth in enumerate(outs):
        link = os.path.join(GC_ROOT_DIR, f"{pkg}-{rev[:8]}-{i}")
        try:
            if os.path.islink(link) or os.path.exists(link):
                os.unlink(link)
            os.symlink(pth, link)
        except OSError:
            pass


def prune_gc_roots(max_age_days=GC_ROOT_MAX_AGE_DAYS):
    """清理超过保留期的旧根（默认 30 天，与 retention 的保留期一致）。"""
    cutoff = time.time() - max_age_days * 86400
    try:
        names = os.listdir(GC_ROOT_DIR)
    except OSError:
        return
    for n in names:
        pth = os.path.join(GC_ROOT_DIR, n)
        try:
            if os.lstat(pth).st_mtime < cutoff:
                os.unlink(pth)
        except OSError:
            pass


def ok_record_with_dead_outputs(pkg, rev, state, expr_hash=None):
    """同 (pkg, rev) 有 ok 记录但输出路径已不在 store（通常是被 GC 回收）→ 返回那条记录。"""
    for r in state:
        if (r.get("pkg") == pkg and r.get("rev") == rev
                and r.get("status") == "ok" and not store_paths_alive(r.get("out") or [])):
            if r.get("expr_hash") is not None:
                if r.get("expr_hash") == expr_hash:
                    return r
            elif expr_hash is None:
                return r
    return None


def store_paths_alive(paths):
    if not paths:
        return False
    for p in paths:
        if not os.path.exists(p):
            return False
    return True


def done_ok(pkg, rev, state, expr_hash=None):
    # 只看非 dry 的 ok 记录：同 (pkg, rev) 任一 ok 且输出路径仍在 store 即视为完成。
    # 完成判定认表达式——记录带 expr_hash 时必须与当前队列表达式的哈希一致；
    # 老记录（无 expr_hash 字段）只在 expr_hash=None（队列项无自定义 expr，表达式恒为
    # pkgs.<pkg> 天然不变）时匹配；带 expr 的老记录无法证明表达式未变，判为未完成（重建）。
    for r in state:
        if (r.get("pkg") == pkg and r.get("rev") == rev
                and r.get("status") == "ok" and store_paths_alive(r.get("out") or [])):
            if r.get("expr_hash") is not None:
                if r.get("expr_hash") == expr_hash:
                    return True
            elif expr_hash is None:
                return True
    return False


def expr_hash_of(item):
    # 队列项自定义表达式的内容哈希；无 expr 字段的默认项返回 None（表达式恒为 pkgs.<pkg>）
    expr = item.get("expr")
    if not expr:
        return None
    return hashlib.sha256(expr.encode()).hexdigest()[:16]


def queue_remaining(queue, rev, state, max_attempts=2):
    """队列里「还没编完」的包名列表：未完成且未尽力（未达尝试上限、非永久失败）。
    只读，不写任何东西。"""
    rem = []
    for item in queue:
        pkg = item["pkg"]
        if done_ok(pkg, rev, state, expr_hash_of(item)):
            continue
        n = attempts(pkg, rev, state)
        has_perm = any(r.get("pkg") == pkg and r.get("rev") == rev and r.get("permanent")
                       for r in state)
        if has_perm or n >= max_attempts:
            continue
        rem.append(pkg)
    return rem


def last_duration_s(pkg, state):
    """该包最近一次成功构建的耗时（秒）；没有历史则 None（临到期不开大包用）。"""
    durs = [r.get("duration_s") for r in state
            if r.get("pkg") == pkg and r.get("status") == "ok" and r.get("duration_s")]
    return durs[-1] if durs else None


def write_segment(segment, rev, seg_t0, attempted, ok_count, fail_count, remaining, final_alerted=False):
    """段记录：段号、起止时间、本段尝试数、完成数、失败数、剩余数。"""
    rec = {
        "segment": segment, "rev": rev,
        "ts_start": datetime.datetime.fromtimestamp(seg_t0, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "ts_end": now(),
        "attempted": attempted, "ok": ok_count, "failed": fail_count, "remaining": remaining,
    }
    if final_alerted:
        rec["alerted"] = True
    with open(SEGMENTS, "a") as f:
        f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    return rec


def attempts(pkg, rev, state):
    # 只统计真实失败（dry 记录不算尝试次数）
    return sum(1 for r in state
               if r.get("pkg") == pkg and r.get("rev") == rev and r.get("status") == "fail")


def first_error(text):
    # 取「error:」行；若该行只有 "error:"（nix 把详情放下一行），补上第一条非空内容
    lines = text.splitlines()
    for i, line in enumerate(lines):
        s = line.strip()
        if s == "error:":
            for nxt in lines[i + 1:]:
                t = nxt.strip()
                if t:
                    return (s + " " + t)[:300]
        elif s.startswith("error:"):
            return s[:300]
    return ""


def build_cmd(pkg, rev, allow_unfree, dry, custom_expr=None):
    config = "{ allowUnfree = true; }" if allow_unfree else "{}"
    if custom_expr:
        # 队列可给每包自定义表达式（如 mpv 关 youtubeSupport 避开 deno），否则默认 pkgs.<pkg>
        target = custom_expr
    else:
        target = f"pkgs.{pkg}"
    expr = (
        f'let f = builtins.getFlake "{FLAKE.format(rev=rev)}"; '
        f'pkgs = import f.outPath {{ system = "loongarch64-linux"; config = {config}; }}; '
        f"in {target}"
    )
    cmd = [
        "nix", "build", "--impure", "--no-link", "--print-out-paths",
        "--option", "substituters", SUBS,
        "--option", "trusted-public-keys", KEYS,
    ]
    if dry:
        cmd.append("--dry-run")
    cmd += ["--expr", expr]
    return cmd


def refresh_reports(rev, state, queue, segment=None):
    total = len(queue)
    per = {}
    for item in queue:
        pkg = item["pkg"]
        recs = [r for r in state if r.get("pkg") == pkg and r.get("rev") == rev]
        last = recs[-1] if recs else None
        per[pkg] = last.get("status") if last else "pending"
    ok = sum(1 for v in per.values() if v == "ok")
    fail = sum(1 for v in per.values() if v == "fail")
    skip = sum(1 for v in per.values() if v == "skip")
    lines = [
        "# unstable 批构进度（M1）",
        "",
        f"- 更新时间：{now()}",
        f"- nixpkgs rev：`{rev}`",
        f"- 队列：{total} 个包；ok={ok} fail={fail} skip={skip} pending={total-ok-fail-skip}",
        "",
        "| 包 | 状态 | 耗时(s) | 输出 | 备注 |",
        "|---|---|---|---|---|",
    ]
    # 分段模式下在状态页标明「第几段、还剩几个、下一段几点」（体面收尾不是出事）
    if segment is not None:
        rem = queue_remaining(queue, rev, state)
        next_note = os.environ.get("UNSTABLE_NEXT_SEGMENT", "")
        seg_line = f"- 段：第 {segment} 段；剩余 {len(rem)} 个包"
        if next_note:
            seg_line += f"；下一段 {next_note}"
        seg_line += "（分段是正常机制，不是失败）"
        lines.insert(4, seg_line)
    for item in queue:
        pkg = item["pkg"]
        recs = [r for r in state if r.get("pkg") == pkg and r.get("rev") == rev]
        last = recs[-1] if recs else None
        if not last:
            lines.append(f"| {pkg} | pending | - | - | - |")
            continue
        out = ", ".join(last.get("out") or []) or "-"
        note = last.get("error", "") or ""
        lines.append(f"| {pkg} | {last.get('status')} | {last.get('duration_s','-')} | {out} | {note} |")
    with open(PROGRESS, "w") as f:
        f.write("\n".join(lines) + "\n")
    status = {
        "updated_at": now(),
        "rev": rev,
        "queue_total": total,
        "ok": ok,
        "fail": fail,
        "skip": skip,
        "pending": total - ok - fail - skip,
        "packages": per,
    }
    with open(STATUS, "w") as f:
        json.dump(status, f, ensure_ascii=False, indent=2)
        f.write("\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rev", required=True)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--max", type=int, default=0)
    ap.add_argument("--allow-unfree", action="store_true")
    ap.add_argument("--retry", action="store_true", help="失败项允许再试（默认已失败的跳过）")
    ap.add_argument("--max-attempts", type=int, default=2)
    ap.add_argument("--retry-permanent", action="store_true", help="永久失败项也重试")
    ap.add_argument("--only", default="", help="只处理逗号分隔的包名（按队列内名字）")
    ap.add_argument("--force", action="store_true", help="即使已有 ok 记录也重新构建（配合 --only 做定向更新）")
    # 自动接续：时间预算 + 段号 + 完结判定。不带这些参数时行为与旧版完全一致。
    ap.add_argument("--budget-minutes", type=float, default=0,
                    help="时间预算（分钟）；每开始一个新包之前检查已用时间，超预算就不再开始新包，"
                         "当前在编包跑完后体面停止（退出码 0）。0=不限（默认）")
    ap.add_argument("--segment", type=int, default=None, help="段号（写入段记录 segments.jsonl）")
    ap.add_argument("--final-segment", action="store_true",
                    help="当天最后一段：结束时队列仍未完结则写台账并告警（剩余包清单）")
    ap.add_argument("--queue-complete", action="store_true",
                    help="只读判定：队列完结退出码 0，否则 1 并列出剩余包名（不构建、不写台账）")
    args = ap.parse_args()
    if not args.dry_run:
        prune_gc_roots()
    rev = args.rev

    # 缺陷 B 修复：--queue-complete 必须真只读——只读队列与台账，不建目录、
    # 不碰锁文件；任何环境下退出码都只有 0（完结）/1（未完结），绝不混用。
    if args.queue_complete:
        rem = queue_remaining(load_queue(), rev, load_state(), args.max_attempts)
        if rem:
            print(f"队列未完结（rev={rev[:8]}），剩余 {len(rem)}：{', '.join(rem)}")
            return 1
        print(f"队列已完结（rev={rev[:8]}）")
        return 0

    os.makedirs(LOGDIR, exist_ok=True)
    os.makedirs(BASE, exist_ok=True)
    lockf = open(LOCK, "w")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("another run active；退出")
        return 0

    queue = load_queue()
    state = load_state()
    only = {x.strip() for x in args.only.split(",") if x.strip()}
    if only:
        unknown = only - {item["pkg"] for item in queue}
        if unknown:
            print(f"未知包名：{', '.join(sorted(unknown))}")
            return 2
    processed = 0
    # 缺陷 A 修复：段计时用独立变量 seg_t0（只在段开始赋值一次）；
    # 单包计时仍用 t0（每个包开始时重置）——两者不混。
    seg_t0 = time.time()
    ok_seg = 0
    fail_seg = 0
    segment_active = args.segment is not None or args.budget_minutes > 0 or args.final_segment
    seg_no = args.segment or 1
    stopped_by_budget = False
    for item in queue:
        pkg = item["pkg"]
        if only and pkg not in only:
            continue
        if args.max and processed >= args.max:
            break
        if done_ok(pkg, rev, state, expr_hash_of(item)):
            if not args.force:
                print(f"[skip] {pkg} 已完成（rev={rev}）")
                continue
            print(f"[force] {pkg} 已有 ok 记录，按要求重建")
        gone = ok_record_with_dead_outputs(pkg, rev, state, expr_hash_of(item))
        if gone:
            print(f"[重建] {pkg} 状态 ok 但输出已被回收（GC），本段重建并重新加根")
        n = attempts(pkg, rev, state)
        has_perm = any(r.get("pkg") == pkg and r.get("rev") == rev and r.get("permanent")
                       for r in state)
        if n > 0:
            if has_perm and not args.retry_permanent:
                print(f"[skip] {pkg} 永久失败（加 --retry-permanent 可强试）")
                continue
            if not (args.retry or args.retry_permanent):
                print(f"[skip] {pkg} 已有 {n} 次失败记录（加 --retry 可重试）")
                continue
        if n >= args.max_attempts:
            print(f"[skip] {pkg} 达到尝试上限 {args.max_attempts}")
            continue
        # 时间预算检查在「开始一个新包之前」——超预算就不再开新包，体面收尾（exit 0）
        if args.budget_minutes > 0 and processed > 0 \
                and (time.time() - seg_t0) / 60 > args.budget_minutes:
            stopped_by_budget = True
            # 预算小于 1 分钟时多给两位小数，避免「0.0 > 0.03」的读感（白砚复核非阻塞建议）
            used_min = (time.time() - seg_t0) / 60
            used_s = f"{used_min:.3f}" if args.budget_minutes < 1 else f"{used_min:.1f}"
            print(f"[预算] 本段已用 {used_s} 分钟 > 预算 {args.budget_minutes} 分钟，"
                  f"段 {seg_no} 体面收尾（未完成的包交给后续段）")
            break
        # 临到期不开大包——该包上次耗时超过本段剩余预算就不在本段开工（留给下一段；
        # 不写记录、不算尝试）；没有历史耗时则照常开（无法预知）。只在有预算的分段模式下生效。
        if args.budget_minutes > 0 and processed > 0:
            remain_min = args.budget_minutes - (time.time() - seg_t0) / 60
            last_s = last_duration_s(pkg, state)
            if last_s is not None and last_s / 60 > remain_min:
                print(f"[预算] {pkg} 上次耗时 {last_s/60:.1f} 分钟 > 本段剩余 {remain_min:.1f} 分钟，留给下一段")
                continue
        permanent = False
        cmd = build_cmd(pkg, rev, args.allow_unfree, args.dry_run, item.get("expr"))
        logf = os.path.join(LOGDIR, f"{pkg}-{rev[:8]}.log")
        print(f"[build] {pkg} ...")
        t0 = time.time()
        with open(logf, "w") as lf:
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=lf, text=True)
        dur = round(time.time() - t0, 1)
        out = [p for p in proc.stdout.splitlines() if p.startswith(STORE_PREFIX + "/")]
        with open(logf) as lf:
            logtext = lf.read()
        if args.dry_run:
            status = "dry"
            err = ""
        elif proc.returncode == 0:
            status = "ok"
            err = ""
        else:
            status = "fail"
            err = first_error(logtext) or f"exit {proc.returncode}"
            permanent = any(pat in logtext for pat in PERMANENT_PATTERNS)
        # 增量化发布：成功的包立刻签名写入独立文件缓存（签名失败只记录，不否定构建结果）
        signed = False
        sign_s = 0.0
        sign_err = ""
        if status == "ok" and not NO_SIGN:
            os.makedirs(CACHE, exist_ok=True)
            target = f"file://{CACHE}?compression=zstd&compression-level=5&secret-key={KEY}"
            t1 = time.time()
            sp = subprocess.run(["nix", "copy", "--to", target, *out],
                                capture_output=True, text=True)
            sign_s = round(time.time() - t1, 1)
            signed = sp.returncode == 0
            if not signed:
                sign_err = first_error(sp.stderr) or f"sign exit {sp.returncode}"
        rec = {
            "ts": now(), "pkg": pkg, "rev": rev, "status": status,
            "exit": proc.returncode, "duration_s": dur, "out": out,
            "log": logf, "error": err,
            "permanent": bool(permanent),
            "batch": item.get("batch", item.get("wave", "")),
            "signed": signed, "sign_s": sign_s, "sign_error": sign_err,
            "expr_hash": expr_hash_of(item),
        }
        append_state(rec)
        state.append(rec)
        if status == "ok":
            add_gc_roots(pkg, rev, out)
        # 失败告警：调用部署的 notify-failure.sh（经 UNSTABLE_NOTIFY 指定；未配置则跳过）
        if status == "fail":
            notify = os.environ.get("UNSTABLE_NOTIFY", "")
            if notify and os.path.exists(notify):
                try:
                    env = dict(os.environ)
                    env["UNSTABLE_BASE"] = BASE
                    subprocess.run(
                        [notify, "--stage", "build", "--pkg", pkg,
                         "--error", (err or f"exit {proc.returncode}")[:220],
                         "--exit", str(proc.returncode), "--rev", rev, "--log", logf],
                        env=env, capture_output=True, text=True, timeout=30)
                except Exception as e:  # 告警失败不影响构建主流程
                    print(f"[warn] 告警调用失败：{e}")
        print(f"[{status}] {pkg} exit={proc.returncode} {dur}s {err}"
              + (f" signed={signed}({sign_s}s){' ' + sign_err if sign_err else ''}" if status == "ok" else ""))
        processed += 1
        if status == "ok":
            ok_seg += 1
        elif status == "fail":
            fail_seg += 1
        refresh_reports(rev, state, queue, segment=seg_no if segment_active else None)

    refresh_reports(rev, state, queue, segment=seg_no if segment_active else None)
    # 段记录 + 最后一段未完结告警
    if segment_active:
        rem = queue_remaining(queue, rev, state, args.max_attempts)
        alerted = False
        if args.final_segment and rem:
            # 当天最后一段仍未完结：写台账 + 告警（不发残缺批次的发布由服务侧 --queue-complete 闸门保证）
            alerted = True
            notify = os.environ.get("UNSTABLE_NOTIFY", "")
            msg = f"当天最后一段（段 {seg_no}）结束，队列仍未完结，剩余 {len(rem)}：{', '.join(rem)}"
            print(f"[未完结] {msg}")
            if notify and os.path.exists(notify):
                try:
                    env = dict(os.environ)
                    env["UNSTABLE_BASE"] = BASE
                    subprocess.run([notify, "--stage", "incomplete", "--pkg", "",
                                    "--error", msg[:220], "--exit", "0", "--rev", rev, "--log", ""],
                                   env=env, capture_output=True, text=True, timeout=30)
                except Exception as e:
                    print(f"[warn] 告警调用失败：{e}")
        rec_seg = write_segment(seg_no, rev, seg_t0, processed, ok_seg, fail_seg, len(rem), alerted)
        print(f"[段记录] segments.jsonl +1（段 {seg_no}，本段尝试 {processed}、成 {ok_seg}、败 {fail_seg}，剩余 {rec_seg['remaining']}）")
    print(f"完成：处理 {processed} 个；报告 {PROGRESS} / {STATUS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
