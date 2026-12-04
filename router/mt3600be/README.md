# GL-MT3600BE 原厂 OP25 风格化

适配基线是 GL-MT3600BE（Beryl 7）4.11.0 beta2-1204，OpenWrt 25.12-SNAPSHOT、Linux 6.12.94、APK 3.0.5。其他 OP25 构建需要重新验证。此包使用固件自己的包管理器安装在内置可写层。

## GlInjector 原版登录与壁纸上传

v1.4.1 提供基于作者 GlInjector 3.0.7 的 r11 安装包。登录、美化页面及个性化设置沿用原版，壁纸上传由独立的文件处理程序校验。选择原版后，运行全套安装或更新 LuCI 修复会保留这一选择。

在已解压的发行包中运行 `sh install.sh glinjector-upstream`。在美化页输入密码后点击「LuCI」，浏览器沿用当前协议、主机和端口。HTTP 80 进入同源的 80，HTTPS 443 进入同源的 443。原作者将管理员账号和密码放进同源请求的查询参数。HTTP 登录会明文传输，记录完整请求 URL 的日志可能保存密码。直接访问 8080 可使用 LuCI 自带的登录表单。

如果已经安装过 r10 候选版，升级时用 `GLINJECTOR_PREVIOUS_APK=/tmp/glinjector-3.0.7-r10.apk sh install.sh glinjector-upstream` 指定自己的旧包。安装器核对旧包哈希后才开始升级，用它恢复失败的事务。已从 r9 迁移的设备会继续保留最初的恢复记录，可运行 `sh install.sh rollback-glinjector` 恢复迁移前的插件及页面。

[作者发布的 IPK](https://github.com/VMatrices/glinjector/releases/tag/v3.0.7) · [登录按钮源码](https://github.com/VMatrices/glinjector/blob/7f0a391b3b2ece190c4fdc97dca11ed2efa838e5/views/src_core/core.js)

## 选择你想改变的界面

更新前可用 `df -h /tmp /overlay` 查看余量。包含两套核心的完整归档和解压目录会同时占用临时内存；两个核心解压后合计约 114 MiB。安装到默认路径时还要在内部可写存储中预留空间，以便完整写好新文件后替换旧文件。4 GB 运行内存不会增加板载闪存容量。空间不足时可在释放空间后重新执行。

v1.4.0 随包携带 PassWall2 26.12.1-1、Geoview 0.2.9、Xray 26.11.9、sing-box 1.14.7。后三者是 Cortex-A53/ARM64 可运行的构建。首次安装仍会从签名仓库取得缺失的系统依赖和 Geo 数据。可以在解压目录运行 `(cd personal/packages && sha256sum -c SHA256SUMS)` 独立核对。[组件来源与授权](build/THIRD-PARTY.md)

| 使用场景 | 操作 |
| --- | --- |
| 全新安装 | `sh install.sh all` 安装组件、平台目录和适用的 DNS 补丁。通过 LuCI 输入自己的节点订阅，选择一个实际可用的节点作为 sing-box CN 分流的默认出口。透明代理需要自行启用。 |
| 开始订阅规则 | 在 CN 分流正常运行后执行 `sh install.sh rules-subscribe`。首次安装会预演并载入公开策略，日后每天 10:47、22:47 检查。现有分组、出口选择受到校验。改用全局或直连时，计划任务延后。 |
| 调整平台 | 「服务 → 平台出站目录」中搜索服务。同一平台的子服务排在一起，每行单独选择，Steam 的大陆和全球下载各有一项。完成选择后保存应用。全新安装默认使用已选出口，YouTube 可单独改用自己的 HY2。 |
| 只更新目录或恢复旧界面 | `sh install.sh rule-tools`、`sh install.sh uninstall-rule-tools`。撤销本次安装的工具和定时任务时，当前网络使用的规则数据与节点选择保留。已装旧工具的机器会复原原工具。 |
| 检查或回退规则发布 | `sh /usr/libexec/routing-rules/update-release.sh check` 预演。用 `rollback-check` 预演上一版，`rollback` 执行并暂停跟踪最新，`resume` 恢复跟踪。首次订阅后只有一个版本，需等第二次成功更新后才有可回退版本。 |
| DNS 优化 | `sh install.sh dns-fix` 安装远程解析有界回退和默认远程缓存。仅支持此页注明的固件 build 1204、PassWall2 生成器和 sing-box 1.14.7。直连 DNS 使用 PassWall2 里已有配置，配合原厂 ADG 时应指向已有 ADG 入口。两层文件在下一次重载 PassWall2 后生效。使用 `sh install.sh uninstall-dns-fix` 恢复原生成器。 |
| 主机名映射 | `sh install.sh hosts-fix` 补齐原厂菜单缺少的页面，`sh install.sh uninstall-hosts-fix` 单独卸载。 |
| GL 登录页 → LuCI | 已有 v1.3.0 的设备执行 `sh install.sh gl-login-fix`，重新打开 GL 登录页，输入管理员密码，点击「LuCI」。普通「登录」仍进入 GL 面板。用 `sh install.sh uninstall-gl-login-fix` 单独恢复旧按钮。 |

r9 适配版的按钮在 GL 使用默认管理端口时，把密码表单提交给本机的 HTTPS LuCI。第一次使用的浏览器若提示证书不受信任，先单独访问自己的路由器 HTTPS LuCI（默认 `https://192.168.8.1:8443/cgi-bin/luci/`），核对设备和证书指纹后在浏览器中信任该证书。再回到 GL 登录页，重新加载后输入密码。通过自定义管理端口或反向代理访问时，请在 LuCI 页面完成登录。从 HTTP 入口点击时，LuCI 在新的 HTTPS 标签页打开；如浏览器拦截弹窗，可直接从 HTTPS 入口登录。日常登录建议从已信任 HTTPS 的 GL 管理页开始，这样输入密码的页面也能验证来源。

安装器保留自定义核心路径和原有的同版、较新版本。首次安装由软件源新带入同版 sing-box 时，安装器采用发行包已校验的核心。在默认路径补齐可执行文件后，APK 数据库记录的版本可能与程序版本不同，后续包管理器升级也可能替换该文件。实际版本以 `sing-box version` 和 `xray version` 为准。订阅地址、节点密钥、登录信息及路由器配置需要由机主自行备份和恢复。

已经订阅规则的设备运行 `sh install.sh rule-tools` 即可更新下载器。它先直连公开的 GitHub 规则仓库，连接失败或收到损坏内容时，尝试 PassWall2 已开启的本机 SOCKS 端口。两条路径使用相同的 HTTPS、发布清单和文件校验。都失败时本轮结束，现用规则继续服务，下次计划任务重新尝试。[通用规则发布](https://github.com/Ghostdehole/routing-rules/releases)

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

## PassWall2 无法启动时恢复本地规则

大文件的下载时限按公布的大小计算，最长 30 分钟。持续 30 秒低于 1 KiB/s 时提前尝试下一条路径。回退后重新跟踪最新版本时，更新器先查询 GitHub 的正式发布，再复用清单、长度和 SHA-256 均吻合的本地文件。

在路由器终端执行 `sh /usr/libexec/routing-rules/update-release.sh rollback-check` 验证本机留存的上一版。预演成功后，运行 `sh /usr/libexec/routing-rules/update-release.sh rollback`。恢复会重新校验配置、运行中的核心和实际发布文件，成功后暂停自动跟踪。网络恢复且准备再次升级时执行 `sh /usr/libexec/routing-rules/update-release.sh resume`。首次安装只有一份数据时，还没有本地上一版可用。

规则更新会对照上一次发布的策略，合入新条件、顺序和默认值，并保留你指定的出口及自定义规则。相同版本的订阅也会检查平台目录和缓存。DNS 补丁只适用于已核对的程序版本。升级后的陌生生成器会让全套安装跳过该项，单独安装可查看原因。主机名映射可以在同一行填写多个以空格分开的名称。

使用原生 HTTP LuCI 的设备仍可直接访问 `http://192.168.8.1:8080/cgi-bin/luci/`。此入口直接提交至 LuCI，适用于受信任的局域网。

## 从电脑传入发行包

1. 在电脑上下载 `mt3600be-op25-1.4.1.tar.gz` 和同页 `SHA256SUMS`。可在 Windows 用 `Get-FileHash .\mt3600be-op25-1.4.1.tar.gz -Algorithm SHA256` 核对文件。将压缩包通过局域网传到路由器的 `/tmp`。
2. 在路由器的 SSH 终端依次执行以下命令。选择安装操作需要 root。

```sh
cd /tmp
tar -xzf mt3600be-op25-1.4.1.tar.gz
sh mt3600be/install.sh check
sh mt3600be/install.sh
```

[下载发行包和校验清单](https://github.com/Ghostdehole/gl-inet-onescript/releases/tag/mt3600be-op25-v1.4.1)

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

Argon 使用上游发布的 APK。GlInjector 采用 v3.0.7 的文件，重新构建为此 fork 的原生 APK `3.0.7-r9`。改动涵盖壁纸和网页文件处理、独立 LuCI 登录、保留原厂网页嵌入策略以及卸载时对自定义主页的保护。发行包内五个本地 APK 在使用前逐个校验 SHA-256，允许安装已校验本地包的步骤禁用网络软件源。[GlInjector 构建代码和补丁](build/glinjector/) · [Argon 上游](https://github.com/jerrykuku/luci-theme-argon/releases/tag/v3.2.0)

iStore 和 QuickStart 的版本跟随 iStore 签名源。安装器对初次信任的 iStore 官方公钥校验摘要；商店本身会安装自己的公钥和兼容源。QuickStart 使用适合此机型的通用 ARM64 用户态包，在主架构 `aarch64_cortex-a53` 之外需要 `aarch64_generic`。它提供网络与磁盘向导，并会拉取磁盘管理依赖。校园网加 F50 的场景可以保留已有网络配置，首次验收先检查校园出口，再安装透明代理。

**QuickStart 首页。** 0.13.0-r1 会请求基础索引旁的 `packages.adb.asc` 判断软件源状态。GL 的 APK 索引使用内嵌签名。适配版让 QuickStart 对当前配置的基础索引 `packages.adb` 进行实际下载与验证。下载失败、内容无效或签名验证失败时，首页仍会报错。修复作用于 QuickStart 的服务进程；已有的首页模块选择保存在原位置。[上游探测逻辑](https://github.com/istoreos/quickstart/blob/main/backend/service/network-online.go#L111-L184)

**PassWall2 和 sing-box。** 安装器使用带 `@passwall` 标签的 OpenWrt 25.12 Cortex-A53 签名源。系统包和内核依赖由 GL 固件源提供。已安装用户保留原有节点和服务开关。此选项需要足够的板载空间和可达的软件源。以后启用透明代理时，应按自己的节点、DNS 和出口配置分别验证；安装成功只能说明管理界面与核心已经就绪。[PassWall2 软件源说明](https://github.com/Openwrt-Passwall/openwrt-passwall2#-add-passwall2-apk-repository-recommended)

正常使用内置存储时，GL 后台「系统 → 重置固件 → 删除全部并重启」可清除新增应用、配置及校园守护。电脑和 USB 盘上的文件单独保管。[GL 官方恢复出厂说明](https://docs.gl-inet.com/router/en/4/interface_guide/reset_firmware/)

## 验证范围

仓库包含离线安装回归和隔离 ARM64 测试。后者按固定 SHA-256 解包原厂固件，使用它自己的 APK、签名源、UCI、Lua 和 nixio，检查四个组件的安装与重复运行、原厂页面应用、壁纸上传。软件包安装钩子及服务启动在这项测试中关闭。实物路由器上的浏览器、事件服务、无线和校园网认证需要现场验收。[验证工作流](../../.github/workflows/mt3600be.yml)
