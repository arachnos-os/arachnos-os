#!/usr/bin/env bash
# These profile variables are consumed externally by mkarchiso.
# shellcheck disable=SC2034
iso_name="arachnos-relentless"
iso_label="ARACHNOS_$(date +%Y%m)"
iso_publisher="Arachnos OS"
iso_application="Arachnos OS Stage 2.4 VM Beta (Relentless)"
iso_version="$(date +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('uefi-x64.systemd-boot.esp' 'uefi-x64.systemd-boot.eltorito')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/gshadow"]="0:0:400"
  ["/etc/sudoers.d/10-arachnos-wheel"]="0:0:440"
  ["/etc/ssh/sshd_config.d/10-arachnos.conf"]="0:0:644"
  ["/usr/local/bin/arachnos-firstboot-setup.sh"]="0:0:755"
  ["/usr/local/bin/arachnos-pacman-init.sh"]="0:0:755"
  ["/usr/local/bin/install-arachnos.sh"]="0:0:755"
  ["/usr/local/bin/arachnos-sddm-watchdog.sh"]="0:0:755"
  ["/usr/local/bin/arachnos-gpu-plan.sh"]="0:0:755"
  ["/usr/local/bin/arachnos-info.sh"]="0:0:755"
  ["/root"]="0:0:750"
  ["/root/.automated_script.sh"]="0:0:755"
  ["/usr/local/bin/Installation_guide"]="0:0:755"
  ["/usr/local/bin/choose-mirror"]="0:0:755"
  ["/usr/local/bin/livecd-sound"]="0:0:755"
)
