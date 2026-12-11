#!/usr/bin/env bash
# 客户端拉取验证（#84）：从台式机（或任何客户端）验证自定义产物「发布 → 命中 → 可拉取」闭环。
#
# 用法：
#   verify-pull.sh [--cache stable|unstable|both] [--pull] [--system-config] PATH...
#   verify-pull.sh --cache both /nix/store/k02v…-chromium-unwrapped-158.0.8127.107
#
# 对每个路径、每个目标缓存：
#   ① curl 公网 narinfo：HTTP 200 且签名行的密钥名与该缓存一致；
#   ② nix path-info --store <URL> <路径>：命中；
#   ③ 加 --pull 时实际拉取并校验：
#      - 默认（显式带两套项目公钥）：拉进**隔离 store**（local?root=$VERIFY_PULL_ROOT，
#        默认 /tmp/verify-pull-store）——不经 nix-daemon，任何用户都能跑，CLI 公钥覆盖生效；
#        只验证「可拉取 + 签名 + 完整」，不装进系统（要删直接 rm -rf 该目录）；
#      - --system-config：拉进 **daemon store**（系统 nix.conf 本身，不传任何额外选项）——
#        这才是「机器配置已够用」的验收；注意台式机 trusted-users 只有 root，
#        固化（docs/20 §20.3）部署前普通用户在此模式拉 unstable 产物会被拒
#        （daemon 忽略非 trusted user 的 CLI 公钥覆盖），属预期信号而非脚本故障。
set -uo pipefail

STABLE_URL=${STABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache}
UNSTABLE_URL=${UNSTABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache-unstable}
STABLE_KEYNAME=${STABLE_KEYNAME:-loongarch64nix-cache-1}
UNSTABLE_KEYNAME=${UNSTABLE_KEYNAME:-loongarch64nix-unstable-cache-1}
STABLE_PUBKEY=${STABLE_PUBKEY:-loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=}
UNSTABLE_PUBKEY=${UNSTABLE_PUBKEY:-loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=}
# 与 nixos/modules/nix.nix 同一套（固化配置显式化；--system-config 时不使用）
ALL_KEYS="cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= $STABLE_PUBKEY $UNSTABLE_PUBKEY"

TARGET=both
PULL=0
SYSTEM_CONFIG=0
STORE_PREFIX=${STORE_PREFIX:-/nix/store}   # 夹具测试可覆盖；真实运行勿改
ISO_ROOT=${VERIFY_PULL_ROOT:-/tmp/verify-pull-store}   # 默认带钥模式的隔离 store 根（可整目录删除）
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cache) TARGET="${2:-}"; shift 2 ;;
    --pull) PULL=1; shift ;;
    --system-config) SYSTEM_CONFIG=1; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    --*) echo "未知参数：$1" >&2; exit 2 ;;
    *) break ;;
  esac
done
case "$TARGET" in stable|unstable|both) ;; *) echo "--cache 只接受 stable|unstable|both：$TARGET" >&2; exit 2 ;; esac
[ "$#" -gt 0 ] || { echo "没有要验证的路径" >&2; exit 2; }

NIX_OPTS=()
[ "$SYSTEM_CONFIG" = "0" ] && NIX_OPTS=(--option trusted-public-keys "$ALL_KEYS")

fail=0
for p in "$@"; do
  rp=$(readlink -f "$p" 2>/dev/null || echo "$p")
  case "$rp" in "$STORE_PREFIX"/*) ;; *) echo "不是 store 路径：$p" >&2; fail=1; continue ;; esac
  h=$(basename "$rp" | cut -d- -f1)
  echo "== $rp"

  check_leg() { # <stable|unstable>
    local leg="$1" url keyname
    case "$leg" in
      stable)   url="$STABLE_URL";   keyname="$STABLE_KEYNAME" ;;
      unstable) url="$UNSTABLE_URL"; keyname="$UNSTABLE_KEYNAME" ;;
    esac
    local rc body
    rc=$(curl -sS -o /tmp/verpull.$$ -w '%{http_code}' --max-time 30 "$url/$h.narinfo" 2>/dev/null || echo "000")
    if [ "$rc" != "200" ]; then
      echo "  [$leg] narinfo HTTP $rc（该缓存无此路径）"
      # #94：若你确信它刚发布，先想是不是本地负缓存——确认没有 nix 进程在跑后，
      # 删掉 ~/.cache/nix/binary-cache-v8.sqlite 再试（docs/13「发布后拉不到新包」一节）。
      echo "  [$leg] 提示：刚发布的包被本地记住「查不到」时（默认记 1 小时），确认没有 nix 进程在跑后删掉 ~/.cache/nix/binary-cache-v8.sqlite 再试；本项目的机器该期限已配置为 60 秒、已入库，生效以各机器切换为准（docs/13 §13.10）。"
      rm -f /tmp/verpull.$$
      return 1
    fi
    body=$(cat /tmp/verpull.$$); rm -f /tmp/verpull.$$
    if ! echo "$body" | grep -q "^Sig: $keyname:"; then
      echo "  [$leg] narinfo 缺 $keyname 签名行"
      return 1
    fi
    echo "  [$leg] narinfo HTTP 200，签名 $keyname ✓"
    if nix path-info --store "$url" "${NIX_OPTS[@]}" "$rp" >/dev/null 2>&1; then
      echo "  [$leg] nix path-info 命中 ✓"
    else
      echo "  [$leg] nix path-info 未命中"
      return 1
    fi
    if [ "$PULL" = "1" ]; then
      if [ "$SYSTEM_CONFIG" = "1" ]; then
        # daemon store：验证「机器当前配置本身」的端到端体验（root，或固化部署后的普通用户）
        if nix copy --from "$url" "$rp" >/dev/null 2>&1; then
          if nix store verify --no-trust "$rp" >/dev/null 2>&1; then
            echo "  [$leg] 拉取（daemon store）+ nix store verify ✓"
          else
            echo "  [$leg] 拉取后 verify 失败"
            return 1
          fi
        else
          echo "  [$leg] nix copy --from 失败（daemon store 拒绝：若你不是 trusted user，CLI 公钥覆盖会被 daemon 忽略——改用默认模式（隔离 store）、sudo，或等 docs/20 §20.3 固化部署）"
          return 1
        fi
      else
        # 隔离 store：不经 daemon，任何用户可用，显式公钥生效；只验证可拉性，不装进系统
        local iso="local?root=$ISO_ROOT"
        if nix copy --from "$url" --to "$iso" "${NIX_OPTS[@]}" "$rp" >/dev/null 2>&1; then
          if nix store verify --store "$iso" --no-trust "$rp" >/dev/null 2>&1; then
            echo "  [$leg] 拉取（隔离 store $ISO_ROOT）+ nix store verify ✓"
          else
            echo "  [$leg] 拉取后 verify 失败"
            return 1
          fi
        else
          echo "  [$leg] nix copy --from 失败"
          return 1
        fi
      fi
    fi
    return 0
  }

  hit=0
  case "$TARGET" in
    stable)   check_leg stable   && hit=1 ;;
    unstable) check_leg unstable && hit=1 ;;
    both)     check_leg stable   && hit=1
              check_leg unstable && hit=1 ;;
  esac
  [ "$hit" = "1" ] || { echo "  → 未在任何目标缓存通过验证" >&2; fail=1; }
done

[ "$fail" = "0" ] && echo "VERIFY-PULL OK（$# 个路径，目标=$TARGET，pull=$PULL，system-config=$SYSTEM_CONFIG）" \
                  || { echo "VERIFY-PULL FAIL" >&2; exit 1; }
