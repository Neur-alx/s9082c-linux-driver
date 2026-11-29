#!/bin/bash
set -euo pipefail

VERSION="1.0.0"
WORK_DIR="/data/data/com.termux/files/home/agy_work/deb_build"
PKG_DIR="${WORK_DIR}/s9082c-dkms_${VERSION}_all"
rm -rf "${WORK_DIR}"
mkdir -p "${PKG_DIR}/DEBIAN"
mkdir -p "${PKG_DIR}/usr/src/s9082c-${VERSION}"
mkdir -p "${PKG_DIR}/etc/modprobe.d"
chmod 755 "${PKG_DIR}" "${PKG_DIR}/DEBIAN" "${PKG_DIR}/usr" "${PKG_DIR}/usr/src" "${PKG_DIR}/etc" "${PKG_DIR}/etc/modprobe.d"

# Copy driver source
cp -r core hal include os_dep platform Makefile Kconfig dkms.conf "${PKG_DIR}/usr/src/s9082c-${VERSION}/"
cp s9082c.conf "${PKG_DIR}/etc/modprobe.d/s9082c.conf"

cat << 'CTRL_EOF' > "${PKG_DIR}/DEBIAN/control"
Package: s9082c-dkms
Version: 1.0.0
Section: kernel
Priority: optional
Architecture: all
Depends: dkms (>= 2.1.0.0)
Maintainer: Neur-alx <Neur-alx@users.noreply.github.com>
Description: SmartChip S9082C / S9082xs SDIO Wi-Fi Linux driver (DKMS)
 Standalone Linux kernel driver for the SmartChip S9082C / S9082xs SDIO
 Wi-Fi chipset (02E7:9082), resolving RF synthesizer frequency offsets
 on Amlogic SoC platforms (S905X, S905W).
CTRL_EOF

cat << 'POST_EOF' > "${PKG_DIR}/DEBIAN/postinst"
#!/bin/sh
set -e
case "$1" in
    configure)
        dkms add -m s9082c -v 1.0.0 || true
        dkms build -m s9082c -v 1.0.0 || true
        dkms install -m s9082c -v 1.0.0 || true
    ;;
esac
exit 0
POST_EOF
chmod 755 "${PKG_DIR}/DEBIAN/postinst"

cat << 'PRE_EOF' > "${PKG_DIR}/DEBIAN/prerm"
#!/bin/sh
set -e
case "$1" in
    remove|upgrade|deconfigure)
        dkms remove -m s9082c -v 1.0.0 --all || true
    ;;
esac
exit 0
PRE_EOF
chmod 755 "${PKG_DIR}/DEBIAN/prerm"

dpkg-deb --build "${PKG_DIR}" "s9082c-dkms_${VERSION}_all.deb"
rm -rf "${WORK_DIR}"
echo "SUCCESS"
