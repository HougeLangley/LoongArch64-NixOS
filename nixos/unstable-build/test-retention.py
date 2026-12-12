#!/usr/bin/env python3
# retention.py --report 与 run.py expr_hash 完成判定的纯本地夹具测试。
# 不访问网络、不需要 nix/真实缓存；全部用临时目录夹具。
# 用法：python3 nixos/unstable-build/test-retention.py
import datetime
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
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


def write_jsonl(path, recs):
    with open(path, "w") as f:
        for r in recs:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")


def mknarinfo(cache, storepath, filesize=1000):
    h = os.path.basename(storepath).split("-")[0]
    with open(os.path.join(cache, f"{h}.narinfo"), "w") as f:
        f.write(f"StorePath: {storepath}\nURL: nar/{h}.nar.xz\nFileSize: {filesize}\n"
                f"NarHash: sha256:x\nNarSize: {filesize}\nReferences: \nSig: k:s\n")
    return h


# 固定「现在」基准（可注入）：到期日全部相对这个基准算，跨午夜/跨天都不漂。
# 默认 2026-12-13T00:05:00Z；可用 RETENTION_TEST_NOW 覆盖（验证 23:59 与 00:01 两种边界）。
FIXED_NOW = os.environ.get("RETENTION_TEST_NOW", "2026-12-13T00:05:00Z")
os.environ["RETENTION_NOW"] = FIXED_NOW
NOW = datetime.datetime.strptime(FIXED_NOW, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
OLD = (NOW - datetime.timedelta(days=10)).strftime("%Y-%m-%dT%H:%M:%SZ")
YOUNG = (NOW - datetime.timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%SZ")
YEST = (NOW.date() - datetime.timedelta(days=1)).isoformat()
NEXTWEEK = (NOW.date() + datetime.timedelta(days=7)).isoformat()

T = tempfile.mkdtemp(prefix="ret-test-")
CACHE = os.path.join(T, "cache")
os.makedirs(CACHE)
STATE = os.path.join(T, "state.jsonl")
MANUAL = os.path.join(T, "manual.jsonl")

# 夹具：state 两条 ok（旧/新各一，输出都在缓存）；manual 三条（长期/未来到期/已到期）
mknarinfo(CACHE, "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-oldpkg-1.0", 2000)
mknarinfo(CACHE, "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-newpkg-2.0", 3000)
write_jsonl(STATE, [
    {"ts": OLD, "pkg": "oldpkg", "rev": "r1", "status": "ok", "out": ["/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-oldpkg-1.0"]},
    {"ts": YOUNG, "pkg": "newpkg", "rev": "r1", "status": "ok", "out": ["/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-newpkg-2.0"]},
])
write_jsonl(MANUAL, [
    {"ts": YOUNG, "batch": "manual", "caches": "both", "paths": ["/nix/store/cccccccccccccccccccccccccccccccc-dsh-0.34.0"], "versions": ["0.34.0"], "bytes": 5000000, "keep_until": None},
    {"ts": YOUNG, "batch": "manual", "caches": "both", "paths": ["/nix/store/dddddddddddddddddddddddddddddddd-chromium-158"], "versions": ["158"], "bytes": 700000000, "keep_until": NEXTWEEK},
    {"ts": YOUNG, "batch": "manual", "caches": "both", "paths": ["/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-oldmanual-1"], "versions": ["1"], "bytes": 123, "keep_until": YEST},
])

p = subprocess.run([sys.executable, os.path.join(HERE, "retention.py"),
                    "--state", STATE, "--manual", MANUAL, "--cache", CACHE, "--report"],
                   capture_output=True, text=True)
chk("report 退出码 0", p.returncode == 0, p.stderr[:200])
out = p.stdout
chk("report 列出手工长期保留", "手工·长期保留" in out and "dsh-0.34.0" in out)
chk("report 列出手工保留至日期", f"手工·保留至 {NEXTWEEK}" in out)
chk("report 列出手工已到期（可议回收，本卡不删）", "手工·已到期" in out and "本卡不删" in out)
chk("report 夜间旧产物判可回收", "oldpkg-1.0" in out and "可回收" in out)
chk("report 夜间新产物判保留期内", "newpkg-2.0" in out and "保留期内" in out)
# 同一手工产物重复发布只按最新一条计（不重复计占用）
DUP = os.path.join(T, "manual-dup.jsonl")
write_jsonl(DUP, [
    {"ts": OLD, "batch": "manual", "caches": "both", "paths": ["/nix/store/cccccccccccccccccccccccccccccccc-dsh-0.34.0"], "versions": ["0.34.0"], "bytes": 1000000, "keep_until": None},
    {"ts": YOUNG, "batch": "manual", "caches": "both", "paths": ["/nix/store/cccccccccccccccccccccccccccccccc-dsh-0.34.0"], "versions": ["0.34.0"], "bytes": 1000000, "keep_until": None},
])
p3 = subprocess.run([sys.executable, os.path.join(HERE, "retention.py"),
                     "--state", STATE, "--manual", DUP, "--cache", CACHE, "--report"],
                    capture_output=True, text=True)
dup_out = p3.stdout
chk("重复发布只按最新一条展示", dup_out.count("dsh-0.34.0") == 1, dup_out)
chk("重复发布占用只计一次（合计手工 1 MiB 而非 2）", "手工 1 MiB" in dup_out, dup_out[-200:])
chk("展示的是较新那条的时间戳", any(YOUNG in l and "dsh-0.34.0" in l for l in dup_out.splitlines()), dup_out)
chk("report 合计含手工占用", "手工 672 MiB" in out, out[-200:])

# 行为不变证明：--dry-run 的删除判定与 report 无关（report 不写不删）
chk("report 后缓存文件未被动过", len(os.listdir(CACHE)) == 2)
p2 = subprocess.run([sys.executable, os.path.join(HERE, "retention.py"),
                     "--state", STATE, "--manual", MANUAL, "--cache", CACHE, "--dry-run"],
                    capture_output=True, text=True)
chk("dry-run 仍可删旧产物（行为不变）", "将删除 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-oldpkg-1.0" in p2.stdout)
chk("dry-run 后缓存仍未动过", len(os.listdir(CACHE)) == 2)

# run.py 的 expr_hash 完成判定（import 模块级函数）
sys.path.insert(0, HERE)
import run as runmod  # noqa: E402

rev = "r1"
item_expr = {"pkg": "mpv", "expr": "(pkgs.mpv.override { youtubeSupport = false; })"}
item_plain = {"pkg": "hello"}
h1 = runmod.expr_hash_of(item_expr)
h2 = runmod.expr_hash_of({"pkg": "mpv", "expr": "(pkgs.mpv.override { youtubeSupport = true; })"})
chk("无 expr 的默认项 expr_hash 为 None", runmod.expr_hash_of(item_plain) is None)
chk("不同 expr 哈希不同", h1 is not None and h1 != h2)
chk("同 expr 哈希稳定", h1 == runmod.expr_hash_of(dict(item_expr)))

alive = ["/tmp"]  # store_paths_alive 只看存在性；/tmp 恒在
st_same = [{"pkg": "mpv", "rev": rev, "status": "ok", "out": alive, "expr_hash": h1}]
chk("同版本同 expr → 已完成（跳过）", runmod.done_ok("mpv", rev, st_same, h1) is True)
chk("同版本 expr 变了 → 未完成（重建）", runmod.done_ok("mpv", rev, st_same, h2) is False)
st_legacy = [{"pkg": "mpv", "rev": rev, "status": "ok", "out": alive}]
st_legacy_hello = [{"pkg": "hello", "rev": rev, "status": "ok", "out": alive}]
chk("老记录（无哈希）+ 当前有 expr → 未完成（重建，无法证明表达式未变）",
    runmod.done_ok("mpv", rev, st_legacy, h1) is False)
chk("老记录（无哈希）+ 默认项 → 已完成（兼容，不冤枉重建）",
    runmod.done_ok("hello", rev, st_legacy_hello, None) is True)
chk("老记录（无哈希）输出已被清 → 未完成", runmod.done_ok("hello", rev,
    [{"pkg": "hello", "rev": rev, "status": "ok", "out": ["/nonexistent-xyz"]}], None) is False)

# ==================== run.py 时间预算 / 段记录 / 完结判定 ====================
# stub nix：秒级假构建——按 expr 内容哈希产出确定性的「已存在」输出路径（touch 创建）
T2 = tempfile.mkdtemp(prefix="run97-")
STUBBIN = os.path.join(T2, "bin")
os.makedirs(STUBBIN)
STUB_STORE = os.path.join(T2, "store")
os.makedirs(STUB_STORE)
with open(os.path.join(STUBBIN, "nix"), "w") as f:
    f.write("""#!/usr/bin/env bash
# 假构建：从参数里的 --expr 取文本，哈希成确定性输出路径并 touch；STUB_SLEEP 控制单包耗时
[ "${STUB_SLEEP:-0}" != "0" ] && sleep "$STUB_SLEEP"
expr=""
prev=""
for a in "$@"; do [ "$prev" = "--expr" ] && expr="$a"; prev="$a"; done
h=$(printf '%s' "$expr" | sha256sum | cut -c1-32)
out="$STUB_STORE_DIR/$h-out"
mkdir -p "$out"
echo "$out"
exit 0
""")
os.chmod(os.path.join(STUBBIN, "nix"), 0o755)
# 告警 stub：把调用记下来
NOTIFY_LOG = os.path.join(T2, "notify.log")
with open(os.path.join(STUBBIN, "notify.sh"), "w") as f:
    f.write("#!/usr/bin/env bash\necho \"$*\" >> \"%s\"\n" % NOTIFY_LOG)
os.chmod(os.path.join(STUBBIN, "notify.sh"), 0o755)

R97 = os.path.join(HERE, "run.py")


def run97(base, extra_args, queue, env_extra=None):
    """在独立 base 上跑 run.py；返回 (rc, stdout)。"""
    os.makedirs(base, exist_ok=True)
    with open(os.path.join(base, "queue.jsonl"), "w") as f:
        for q in queue:
            f.write(json.dumps(q) + "\n")
    env = dict(os.environ)
    env["PATH"] = STUBBIN + ":" + env["PATH"]
    env["UNSTABLE_BASE"] = base
    env["UNSTABLE_NO_SIGN"] = "1"
    env["STUB_STORE_DIR"] = STUB_STORE
    env["UNSTABLE_STORE_PREFIX"] = STUB_STORE
    env["UNSTABLE_NOTIFY"] = os.path.join(STUBBIN, "notify.sh")
    if env_extra:
        env.update(env_extra)
    p = subprocess.run([sys.executable, R97, "--rev", "r1"] + extra_args,
                       capture_output=True, text=True, env=env)
    return p.returncode, p.stdout + p.stderr


Q3 = [{"pkg": "aa"}, {"pkg": "bb"}, {"pkg": "cc"}]

# ① 预算超了体面停止 + 段记录（真实形态：每个包都短于预算，总时长超预算——白砚复核指出的形态）
b1 = os.path.join(T2, "b1")
import time as _time
_seg_start = _time.time()
rc, out = run97(b1, ["--budget-minutes", "0.03", "--segment", "1"], Q3 + [{"pkg": "dd"}, {"pkg": "ee"}],
                env_extra={"STUB_SLEEP": "1.1"})
segs = [json.loads(l) for l in open(os.path.join(b1, "segments.jsonl"))]
state1 = [json.loads(l) for l in open(os.path.join(b1, "state.jsonl"))]
chk("预算超→体面停止 rc=0 且有提示", rc == 0 and "体面收尾" in out, out)
chk("真实形态：多个短包总时长超预算才停（5 包×1.1s、预算 1.8s → 编 2 个后收）",
    len([r for r in state1 if r["status"] == "ok"]) == 2, [r["pkg"] for r in state1])
chk("段记录字段齐全（段号/起止/尝试/完成数/剩余数）",
    len(segs) == 1 and segs[0]["segment"] == 1 and segs[0]["attempted"] == 2
    and segs[0]["ok"] == 2 and segs[0]["remaining"] == 3
    and segs[0]["ts_start"] and segs[0]["ts_end"], segs)
ts_start = datetime.datetime.strptime(segs[0]["ts_start"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp()
chk("段记录 ts_start 是段开始（不是最后一个包的开始）",
    _seg_start - 1 <= ts_start <= _seg_start + 2, f"seg_start={_seg_start} ts_start={ts_start}")
chk("体面收尾不把没编的包记成完成", len([r for r in state1 if r["pkg"] in ("cc", "dd", "ee")]) == 0, state1)

# ①b 跨段接续不重复编同一个包（段 2 用充足预算跑完）
rc, out = run97(b1, ["--budget-minutes", "90", "--segment", "2"], Q3 + [{"pkg": "dd"}, {"pkg": "ee"}],
                env_extra={"STUB_SLEEP": "0"})
state1 = [json.loads(l) for l in open(os.path.join(b1, "state.jsonl"))]
aa_ok = [r for r in state1 if r["pkg"] == "aa" and r["status"] == "ok"]
chk("段 2 跳过段 1 已完成的包（aa 只有一条 ok 记录）", len(aa_ok) == 1, state1)
chk("段 2 跑完剩余全部（bb/cc/dd/ee 各一条 ok）",
    all(len([r for r in state1 if r["pkg"] == p and r["status"] == "ok"]) == 1 for p in ("bb", "cc", "dd", "ee")))
segs = [json.loads(l) for l in open(os.path.join(b1, "segments.jsonl"))]
chk("两段各有段记录（段 2 剩余 0）", len(segs) == 2 and segs[1]["segment"] == 2 and segs[1]["remaining"] == 0)

# ③ 完结判定两种情形 + 锁被占用时仍给真实判定（白砚指出的缺陷 B：不得在占锁时返回 0）
rc, out = run97(b1, ["--queue-complete"], Q3)
chk("全部完成后 --queue-complete rc=0", rc == 0 and "已完结" in out, out)
b2 = os.path.join(T2, "b2")
run97(b2, ["--segment", "1"], Q3[:1] + Q3[1:])  # 先跑完（充足预算）
# 手工把 cc 的 ok 记录删掉模拟未完结
st = [json.loads(l) for l in open(os.path.join(b2, "state.jsonl"))]
st = [r for r in st if r["pkg"] != "cc"]
with open(os.path.join(b2, "state.jsonl"), "w") as f:
    for r in st:
        f.write(json.dumps(r) + "\n")
rc, out = run97(b2, ["--queue-complete"], Q3)
chk("有未完成的包 → rc=1 且列出剩余", rc == 1 and "cc" in out, out)
# 锁被占：在测试进程里持有 flock，完结判定仍给出真实答案（不受影响、绝不是 rc=0 冒充完结）
import fcntl as _fcntl
lockf = open(os.path.join(b2, "lock"), "w")
_fcntl.flock(lockf, _fcntl.LOCK_EX | _fcntl.LOCK_NB)
rc, out = run97(b2, ["--queue-complete"], Q3)
_fcntl.flock(lockf, _fcntl.LOCK_UN)
lockf.close()
chk("锁被占时完结判定仍给真实答案（rc=1 未完结，绝不用 0 冒充）", rc == 1 and "cc" in out, out)

# ④ 永久失败不阻塞完结
b3 = os.path.join(T2, "b3")
run97(b3, ["--segment", "1"], Q3)
st = [json.loads(l) for l in open(os.path.join(b3, "state.jsonl"))]
st.append({"ts": "x", "pkg": "uv", "rev": "r1", "status": "fail", "out": [], "permanent": True})
with open(os.path.join(b3, "state.jsonl"), "w") as f:
    for r in st:
        f.write(json.dumps(r) + "\n")
q4 = Q3 + [{"pkg": "uv"}]
rc, out = run97(b3, ["--queue-complete"], q4)
chk("永久失败的包不阻塞完结", rc == 0, out)

# ⑤ 最后一段未完结→告警 + 段记录标 alerted
b4 = os.path.join(T2, "b4")
if os.path.exists(NOTIFY_LOG):
    os.unlink(NOTIFY_LOG)
rc, out = run97(b4, ["--budget-minutes", "0.0001", "--segment", "3", "--final-segment"], Q3,
                env_extra={})
chk("最后一段未完结：rc=0（体面）且有 [未完结] 提示", rc == 0 and "未完结" in out, out)
chk("最后一段未完结触发告警（stage incomplete + 剩余清单）",
    os.path.exists(NOTIFY_LOG) and "incomplete" in open(NOTIFY_LOG).read()
    and "bb" in open(NOTIFY_LOG).read())
segs4 = [json.loads(l) for l in open(os.path.join(b4, "segments.jsonl"))]
chk("未完结段的记录标了 alerted", segs4 and segs4[0].get("alerted") is True, segs4)

# ⑥ 不带新参数时行为与旧版一致：无段记录文件、输出无段信息
b5 = os.path.join(T2, "b5")
rc, out = run97(b5, [], Q3)
chk("不带新参数：行为一致（rc=0，无 segments.jsonl，输出无「段」行）",
    rc == 0 and not os.path.exists(os.path.join(b5, "segments.jsonl")) and "段：" not in out, out)
chk("不带新参数：三包全完成", runmod.queue_remaining(Q3, "r1", [json.loads(l) for l in open(os.path.join(b5, "state.jsonl"))]) == [])

# ==================== 临到期不开大包 / 删除传播先索引后数据 ====================

# ⑦ 临到期不开大包：bb 先编（processed=1），aa 历史耗时 10 分钟 > 剩余预算 → 本段不开
b6 = os.path.join(T2, "b6")
os.makedirs(b6, exist_ok=True)
with open(os.path.join(b6, "queue.jsonl"), "w") as f:
    for q in [{"pkg": "bb"}, {"pkg": "aa"}, {"pkg": "cc"}]:
        f.write(json.dumps(q) + "\n")
with open(os.path.join(b6, "state.jsonl"), "w") as f:
    # aa 的历史耗时 600 秒（旧 rev 的 ok 记录；输出路径不存在不影响 last_duration_s 的读取）
    f.write(json.dumps({"ts": OLD, "pkg": "aa", "rev": "r0", "status": "ok",
                        "out": ["/nonexistent"], "duration_s": 600}) + "\n")
rc, out = run97(b6, ["--budget-minutes", "5", "--segment", "1"], [{"pkg": "bb"}, {"pkg": "aa"}, {"pkg": "cc"}])
state6 = [json.loads(l) for l in open(os.path.join(b6, "state.jsonl"))]
chk("临到期不开大包：aa 被跳过且提示留给下一段", "留给下一段" in out and "aa" in out, out)
chk("大包未在本段开工（aa 无新记录），其余照编", not any(r["pkg"] == "aa" and r["rev"] == "r1" for r in state6)
    and any(r["pkg"] == "bb" and r["status"] == "ok" for r in state6)
    and any(r["pkg"] == "cc" and r["status"] == "ok" for r in state6), state6)
# 预算充足时大包照开
b7 = os.path.join(T2, "b7")
rc, out = run97(b7, ["--budget-minutes", "90", "--segment", "1"], [{"pkg": "aa"}])
state7 = [json.loads(l) for l in open(os.path.join(b7, "state.jsonl"))]
chk("预算充足时大包照开（行为不变）", any(r["pkg"] == "aa" and r["status"] == "ok" for r in state7), out)

# ⑧ 删除传播先索引后数据（stub rsync 记录调用顺序）
T3 = tempfile.mkdtemp(prefix="ret-rsync-")
C3 = os.path.join(T3, "cache")
os.makedirs(os.path.join(C3, "nar"))
# 缓存里放两条 narinfo（删一条后还剩一条，过 min_narinfo 门槛）：一条过期（会被删）+ 一条新（保留）
h_old = mknarinfo(C3, "/nix/store/ffffffffffffffffffffffffffffffff-oldpkg-1.0", 1000)
h_new = mknarinfo(C3, "/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-newpkg-2.0", 1000)
with open(os.path.join(C3, "nar", h_old + ".nar.xz"), "w") as f:
    f.write("x")
with open(os.path.join(C3, "nar", h_new + ".nar.xz"), "w") as f:
    f.write("y")
S3 = os.path.join(T3, "state.jsonl")
write_jsonl(S3, [{"ts": OLD, "pkg": "oldpkg", "rev": "r1", "status": "ok",
                  "out": ["/nix/store/ffffffffffffffffffffffffffffffff-oldpkg-1.0"]},
                 {"ts": YOUNG, "pkg": "newpkg", "rev": "r1", "status": "ok",
                  "out": ["/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-newpkg-2.0"]}])
RSLOG = os.path.join(T3, "rsync.log")
with open(os.path.join(STUBBIN, "rsync"), "w") as f:
    f.write("#!/usr/bin/env bash\necho \"$*\" >> \"%s\"\n" % RSLOG)
os.chmod(os.path.join(STUBBIN, "rsync"), 0o755)
env3 = dict(os.environ)
env3["PATH"] = STUBBIN + ":" + env3["PATH"]
p3 = subprocess.run([sys.executable, os.path.join(HERE, "retention.py"),
                     "--state", S3, "--cache", C3, "--rsync", "--min-narinfo", "1"],
                    capture_output=True, text=True, env=env3)
calls = open(RSLOG).read().splitlines() if os.path.exists(RSLOG) else []
chk("删除传播两遍同步", p3.returncode == 0 and len(calls) == 2, (p3.returncode, calls, p3.stderr[-200:]))
chk("先索引后数据：① --delete --exclude nar/ ② nar/ 目录",
    len(calls) == 2 and "--delete" in calls[0] and "nar/" in calls[0] and "exclude" in calls[0]
    and calls[1].endswith("/nar/") or (len(calls) == 2 and "nar/" in calls[1]), calls)
# 明确：第一遍不带 nar 数据目录、第二遍只带 nar
chk("顺序精确：第一遍排除 nar/，第二遍只推 nar/",
    len(calls) == 2 and "--exclude nar/" in calls[0] and calls[1].split()[0] == "-aW"
    and "/nar/" in calls[1], calls)

print()
print(f"===== 夹具结果：{PASS} 过 / {FAIL} 失败 =====")
sys.exit(0 if FAIL == 0 else 1)