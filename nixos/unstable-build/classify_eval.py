#!/usr/bin/env python3
# 全量评估结果分类（#76 W3）：把 nix-eval-jobs 的 JSONL 输出归类为 A/B/E/D 与错误细类。
#
# 用法：
#   nix-eval-jobs --impure --no-instantiate --workers 3 --max-memory-size 3000 --meta \
#     --expr '<import nixpkgs { system = "loongarch64-linux"; }>' \
#     > eval/meta.jsonl 2> eval/meta.err
#   python3 classify_eval.py --input eval/meta.jsonl [--depth 1] [--tsv eval/errors.tsv]
#
# 规则（docs/15 §15.3.1）：
#   A  可直build候选：eval 成功 + meta.platforms 含 loongarch64-linux 或为空 + 未 broken
#   B  需移植：eval 失败于 hostPlatform/unsupported/refusing-eval，或 eval 成功后 meta.platforms 明确排除 loong64
#   E  许可门禁：eval 失败于 unfree
#   D  不在上游/别名：removed / renamed / broken / not-derivation / 明显无效属性
#   C  需补丁：eval 成功但实际构建失败——只能由 build 探测抽样得出，本脚本不判 C
import argparse
import json
import re
import sys
from collections import Counter

ANSI = re.compile(r"\x1b\[[0-9;]*m")


def final_msg(err):
    t = ANSI.sub("", err or "")
    lines = [l.strip() for l in t.splitlines() if l.strip().startswith("error:")]
    return lines[-1][7:].strip() if lines else (t.strip().splitlines() or [""])[0][:200]


def err_cat(err):
    m = final_msg(err).lower()
    if "not available on the requested hostplatform" in m:
        return "platform-unsupported"
    if "refusing to evaluate package" in m and "not available" in m:
        return "platform-unsupported"
    if "unfree" in m:
        return "unfree-license"
    if "has been removed" in m or "was removed" in m:
        return "removed"
    if "renamed to" in m or "replaced by" in m or "has been renamed" in m:
        return "renamed-alias"
    if "broken" in m:
        return "removed-broken"
    if "darwin" in m:
        return "darwin-only"
    if "unsupported system" in m or "is not supported" in m:
        return "unsupported-system"
    if "infinite recursion" in m:
        return "infinite-recursion"
    if "cannot coerce" in m or "expected a" in m or "not a derivation" in m:
        return "not-a-derivation"
    return "other"


B_CATS = {"platform-unsupported", "unsupported-system", "darwin-only", "refusing-eval"}
D_CATS = {"removed", "removed-broken", "renamed-alias", "not-a-derivation"}


def platform_matches_loong(entry):
    """meta.platforms 的两种形态：系统名字符串，或结构化 pattern（nix-eval-jobs 的序列化）。
    结构化 pattern 的字段语义（按 nixpkgs 的 lib.systems.patterns）：未出现的字段 = 不限；
    kernel.execFormat=elf / kernel.name=linux / kernel.families 含 linux / cpu.bits=64 /
    cpu.family=loongarch 都视为支持 loongarch64-linux。"""
    if isinstance(entry, str):
        return entry in ("loongarch64-linux",)
    if not isinstance(entry, dict):
        return True  # 未知形态不据此判定排除
    cpu = entry.get("cpu") or {}
    if "family" in cpu and cpu["family"] not in ("loongarch",):
        return False
    if "bits" in cpu and cpu["bits"] != 64:
        return False
    ker = entry.get("kernel") or {}
    if "name" in ker and ker["name"] != "linux":
        return False
    fam = ker.get("families") or {}
    if isinstance(fam, dict) and fam and "linux" not in fam:
        return False
    ef = (ker.get("execFormat") or {}).get("name")
    if ef is not None and ef != "elf":
        return False
    abi = (entry.get("abi") or {}).get("name")
    if abi is not None and abi not in ("gnu",):
        return False
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", required=True)
    ap.add_argument("--depth", type=int, default=1, help="只统计该 attrPath 深度（默认顶层=1）")
    ap.add_argument("--tsv", help="错误明细 TSV 输出路径")
    args = ap.parse_args()

    recs = []
    for line in open(args.input):
        line = line.strip()
        if not line:
            continue
        try:
            recs.append(json.loads(line))
        except json.JSONDecodeError:
            pass
    top = [r for r in recs if len(r.get("attrPath", [])) == args.depth]
    ok = [r for r in top if "drvPath" in r]
    errs = [r for r in top if "error" in r]

    ok_loong = ok_null = ok_excl = ok_broken = 0
    excl = []
    for r in ok:
        m = r.get("meta") or {}
        pl = m.get("platforms")
        if m.get("broken"):
            ok_broken += 1
        if pl is None:
            ok_null += 1
        elif isinstance(pl, list):
            if any(platform_matches_loong(x) for x in pl):
                ok_loong += 1
            else:
                ok_excl += 1
                excl.append(r.get("attr"))
    a = len(ok) - ok_excl - ok_broken
    cat = Counter(err_cat(r["error"]) for r in errs)
    b_eval = sum(cat[k] for k in B_CATS)
    e = cat.get("unfree-license", 0)
    d = sum(cat[k] for k in D_CATS)
    other = cat.get("other", 0) + cat.get("infinite-recursion", 0) + ok_broken

    print(f"记录总数 {len(recs)}；depth={args.depth} 条目 {len(top)}")
    print(f"A 可直build候选（eval 成功且未排除龙芯/未broken）：{a}")
    print(f"  其中 meta 含 loongarch64：{ok_loong}；platforms 为空：{ok_null}；明确排除：{ok_excl}；broken：{ok_broken}")
    print(f"B 需移植（eval 失败于平台 + eval成功但排除龙芯）：{b_eval + ok_excl}")
    print(f"E 许可门禁（unfree）：{e}")
    print(f"D 不在上游/别名/移除：{d}")
    print(f"其他 eval 错误：{other}")
    print("错误细类：" + ", ".join(f"{k}={v}" for k, v in cat.most_common()))
    if excl:
        print("eval 成功但 meta 排除龙芯（前 20）：" + ", ".join(excl[:20]))
    if args.tsv:
        with open(args.tsv, "w") as f:
            for r in errs:
                f.write(f"{r.get('attr')}\t{err_cat(r['error'])}\t{final_msg(r['error'])[:220]}\n")
        print(f"错误明细已写：{args.tsv}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
