#!/usr/bin/env python3
# 7 天保留清理（按 PMO 2026-12-03 决策）
#
# 规则：state.jsonl 里超过 N 天的 ok 构建，其输出路径从独立缓存中删除；
# 但**只删不被任何保留 narinfo 引用**的路径（依赖闭包完整性优先——被新包引用的旧依赖继续保留）。
# 删除 = 删 narinfo + 它指向的 nar 文件；随后可选 rsync --delete 让 VPS 一致（带安全门槛）。
#
# 新增 --report 演练模式（只列不删）——把夜间波次与手工发布（manual.jsonl）的
# 顶层产物全部列出：来源、占用、发布时间、按现行规则的判定（保留期内/可回收/被引用保留/
# 手工默认保留/手工到期可议）。手工产物本卡一律不删；report 不影响既有 --dry-run/--rsync 行为。
import argparse
import datetime
import glob
import json
import os
import subprocess
import sys


def utcnow():
    # 可注入的「现在」：测试用 RETENTION_NOW 固定基准，跨午夜也稳定；生产不设时行为不变。
    override = os.environ.get("RETENTION_NOW")
    if override:
        for fmt in ("%Y-%m-%dT%H:%M:%SZ", "%Y-%m-%d %H:%M:%S"):
            try:
                return datetime.datetime.strptime(override, fmt).replace(tzinfo=datetime.timezone.utc)
            except ValueError:
                continue
        raise SystemExit(f"RETENTION_NOW 格式不对：{override!r}（要 2026-12-13T00:05:00Z 这种）")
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


def do_report(args, recs, narinfos, deletable, candidates, cutoff):
    """演练报告：列出全部顶层产物（夜间波次 + 手工），只列不删。"""
    today = utcnow().date()
    rows = []
    # 夜间波次：同一输出路径只按最新一条 ok 记录列一次（多次构建同一路径不重复计占用）
    latest_by_path = {}
    for r in recs:
        if r.get("status") != "ok":
            continue
        for p in r.get("out") or []:
            latest_by_path[p] = r  # 后写覆盖先写，留下最新记录
    for p, r in sorted(latest_by_path.items(), key=lambda kv: kv[1].get("pkg", "")):
        ts = parse_ts(r.get("ts", ""))
        name = os.path.basename(p)
        nbytes = 0
        in_cache = name in narinfos
        if in_cache:
            try:
                nbytes = int(narinfos[name][1].get("FileSize", 0))
            except (TypeError, ValueError):
                nbytes = 0
        if not in_cache:
            verdict = "不在缓存"
        elif ts is None or ts >= cutoff:
            verdict = "保留期内"
        elif name in deletable:
            verdict = "可回收"
        elif name in candidates:
            verdict = "被引用保留"
        else:
            verdict = "保留期内"
        rows.append((name, "夜间波次", nbytes, r.get("ts", ""), verdict))
    # 手工产物：manual.jsonl，本卡一律不删；同一路径重复发布只按最新一条记录列（不重复计占用）
    manual_path = args.manual
    manual_all = load_state(manual_path)
    manual_latest = {}
    for m in manual_all:
        for p in m.get("paths") or []:
            manual_latest[p] = m  # 后写覆盖先写
    manual = []
    seen = set()
    for m in manual_all:  # 保持时间序展示：每条记录只在它的「存活」路径首次出现时列
        live = [p for p in (m.get("paths") or []) if manual_latest.get(p) is m and p not in seen]
        for p in live:
            seen.add(p)
        if live:
            m2 = dict(m)
            m2["paths"] = live
            manual.append(m2)
    for m in manual:
        ku = m.get("keep_until")
        if ku is None:
            verdict = "手工·长期保留"
        else:
            try:
                kd = datetime.date.fromisoformat(str(ku))
                verdict = "手工·保留至 %s" % ku if kd >= today else "手工·已到期（可议回收，本卡不删）"
            except ValueError:
                verdict = "手工·长期保留（keep_until 无法解析：%s）" % ku
        rec_bytes = int(m.get("bytes") or -1)
        for i, p in enumerate(m.get("paths") or []):
            # bytes 是整条发布记录的占用（含全部输出），只记在该记录的第一个路径上，兄弟路径不重复计
            rows.append((os.path.basename(p), "手工", rec_bytes if i == 0 else 0,
                         m.get("ts", ""), verdict + ("" if i == 0 else "（同一条发布记录）")))
    rows.sort(key=lambda x: -x[2])
    print("# 保留演练报告（只列不删）")
    print(f"- 生成时间：{utcnow().strftime('%Y-%m-%dT%H:%M:%SZ')}；缓存：{args.cache}；保留期：{args.days} 天")
    print(f"- 台账：{args.state}（{len(recs)} 条）；手工台账：{manual_path}（{len(manual)} 条）")
    # 口径说明（白砚验收建议）：表内「占用」是顶层产物的 NAR 压缩字节，不含依赖闭包；
    # 实际占盘用 du 实测缓存目录给出，拿去做配额决策请以实测值为准。
    try:
        real_bytes = int(subprocess.run(["du", "-sb", args.cache],
                                        capture_output=True, text=True, check=True).stdout.split()[0])
        print(f"- 口径：表内占用=顶层产物 NAR 压缩字节（不含依赖闭包）；**缓存目录实际占用 "
              f"{real_bytes/1073741824:.2f} GiB**（du 实测，配额决策以此为准）")
    except (OSError, subprocess.CalledProcessError, IndexError, ValueError):
        pass
    print()
    print("| 产物 | 来源 | 占用 | 发布时间(UTC) | 判定 |")
    print("|---|---|---|---|---|")
    total_n = total_m = 0
    for name, origin, nbytes, ts, verdict in rows:
        if origin == "手工":
            total_m += max(nbytes, 0)
        else:
            total_n += max(nbytes, 0)
        print(f"| {name} | {origin} | {nbytes/1048576:.1f} MiB | {ts} | {verdict} |")
    print()
    bad_bytes = sum(1 for m in manual if int(m.get("bytes") or -1) < 0)
    extra = f"；其中 {bad_bytes} 条手工记录 bytes 采集失败（记 -1，未计入合计）" if bad_bytes else ""
    print(f"合计：夜间波次 {total_n/1048576:.0f} MiB；手工 {total_m/1048576:.0f} MiB（手工产物本卡一律不删{extra}）")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--state", default="/srv/unstable-build/state.jsonl")
    ap.add_argument("--manual", default="/srv/unstable-build/manual.jsonl",
                    help="手工发布台账（publish-artifact.sh 写入）")
    ap.add_argument("--cache", default="/srv/loongarch64nix-cache-unstable")
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--report", action="store_true",
                    help="演练报告：列出全部顶层产物（夜间+手工）与判定，只列不删")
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
    if args.report:
        do_report(args, recs, narinfos, deletable, candidates, cutoff)
        return 0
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
        # 删除传播先删索引、后删数据（与「先数据后索引」方向相反才安全——
        # 先删索引：路径立刻 404，客户端当「不在缓存」处理；先删数据则会拿到索引却拉不到数据）。
        # 两遍各自仍带 --delete；narinfo 的新增落在第一遍也无窗口，因为本调用在发布之后跑、数据早已在。
        print(f"== rsync ① 先索引层（含删除）→ {args.vps}:{args.vps_cache} ==")
        subprocess.run(["rsync", "-aW", "--delete", "--exclude", "nar/", "--bwlimit=450",
                        args.cache + "/", f"{args.vps}:{args.vps_cache}"], check=True)
        nar_dir = os.path.join(args.cache, "nar")
        if os.path.isdir(nar_dir):
            print(f"== rsync ② 后数据层（含删除）→ {args.vps}:{args.vps_cache.rstrip('/')}/nar/ ==")
            subprocess.run(["rsync", "-aW", "--delete", "--bwlimit=450",
                            nar_dir + "/", f"{args.vps}:{args.vps_cache.rstrip('/')}/nar/"], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
