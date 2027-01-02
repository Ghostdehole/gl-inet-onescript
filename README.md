
# GL-iNet 系列路由器 一键iStoreOS风格化脚本
[![GitHub](https://img.shields.io/github/license/wukongdaily/gl-inet-onescript.svg?label=LICENSE&logo=github&logoColor=%20)](https://github.com/wukongdaily/gl-inet-onescript/blob/master/LICENSE)
![GitHub Stars](https://img.shields.io/github/stars/wukongdaily/gl-inet-onescript.svg?style=flat&logo=appveyor&label=Stars&logo=github)
![GitHub Forks](https://img.shields.io/github/forks/wukongdaily/gl-inet-onescript.svg?style=flat&logo=appveyor&label=Forks&logo=github)
[![YouTube](https://img.shields.io/badge/YouTube-123456?logo=youtube&labelColor=ff0000)](https://www.youtube.com/watch?v=YlhIdizH0hM)
[![Bilibili](https://img.shields.io/badge/Bilibili-123456?logo=bilibili&logoColor=fff&labelColor=fb7299)](https://www.bilibili.com/video/BV1GyqmBEEsq/)


## 🤔 这是什么？

该项目可以让GL-iNet旗下ARM64平台的路由器在不刷机情况下,一键变成iStoreOS最新风格。<br><br>
<img alt="Static Badge" src="https://img.shields.io/badge/MT3000-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=D94600"> 
<img alt="Static Badge" src="https://img.shields.io/badge/MT6000-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=ff9300">
<img alt="Static Badge" src="https://img.shields.io/badge/MT2500A-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=fffb0d"> 
<img alt="Static Badge" src="https://img.shields.io/badge/BE3600-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=07755a"> 
<img alt="Static Badge" src="https://img.shields.io/badge/BE6500-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=84dce5"> 
<img alt="Static Badge" src="https://img.shields.io/badge/BE9300-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=235ab8"> 
<img alt="Static Badge" src="https://img.shields.io/badge/MT3600BE-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=5e0774"> 
<img alt="Static Badge" src="https://img.shields.io/badge/MT5000-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=8d8ab9"> 
<img alt="Static Badge" src="https://img.shields.io/badge/Mudi7^E5800-0?style=flat-square&logoColor=8A2BE2&label=%E5%9E%8B%E5%8F%B7&labelColor=000000&color=316EE8"> 




<a href="https://wkdaily.cpolar.top/01" target="_blank">
  <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png"
       alt="Buy Me A Coffee"
       style="width:20%; height:auto;">
</a>

## 🚀 快速上手 

### GL-MT3600BE 原厂 4.11.0 beta2（OpenWrt 25）

**软件与安全分组**　升级独立工具与规则目录后，可在「服务 → 平台出站目录」逐项选择软件、下载站和跟踪规则，在「服务 → 分流增强」独立启用活跃仿冒网站防护。新开关默认关闭，保留原有选择。详见[使用说明](router/mt3600be/README.md#软件与安全)。

**完整安装的加密 DNS 默认值**　已知国内公共加密 DNS 直连，已知海外公共加密 DNS 和其余 TCP、UDP 853 连接走代理。重新安装会保留已保存的三项选择。国内直连的加密查询由对应服务商处理，路由器无法按查询内容过滤。

v1.6.15 的菜单 **1「安装全套」** 一次安装 GlInjector 3.0.7-r11、Argon、iStore、QuickStart、PassWall2、代理核心、平台出站目录和独立的「服务 → 分流增强」。只想美化 GL 面板可选 **5「GlInjector」**。两个入口安装同一份 r11，首次安装代理后可在 LuCI 添加自己的节点并启用分流。

```sh
curl -fLsS https://raw.githubusercontent.com/Ghostdehole/gl-inet-onescript/mt3600be-op25-v1.6.15/main.sh -o /tmp/gl-onescript.sh && sh /tmp/gl-onescript.sh check
```

恢复出厂后，先在 GL 原厂后台「系统 → 高级设置」启用 LuCI。检查通过后运行 `sh /tmp/gl-onescript.sh`，选一次 **1** 即可。也可以直接执行 `sh /tmp/gl-onescript.sh all`。首次安装会启用原作者的默认美化首页和「LuCI」按钮。已经装好 r11 时会核验文件，保留现有外观设置。如果路由器访问 GitHub 较慢，可在电脑下载完整发行包，通过局域网传入。iStore、QuickStart 和系统缺少的依赖仍需可用的软件源。

在 GlInjector 美化首页输入密码，点右侧「LuCI」即沿用当前协议和端口登录，点左侧「登录」进入 GL 管理面板。r11 保留作者的登录脚本，右侧按钮会在同源请求的查询参数中传递凭据。HTTP 在局域网上明文传输，HTTPS 的证书由浏览器校验。在受信任局域网也可以直接打开 `http://192.168.8.1:8080/cgi-bin/luci/`，使用 LuCI 原生表单登录。

已安装适配版且 PassWall2 原包完整时，用同一启动脚本执行 `sh /tmp/gl-onescript.sh routing-enhance` 可单独升级外围工具。通过 LuCI 更新规则后使用云端原生 SRS，Xray 的 DAT 可独立按需准备。可选 PRO + TIF Mini + 秋风默认关闭。请先保存或撤销 PassWall2 中待应用的编辑。LuCI 的「服务 → 分流增强」可以查看实际生效的策略、切换海外 QUIC 和 STUN、管理 DNS、调整 TCP 转发并核对规则更新。详见[接入条件、验证与撤销](router/mt3600be/README.md#分流增强)。

**v1.6.15 的 DNS 健康检查**　切换分流配置后，检查程序会并行查询四个测试域名，识别 `0.0.0.0`、私网地址及只有别名的异常应答。检查通过仍需单独验证目标网站的 TLS 握手。升级分流工具时代理可能短暂重启，请预留维护时间。

[安装、旧版迁移与恢复](router/mt3600be/README.md) · [v1.6.15 发行包](https://github.com/Ghostdehole/gl-inet-onescript/releases/tag/mt3600be-op25-v1.6.15) · [上游与 fork 清单](UPSTREAMS.md)

在 4.11.0 beta2 实机升级后，已登录 LuCI 验证「网络连接和 IP 地址」与「磁盘信息」两张卡片都可见，网络卡片随签名索引验证成功显示「网络连接正常」。安装器提供独立的回退入口：在发行包的 `mt3600be` 目录运行 `sh quickstart-fix/install.sh remove` 可撤销 QuickStart 专用探测。以后升级 QuickStart 软件包，如其服务脚本替换了适配设置，可运行 `sh quickstart-fix/install.sh check` 检查，再运行 `sh install.sh quickstart` 恢复。[查看 ARM64 首装和 HTTP 测试](https://github.com/Ghostdehole/gl-inet-onescript/actions/workflows/mt3600be.yml?query=branch%3Amaster)

**受管设备更新 sing-box**　先把配置备份到电脑。运行 `sh /tmp/gl-onescript.sh routing-enhance`，在「服务 → 分流增强」确认启动入口已锁定和网络正常，再运行 `sh /tmp/gl-onescript.sh sing-box-update`。适用于已验证的官方 1.14.9 升级到 1.14.11。PassWall2 自带的组件更新会尝试替换启动路径，可能短暂重启并报错。详见[保护范围与回退](router/mt3600be/README.md#手动更新核心)。

**验收两个核心**　软件包登记版本可能落后于设备上的二进制。请核对分流增强的「当前生效」、`/usr/bin/sing-box version`、`/usr/bin/xray version` 和实际连接。启动入口锁仅保护外围脚本。操作系统换包、Xray 更新和用户修改的节点不受这把锁保护。

**v1.6.15 的 Xray 说明**　随包版本为 26.11.9，安装器保留已有较新版。DAT 预备实际执行 [`/usr/bin/xray run -test`](router/mt3600be/personal/rules/engine/xray.sh)，另选程序路径时还需单独校验。[Xray 26.12.22](https://github.com/XTLS/Xray-core/blob/v26.12.22/infra/conf/xray.go#L368-L370) 忽略原有顶层 `mux`，VLESS 和 VMess 改用 [`settings.multiplex`](https://github.com/XTLS/Xray-core/pull/7364)。[PassWall2 26.12.1-1](https://github.com/Openwrt-Passwall/openwrt-passwall2/blob/26.12.1-1/luci-app-passwall2/luasrc/passwall2/util_xray.lua#L170-L174) 关闭复用时也可能输出旧字段。请核对是否依赖该设置。升级到包含[上游适配](https://github.com/Openwrt-Passwall/openwrt-passwall2/commit/0cfefe0a2a62ed9aba0215b2e087580810db3e20)的版本前，先核对最低核心要求，保留官方应用文件。

### 其他机型及旧固件的原作者入口

下载并运行主脚本，会自动检测路由器型号：

```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/main.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"
```

主脚本支持自动检测以下机型：
- GL-iNet BE-6500 / BE-9300 / BE-3600 Luci-23
- GL-iNet MT-5000 / MT-3600BE Luci-21
- GL-iNet Mudi 7 (GL-E5800) 
- GL-iNet MT-2500A / MT-3000 / MT-6000 OP21
- OP24 MT3000/6000专用脚本 24.10.4
- OP25 MT3600BE/MT3000/6000专用脚本 25.12.5

### 单独机型脚本

如需单独运行某机型脚本，可使用以下命令：
####  MT3000脚本 ❤️ Wi-Fi 6 出厂默认系统（luci 21 内核5.4）
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/gl-inet.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```

#### 新增 兼容原厂【op24固件】的脚本 (MT3000/6000) Wi-Fi 6 luci 24.10.4 （luci 24 内核6.6）

```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/gl-inet-op24.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```

#### 新增 兼容原厂【op25固件】的脚本 (MT3000/6000) Wi-Fi 6 luci 25.12.5 （内核6.12）
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/gl-inet-op25.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```


#### 新增 BE6500脚本 (GL-BE6500) ❤️ Wi-Fi 7 (同BE9300通用)
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/be6500.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```
#### 新增 BE3600脚本 (GL-BE3600) Wi-Fi 7
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/be3600.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```
---
#### GL-MT3600BE 旧版 OP21 / IPK 固件（4.11.0 beta2 请使用上方 OP25 入口）
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/mt3600.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"

```

#### ❤️新增 MT-5000脚本 (GL-MT5000) 三个2.5G 有线
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/mt5000.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"
```

#### ❤️新增 Mudi 7 (GL-E5800) _ 5G NR Tri-band Wi-Fi 7 Travel Router (同mt3600脚本通用)
```bash
gl_script=$(curl -fsSL https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/mt3600.sh) && [ -n "$gl_script" ] && sh -c "$gl_script"
```


# 带参数调用脚本 一键快捷执行
```
sh be3600.sh -q
```
[gl-inet.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/gl-inet.sh)<br>
[be3600.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/be3600.sh)<br>
[mt3600.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/mt3600.sh)<br>
[be6500.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/be6500.sh)<br>
[be9300.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/be9300.sh)<br>
[gl-inet-op24.sh](https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/gl-inet-op24.sh)<br>




## 新手ssh连接注意事项 （known_hosts重复的问题）
https://github.com/wukongdaily/HowToUseSSH

## 常见问题 https://github.com/wukongdaily/gl-inet-onescript/discussions/53 如8080端口提示拒绝访问
## 新增：❤️如何使用内网版本的脚本 👉 https://github.com/wukongdaily/gl-inet-onescript/discussions/44
### 旧版 .run 打包工具

原链接的 CloudRunFilesBuilder 当前返回 404，其父项目仍公开。[RunFilesBuilder](https://github.com/wukongdaily/RunFilesBuilder)
### 注意⚠️4.7.0以上版本。如何访问luci界面？
http://192.168.8.1:8080



### 辅助视频教程⬇️
https://www.bilibili.com/video/BV1312bYZEjE

## 🗂️ 引用项目

本项目的开发参照了以下项目，感谢这些开源项目的作者：
### istore
https://github.com/linkease/istore

![mt3000](https://github.com/wukongdaily/gl-inet-onescript/assets/143675923/0ff6cb12-0812-4198-b97b-30698da6a8c4)

# 参考视频 点击直达
[![B 站视频封面](https://i2.hdslb.com/bfs/archive/2fda32c5af12d06fdf5f95afd8384796ac6ec61c.jpg@560w_350h_1c_!web-space-index-topvideo.avif)](https://www.bilibili.com/video/BV1312bYZEjE)

## 更多完整版
https://www.youtube.com/watch?v=YlhIdizH0hM

## 注意事项

![luci](https://github.com/user-attachments/assets/50fb4566-dbeb-4b32-bec0-9b88e2af098c)


# 新增❤️ 使用glibox 内网版的 脚本服务器
> 支持x86-64 和 arm64 两种平台来搭建，glibox 是基于dufs 制作的内网文件服务器 用于托管本项目的脚本。免得因为网络问题下载失败。看到许多人 不断复用我的脚本 干脆搭建一个内网版本 。

**视频教学**：https://www.bilibili.com/video/BV1eWt3zCE2y
**视频教学**： https://youtu.be/ee4fANDk_CM

```bash
docker run -d \
  --restart unless-stopped \
  --name glibox \
  -p 15050:15050 \
  wukongdaily/glibox

```


### 对于MT3000/2500/6000  （ssh连接到路由器内 在路由器内执行）

```bash
read -p "请输入glibox局域网 IP: " ip && wget -O /tmp/gl.sh http://$ip:15050/glinet/gl-inet.sh && sh /tmp/gl.sh $ip

```

### 对于be3600 （ssh连接到路由器内 在路由器内执行）

```bash
read -p "请输入glibox局域网 IP: " ip && wget -O /tmp/gl.sh http://$ip:15050/glinet/be3600.sh && sh /tmp/gl.sh $ip
```


### https://hub.docker.com/r/wukongdaily/glibox/tags

<img width="70%" height="70%" alt="image" src="https://github.com/user-attachments/assets/b13fada3-6d5c-4427-b20e-16e44ada5276" />




### 鸣谢
- https://github.com/VMatrices
- [高级卸载插件作者VedioTalk](https://xz.vumstar.com/)
- iStoreOS https://site.istoreos.com

### ✨创意应用-开关快捷定制
https://github.com/parentalclash/gl-inet-mt3000-openclash-switch



### 更换最新iStoreOS首页 <2025-12-17> 支持按需显示UI模块
<img width="3412" height="1472" alt="image" src="https://github.com/user-attachments/assets/9c807485-3e9a-46a5-8f0c-97cdf41053eb" />

---

<img width="2648" height="1666" alt="image" src="https://github.com/user-attachments/assets/e1728a7a-26fc-4bd4-8cb6-43ba20c4b651" />

![截图](https://github.com/user-attachments/assets/93cbe29b-965c-4ff5-9ae9-db23c0066bf7)

![6500](https://github.com/user-attachments/assets/3cc74252-4641-4a39-b01a-6c5ebb13021c)

<img width="3784" height="1740" alt="CleanShot 2026-02-26 at 11 15 41@2x" src="https://github.com/user-attachments/assets/ee1c2898-28dd-43db-82c2-e3756c5be52a" />
