# uv 构建失败的本地修复：给 linux-raw-sys 补 loongarch64 的 FIEMAP 常量（#109）

写给第一次接触这个问题的人：先看「根因」，再看「改了什么」和「怎么验证」，最后是「什么时候可以删掉这个修复」。

## 根因

unstable 管线里 `uv`（0.13.10）构建确定性永久失败（重跑必然同样失败）。失败发生在编译
`uv-fs` 时：

```
error[E0432]: unresolved imports linux_raw_sys::ioctl::FIEMAP_EXTENT_DATA_INLINE,
FIEMAP_EXTENT_DELALLOC, FIEMAP_EXTENT_ENCODED, FIEMAP_EXTENT_LAST,
FIEMAP_EXTENT_NOT_ALIGNED, FIEMAP_EXTENT_SHARED, FIEMAP_EXTENT_UNKNOWN
```

uv 0.13.10 的 Cargo.lock 钉住 `linux-raw-sys = 0.12.1`。这个 crate 为每个架构各生成一张
ioctl 常量表（bindgen 从内核头文件生成）：其它架构的表里都有 FIEMAP 系列常量，唯独
loongarch64 的表里没有 `FIEMAP_EXTENT_*` 这组「文件区块映射（fiemap）标志位」常量
（`FS_IOC_FIEMAP` 本身在龙芯表里是有的，值 3223348747，不受影响）。缺的 7 个常量都是
内核 UAPI 里的固定值，与架构无关。

## 改了什么（不向上游提交，只修在我们仓库）

构建时把 vendored 的 `linux-raw-sys-0.12.1` 源码补齐这组常量：

- 补丁文件（文档化记录）：[`linux-raw-sys-0.12.1-loongarch64-fiemap.patch`](linux-raw-sys-0.12.1-loongarch64-fiemap.patch)，
  在 `src/loongarch64/ioctl.rs` 末尾追加 16 个常量（MAX_OFFSET/FLAG_* 4 个、FLAGS_COMPAT、
  EXTENT_* 10 个）。取值与同 crate 的 aarch64/x86_64 表逐字一致（这些表由 bindgen 从内核
  头文件生成，arch 无关）。
- 生效方式：unstable 队列里 `uv` 条目的 `expr` 改为 `pkgs.uv.overrideAttrs`，在
  `postConfigure` 阶段把这组常量追加到 `$cargoDepsCopy/linux-raw-sys-0.12.1/src/loongarch64/ioctl.rs`。
  补的是 vendored 副本，不改 uv 的 Cargo.toml/Cargo.lock，也不改 vendor 哈希。
- 为什么这样改可行：本仓库 vendor 派生（fetchCargoVendor）给每个 crate 写的
  `.cargo-checksum.json` 是空表（实测 0 条目），cargo 构建时不校验 vendored 文件内容；
  vendored 副本在构建树里可写（cargoSetupPostUnpackHook 复制并加写权限）。

## 怎么验证

1. 队列 `uv` 条目的 expr 指向修复表达式后，在笔记本按管线定向重跑：
   `python3 /srv/unstable-build/run.py --rev $(cat /etc/nix/loongarch64nix-unstable-rev) --only uv --force --retry`；
   构建日志结尾应有 `[ok] uv`，日志中能看到 `uv-fiemap-loong64` 的 echo。
2. 签名与发布：run.py 完成后产物带签名进 unstable 缓存，publish 同步到 VPS；
   公网 narinfo 应返回 HTTP 200 且签名为 `loongarch64nix-unstable-cache-1`。
3. 台式机以日常普通用户身份从 unstable 源拉取（零本地编译）并运行 `uv --version`。
4. 复查：若上游 linux-raw-sys 在 loongarch64 表里自己补上了这组常量（或 uv 升到带修复的
   linux-raw-sys 版本），把队列里 uv 的 expr 删掉恢复默认 `pkgs.uv`，本补丁目录即可移除。

## 复查条件

- 复查对象：crates.io 的 linux-raw-sys 源码，文件 `src/loongarch64/ioctl.rs` 里是否出现
  `FIEMAP_EXTENT_LAST`。
- 复查时机：每次 unstable 管线更新 uv 版本时顺带看一眼；看到即换上游版本并删除本修复。
