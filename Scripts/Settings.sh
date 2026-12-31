#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
sed -i "/attendedsysupgrade/d" $(find ./feeds/luci/collections/ -type f -name "Makefile")
# #修改默认主题
sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" $(find ./feeds/luci/collections/ -type f -name "Makefile")
#修改immortalwrt.lan关联IP
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $(find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js")
#添加编译日期标识
sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" $(find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js")

WIFI_FILE="./package/mtk/applications/mtwifi-cfg/files/mtwifi.sh"
#修改WIFI名称
sed -i "s/ImmortalWrt/$WRT_SSID/g" $WIFI_FILE
#修改WIFI加密
sed -i "s/encryption=.*/encryption='psk2+ccmp'/g" $WIFI_FILE
#修改WIFI密码
sed -i "/set wireless.default_\${dev}.encryption='psk2+ccmp'/a \\\t\t\t\t\t\set wireless.default_\${dev}.key='$WRT_WORD'" $WIFI_FILE

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#配置文件修改
# echo "CONFIG_PACKAGE_luci=y" >> ./.config
# echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-bootstrap=y" >> ./.config
echo "CONFIG_PACKAGE_default-settings-chn=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

# LuCI HTTPS: respect the final package selection (including manual overrides).
# The upstream default ustream OpenSSL package conflicts with mbedTLS.
python3 <<'PY' || exit 1
from pathlib import Path
import re

cfg = Path(".config")
lines = cfg.read_text().splitlines()
wanted = None
for line in lines:
    if line.startswith("CONFIG_PACKAGE_luci-ssl="):
        wanted = line.partition("=")[2]
    elif line == "# CONFIG_PACKAGE_luci-ssl is not set":
        wanted = "n"

if wanted == "y":
    target = Path("include/target.mk")
    data = target.read_text()
    data, count = re.subn(
        r"(?m)^([ \t]*)libustream-openssl([ \t]+\\[ \t]*)$",
        r"\g<1>libustream-mbedtls\g<2>",
        data,
    )
    if count > 1 or len(re.findall(
        r"(?m)^[ \t]*libustream-mbedtls[ \t]+\\[ \t]*$", data
    )) != 1:
        raise SystemExit("ERROR: unexpected default ustream TLS provider")

    # Enable HTTPS on IPv4/IPv6, including source trees where it is already
    # enabled. Keep HTTP, redirect_https and firewall policy unchanged.
    uhttpd = Path("package/network/services/uhttpd/files/uhttpd.config")
    httpd_data = uhttpd.read_text()
    for address in ("0.0.0.0:443", "[::]:443"):
        pattern = (
            r"(?m)^([ \t]*)(?:#[ \t]*)?"
            r"(list[ \t]+listen_https[ \t]+" + re.escape(address) + r")[ \t]*$"
        )
        httpd_data, count = re.subn(pattern, r"\1\2", httpd_data)
        if count != 1:
            raise SystemExit("ERROR: unexpected HTTPS listener: " + address)

    # Change only conflicting TLS choices. Keep libopenssl, wpad-openssl
    # and the MTK hardware crypto options untouched.
    opts = {
        "CONFIG_PACKAGE_luci-ssl": "y",
        "CONFIG_PACKAGE_libustream-mbedtls": "y",
        "CONFIG_PACKAGE_libmbedtls": "y",
        "CONFIG_PACKAGE_px5g-mbedtls": "y",
        "CONFIG_PACKAGE_luci-ssl-openssl": "n",
        "CONFIG_PACKAGE_libustream-openssl": "n",
        "CONFIG_PACKAGE_libustream-wolfssl": "n",
    }
    filtered = [
        line for line in lines
        if not any(line.startswith(key + "=") or
                   line == "# " + key + " is not set" for key in opts)
    ]
    for key, value in opts.items():
        filtered.append(f"{key}=y" if value == "y" else f"# {key} is not set")
    target.write_text(data)
    uhttpd.write_text(httpd_data)
    cfg.write_text("\n".join(filtered) + "\n")
    print("LuCI HTTPS (mbedTLS), IPv4/IPv6 port 443 enabled.")
PY

#无WIFI配置标志
if [[ "${WRT_CONFIG,,}" == *"wifi"* && "${WRT_CONFIG,,}" == *"no"* ]]; then
	echo "WRT_WIFI=wifi-no" >> $GITHUB_ENV
fi
