# 代理组件及来源

| 组件 | 归档与源码 | 内容与许可 |
| --- | --- | --- |
| PassWall2 26.12.1-1 | [固定发行及源码](https://github.com/Openwrt-Passwall/openwrt-passwall2/releases/tag/26.12.1-1) | 发布页原件 `luci-app-passwall2-26.12.1-r1.apk` 和 `luci-i18n-passwall2-zh-cn-26.12.1.apk`。该发行版的 [GPLv3 许可](https://github.com/Openwrt-Passwall/openwrt-passwall2/blob/26.12.1-1/LICENSE) 随包附带。 |
| Geoview 0.2.9-r1 | [PassWall Cortex-A53 发布源](https://sourceforge.net/projects/openwrt-passwall-build/files/releases/packages-25.12/aarch64_cortex-a53/passwall_packages/) · [上游源码](https://github.com/snowie2000/geoview) | `geoview-0.2.9-r1.apk`。软件包标注 Apache-2.0。 |
| Xray 26.11.9 | [固定发行及源码](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9) | `Xray-linux-arm64-v8a.zip` 中的 `xray` 与 `LICENSE`。 |
| sing-box 1.14.11 | [固定发行及源码](https://github.com/SagerNet/sing-box/releases/tag/v1.14.11) | `sing-box-1.14.11-linux-arm64-musl.tar.gz` 中的 `sing-box` 与 `LICENSE`。 |

CI 使用 sing-box 1.14.7、1.14.9 和 1.14.11 分别检查配置。随包保留 Xray 26.11.9，以兼容 [PassWall2 26.12.1-1 生成的顶层 `mux`](https://github.com/Openwrt-Passwall/openwrt-passwall2/blob/26.12.1-1/luci-app-passwall2/luasrc/passwall2/util_xray.lua#L170-L174)。[Xray 26.12.22 会忽略该字段](https://github.com/XTLS/Xray-core/blob/v26.12.22/infra/conf/xray.go#L368-L370)，CI 仅额外使用该版本检查 GeoIP 和 GeoSite 数据文件。通过数据检查不能证明旧节点配置中的多路复用仍会生效。

发行包在 `personal/packages/SHA256SUMS` 中列出三个 APK 和两个可执行文件的完整摘要。上游压缩包的固定摘要在 `build/payload.py`。OpenWrt 与 GL 依赖通过签名源取得。Argon 与 GlInjector 的许可文本也随发行包提供。

Geoview 保留了首次安装时的软件源构建及索引快照。签名由官方公钥验证，索引列出的包元数据摘要以 `79d2a895` 开头，安装程序的 SHA-256 为 `53d791bb02b8d97f5b9a6ab73e790e17051387d76298764e854b9f465db62fa6`。同版本的后续 feed 或 GitHub 合集可能采用不同构建。解压后可在装有 Python 和 cryptography 的电脑上独立核验快照和 APK 的每个文件。

```sh
python3 licenses/provenance/verify-geoview.py personal/packages/geoview-0.2.9-r1.apk
```
