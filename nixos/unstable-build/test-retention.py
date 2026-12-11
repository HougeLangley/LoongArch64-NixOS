#!/usr/bin/env python3
# retention.py --report 与 run.py expr_hash 完成判定的纯本地夹具测试（#93）。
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


NOW = datetime.datetime.now(datetime.timezone.utc)
OLD = (NOW - datetime.timedelta(days=10)).strftime("%Y-%m-%dT%H:%M:%SZ")
YOUNG = (NOW - datetime.timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%SZ")
YEST = (datetime.date.today() - datetime.timedelta(days=1)).isoformat()
NEXTWEEK = (datetime.date.today() + datetime.timedelta(days=7)).isoformat()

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
# #94 并入：同一手工产物重复发布只按最新一条计（不重复计占用）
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

print()
print(f"===== 夹具结果：{PASS} 过 / {FAIL} 失败 =====")
sys.exit(0 if FAIL == 0 else 1)
