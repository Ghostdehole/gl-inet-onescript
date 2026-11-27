#!/bin/sh
if grep -Eiq mt3600be /proc/gl-hw-info/model /tmp/sysinfo/board_name /tmp/sysinfo/model 2>/dev/null &&
    grep -Eq "^DISTRIB_RELEASE=['\"]?25\." /etc/openwrt_release; then
    echo 'MT3600BE OP25 请使用此 fork 的 main.sh 或压缩包内的 mt3600be/install.sh。' >&2
    exit 2
fi
# 默认情况下MT3000和MT2500A的环境是ash
# 建议安装bash 满足更多的函数调用
check_bash_installed() {
  if [ -x "/bin/bash" ]; then
    echo "downloading prepare.sh ......"
  else
    opkg update
    opkg install bash
  fi
}
check_bash_installed
