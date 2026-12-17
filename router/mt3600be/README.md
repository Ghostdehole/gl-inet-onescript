# GL-MT3600BE 原厂 OP25 风格化

适配基线是 GL-MT3600BE（Beryl 7）4.11.0 beta2-1204，OpenWrt 25.12-SNAPSHOT、Linux 6.12.94、APK 3.0.5。其他 OP25 构建需要重新验证。此包使用固件自己的包管理器安装在内置可写层。

## 分流优先级

v1.6.5 修复了安装器插入规则时把微信挤到校园和广告后面的问题。受管的 CN 组先匹配自定义直连、微信、北信科与超星学习通，再处理其余教育条目、已选择的软件拦截与广告。仅修正可识别的旧布局，遇到用户自行插入的其他规则会保留它的位置。已安装设备用 sh install.sh routing-enhance 更新外围组件后，在下一次应用新规则包时迁移。

平台出站目录和 PassWall2 使用同一组选择。独立启动器从已校验的策略生成路由和 DNS，保留微信、国内通话及加密 DNS 等专门条件。原生列表看不到这些附加条件。仿冒拦截独立于广告例外，广告例外命中后继续原分流。验证器会拒绝微信晚于校园、过滤先于保护或 DNS 与路由中保护顺序颠倒的配置。

## 升级页面

v1.6.4 修复了下载中某个分片超时就要重新获取整包的问题。原生包和扩展仍先直连，再试本机代理。两条路径都没有拿到通过校验的文件，且遇到临时网络错误时，独立更新器只对该文件再试两轮，分别等待 2 秒和 5 秒。重试时建立连接的时限从 8 秒延长到 18 秒。校验条件保持不变，失败后继续使用当前规则。

适配版从 routing-rules 的同一次发布获取规则、扩展与广告例外。已有独立工具的设备使用同一包的 `sh install.sh routing-enhance` 更新独立工具，按需更新规则目录，见[分类说明](#软件与安全)。仅安装缓存补丁不会增加新功能。

仅需修复 v1.6.0 旧缓存时，用 **v1.6.5** 包执行 `sh install.sh view-cache-fix`。完整安装和 `sh install.sh routing-enhance` 也会核验页面加载补丁，即使两个服务脚本已经是最新版本。只更新这个补丁不会重启服务、切换节点或更改 DNS。单独更新缓存补丁会保留原有分流后端。

按平时的方式从 GlInjector 美化页进入 LuCI，点「服务 → 平台出站目录」。应看到「按平台」「按用途」「全部服务」「收起全部」，Google 默认折叠。再打开「分流增强」，确认能看到「PRO + TIF Mini + 秋风」和「活跃仿冒网站防护」两个独立开关。开关状态取决于已有配置。已打开的旧标签页需要重新进入或普通刷新一次，不需要清缓存。

## GlInjector 原版登录与壁纸上传

v1.6.5 统一安装 GlInjector 3.0.7-r11。**恢复出厂后，先在 GL 原厂后台「系统 → 高级设置」启用 LuCI，再运行安装器并选一次 1，或执行 `sh install.sh all`。** 首次安装会应用作者个性化页面的默认外观，重新打开 GL 首页即可看到「登录」和「LuCI」两个按钮。只需 GL 美化组件时选 5，或执行 `sh install.sh glinjector`。已经安装 r11 的设备保留机主当前的外观选择。

在美化页输入密码后点右侧「LuCI」，HTTP 80 进入同源的 80，HTTPS 443 进入同源的 443。作者的按钮通过同源查询参数传递管理员凭据，HTTP 会在局域网上明文传输，记录完整 URL 的服务也可能保存密码。点左侧「登录」进入 GL 管理面板。直接打开 `http://192.168.8.1:8080/cgi-bin/luci/` 可使用 LuCI 原生登录表单。壁纸在「系统 → 个性化」更换，支持 JPG、PNG、APNG 和 GIF，单张上限 5 MiB。

| 现有版本 | 升级与恢复 |
| --- | --- |
| 尚未安装或已有 r11 | 运行 `all` 安装全套，或用 `glinjector` 单装。已有 r11 时核验现有文件。 |
| 历史适配版 r9 | 同样运行 `glinjector` 或 `all`。安装器先获取并核验历史 r9 包，供本次升级失败时还原。离线时可从 v1.4.1 完整归档的 `mt3600be/assets/` 取出旧包，执行 `GLINJECTOR_PREVIOUS_APK=/tmp/glinjector-3.0.7-r9.apk sh install.sh glinjector`。 |
| 曾装 r10 候选 | 使用本机保留的候选包，执行 `GLINJECTOR_PREVIOUS_APK=/tmp/glinjector-3.0.7-r10.apk sh install.sh glinjector`。安装器在变更前核对旧包。 |
| 此前用 v1.4.1 创建的恢复记录 | 保存该记录与当时的完整 v1.4.1 归档；历史版本的手动恢复步骤见当时的说明。v1.6.5 的升级回退用于处理安装失败。 |

[历史 v1.4.1 的安装与回退说明](https://github.com/Ghostdehole/gl-inet-onescript/blob/mt3600be-op25-v1.4.1/router/mt3600be/README.md) · [作者发布的 IPK](https://github.com/VMatrices/glinjector/releases/tag/v3.0.7) · [登录按钮源码](https://github.com/VMatrices/glinjector/blob/7f0a391b3b2ece190c4fdc97dca11ed2efa838e5/views/src_core/core.js)

## 选择你想改变的界面

更新前可用 `df -h /tmp /overlay` 查看余量。包含两套核心的完整归档和解压目录会同时占用临时内存；两个核心解压后合计约 114 MiB。安装到默认路径时还要在内部可写存储中预留空间，以便完整写好新文件后替换旧文件。4 GB 运行内存不会增加板载闪存容量。空间不足时可在释放空间后重新执行。

v1.6.5 随包携带 PassWall2 26.12.1-1、Geoview 0.2.9、Xray 26.11.9、sing-box 1.14.9。后三者是 Cortex-A53/ARM64 可运行的构建。首次安装仍会从签名仓库取得缺失的系统依赖和 Geo 数据。可以在解压目录运行 `(cd personal/packages && sha256sum -c SHA256SUMS)` 独立核对。[组件来源与授权](build/THIRD-PARTY.md)

| 使用场景 | 操作 |
| --- | --- |
| 全新安装 | `sh install.sh all` 一次安装 r11、其他界面组件、代理组件、平台目录和独立的分流增强页。通过 LuCI 输入自己的节点订阅，选择一个实际可用的节点作为 sing-box CN 分流的默认出口。透明代理需要自行启用。 |
| 开始订阅规则 | 在 CN 分流正常运行后执行 `sh install.sh rules-subscribe`。首次安装会预演并载入公开策略，日后每天北京时间 14:00 检查。现有分组、出口选择受到校验。改用全局或直连时，计划任务延后。 |
| 调整平台 | 「服务 → 平台出站目录」中搜索服务。先看平台，再按用途查找。包括 Google 在内的分类默认折叠，搜索可以匹配平台、域名、服务和别名。每行单独选择，Steam 的大陆和全球下载各有一项。完成选择后保存应用。全新安装默认使用已选出口，YouTube 可单独改用自己的 HY2。 |
| 单独升级 | `sh install.sh routing-enhance` 一次安装分流增强、平台出站目录和更新器。旧命令 `rule-tools` 仍然可用。 |
| 检查规则发布 | 用 sh /usr/libexec/routing-rules/update-release.sh check 预演。更新前在电脑备份，激活通过后自动清理旧规则。 |
| 调整 DNS 与转发 | 在「服务 → 分流增强」检查状态、修改开关，点击「保存并应用」。[使用说明](#分流增强) |
| 主机名映射 | `sh install.sh hosts-fix` 补齐原厂菜单缺少的页面，`sh install.sh uninstall-hosts-fix` 单独卸载。 |
| GL 登录页 → LuCI | 首次装好后重新打开 GL 首页，输入管理员密码并点击「LuCI」。自定义按钮、背景及其他外观可在「系统 → 个性化」保存。 |

安装器保留自定义核心路径和原有的同版、较新版本。首次安装由软件源新带入同版 sing-box 时，安装器采用发行包已校验的核心。在默认路径补齐可执行文件后，APK 数据库记录的版本可能与程序版本不同，后续包管理器升级也可能替换该文件。实际版本以 `sing-box version` 和 `xray version` 为准。订阅地址、节点密钥、登录信息及路由器配置需要由机主自行备份和恢复。

已经订阅规则的设备运行 `sh install.sh rule-tools` 即可更新下载器。它先直连公开的 GitHub 规则仓库，连接失败或收到损坏内容时，尝试 PassWall2 已开启的本机 SOCKS 端口。两条路径使用相同的 HTTPS、发布清单和文件校验。都失败时本轮结束，现用规则继续服务，下次计划任务重新尝试。[通用规则发布](https://github.com/Ghostdehole/routing-rules/releases)

| 命令 | 用途 |
| --- | --- |
| `check` | 只读检查机型、GL 版本、APK 架构、LuCI 和组件状态。 |
| `luci-fixes` | 更新接口、主机名映射、信道、防火墙和视图缓存适配。系统已安装 QuickStart 时也更新其菜单补丁。 |
| `hosts-fix`、`uninstall-hosts-fix` | 单独安装或移除主机名映射页面。 |
| `interfaces-fix` | 打开 LuCI「网络 → 接口」时保留两项原厂蜂窝 IPv6 绑定，状态以只读方式显示。 |
| `channel-fix` | 在「状态 → 信道分析」显示本机无线接口、频率和信道。手动点击「重新扫描」才查询附近网络。 |
| `firewall-view-fix` | 识别原厂 MAC 黑名单兼容规则，保留其他旧规则的告警。 |
| `view-cache-fix` | 为接口、主机名映射、信道分析、防火墙状态、平台出站目录和分流增强生成独立的脚本地址。保留原厂其他页面缓存策略以及防火墙页的只读检测。 |
| `quickstart-menu-fix` | 已经安装 QuickStart 时，单独修复重启后的首页、网络向导和 Argon 侧栏顺序。 |
| `uninstall-quickstart-menu-fix` | 单独撤销首页与侧栏补丁，恢复安装前的菜单行为。 |
| `uninstall-interfaces-fix`、`uninstall-channel-fix`、`uninstall-firewall-view-fix`、`uninstall-view-cache-fix` | 单独恢复所选原厂页面或缓存策略。 |
| `glinjector` | 选项 5，单独安装带原版登录和壁纸校验的 r11。旧脚本中的 `glinjector-upstream` 仍指向同一安装入口。 |
| `argon` | 在 LuCI 安装 Argon 3.2.0、同版设置兼容包和简体中文。 |
| `istore` | 从签名源安装 iStore 应用商店。 |
| `quickstart` | 安装 QuickStart 首页和网络向导，同时适配 GL 软件源检测和开机菜单。首页沿用现有的网络、磁盘卡片及布局设置。 |
| `passwall2` | 安装 PassWall2、简体中文和 sing-box。首次安装后可在 LuCI → 服务 → PassWall2 添加自己的节点。透明代理初始关闭。 |
| `all` | 安装 GlInjector、Argon、iStore、QuickStart、PassWall2 + sing-box，以及已验证版本的 LuCI 页面适配。 |

使用 LuCI 的选项需要先通过 GL 原厂后台的「系统 → 高级设置」启用 LuCI。单独使用 GlInjector 可以跳过这一步。历史 r9 和 r10 的迁移条件见上表。遇到其他未知版本或无法校验的自定义文件，安装器会提示具体原因。

如果你主要想美化两套后台，可以只选 `glinjector` 和 `argon`。安装 `quickstart` 或 `all` 还会启动 QuickStart 后台、注册 WAN 接口和网络重载事件，并增加一个 LuCI 首页和网络向导。校园网认证已正常运行时，保留当前 WAN、DHCP 和默认路由即可。iStore 首次启动会生成本地商店标识并重载 rpcd。原厂软件包钩子会提交 UCI 设置，安装前需要先保存或撤销管理页中尚未提交的改动。

## 分流增强

进入 **LuCI → 服务 → 分流增强**。已安装代理的设备只需升级独立工具，无需重装主题和 PassWall2。页面上方核对生效中的 TCP 方式、规则集、路由规则与 DNS 规则。每个平台选哪个节点仍在「服务 → 平台出站目录」中设置。

1. **接入条件**。GL-MT3600BE 原厂 OP25 build 1204、PassWall2 26.12.1-r1、sing-box 1.14.7 或 1.14.9。启用客户端代理，选择 sing-box 的 CN 分流节点和可用的默认出口。路由器本机代理与 IPv6 透明代理关闭。客户端 DNS 重定向开启，直连 DNS 使用原厂 ADG 的 UDP `127.0.0.1:3053`，远程 DNS 使用经默认代理连接的 `https://1.1.1.1/dns-query`。请确认 ADG 正在监听、局域网客户端可上网。工具不会自动替你启用这些服务。全局、直连、Xray 或其他 ACL 不显示为增强策略已生效。
2. **载入规则**。首次订阅可点「安装规则」，已有规则时点「更新并应用」。仓库在北京时间 13:30 计划构建。路由器默认在北京时间 14:00 检查，未发布或网络故障时 14:15、14:30 重试，之后每小时补查。开机约 90 秒后等待网络和主分流就绪，漏更就补取。14:00 前补上一次到期批次，同一批次校验成功后重启也会跳过重复下载。等待期间不占更新锁。激活失败自动回退，同一失败版本停止自动激活。自定计划和手动暂停优先。也可使用 `sh install.sh rules-subscribe`。下载器只消费 [routing-rules](https://github.com/Ghostdehole/routing-rules) 的现成发布。发布端保留原有 Geo、SRS、策略和目录接口，设备校验同版清单、压缩包及每个规则文件。缓存和解包在 `/tmp`，成功验收后只保留当前规则及其必要的到期替代分片。断电后缓存用已校验的本地发布重建。
3. **修改策略**。开关只修改草稿。「撤销」放弃草稿，「恢复默认」还需点击「保存并应用」。保存前使用本机 sing-box 预检，短时重载 PassWall2，再核验进程、转发、策略路由、微信与远程 DNS。失败时尝试还原。页面支持刷新和查看任务结果，离开页面不取消已受理的任务。版本过期、原包不匹配、有人正在应用或有未提交的 PassWall2 配置时请先核对。
4. **回退**。切换 TCP 出现问题，可在本页选择 REDIRECT 再保存。页面不可用时，经 LAN 登录后执行 `sh /usr/libexec/routing-rules/engine/control.sh redirect`。该命令保留其他选项。规则版本回退见下一节。启动保护开启时如果核心不可用，先通过局域网管理设备。

| 控制项 | 初始值 | 影响 |
| --- | --- | --- |
| 阻断海外 QUIC | 关 | 拦截匹配海外代理策略的 UDP 443，保留国内 QUIC、微信和其他 UDP。部分应用缺少 TCP 回退。 |
| 阻断海外 STUN / TURN | 关 | 默认经代理转发，开启后部分海外语音或游戏会受影响。 |
| 阻断已知公共加密 DNS | 开 | 使用发布的 DoH、DoT 等已知规则，关闭时相关请求交给代理。无法穷尽未知隧道或私有端点。 |
| Firefox DoH 金丝雀 | 开 | 为 `use-application-dns.net` 返回 NXDOMAIN。 |
| 国内应用广告增强 | 关 | 由 sing-box 加载，无需向 ADG 过滤器目录写入大文件。 |
| PRO + TIF Mini + 秋风 | 关 | 独立的三合一广告与威胁域名包，保留有效期外的备用分片，仅由 sing-box 使用。 |
| 活跃仿冒网站防护 | 关 | 独立的 `phishing-active` 名单，按完整主机名匹配。客户端 DNS 返回 NXDOMAIN，路由层拒绝命中连接。 |
| 三路远程 DNS 回退 | 开 | Cloudflare、Google、Quad9 经代理依次回退。关闭后只用首选，失败也不会转交 ADG。 |
| 启动与故障保护 | 关 | 独立 nft 表限制主 LAN `br-lan` 绕过转发的公网 IPv4 TCP/UDP、未重定向的 53 端口请求。开启后服务故障或切到直连时可能断网。未覆盖 IPv6、访客网和硬件卸载的既有流。 |
| TCP 转发方式 | 沿用原值 | 支持 TProxy 与 REDIRECT，UDP 路径仍为 TProxy。 |

**固定保护**。微信直连、已确认直连域名及精确节点引导域名进入 ADG，其他客户端域名默认用代理 DNS。原厂 ADG 上游、路由器本机请求和校园网守护独立运行。这里显示的是当前默认 ACL 的运行配置，设备端另开的 VPN、私人中继和加密隧道需另外验证。

**与原包的边界**。页面、只允许查状态和受限操作的 RPC、独立脚本与选项分别安装到 `/www/luci-static/resources/view/mt3600be-routing/`、`/usr/libexec/rpcd/mt3600be.routing`、`/usr/libexec/routing-rules/engine/` 和 `/etc/mt3600be-routing/`。用 PassWall2 自带的 sing-box 程序路径指向 `launch.sh`，实际二进制保留在 `/usr/bin/sing-box`。只处理默认 ACL 的临时配置与独立 dnsmasq 内存缓存。安装和卸载均不覆盖官方生成器、启动脚本或 DNS 助手。原包不匹配时暂停接管，旧版直接改过原包的设备应先通过官方软件包恢复并核对原件。

### 软件与安全

**活跃仿冒网站防护**位于「服务 → 分流增强 → DNS 与网站保护」。先点「更新并应用」取得新版规则，再打开该开关并「保存并应用」。首次开启会校验与当前规则同批发布的索引、不可变标签和二进制分片。成功后「当前生效」显示实际装载的主机名数。开关只控制仿冒名单，可以与三合一组合独立使用。更新器只下载已选的包，激活未通过时自动恢复原规则。微信等受保护的例外仍在过滤之前。

名单的有效期为来源提交后 48 小时。首次启用遇到缺包、过期或校验失败会保留原设置。时钟异常或过期时，下次加载会暂停该名单。已经运行的内核仍可能保留旧记录，页面会提示更新。退回没有该包的旧版时，原有选项保留，并提示当前版本缺包。单独关闭此项后，其他安全包仍可能命中同一主机。无需访问仿冒网站测试，也无需把名单写入 ADG。

打开「服务 → 平台出站目录」，在「全部服务」下拉框选择「软件与安全」。此入口只随含 `PfOpt` 条目的规则目录显示。旧目录继续按原有方式工作。

1. 按 360、2345、软件下载站、下载链路、网页统计、应用跟踪、设备遥测、平台广告或仿冒通报查找。也可以输入服务名或域名搜索，展开「域名条件」查看精确范围。「含子域」同时覆盖根域与下级域名。
2. 建议先选一项明确不需要的推广链路，选择「拦截」，通过「本次修改」检查后再保存。整站规则可能同时影响软件更新、手动下载或登录。目录收录某款软件只表示提供选择，不能据此判断恶意。
3. 需要撤销时改回「沿用现有规则」再保存。原有广告包、安全规则和默认节点仍然有效，关闭单项不会创建直连白名单。同一主机上的不同下载按钮须由浏览器区分。

打开、搜索和展开页面不会写配置。独立扩展索引中的时效性威胁包不随目录自动开启。页面只使用外部视图及正常的 UCI 设置，保留 PassWall2 上游程序文件。

### 云端原生规则和双核边界

日常主分流使用 sing-box 1.14.9，也在 1.14.7 上检查。安装器使用独立的程序入口，PassWall2 的生成器、插件源码和程序文件保持上游内容。确认 LuCI 运行状态显示「云端原生 SRS」后，再检查当前发布和更新时间。

适配器源码位于 [personal/rules](personal/rules/)。根目录放下载、计划和安装迁移入口。[engine](personal/rules/engine/) 负责内核启动、原生规则、事务及健康检查，[luci](personal/rules/luci/) 放管理页面、菜单和权限。已有安装先核对文件清单和本地规则，再将启动路径迁至 `/usr/libexec/routing-rules/engine/launch.sh`。迁移中途失败会撤销移动并恢复原配置。原来自定义的启动器和更新计划不会被接管。

1. **预检与切换**。先备份自己的配置，运行 `sh /usr/libexec/routing-rules/update-release.sh check`。已有订阅时用「更新并应用」或同一脚本的 `update`。本机核对同一正式版的七项摘要、固定发布索引和原生清单，在内存中核验和解包。日常只需五项基础文件及对应规则包，能复用的 SRS 不重复下载。更新前检查当前分流实际引用的 Geo 标签。没有匹配项时保留原版本，不临时转换。
2. **原生 SRS**。已核验的启动器将官方生成的临时 Geo 标签引用绑定到云端编译的本地文件。默认资产目录只放当前 sing-box 所需的文件。GeoView 仍由官方组件管理，生成器可检查版本，常规更新无需 DAT 转换。回滚到历史七项版本时沿用其原有行为。
3. **可选组合**。在「分流增强」单独开启「PRO + TIF Mini + 秋风」。它校验同批扩展索引、不可变标签与每个分片，先用 sing-box 检查再纳入配置。微信和代理 DNS 引导保护优先。仅在 TIF 的有效期内装载组合包。时钟异常或 TIF 过期时下次加载使用 PRO 与秋风。已运行的进程需重新载入才会切换，页面会标明待切换状态。退回尚无匹配扩展的离线版本时只使用基础规则。ADG 过滤器目录无需新空间。 广告例外由规则仓库一起签收。仅命中指定主机时跳过对应的广告拦截，保留原有出站和 DNS。仿冒网站和 TIF 独立判定。
4. **Xray 预备**。执行 `sh /usr/libexec/routing-rules/update-release.sh prepare-xray` 可为当前版本单独获取 `geosite.dat`、`geoip.dat`，校验摘要后用 Xray 26.11.9 执行 `run -test`。成功后才指向 `/usr/share/routing-rules/xray/current/`。命令不切主核，不改节点、DNS、IPv6 或现有分流。每次要切换前请重新运行，独立 DAT 目录不会在日常更新中自动同步。
5. **如需交回官方流程**。先确认 DAT 预备成功，再用下方的「撤销」命令解除增强入口。工具核对同版 DAT 并将官方 Geo 路径指向该独立目录。使用 PassWall2 自带的 Xray 分流节点时，规则方向、DNS、UDP、跨核节点和增强开关需另行验证。此版本没有为 Xray 提供同一套增强渲染。请勿同时让官方 Geo 下载任务和本更新器管理同一个目录。

若 PassWall2 自动升级后出现「已暂停写入」，先核对版本与文件。仅在适配通过时重新接入。官方自带的核心更新器可能把二进制下载到自定义启动器路径。请先退出增强入口再进行此类核心替换。遇到未知修改请保留现场。

**撤销**。原生 SRS 用户需要先完成上面的 Xray 预备。`sh install.sh uninstall-dns-fix` 解除独立启动器并保留页面，`sh install.sh uninstall-rule-tools` 移除增强工具和目录页，恢复此前的程序路径并移除工具新增的计划。节点、订阅、规则数据、用户偏好和自定义计划保留。保留的外部计划需由其维护者管理。脱离启动器后，PassWall2 使用原生生成流程，增强策略不再执行。

## PassWall2 无法启动时恢复本地规则

大文件的下载时限按公布的大小计算，最长 30 分钟。持续 30 秒低于 1 KiB/s 时提前尝试下一条路径。回退后重新跟踪最新版本时，更新器先查询 GitHub 的正式发布，再复用清单、长度和 SHA-256 均吻合的本地文件。

下载失败、校验失败时继续使用当前版本。启动、DNS、节点选择或界面检查失败时，更新器使用切换前的文件自动恢复。全部检查通过后只保留当前发布，事后恢复依赖电脑上的备份。旧设备仍有有效的上一版时才会显示离线回退入口。

规则更新会对照上一次发布的策略，合入新条件、顺序和默认值，并保留你指定的出口及自定义规则。相同版本的订阅也会检查平台目录和缓存。分流增强只接管已验证的程序版本。升级后的陌生生成器会让全套安装跳过该项，单独安装可查看原因。主机名映射可以在同一行填写多个以空格分开的名称。

使用原生 HTTP LuCI 的设备仍可直接访问 `http://192.168.8.1:8080/cgi-bin/luci/`。此入口直接提交至 LuCI，适用于受信任的局域网。

## 从电脑传入发行包

1. 在电脑上下载 `mt3600be-op25-1.6.5.tar.gz` 和同页 `SHA256SUMS`。可在 Windows 用 `Get-FileHash .\mt3600be-op25-1.6.5.tar.gz -Algorithm SHA256` 核对文件。将压缩包通过局域网传到路由器的 `/tmp`。
2. 在路由器的 SSH 终端依次执行以下命令。选择安装操作需要 root。

```sh
cd /tmp
tar -xzf mt3600be-op25-1.6.5.tar.gz
sh mt3600be/install.sh check
sh mt3600be/install.sh
```

[下载发行包和校验清单](https://github.com/Ghostdehole/gl-inet-onescript/releases/tag/mt3600be-op25-v1.6.5)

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

Argon 使用作者发布的三个 APK。GlInjector 采用 VMatrices v3.0.7 的登录脚本和设置读写函数，以 r11 原生 APK 分发。机型安装器负责从干净首页启用默认外观、迁移旧版和保护已有设置；图片上传单独校验。四个界面 APK 在使用前逐项检查 SHA-256，安装已校验本地包时禁用网络软件源。[GlInjector 构建与校验](build/README.md) · [Argon 上游](https://github.com/jerrykuku/luci-theme-argon/releases/tag/v3.2.0)

iStore 和 QuickStart 的版本跟随 iStore 签名源。安装器对初次信任的 iStore 官方公钥校验摘要；商店本身会安装自己的公钥和兼容源。QuickStart 使用适合此机型的通用 ARM64 用户态包，在主架构 `aarch64_cortex-a53` 之外需要 `aarch64_generic`。它提供网络与磁盘向导，并会拉取磁盘管理依赖。校园网加 F50 的场景可以保留已有网络配置，首次验收先检查校园出口，再安装透明代理。

**QuickStart 首页。** 0.13.0-r1 会请求基础索引旁的 `packages.adb.asc` 判断软件源状态。GL 的 APK 索引使用内嵌签名。适配版让 QuickStart 对当前配置的基础索引 `packages.adb` 进行实际下载与验证。下载失败、内容无效或签名验证失败时，首页仍会报错。修复作用于 QuickStart 的服务进程；已有的首页模块选择保存在原位置。[上游探测逻辑](https://github.com/istoreos/quickstart/blob/main/backend/service/network-online.go#L111-L184)

**PassWall2 和 sing-box。** 安装器使用带 `@passwall` 标签的 OpenWrt 25.12 Cortex-A53 签名源。系统包和内核依赖由 GL 固件源提供。已安装用户保留原有节点和服务开关。此选项需要足够的板载空间和可达的软件源。以后启用透明代理时，应按自己的节点、DNS 和出口配置分别验证；安装成功只能说明管理界面与核心已经就绪。[PassWall2 软件源说明](https://github.com/Openwrt-Passwall/openwrt-passwall2#-add-passwall2-apk-repository-recommended)

正常使用内置存储时，GL 后台「系统 → 重置固件 → 删除全部并重启」可清除新增应用、配置及校园守护。电脑和 USB 盘上的文件单独保管。[GL 官方恢复出厂说明](https://docs.gl-inet.com/router/en/4/interface_guide/reset_firmware/)

## 验证范围

仓库包含离线安装回归和隔离的 ARM64 测试。后者按固定 SHA-256 解包原厂固件，使用其 APK、UCI、Lua 和 nixio 核对组件安装、重复执行、旧版迁移、失败恢复及壁纸处理。独立的浏览器用例验证原厂登录和个性化控件。相同 r11 APK 在 build 1204 实机上的上一次验收包括 HTTP、HTTPS、8080 原生登录及后台的真实壁纸上传。[验证工作流](../../.github/workflows/mt3600be.yml)
