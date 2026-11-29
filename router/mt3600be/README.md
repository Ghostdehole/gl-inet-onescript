# GL-MT3600BE 原厂 OP25 风格化

适配基线是 GL-MT3600BE（Beryl 7）4.11.0 beta2-1204，OpenWrt 25.12-SNAPSHOT、Linux 6.12.94、APK 3.0.5。其他 OP25 构建需要重新验证。此包使用固件自己的包管理器安装在内置可写层。

## 选择你想改变的界面

| 命令 | 用途 |
| --- | --- |
| `check` | 只读检查机型、GL 版本、APK 架构、LuCI 和组件状态。 |
| `luci-fixes` | 更新接口、信道、防火墙和视图缓存适配。系统已安装 QuickStart 时也更新其菜单补丁。 |
| `interfaces-fix` | 打开 LuCI「网络 → 接口」时保留两项原厂蜂窝 IPv6 绑定，状态以只读方式显示。 |
| `channel-fix` | 在「状态 → 信道分析」显示本机无线接口、频率和信道。手动点击「重新扫描」才查询附近网络。 |
| `firewall-view-fix` | 识别原厂 MAC 黑名单兼容规则，保留其他旧规则的告警。 |
| `view-cache-fix` | 为受适配的 LuCI 页面更新浏览器资源标识，并为防火墙页提供只读的旧后端状态。 |
| `quickstart-menu-fix` | 已经安装 QuickStart 时，单独修复重启后的首页、网络向导和 Argon 侧栏顺序。 |
| `uninstall-quickstart-menu-fix` | 单独撤销首页与侧栏补丁，恢复安装前的菜单行为。 |
| `uninstall-interfaces-fix`、`uninstall-channel-fix`、`uninstall-firewall-view-fix`、`uninstall-view-cache-fix` | 单独恢复所选原厂页面或缓存策略。 |
| `glinjector` | 美化 GL 原厂管理页面。安装后在「系统 → 个性化」应用配置。LuCI 快捷入口使用 LuCI 自己的登录流程。 |
| `argon` | 在 LuCI 安装 Argon 3.2.0、同版设置兼容包和简体中文。 |
| `istore` | 从签名源安装 iStore 应用商店。 |
| `quickstart` | 安装 QuickStart 首页和网络向导，同时适配 GL 软件源检测和开机菜单。首页沿用现有的网络、磁盘卡片及布局设置。 |
| `passwall2` | 安装 PassWall2、简体中文和 sing-box。首次安装后可在 LuCI → 服务 → PassWall2 添加自己的节点。透明代理初始关闭。 |
| `all` | 安装 GlInjector、Argon、iStore、QuickStart、PassWall2 + sing-box，以及已验证版本的 LuCI 页面适配。 |

使用 LuCI 的选项需要先通过 GL 原厂后台的「系统 → 高级设置」启用 LuCI。单独使用 GlInjector 可以跳过这一步。已有其他版本 GlInjector 的设备会得到版本冲突提示。

如果你主要想美化两套后台，可以只选 `glinjector` 和 `argon`。安装 `quickstart` 或 `all` 还会启动 QuickStart 后台、注册 WAN 接口和网络重载事件，并增加一个 LuCI 首页和网络向导。校园网认证已正常运行时，保留当前 WAN、DHCP 和默认路由即可。iStore 首次启动会生成本地商店标识并重载 rpcd。原厂软件包钩子会提交 UCI 设置，安装前需要先保存或撤销管理页中尚未提交的改动。

## 从电脑传入发行包

1. 在电脑上下载 `mt3600be-op25-1.2.2.tar.gz` 和同页 `SHA256SUMS`。可在 Windows 用 `Get-FileHash .\mt3600be-op25-1.2.2.tar.gz -Algorithm SHA256` 核对文件。将压缩包通过局域网传到路由器的 `/tmp`。
2. 在路由器的 SSH 终端依次执行以下命令。选择安装操作需要 root。

```sh
cd /tmp
tar -xzf mt3600be-op25-1.2.2.tar.gz
sh mt3600be/install.sh check
sh mt3600be/install.sh
```

[下载发行包和校验清单](https://github.com/Ghostdehole/gl-inet-onescript/releases/tag/mt3600be-op25-v1.2.2)

## QuickStart 重启后跳转到状态页

QuickStart 0.12.10-r1 的 LuCI 控制器会在生成菜单时查看后台进程。刚开机时，如果 LuCI 先收到请求，它可能把「首页 → 状态」的临时跳转写进菜单索引。之后即使后台已经运行，使用这个索引仍会打开状态页。适配版让首页和网络向导的注册独立于后台进程的启动时间。

从 v1.2.1 升级时，解压新发行包后运行 `sh mt3600be/install.sh quickstart-menu-fix`。重新打开 LuCI，点击「首页」，确认能看到网络和磁盘卡片。后台刚启动时，卡片取数可能需要等候片刻。

Argon 在 `page_scripts.ut` 页面脚本加载模板中区分登录页与管理页。补丁核对主题文件的校验值，并让已登录的管理页加载排序模块。侧栏先列「首页、状态」，随后是「网络、网络向导」、可见的无线入口和 MTK，再列「服务、iStore、系统」。其他可见插件保留原有的相对顺序，「退出」位于末尾。在路由器运行以下命令可单独还原首页与排序。

```sh
sh /usr/libexec/mt3600be-quickstart-menu/install.sh uninstall
```

## 接口、信道和防火墙状态页

页面补丁按 GL-MT3600BE build 1204 和各自原件的 SHA-256 匹配。安装器在替换前保存原件，已打开的标签页需要重新载入。缓存补丁让 LuCI 生成的资源地址随页面文件变化。下面的命令可以单独恢复相应功能，无需联网。

```sh
sh /usr/libexec/mt3600be-interfaces/install.sh uninstall
sh /usr/libexec/mt3600be-channel/install.sh uninstall
sh /usr/libexec/mt3600be-firewall-view/install.sh uninstall
sh /usr/libexec/mt3600be-view-cache/install.sh uninstall
```

在「网络 → 接口」中，原厂两个蜂窝 DHCPv6 接口以只读方式显示。识别条件包括具体接口名称、指向相应父接口的 `ifname` 和缺省的 `device`。普通接口和旧网桥沿用 LuCI 的迁移判断。

在「状态 → 信道分析」中，本机信道来自 `iwinfo info`，驱动支持的频率来自 `freqlist`。两个主无线接口为 `ra0` 和 `rai0`。进入页面和切换频段只读本机状态。点击「重新扫描」才会向驱动请求附近网络。

「状态 → 防火墙」会核对 IPv4、IPv6 的规则来源和规则内容。LuCI 服务端在渲染这一页时读取 `/proc/net/ip_tables_names` 和 `/proc/net/ip6_tables_names`，浏览器使用该状态辅助判断。通过安装器选择 `firewall-view-fix` 会一并安装所需的模板适配。当唯一的兼容规则是原厂 IPv4 转发链按源 MAC 集合 `GL_MAC_BLOCK` 丢包，且已确认使用 nft 后端时，页面省略旧版规则提示。出现其他规则、真正的旧后端规则或无法确认的检测结果时，页面保留提醒。补丁只读取状态，实际规则继续由 GL 和 fw4 管理。

## 软件来源和实际改动

Argon 使用上游发布的 APK。GlInjector 采用 v3.0.7 的文件，重新构建为此 fork 的原生 APK `3.0.7-r9`。改动涵盖壁纸和网页文件处理、独立 LuCI 登录、保留原厂网页嵌入策略以及卸载时对自定义主页的保护。发行包内四个本地 APK 在使用前逐个校验 SHA-256，允许安装已校验本地包的步骤禁用网络软件源。[GlInjector 构建代码和补丁](build/glinjector/) · [Argon 上游](https://github.com/jerrykuku/luci-theme-argon/releases/tag/v3.2.0)

iStore 和 QuickStart 的版本跟随 iStore 签名源。安装器对初次信任的 iStore 官方公钥校验摘要；商店本身会安装自己的公钥和兼容源。QuickStart 使用适合此机型的通用 ARM64 用户态包，在主架构 `aarch64_cortex-a53` 之外需要 `aarch64_generic`。它提供网络与磁盘向导，并会拉取磁盘管理依赖。校园网加 F50 的场景可以保留已有网络配置，首次验收先检查校园出口，再安装透明代理。

**QuickStart 首页。** 0.13.0-r1 会请求基础索引旁的 `packages.adb.asc` 判断软件源状态。GL 的 APK 索引使用内嵌签名。适配版让 QuickStart 对当前配置的基础索引 `packages.adb` 进行实际下载与验证。下载失败、内容无效或签名验证失败时，首页仍会报错。修复作用于 QuickStart 的服务进程；已有的首页模块选择保存在原位置。[上游探测逻辑](https://github.com/istoreos/quickstart/blob/main/backend/service/network-online.go#L111-L184)

**PassWall2 和 sing-box。** 安装器使用带 `@passwall` 标签的 OpenWrt 25.12 Cortex-A53 签名源。系统包和内核依赖由 GL 固件源提供。已安装用户保留原有节点和服务开关。此选项需要足够的板载空间和可达的软件源。以后启用透明代理时，应按自己的节点、DNS 和出口配置分别验证；安装成功只能说明管理界面与核心已经就绪。[PassWall2 软件源说明](https://github.com/Openwrt-Passwall/openwrt-passwall2#-add-passwall2-apk-repository-recommended)

正常使用内置存储时，GL 后台「系统 → 重置固件 → 删除全部并重启」可清除新增应用、配置及校园守护。电脑和 USB 盘上的文件单独保管。[GL 官方恢复出厂说明](https://docs.gl-inet.com/router/en/4/interface_guide/reset_firmware/)

## 验证范围

仓库包含离线安装回归和隔离 ARM64 测试。后者按固定 SHA-256 解包原厂固件，使用它自己的 APK、签名源、UCI、Lua 和 nixio，检查四个组件的安装与重复运行、原厂页面应用、壁纸上传。软件包安装钩子及服务启动在这项测试中关闭。实物路由器上的浏览器、事件服务、无线和校园网认证需要现场验收。[验证工作流](../../.github/workflows/mt3600be.yml)
