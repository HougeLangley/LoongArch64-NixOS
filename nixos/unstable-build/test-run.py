#!/usr/bin/env python3
# run.py 的回归测试：只走公开行为（--dry-run + 临时状态目录 + 夹具队列 + nix 替身）。
# 不访问网络、不需要真实 nix、不碰 /srv/unstable-build 与两台龙芯机。
# 覆盖：顺序、预算、完成判定哈希、目录隔离、失败路径。
# 用法：python3 nixos/unstable-build/test-run.py
import json
import os
import subprocess
import sys
import shutil
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RUNPY = os.path.join(HERE, "run.py")
REV = "b" * 40
PASS = 0
FAIL = 0
ROOTS = []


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


def write_queue(base, entries):
    with open(os.path.join(base, "queue.jsonl"), "w", encoding="utf-8") as f:
        for e in entries:
            f.write(json.dumps(e, ensure_ascii=False) + "\n")


def read_state(base):
    path = os.path.join(base, "state.jsonl")
    if not os.path.exists(path):
        return []
    out = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line:
                out.append(json.loads(line))
    return out


def run_runner(base, entries=None, extra_args=(), fail_pkg="", shim_sleep="0.1"):
    """以 UNSTABLE_BASE=base 跑一次 run.py --dry-run。返回 (rc, stdout)。
    nix 替身行为：sleep shim_sleep 秒、向 stdout 打印假输出路径、FAKE_RC 非 0 时以该码退出、
    expr 里含 fail_pkg 时同样退出非零。"""
    env = dict(os.environ)
    env["UNSTABLE_BASE"] = base
    env["UNSTABLE_STORE_PREFIX"] = os.path.join(base, "fakestore")
    env["FAKE_RC"] = "0"
    env["FAIL_PKG"] = fail_pkg
    env["SHIM_SLEEP"] = shim_sleep
    env["PATH"] = os.path.join(base, "bin") + ":" + env.get("PATH", "")
    cmd = [sys.executable, RUNPY, "--rev", REV, "--dry-run", *extra_args]
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    return proc.returncode, proc.stdout + proc.stderr


def setup_case():
    """每个用例一个独立临时目录：BASE、假 store、nix 替身。返回 base 路径。"""
    root = tempfile.mkdtemp(prefix="test-run-")
    ROOTS.append(root)
    base = os.path.join(root, "base")
    os.makedirs(os.path.join(base, "logs"), exist_ok=True)
    store = os.path.join(base, "fakestore")
    os.makedirs(store, exist_ok=True)
    bindir = os.path.join(base, "bin")
    os.makedirs(bindir, exist_ok=True)
    shim = os.path.join(bindir, "nix")
    with open(shim, "w", encoding="utf-8") as f:
        f.write(
            "#!/usr/bin/env bash\n"
            'if [ -n "$SHIM_SLEEP" ]; then sleep "$SHIM_SLEEP"; fi\n'
            'if [ "$FAKE_RC" != "0" ]; then echo "fake nix failure" >&2; exit "$FAKE_RC"; fi\n'
            'if [ -n "$FAIL_PKG" ] && printf "%s" "$*" | grep -q "$FAIL_PKG"; then '
            'echo "fake nix failure (pkg)" >&2; exit 1; fi\n'
            'if [ -n "$FAKE_OUT" ]; then echo "$FAKE_OUT"; fi\n'
            'exit 0\n'
        )
    os.chmod(shim, 0o755)
    return base


def order_monotonic(path):
    """检查队列文件的 order 字段是否随行序单调不减。返回 (ok, 明细)。"""
    orders = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                orders.append(json.loads(line).get("order"))
    except FileNotFoundError:
        return False, f"文件不存在：{path}"
    if any(o is None for o in orders):
        return False, f"存在缺 order 字段的行：{path}"
    pairs = list(zip(orders, orders[1:]))
    bad = [p for p in pairs if p[0] > p[1]]
    return (not bad), f"order 序列={orders}，违例对={bad}"


def main():
    try:
        return _main()
    finally:
        for r in ROOTS:
            shutil.rmtree(r, ignore_errors=True)


def run_runner_real(base, extra_args=(), env_extra=None):
    """跑一次非 dry-run 的 run.py（夹具 nix 替身 + 关签名 + 临时 gcroots）。"""
    env = dict(os.environ)
    env["UNSTABLE_BASE"] = base
    env["UNSTABLE_STORE_PREFIX"] = os.path.join(base, "fakestore")
    env["UNSTABLE_NO_SIGN"] = "1"
    env["UNSTABLE_GC_ROOT_DIR"] = os.path.join(base, "gcroots")
    env["PATH"] = os.path.join(base, "bin") + ":" + env.get("PATH", "")
    env["FAKE_RC"] = "0"
    env["SHIM_SLEEP"] = "0.01"
    if env_extra:
        env.update(env_extra)
    cmd = [sys.executable, RUNPY, "--rev", REV, *extra_args]
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    return proc.returncode, proc.stdout + proc.stderr


def append_state(base, rec):
    with open(os.path.join(base, "state.jsonl"), "a", encoding="utf-8") as f:
        f.write(json.dumps(rec, ensure_ascii=False) + "\n")


def _main():
    # T1 顺序：夹具按 c,a,b 的文件顺序写入（order 字段乱序）——run.py 按**文件顺序**处理
    # （order 字段是元数据、不参与排序，已核实；如需按 order 排序属新需求另提）。
    # 断言：台账记录顺序与文件顺序完全一致。
    base = setup_case()
    write_queue(base, [
        {"pkg": "c-pkg", "wave": "T", "order": 3},
        {"pkg": "a-pkg", "wave": "T", "order": 1},
        {"pkg": "b-pkg", "wave": "T", "order": 2},
    ])
    rc, out = run_runner(base)
    st = read_state(base)
    seq = [r.get("pkg") for r in st if r.get("status") == "dry"]
    chk("T1 求值退出码 0", rc == 0, out[-200:] if rc else "")
    chk("T1 三条全部 dry 记录", len([r for r in st if r.get("status") == "dry"]) == 3, str(st))
    chk("T1 按文件顺序处理（c→a→b 与队列文件序一致）", seq == ["c-pkg", "a-pkg", "b-pkg"], str(seq))

    # T2 预算：预算 0.001 分钟（约 0.06 秒），nix 替身 sleep 0.1 —— 第一个包编完后
    # 已用时间必然超预算，第二个包不再开始（体面收尾、退出码 0）
    base = setup_case()
    write_queue(base, [
        {"pkg": "first-pkg", "wave": "T", "order": 1},
        {"pkg": "second-pkg", "wave": "T", "order": 2},
    ])
    rc, out = run_runner(base, extra_args=["--budget-minutes", "0.001"], shim_sleep="0.1")
    st = read_state(base)
    pkgs = [r.get("pkg") for r in st]
    chk("T2 求值退出码 0（体面收尾）", rc == 0, out[-200:] if rc else "")
    chk("T2 预算耗尽后不开新包（只有 1 条记录）", pkgs == ["first-pkg"], str(pkgs))
    chk("T2 输出含预算收尾信息", "预算" in out or "budget" in out, out[-200:])

    # T3 完成判定：预置一条非 dry 的 ok 记录（输出路径在假 store 里存在）→ 跳过；
    #    表达式变化（expr_hash 不同）→ 需要重编
    base = setup_case()
    store_out = os.path.join(base, "fakestore", "done-pkg-out")
    with open(store_out, "w", encoding="utf-8") as f:
        f.write("fake output\n")
    write_queue(base, [
        {"pkg": "done-pkg", "wave": "T", "order": 1},
        {"pkg": "expr-changed", "wave": "T", "order": 2, "expr": "(pkgs.hello.override { } )"},
    ])
    seeded = [{
        "ts": "2026-12-12T00:00:00Z", "pkg": "done-pkg", "rev": REV,
        "status": "ok", "exit": 0, "duration_s": 1.0,
        "out": [store_out], "log": "", "error": "", "permanent": False,
        "batch": "T", "signed": True, "sign_s": 0.0, "sign_error": "",
        "expr_hash": None,
    }]
    with open(os.path.join(base, "state.jsonl"), "w", encoding="utf-8") as f:
        for r in seeded:
            f.write(json.dumps(r) + "\n")
    rc, out = run_runner(base)
    st = read_state(base)
    done_records = [r for r in st if r.get("pkg") == "done-pkg"]
    changed_records = [r for r in st if r.get("pkg") == "expr-changed"]
    chk("T3 求值退出码 0", rc == 0, out[-200:] if rc else "")
    chk("T3 已完成包（表达式不变）被跳过（无新记录）", len(done_records) == 1, str(done_records))
    chk("T3 表达式变化的包被重编（出现 dry 记录）", len(changed_records) == 1 and changed_records[0].get("status") == "dry", str(changed_records))

    # T4 目录隔离：UNSTABLE_BASE=A 求值+干跑，对照目录 B（队列副本+空台账）前后逐项比对零变化
    base_a = setup_case()
    write_queue(base_a, [{"pkg": "iso-pkg", "wave": "T", "order": 1}])
    dir_b = os.path.join(os.path.dirname(base_a), "control")
    os.makedirs(os.path.join(dir_b, "logs"), exist_ok=True)
    write_queue(dir_b, [{"pkg": "control-pkg", "wave": "T", "order": 1}])
    with open(os.path.join(dir_b, "state.jsonl"), "w", encoding="utf-8") as f:
        f.write("")
    b_queue_before = open(os.path.join(dir_b, "queue.jsonl"), encoding="utf-8").read()
    b_listing_before = sorted(os.listdir(dir_b))
    b_state_before = read_state(dir_b)
    rc, out = run_runner(base_a)
    st_a = read_state(base_a)
    a_listing = sorted(os.listdir(base_a))
    st_b = read_state(dir_b)
    b_queue_after = open(os.path.join(dir_b, "queue.jsonl"), encoding="utf-8").read()
    b_listing_after = sorted(os.listdir(dir_b))
    chk("T4 求值退出码 0", rc == 0, out[-200:] if rc else "")
    chk("T4 A 目录含 lock/logs/queue.jsonl/state.jsonl", all(n in a_listing for n in ("lock", "logs", "queue.jsonl", "state.jsonl")), str(a_listing))
    chk("T4 A 的台账恰有 iso-pkg 一条 dry 记录", len(st_a) == 1 and st_a[0].get("pkg") == "iso-pkg" and st_a[0].get("status") == "dry", str(st_a))
    chk("T4 对照目录清单零变化", b_listing_after == b_listing_before, f"{b_listing_before} → {b_listing_after}")
    chk("T4 对照目录队列内容零变化", b_queue_after == b_queue_before, "")
    chk("T4 对照目录台账仍为空", st_b == b_state_before == [], str(st_b))

    # T5 失败路径：指定包求值失败 → 记录 exit=1（dry 模式下 status 记为 dry、error 不填充——
    # status=failed 只在真实构建出现，dry 模式的可表达断言=退出码与后续包不受影响）
    base = setup_case()
    write_queue(base, [
        {"pkg": "bad-pkg", "wave": "T", "order": 1},
        {"pkg": "good-pkg", "wave": "T", "order": 2},
    ])
    rc, out = run_runner(base, fail_pkg="bad-pkg")
    st = read_state(base)
    bad_records = [r for r in st if r.get("pkg") == "bad-pkg"]
    good_records = [r for r in st if r.get("pkg") == "good-pkg"]
    chk("T5 失败包记录 exit=1（dry 模式可表达的失败断言）", len(bad_records) == 1 and bad_records[0].get("exit") == 1, str(bad_records))
    chk("T5 后续包照常处理（dry 成功）", len(good_records) == 1 and good_records[0].get("exit") == 0, str(good_records))

    # T6 守门：真实的常规队列与重包队列的 order 必须随行序单调不减
    # （运行器按文件行序处理、order 只是元数据——行序被打乱会静默改变构建顺序）
    real_queue = os.path.join(HERE, "queue.jsonl")
    real_heavy = os.path.join(HERE, "queue-heavy.jsonl")
    ok_real, detail_real = order_monotonic(real_queue)
    chk("T6 真实常规队列 order 单调不减", ok_real, detail_real)
    ok_heavy, detail_heavy = order_monotonic(real_heavy)
    chk("T6 真实重包队列 order 单调不减", ok_heavy, detail_heavy)
    # T7 守门有效性：故意打乱顺序的夹具必须被同一检查判失败
    shuffled = os.path.join(ROOTS[-1] if ROOTS else tempfile.mkdtemp(prefix="test-run-shuffled-"), "shuffled.jsonl")
    if not ROOTS or not os.path.isdir(os.path.dirname(shuffled)):
        os.makedirs(os.path.dirname(shuffled), exist_ok=True)
    with open(shuffled, "w", encoding="utf-8") as f:
        for o in (5, 1, 3):
            f.write(json.dumps({"pkg": f"s{o}", "wave": "T", "order": o}) + "\n")
    ok_shuffled, detail_shuffled = order_monotonic(shuffled)
    chk("T7 打乱顺序的夹具被守门检查判失败", not ok_shuffled, detail_shuffled)

    # T13 成功构建后为输出建 GC 根（防止周日 05:00 的 gc 把输出回收后重编）
    base = setup_case()
    store_out = os.path.join(base, "fakestore", "gcroot-pkg-out")
    with open(store_out, "w", encoding="utf-8") as f:
        f.write("x\n")
    write_queue(base, [{"pkg": "gcroot-pkg", "wave": "T", "order": 1}])
    rc, out = run_runner_real(base, env_extra={"FAKE_OUT": store_out})
    root_link = os.path.join(base, "gcroots", f"gcroot-pkg-{REV[:8]}-0")
    chk("T13 成功构建后创建 GC 根", rc == 0 and os.path.islink(root_link), out[-300:])
    chk("T13 GC 根指向真实输出", os.path.islink(root_link) and os.readlink(root_link) == store_out)

    # T14 状态 ok 但输出已被回收 → 明确提示并重建（不再静默当已完成）
    base = setup_case()
    dead_out = os.path.join(base, "fakestore", "dead-pkg-out")
    append_state(base, {"ts": "2026-12-12T17:00:00Z", "pkg": "dead-pkg", "rev": REV,
                        "status": "ok", "exit": 0, "duration_s": 1.0, "out": [dead_out],
                        "log": "", "error": "", "permanent": False, "batch": "T",
                        "signed": True, "sign_s": 0.0, "sign_error": "", "expr_hash": None})
    new_out = os.path.join(base, "fakestore", "dead-pkg-rebuilt")
    with open(new_out, "w", encoding="utf-8") as f:
        f.write("x\n")
    write_queue(base, [{"pkg": "dead-pkg", "wave": "T", "order": 1}])
    rc, out = run_runner_real(base, env_extra={"FAKE_OUT": new_out})
    recs = [r for r in read_state(base) if r.get("pkg") == "dead-pkg"]
    chk("T14 输出被回收的 ok 包会重建（而不是跳过）", rc == 0 and len(recs) == 2, str(recs))
    chk("T14 输出含「输出已被回收（GC）」提示", "输出已被回收（GC）" in out, out[-300:])

    # T15 旧 GC 根按保留期修剪
    base = setup_case()
    alive_out = os.path.join(base, "fakestore", "keep-pkg-out")
    with open(alive_out, "w", encoding="utf-8") as f:
        f.write("x\n")
    append_state(base, {"ts": "2026-12-12T17:00:00Z", "pkg": "keep-pkg", "rev": REV,
                        "status": "ok", "exit": 0, "duration_s": 1.0, "out": [alive_out],
                        "log": "", "error": "", "permanent": False, "batch": "T",
                        "signed": True, "sign_s": 0.0, "sign_error": "", "expr_hash": None})
    write_queue(base, [{"pkg": "keep-pkg", "wave": "T", "order": 1}])
    os.makedirs(os.path.join(base, "gcroots"), exist_ok=True)
    old_root = os.path.join(base, "gcroots", "old-root")
    fresh_root = os.path.join(base, "gcroots", "fresh-root")
    with open(old_root, "w") as f:
        f.write("x")
    with open(fresh_root, "w") as f:
        f.write("x")
    os.utime(old_root, (time.time() - 40 * 86400, time.time() - 40 * 86400))
    rc, out = run_runner_real(base)
    chk("T15 超过保留期的 GC 根被清理", rc == 0 and not os.path.exists(old_root), out[-200:])
    chk("T15 未过期的 GC 根保留", os.path.exists(fresh_root))

    # T16 段记录 remaining 口径：唯一未完成包数（不是尝试数）
    base = setup_case()
    ok_out = os.path.join(base, "fakestore", "seg-ok-out")
    with open(ok_out, "w", encoding="utf-8") as f:
        f.write("x\n")
    dead2 = os.path.join(base, "fakestore", "seg-dead-out")
    for pkg, out_path in (("seg-ok", ok_out), ("seg-dead", dead2)):
        append_state(base, {"ts": "2026-12-12T17:00:00Z", "pkg": pkg, "rev": REV,
                            "status": "ok", "exit": 0, "duration_s": 1.0, "out": [out_path],
                            "log": "", "error": "", "permanent": False, "batch": "T",
                            "signed": True, "sign_s": 0.0, "sign_error": "", "expr_hash": None})
    write_queue(base, [{"pkg": "seg-ok", "wave": "T", "order": 1},
                       {"pkg": "seg-dead", "wave": "T", "order": 2}])
    new2 = os.path.join(base, "fakestore", "seg-dead-rebuilt")
    with open(new2, "w", encoding="utf-8") as f:
        f.write("x\n")
    rc, out = run_runner_real(base, extra_args=["--segment", "1"], env_extra={"FAKE_OUT": new2})
    segs = []
    with open(os.path.join(base, "segments.jsonl"), encoding="utf-8") as f:
        for line in f:
            if line.strip():
                segs.append(json.loads(line))
    chk("T16 段记录 remaining 为唯一未完成包数（重建后为 0）",
        rc == 0 and segs and segs[-1].get("remaining") == 0, str(segs[-1:]))
    chk("T16 段记录 attempted 只计本段真实尝试（1 个）",
        segs and segs[-1].get("attempted") == 1, str(segs[-1:]))

    print(f"\n通过 {PASS} 项，失败 {FAIL} 项")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
