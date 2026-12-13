# ccache 守卫：被 ccache wrapper 的 extraConfig source（每次编译前执行）。
# 默认沙箱里 /srv 不可见/不可写时，ccache 会以 "ccache: error: Permission denied" 让编译失败；
# 这里检测缓存目录不可用就 CCACHE_DISABLE=1，让 ccache 退化为普通编译器，构建不中断。
: "${CCACHE_DIR:=/srv/chromium-ccache}"
if ! mkdir -p "$CCACHE_DIR" 2>/dev/null || [ ! -w "$CCACHE_DIR" ]; then
  export CCACHE_DISABLE=1
fi
