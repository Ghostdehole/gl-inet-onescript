# MT3600BE 界面组件的来源与复核

本目录针对 GL‑MT3600BE 4.11.0 beta2 build 1204、OpenWrt APK 包管理器。GL 主界面使用 GlInjector。Argon 用于单独安装的 LuCI。使用 GL 面板中「系统 → 高级设置」启用 LuCI 后，固件的 Web 安装流程默认开放 HTTP 8080、HTTPS 8443。手工修改过端口时，请使用实际地址。

| 文件 | 来源与许可 | 安装内容 |
| --- | --- | --- |
| glinjector-3.0.7-r9.apk | VMatrices 3.0.7 发布物，加本仓库的 GPLv3 修改 | GL 登录页、导航和外观定制页。r9 是本仓库修订号 |
| glinjector-3.0.7-r11.apk | VMatrices v3.0.7 与本仓库的 GPLv3 壁纸上传保护 | 原版登录脚本逐字节核对。个性化页面的上传部分使用独立临时文件。 |
| luci-theme-argon-3.2.0-r1.apk | Jerrykuku 的 v3.2.0 官方 APK。项目注明 Apache-2.0、MIT | LuCI 主题与主题设置 |
| luci-app-argon-config-3.2.0-r1.apk | 同次上游发布 | 旧主题设置包名的兼容包 |
| luci-i18n-argon-config-zh-cn-3.2.0-r1.apk | 同次上游发布 | 主题设置简体中文翻译 |

完整的上游源代码及发行文件见 [GlInjector v3.0.7 源码](https://github.com/VMatrices/glinjector/tree/v3.0.7)、[GlInjector 发布记录](https://github.com/VMatrices/glinjector/releases/tag/v3.0.7)、[Argon v3.2.0 源码](https://github.com/jerrykuku/luci-theme-argon/tree/v3.2.0)、[Argon 发布记录与 APK 摘要](https://github.com/jerrykuku/luci-theme-argon/releases/tag/v3.2.0)。随附的 LICENSE.glinjector 和 LICENSE.argon 来自各自发布标签。

### r11 的原版登录与上传

r11 保留原作者的登录脚本和安装钩子。个性化页面先为登录页或首页申请独立上传编号，选择图片后由 GL 的上传接口接收。保存图片前检查文件身份、JPEG、PNG、APNG 或 GIF 的格式特征和 5 MiB 大小上限。原作者的设置读取和保存函数继续使用，外层先验证保存参数是 JSON 对象。

### r9 的安装与使用

- 新包安装时登记插件、菜单、上传规则、UCI 默认配置和前端资源。其中没有安装后钩子。首次启用外观时，在 GL 定制页点击保存，RPC 更新 /etc/config/glinjector、/www/js/glinjector-local.js，并在当前 /www/gl_home.html 的 GL 入口脚本前插入一个带版本参数的标签。
- 默认 LuCI 导航按钮打开独立登录页。GL 密码仅交给 GL 自己的登录流程。原厂的防嵌入响应头继续生效。其他站点是否允许内嵌由相应站点控制。
- 点击上传背景时，RPC 在内存文件系统 /var/run 先创建一个独占的临时文件，GL 上传端点写入此文件。每个对话框使用独立编号。空闲超过十分钟的遗留文件在下一次准备上传时清理，允许同时存在最多八个待处理文件。RPC 接受最大 5 MiB 的 JPEG、PNG/APNG、GIF，根据文件头确定后缀，再写入 /www/upload/glinjector-bg_login.* 或 glinjector-bg_home.*。固件的固有上传服务先收取文件，RPC 的 5 MiB 限制发生在持久化之前。原厂根文件系统中 /etc/init.d/boot 创建 /var/run，nginx 配置指定 nobody:nogroup，/etc/group 包含 nogroup。插件检查该目录属于 root 且组和其他用户均无写权限，再为该单个临时文件授予 nogroup 写权限。
- 卸载钩子清理本插件添加的 HTML 标签、生成的 JS 和锁文件。个人背景文件位于 overlay，重启会清空未完成的临时上传。GL 软件包库启动、网页服务和系统通用访问控制均由原固件管理。保留配置刷机时，插件登记了六个明确的背景文件路径。
- UI 提供的地区菜单和风扇范围设置会改变界面的显示选项。后续在厂商的设置页另行保存时，由厂商处理该操作。应将风扇、无线地区等运行参数与主题设置分开评估。此 APK 的后端和钩子未调用分区工具、Factory 接口或启动器写入操作。

### 构建并复核

在一次性的 Linux x86_64 环境使用 Python 3 和 root 文件所有者运行，输入如下。联网只用于下载公开上游文件，支持预先下载到同一目录后传入 --inputs DIR。

~~~sh
sudo python3 router/mt3600be/build/glinjector/build.py
sudo python3 router/mt3600be/build/glinjector/verify-install.py
sudo python3 router/mt3600be/build/glinjector-upstream/pack.py
(cd router/mt3600be/assets && sha256sum -c SHA256SUMS)
~~~

1. build.py 校验三个 Argon 包与上游发布一致，随后校验上游 GlInjector IPK 和 Alpine 官方 apk-tools-static 3.0.9 的 SHA-256。构建只提取明确列出的数据文件。上游安装、卸载脚本均不会执行。
2. 构建器写入本仓库的 RPC 和卸载钩子，替换前端上传、LuCI 导航、登录处理代码，去除上游 nginx 覆盖。固定输出路径、权限与时间，再使用 apk mkpkg 生成 noarch APK v3。构建器比较两次构建的完整字节，并用 apk verify 检查四个 APK。四个文件的校验值写入 assets/SHA256SUMS。
3. verify-install.py 对独立的临时根目录执行一次真实 apk add，使用空包模拟目标依赖名称，关闭安装钩子，并比较安装后的 RPC 与源文件。此测试覆盖 APK 格式、包关系与落盘内容。真实设备上 GL 接口、Nginx、Lua/nixio 运行、LuCI 页面及射频硬件均需要在对应固件运行时验证。

这些 APK 通过发布对象的固定 SHA-256 校验。本仓库构建的 GlInjector 使用未签名 APK，发布时不生成或分发长期私钥。使用仓库发布版本时，要从可信版本取得校验清单，再核对 APK。相关工具见 [Alpine 官方 apk-tools-static](https://dl-cdn.alpinelinux.org/alpine/v3.23/main/x86_64/apk-tools-static-3.0.9-r0.apk) 与 [APK 工具源码](https://gitlab.alpinelinux.org/alpine/apk-tools)。
