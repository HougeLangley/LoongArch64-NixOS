# Nix 包管理器设置 + Nix4Loong 龙架构二进制缓存
#
# 背景：Nix 官方的 cache.nixos.org 只有 x86_64 / aarch64 的预构建包。
# 龙架构（loongarch64-linux）的预构建包来自 Nix4Loong 社区缓存（中山大学 Matrix 提供，
# 南京大学有镜像），配上以后绝大多数包直接下载、不用在本机从源码编译。
#
# 参考：https://nix4loong.cn/en/usage    https://wiki.nixos.org/wiki/NixOS_on_LoongArch
{
  nixpkgs, # 来自 flake.nix 的 specialArgs：锁定版本的 nixpkgs 输入
  ...
}:

{
  nix.settings = {
    # 新版命令行工具和 flake（nix build / nixos-rebuild --flake 需要）
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    # 自动去重（硬链接）相同文件，省磁盘
    auto-optimise-store = true;

    # 「查不到某路径」的负缓存只留 60 秒（#94）。默认 3600 秒：产物刚发布后，谁先查过谁就
    # 在一小时内一直拿到「路径无效」，看起来像缓存坏了。取 60 而不是 0 的理由：本机每次
    # 构建都会拿上游没有的路径问一遍我们的缓存，负缓存把这些询问留在本地；设 0 会让每次
    # 本地构建都为这批路径付出 VPS 往返（慢且没必要），60 秒把陈旧窗口压到一分钟以内即可。
    narinfo-cache-negative-ttl = 60;

    # 额外的二进制缓存（保留官方 cache.nixos.org 之外再追加，不替换）
    extra-substituters = [
      "https://cache.nix4loong.cn" # Nix4Loong 主站
      "https://mirrors.nju.edu.cn/nix4loong/store" # 南京大学镜像，国内直连快
      # 本项目自己的二进制缓存（龙芯笔记本 3A6000 打包机签名构建，经分发服务器 HTTPS 提供；docs/13）
      # 排在上游之后：先问上游有没有，再问我们。上游没有的（LibreOffice、telegram、工具链、系统装配等）从这里拿。
      "https://loongarch64nix.homebrewloongarch64.site/cache"
      # 本项目的 unstable 源（#67/#84）：loong-master 滚动包与自定义产物（chromium/内核/DSH 等）的先行源，
      # 独立签名密钥、可与 stable 分别吊销；台式机零本地编译拉取即时更新产物走这里（docs/15、docs/20）。
      "https://loongarch64nix.homebrewloongarch64.site/cache-unstable"
    ];
    # 缓存签名公钥。只认 -2：Nix4Loong 于 2026-11-10 轮换了密钥，旧的 -1 已作废。
    extra-trusted-public-keys = [
      "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk="
      # 本项目缓存的签名公钥（私钥只在笔记本打包机上；docs/13 §13.1）
      "loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
      # unstable 源的签名公钥（与 stable 独立；docs/15 §15.5）
      "loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U="
    ];
  };

  # `nix shell nixpkgs#<包名>` 这类命令里的 "nixpkgs" 指向本 flake 锁定的龙芯 nixpkgs，
  # 而不是 Nix 默认注册表里的上游 NixOS/nixpkgs（后者对龙芯支持不全）。
  nix.registry.nixpkgs.flake = nixpkgs;

  # 本配方完全用 flake，不用 channel（nix-channel）：避免两套 nixpkgs 来源打架。
  nix.channel.enable = false;

  # 每天自动清理 7 天前的旧代次（#63：收紧节奏防硬盘装满；台式机已 boot 固化生效）
  nix.gc = {
    automatic = true;
    dates = "daily";
    options = "--delete-older-than 7d";
  };
}
