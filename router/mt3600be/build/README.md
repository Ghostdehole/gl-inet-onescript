# MT3600BE 界面组件的来源与复核

本目录针对 GL‑MT3600BE 4.11.0 beta2 build 1204、OpenWrt APK 包管理器。GL 主界面使用 GlInjector。Argon 用于单独安装的 LuCI。使用 GL 面板中「系统 → 高级设置」启用 LuCI 后，固件的 Web 安装流程默认开放 HTTP 8080、HTTPS 8443。手工修改过端口时，请使用实际地址。

| 文件 | 来源与许可 | 安装内容 |
| --- | --- | --- |
| glinjector-3.0.7-r11.apk | VMatrices v3.0.7 与本仓库的 GPLv3 壁纸上传保护 | 原版登录脚本逐字节核对。个性化页面的上传部分使用独立临时文件。 |
| luci-theme-argon-3.2.0-r1.apk | Jerrykuku 的 v3.2.0 官方 APK。项目注明 Apache-2.0、MIT | LuCI 主题与主题设置 |
| luci-app-argon-config-3.2.0-r1.apk | 同次上游发布 | 旧主题设置包名的兼容包 |
| luci-i18n-argon-config-zh-cn-3.2.0-r1.apk | 同次上游发布 | 主题设置简体中文翻译 |

完整的上游源代码及发行文件见 [GlInjector v3.0.7 源码](https://github.com/VMatrices/glinjector/tree/v3.0.7)、[GlInjector 发布记录](https://github.com/VMatrices/glinjector/releases/tag/v3.0.7)、[Argon v3.2.0 源码](https://github.com/jerrykuku/luci-theme-argon/tree/v3.2.0)、[Argon 发布记录与 APK 摘要](https://github.com/jerrykuku/luci-theme-argon/releases/tag/v3.2.0)。随附的 LICENSE.glinjector 和 LICENSE.argon 来自各自发布标签。

### r11 的原版登录与上传

r11 保留原作者的登录脚本和安装钩子。个性化页面先为登录页或首页申请独立上传编号，选择图片后由 GL 的上传接口接收。保存图片前检查文件身份、JPEG、PNG、APNG 或 GIF 的格式特征和 5 MiB 大小上限。原作者的设置读取和保存函数继续使用，外层先验证保存参数是 JSON 对象。

### 构建并复核

在一次性 Linux x86_64 环境以 root 运行以下命令，文件归属与固件一致。构建器从作者发行下载固定 SHA-256 的 `glinjector_3.0.7-8_all.ipk`，并使用固定版 Alpine `apk.static`。已下载这两个输入时可添加 `--inputs DIR`。

```sh
sudo python3 router/mt3600be/build/glinjector-upstream/pack.py
sudo python3 router/mt3600be/build/glinjector-upstream/verify.py
(cd router/mt3600be/assets && sha256sum -c SHA256SUMS)
```

1. 构建器将相同输入打包两次，逐字节比较结果。生成的 `glinjector-3.0.7-r11.apk` 的 SHA-256 为 `976d78b626249ec960fcd280aeeb27990d2960d7cee9e6b6ab42e958f7b24dc4`。
2. 校验器提取 APK 的 16 个文件，逐个核对内容、路径、权限及归属。作者原有 14 个文件中，10 个在原位置保持字节一致，包括登录脚本 `/etc/glinjector/core.js`。另四处改动是上传 RPC、允许写入的临时路径、RPC 参数校验和个性化页面的上传传输。新增的两个内部模块分别包含作者的设置读写函数和独立图片处理实现。
3. 安装、升级、卸载前的原作者钩子分别映射为 APK 的 `post-install`、`post-upgrade` 和 `pre-deinstall`。构建阶段核对钩子内容，安装器在实际升级前核验原页面与恢复资料。机型回归见[原厂固件工作流](../../../.github/workflows/mt3600be.yml)。

r9 的旧实现和当时的构建步骤保存在 [v1.4.1 历史标签](https://github.com/Ghostdehole/gl-inet-onescript/tree/mt3600be-op25-v1.4.1/router/mt3600be/build)。v1.4.2 发行归档中的三个 Argon 包采用作者发布的 APK，和 r11 一起列入 `assets/SHA256SUMS`。

这些 APK 通过发布对象的固定 SHA-256 校验。本仓库构建的 GlInjector 使用未签名 APK，发布时不生成或分发长期私钥。使用仓库发布版本时，要从可信版本取得校验清单，再核对 APK。

构建器与安装校验器共用仓库中的 Alpine x86_64 构建工具。其版本为 `3.0.9-r0`，SHA-256 为 `ea77b2533566e70c9566c03748199b79348010c3199ba02d97e0634cf0fa9ef7`。CI 在提取 `apk.static` 前校验完整 APK，路由器发行包不包含该工具。工具采用 GPL-2.0-only 许可。[仓库内的已校验构建工具](glinjector/apk-tools-static-3.0.9-r0.apk) · [同版本下载镜像](https://mirror.latigo.net/alpine/v3.23/main/x86_64/apk-tools-static-3.0.9-r0.apk) · [Alpine 对应打包配方](https://gitlab.alpinelinux.org/alpine/aports/-/tree/05ef6bb10e5601141779c430a88e98b2d9728e14/main/apk-tools) · [apk-tools 3.0.9 源代码](https://gitlab.alpinelinux.org/alpine/apk-tools/-/tree/v3.0.9)
