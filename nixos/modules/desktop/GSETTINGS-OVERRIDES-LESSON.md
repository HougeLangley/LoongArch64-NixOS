<!--
内部记录（不外发、不作为 upstream issue）。2026-12-12。
背景：曾误判 NIX_GSETTINGS_OVERRIDES_DIR 机制空转并起草过 issue；经白砚在台式机（glib 2.90.1，带 NixOS patch）重做对照证伪——机制本身可用，真正原因是我们的覆盖文本分组写法错误（用了 dconf 数据库的斜杠路径，而非 schema id 的点分形式）。本页替换原 issue 草稿，留作内部记录。
-->

# 内部记录：extraGSettingsOverrides「空转」的真实根因与教训

## 真实根因

写入 `services.desktopManager.gnome.extraGSettingsOverrides` 的覆盖文本用了 **dconf 数据库的分组写法**（斜杠路径，如 `[org/gnome/desktop/interface]`）；GSettings 覆盖文件（`.gschema.override`）要求的是 **schema id 的点分写法**（如 `[org.gnome.desktop.interface]`）。分组名对不上任何 schema，`glib-compile-schemas` 在编译时**静默忽略**这些段——覆盖从未生效。机制本身（`NIX_GSETTINGS_OVERRIDES_DIR` 运行时挂接）在 glib 2.90.1 上工作正常。

## 对照实验（白砚 08:31–08:38，台式机 glib 2.90.1，全部只读）

可照跑的完整步骤（工具位置：`glib-compile-schemas` 在 glib 的 dev 输出、`gsettings` 在 bin 输出；必须用 NixOS 自带的那份带补丁的 glib）：

```bash
mkdir -p upstream-share/glib-2.0/schemas overrides-share/glib-2.0/schemas
cat > upstream-share/glib-2.0/schemas/org.example.test.gschema.xml <<'EOF'
<schemalist>
  <schema id="org.example.test" path="/org/example/test/">
    <key name="demo-key" type="s"><default>'upstream-default-value'</default></key>
  </schema>
</schemalist>
EOF
glib-compile-schemas upstream-share/glib-2.0/schemas/
cp upstream-share/glib-2.0/schemas/org.example.test.gschema.xml overrides-share/glib-2.0/schemas/
printf '[org.example.test]\ndemo-key=\x27overridden-value\x27\n' > overrides-share/glib-2.0/schemas/org.example.test.gschema.override
glib-compile-schemas overrides-share/glib-2.0/schemas/
```

三组读回（各带自己的环境变量）：

```bash
# ① 仅上游源（XDG_DATA_DIRS 只指上游）：
GSETTINGS_BACKEND=keyfile XDG_DATA_DIRS=$PWD/upstream-share \
  gsettings get org.example.test demo-key        # -> 'upstream-default-value'
# ② 上游 + NIX_GSETTINGS_OVERRIDES_DIR（机制生效）：
GSETTINGS_BACKEND=keyfile XDG_DATA_DIRS=$PWD/upstream-share \
  NIX_GSETTINGS_OVERRIDES_DIR=$PWD/overrides-share/glib-2.0/schemas \
  gsettings get org.example.test demo-key        # -> 'overridden-value'
# ③ 仅 OVERRIDES_DIR、不给上游（机制独立生效）：
GSETTINGS_BACKEND=keyfile \
  NIX_GSETTINGS_OVERRIDES_DIR=$PWD/overrides-share/glib-2.0/schemas \
  gsettings get org.example.test demo-key        # -> 'overridden-value'
```

真机第 56 代覆盖包：NixOS 自带的点分写法段（壁纸）生效；我们写的斜杠写法段（主题键）读回默认。把斜杠改点分重新编译再读：`gtk-theme`、`color-scheme`、电源两键全部生效。

## 我方实验误判的原因

第一次三组对照跑在宿主机（aarch64）：宿主机的 `gsettings` 链接的 `libgio-2.0.so.0.9000.2` **不含 NixOS patch**（`strings` 无 `NIX_GSETTINGS_OVERRIDES_DIR`）——在无 patch 的 glib 上测「patch 机制」，实验组必然读回默认，由此误判「机制失效」。教训：测某机制前先确认实验环境的构建带该机制（`strings libgio | grep NIX_GSETTINGS_OVERRIDES_DIR`）。

## 后续状态

`gnome.nix` 的注释与 `docs/17` 已按此结论更正（「那段配置因分组写法错误从未生效；机制本身可用，写法必须用 schema id」）。昨晚删除那段配置的那次改动可保留（它和 Human 自己的设置逐键相同，删除零影响）；如 Human 希望新账号默认带这套主题与扩展，按 schema id 写法加回即可生效（可选项）。
