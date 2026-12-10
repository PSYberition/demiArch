# shellcheck shell=bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Demiarch hardware detection. Plain bash reading /sys and /proc, so it works the same on the
# Arch ISO and on an installed system, without root. The hardware tool and install.sh both use
# it, and it needs no other Demiarch file:
#
#   source "$DEMIARCH_ROOT/lib/hardware.sh"
#   hardware_detect      fill the HW_* variables below from this machine
#   hardware_conf        print them as hardware.conf (KEY="value" lines)
#
# It only reads. Nothing here changes the machine.
#
# DEMIARCH_SYSROOT points every read at another directory holding a fake sys/ and proc/ tree,
# which is how core/tests/ checks it against saved machines. The few commands that can't be
# pointed there (lspci for GPU names, lsblk for SATA serials, systemd-detect-virt) only run
# against the real root. DEMIARCH_VIRT presets the virtualization answer, such as none or kvm.
# ──────────────────────────────────────────────────────────────────────────────────────────────

HARDWARE_CONF_VERSION=1

# ──────────────────────────────────────────────────────────────────────────────────── basics ──
# hardware_root: the directory every read is relative to, empty for the real root.
hardware_root() {
  local root=${DEMIARCH_SYSROOT:-}
  [[ $root == / ]] && root=''
  printf '%s' "$root"
}

# hardware_on_real_root: true when reading this machine, not a test fixture.
hardware_on_real_root() { [[ -z $(hardware_root) ]]; }

# hardware_read FILE: the first line of FILE with spaces trimmed, or nothing. Never fails.
hardware_read() {
  local line=''
  [[ -r $1 ]] || return 0
  IFS=$' \t' read -r line < "$1" || true
  printf '%s' "$line"
}

# hardware_trim TEXT: TEXT without leading or trailing spaces.
hardware_trim() {
  local text=$1
  text=${text#"${text%%[![:space:]]*}"}
  printf '%s' "${text%"${text##*[![:space:]]}"}"
}

# hardware_size BYTES: a size in the decimal units drives are sold in, like 1TB or 512GB.
hardware_size() {
  local bytes=$1 unit index=0
  local -a units=(B KB MB GB TB PB)
  local whole=$bytes remainder=0
  while (( whole >= 1000 && index < ${#units[@]} - 1 )); do
    remainder=$(( whole % 1000 )); whole=$(( whole / 1000 )); index=$(( index + 1 ))
  done
  unit=${units[index]}
  if (( whole < 10 && index > 0 )); then
    printf '%d.%d%s' "$whole" $(( remainder / 100 )) "$unit"
  else
    (( remainder >= 500 )) && whole=$(( whole + 1 ))
    printf '%d%s' "$whole" "$unit"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────────── chassis ──
# SMBIOS chassis types that are portable: notebook-like, handheld, tablet, convertible.
HARDWARE_LAPTOP_CHASSIS_TYPES=' 8 9 10 11 14 30 31 32 '
# Types that are clearly not portable: desktop, tower, all-in-one, mini PC, server and so on.
HARDWARE_DESKTOP_CHASSIS_TYPES=' 3 4 5 6 7 13 15 16 17 23 24 28 29 34 35 36 '

# hardware_has_battery: true when a system battery is present. Batteries of mice, keyboards
# and controllers report scope "Device" and do not count.
hardware_has_battery() {
  local supply
  for supply in "$(hardware_root)"/sys/class/power_supply/*; do
    [[ $(hardware_read "$supply/type") == Battery ]] || continue
    [[ $(hardware_read "$supply/scope") == Device ]] && continue
    return 0
  done
  return 1
}

hardware_detect_chassis() {
  local dmi
  dmi=$(hardware_root)/sys/class/dmi/id
  HW_MACHINE_VENDOR=$(hardware_read "$dmi/sys_vendor")
  HW_MACHINE_MODEL=$(hardware_read "$dmi/product_name")
  HW_CHASSIS_TYPE=$(hardware_read "$dmi/chassis_type")
  if hardware_has_battery; then HW_BATTERY=yes; else HW_BATTERY=no; fi

  # The chassis type decides when it is clear. When it isn't (Other, Unknown, or missing, as in
  # many virtual machines), a system battery means a laptop.
  if [[ $HARDWARE_LAPTOP_CHASSIS_TYPES == *" $HW_CHASSIS_TYPE "* ]]; then
    HW_CHASSIS=laptop
  elif [[ $HARDWARE_DESKTOP_CHASSIS_TYPES == *" $HW_CHASSIS_TYPE "* ]]; then
    HW_CHASSIS=desktop
  elif [[ $HW_BATTERY == yes ]]; then
    HW_CHASSIS=laptop
  else
    HW_CHASSIS=desktop
  fi
  return 0
}

# ───────────────────────────────────────────────────────────────────────────────── processor ──
hardware_detect_virtualization() {
  if [[ -n ${DEMIARCH_VIRT:-} ]]; then
    HW_VIRTUALIZATION=$DEMIARCH_VIRT
  elif hardware_on_real_root && command -v systemd-detect-virt >/dev/null; then
    # --vm: only a hypervisor counts. Without it systemd-detect-virt also names containers and
    # chroots, and demiarch install runs in the installer's arch-chroot, which once gave a
    # real NVIDIA desktop the virtual machine's software renderer.
    HW_VIRTUALIZATION=$(systemd-detect-virt --vm 2>/dev/null || true)
  else
    HW_VIRTUALIZATION=none
  fi
  HW_VIRTUALIZATION=${HW_VIRTUALIZATION:-none}
  return 0
}

# hardware_software_render: yes when Hyprland has to draw without a GPU: a virtual machine with
# no real NVIDIA, AMD or Intel graphics passed through to it. Real graphics always win.
hardware_software_render() {
  [[ $HW_VIRTUALIZATION != none ]] || return 1
  [[ " ${HW_GPU_VENDORS:-} " != *" nvidia "* && " ${HW_GPU_VENDORS:-} " != *" amd "* \
    && " ${HW_GPU_VENDORS:-} " != *" intel "* ]]
}

# kernel_cmdline_extra: kernel options this computer needs, each with a leading space (or
# nothing). AMD processors get iommu=pt: the IOMMU passes devices through instead of
# translating them, which stops AMD-Vi INVALID_DEVICE_REQUEST messages every few seconds.
kernel_cmdline_extra() {
  [[ ${HW_CPU_VENDOR:-} == amd ]] && printf ' iommu=pt'
  return 0
}

hardware_detect_cpu() {
  local cpuinfo key value vendor_id='' count=0
  cpuinfo=$(hardware_root)/proc/cpuinfo
  HW_CPU_MODEL=''
  if [[ -r $cpuinfo ]]; then
    while IFS=: read -r key value; do
      key=$(hardware_trim "$key")
      case $key in
        processor)  count=$(( count + 1 )) ;;
        vendor_id)  [[ -n $vendor_id ]] || vendor_id=$(hardware_trim "$value") ;;
        'model name') [[ -n $HW_CPU_MODEL ]] || HW_CPU_MODEL=$(hardware_trim "$value") ;;
      esac
    done < "$cpuinfo"
  fi
  HW_CPU_THREADS=$count
  case $vendor_id in
    GenuineIntel) HW_CPU_VENDOR=intel; HW_MICROCODE=intel-ucode ;;
    AuthenticAMD) HW_CPU_VENDOR=amd;   HW_MICROCODE=amd-ucode ;;
    *)            HW_CPU_VENDOR=other; HW_MICROCODE='' ;;
  esac
  # Inside a virtual machine the host loads microcode, and the guest needs no firmware.
  HW_FIRMWARE=linux-firmware
  if [[ $HW_VIRTUALIZATION != none ]]; then HW_MICROCODE=''; HW_FIRMWARE=''; fi
  return 0
}

hardware_detect_memory() {
  local key value unit
  HW_RAM_BYTES=0
  while read -r key value unit; do
    [[ $key == MemTotal: ]] && { HW_RAM_BYTES=$(( value * 1024 )); break; }
  done < <(cat "$(hardware_root)/proc/meminfo" 2>/dev/null || true)
  # The kernel keeps a few percent for itself, so 64 GiB shows as about 62.6. Round up to whole
  # GiB, and from 8 GiB on to an even number, which is how memory is sold.
  HW_RAM_GIB=$(( (HW_RAM_BYTES + 1073741823) / 1073741824 ))
  (( HW_RAM_GIB >= 8 && HW_RAM_GIB % 2 )) && HW_RAM_GIB=$(( HW_RAM_GIB + 1 ))
  return 0
}

# ─────────────────────────────────────────────────────────────────────────────────────── GPU ──
# hardware_gpu_vendor PCI_VENDOR_ID: nvidia, amd, intel or other.
hardware_gpu_vendor() {
  case $1 in
    0x10de) echo nvidia ;;
    0x1002) echo amd ;;
    0x8086) echo intel ;;
    *)      echo other ;;
  esac
}

# hardware_nvidia_supported DEVICE_ID: true for Turing (GTX 16xx, RTX 20xx) and newer, which
# the current driver (nvidia-open, 590 and later) supports. Every Turing and newer chip has a
# PCI device id of 0x1e00 or above; Volta, Pascal, Maxwell and older are below it.
hardware_nvidia_supported() { (( $1 >= 0x1e00 )); }

hardware_detect_gpus() {
  local device class vendor id slot name
  HW_GPU_VENDOR=() HW_GPU_ID=() HW_GPU_SLOT=() HW_GPU_NAME=() HW_GPU_BOOT=()
  for device in "$(hardware_root)"/sys/bus/pci/devices/*; do
    class=$(hardware_read "$device/class")
    [[ $class == 0x03* ]] || continue   # 0x03: display controllers (VGA, 3D, other)
    vendor=$(hardware_read "$device/vendor"); id=$(hardware_read "$device/device")
    slot=${device##*/}
    name=''
    if hardware_on_real_root && command -v lspci >/dev/null; then
      name=$(lspci -s "$slot" -mm 2>/dev/null | awk -F'"' '{ print $6 }' || true)
    fi
    HW_GPU_VENDOR+=("$(hardware_gpu_vendor "$vendor")")
    HW_GPU_ID+=("${vendor#0x}:${id#0x}")
    HW_GPU_SLOT+=("$slot")
    HW_GPU_NAME+=("$name")
    if [[ $(hardware_read "$device/boot_vga") == 1 ]]; then HW_GPU_BOOT+=(yes)
    else HW_GPU_BOOT+=(no); fi
  done
  HW_GPU_COUNT=${#HW_GPU_VENDOR[@]}

  # The vendors, each once, in the order found.
  local each
  HW_GPU_VENDORS=''
  for each in "${HW_GPU_VENDOR[@]}"; do
    [[ " $HW_GPU_VENDORS " == *" $each "* ]] || HW_GPU_VENDORS+=${HW_GPU_VENDORS:+ }$each
  done

  # The primary GPU is the one the firmware used to show the boot screen.
  HW_GPU_PRIMARY=${HW_GPU_VENDOR[0]:-none}
  local index
  for index in "${!HW_GPU_BOOT[@]}"; do
    [[ ${HW_GPU_BOOT[index]} == yes ]] && { HW_GPU_PRIMARY=${HW_GPU_VENDOR[index]}; break; }
  done

  # A laptop with two GPUs is a hybrid: the integrated one drives the screen and the other is
  # switched on for games and heavy work (PRIME offload).
  HW_GPU_HYBRID=no
  [[ $HW_CHASSIS == laptop ]] && (( HW_GPU_COUNT >= 2 )) && HW_GPU_HYBRID=yes

  HW_NVIDIA_SUPPORTED=''
  for index in "${!HW_GPU_VENDOR[@]}"; do
    [[ ${HW_GPU_VENDOR[index]} == nvidia ]] || continue
    if hardware_nvidia_supported "0x${HW_GPU_ID[index]#*:}"; then
      HW_NVIDIA_SUPPORTED=${HW_NVIDIA_SUPPORTED:-yes}
    else
      HW_NVIDIA_SUPPORTED=no
    fi
  done
  return 0
}

# hardware_detect_kernels: the kernel packages installed, such as "linux linux-lts". The Arch
# ISO runs linux, and so does a fresh Demiarch install.
hardware_detect_kernels() {
  local base name
  HW_KERNELS=''
  for base in "$(hardware_root)"/usr/lib/modules/*/pkgbase; do
    name=$(hardware_read "$base")
    [[ -n $name && " $HW_KERNELS " != *" $name "* ]] && HW_KERNELS+=${HW_KERNELS:+ }$name
  done
  # Sorted by name, so the order never depends on kernel versions.
  # shellcheck disable=SC2086  # one word per kernel is the point
  HW_KERNELS=$(printf '%s\n' $HW_KERNELS | sort | paste -sd ' ' -)
  HW_KERNELS=${HW_KERNELS:-linux}
  return 0
}

# hardware_choose_gpu_packages [KERNELS]: fill the driver choices from the GPUs found. KERNELS
# defaults to the detected ones; install.sh passes the kernel it is about to install.
#   HW_GPU_PACKAGES         official packages to install
#   HW_GPU_PACKAGES_32BIT   32-bit versions, which Steam and many games under Wine need. They
#                           come from the multilib repository, which Arch leaves off
#   HW_LIB32_DRIVERS        yes when those 32-bit drivers are installed (the default whenever
#                           there are any), no when local.conf turns them off
#   HW_GPU_AUR              AUR packages needed, only for NVIDIA cards older than Turing
#   HW_NVIDIA_DRIVER        the NVIDIA kernel driver package, or empty
#   HW_HYPRLAND_ENV         env lines the Hyprland machine layer should set
#   HW_GPU_OFFLOAD          on a hybrid laptop, how a program is run on the second GPU
hardware_choose_gpu_packages() {
  local kernels=${1:-$HW_KERNELS} kernel
  local -a packages=() packages_32bit=()
  HW_GPU_AUR='' HW_NVIDIA_DRIVER='' HW_HYPRLAND_ENV='' HW_GPU_OFFLOAD=''

  # Mesa is the OpenGL and video-decoding base for every vendor, and Hyprland needs it.
  (( HW_GPU_COUNT )) && { packages+=(mesa); packages_32bit+=(lib32-mesa); }

  if [[ " $HW_GPU_VENDORS " == *" amd "* ]]; then
    packages+=(vulkan-radeon); packages_32bit+=(lib32-vulkan-radeon)
  fi
  if [[ " $HW_GPU_VENDORS " == *" intel "* ]]; then
    packages+=(vulkan-intel intel-media-driver); packages_32bit+=(lib32-vulkan-intel)
  fi
  if [[ " $HW_GPU_VENDORS " == *" nvidia "* ]]; then
    if [[ $HW_NVIDIA_SUPPORTED == yes ]]; then
      # nvidia-open is built for the stock linux kernel. Any other kernel needs the DKMS
      # version, which builds the module for every kernel that has its headers installed.
      if [[ $kernels == linux ]]; then
        HW_NVIDIA_DRIVER=nvidia-open
        packages+=(nvidia-open)
      else
        HW_NVIDIA_DRIVER=nvidia-open-dkms
        packages+=(nvidia-open-dkms dkms)
        for kernel in $kernels; do packages+=("$kernel-headers"); done
      fi
      packages+=(nvidia-utils egl-wayland libva-nvidia-driver)
      packages_32bit+=(lib32-nvidia-utils)
      [[ $HW_GPU_HYBRID == yes ]] && packages+=(nvidia-prime)
      # On a desktop where NVIDIA drives the screens, Hyprland is told to use it for video
      # decoding and GLX. On a hybrid laptop the integrated GPU stays in charge, so not there.
      if [[ $HW_GPU_HYBRID == no && $HW_GPU_PRIMARY == nvidia ]]; then
        HW_HYPRLAND_ENV='LIBVA_DRIVER_NAME=nvidia __GLX_VENDOR_LIBRARY_NAME=nvidia'
      fi
    else
      # Pascal (GTX 10xx) and older: only the legacy driver from the AUR still supports them.
      # Until it is built, the open nouveau driver in mesa runs the card. In a hybrid laptop
      # that changes little day to day: the integrated GPU runs the screen either way, and
      # nouveau runs programs on the NVIDIA GPU with DRI_PRIME=1. The kms hook stays, since
      # nouveau is the driver in use.
      HW_GPU_AUR=nvidia-580xx-dkms
      packages+=(dkms)
      for kernel in $kernels; do packages+=("$kernel-headers"); done
    fi
  fi

  # How a hybrid laptop runs a program on its second GPU: prime-run with the NVIDIA driver,
  # DRI_PRIME=1 with the open drivers (AMD, or nouveau on an old NVIDIA card).
  if [[ $HW_GPU_HYBRID == yes ]]; then
    if [[ -n $HW_NVIDIA_DRIVER ]]; then HW_GPU_OFFLOAD=prime-run
    else HW_GPU_OFFLOAD=DRI_PRIME=1; fi
  fi

  HW_GPU_PACKAGES=${packages[*]}
  HW_GPU_PACKAGES_32BIT=${packages_32bit[*]}
  HW_LIB32_DRIVERS=no
  [[ -n $HW_GPU_PACKAGES_32BIT && $(hardware_local_setting LIB32_DRIVERS) != no ]] \
    && HW_LIB32_DRIVERS=yes
  return 0
}

# hardware_local_setting KEY: a personal choice from local.conf, or nothing. DEMIARCH_<KEY> in
# the environment wins, then the file named by DEMIARCH_LOCAL_CONF, then
# /etc/demiarch/local.conf. The file is read in a subshell, so nothing else leaks out of it.
hardware_local_setting() {
  local key=$1 variable="DEMIARCH_$1" file
  if [[ -n ${!variable:-} ]]; then printf '%s' "${!variable}"; return 0; fi
  file=${DEMIARCH_LOCAL_CONF:-$(hardware_root)/etc/demiarch/local.conf}
  [[ -r $file ]] || return 0
  # shellcheck disable=SC1090
  ( set +u; source "$file" >/dev/null 2>&1; printf '%s' "${!key-}" ) || true
}

# ────────────────────────────────────────────────────────────────────────────────────── boot ──
hardware_detect_boot() {
  local efi
  efi=$(hardware_root)/sys/firmware/efi
  if [[ -d $efi ]]; then
    HW_BOOT_MODE=uefi
    HW_UEFI_BITS=$(hardware_read "$efi/fw_platform_size")
    HW_UEFI_BITS=${HW_UEFI_BITS:-64}
  else
    HW_BOOT_MODE=bios
    HW_UEFI_BITS=''
  fi
  return 0
}

# hardware_detect_system: what the running system itself is built on. On the ISO these mean
# nothing, and install.sh sets them for the new system instead.
hardware_detect_system() {
  local root mountpoint type rest
  root=$(hardware_root)
  HW_ROOT_FILESYSTEM=''
  while read -r _ mountpoint type rest; do
    [[ $mountpoint == / ]] && HW_ROOT_FILESYSTEM=$type
  done < <(cat "$root/proc/mounts" 2>/dev/null || true)
  HW_BOOTLOADER=unknown
  if [[ -f $root/boot/limine.conf || -f $root/boot/limine/limine.conf ]]; then
    HW_BOOTLOADER=limine
  fi
  HW_STORAGE_DISKS='' HW_STORAGE_LAYOUT=''
  return 0
}

# ───────────────────────────────────────────────────────────────────────────────────── disks ──
# hardware_disk_kind BLOCK_DIR: nvme, ssd, hdd, usb, mmc or virtual.
hardware_disk_kind() {
  local block=$1 name=${1##*/} path
  path=$(readlink -f "$block" 2>/dev/null || printf '%s' "$block")
  case $name in
    nvme*)        echo nvme; return ;;
    vd*|xvd*)     echo virtual; return ;;
    mmcblk*)      echo mmc; return ;;
  esac
  # USB: the sysfs path runs through a USB controller, or lsblk reports the transport.
  if [[ $path == */usb* ]]; then echo usb
  elif hardware_on_real_root \
    && [[ $(lsblk -dno TRAN "/dev/$name" 2>/dev/null || true) == usb ]]; then echo usb
  elif [[ $(hardware_read "$block/queue/rotational") == 1 ]]; then echo hdd
  else echo ssd; fi
}

hardware_detect_disks() {
  local block name sectors serial model
  HW_DISK_NAME=() HW_DISK_BYTES=() HW_DISK_KIND=() HW_DISK_MODEL=() HW_DISK_SERIAL=()
  HW_DISK_REMOVABLE=() HW_DISK_READONLY=()
  for block in "$(hardware_root)"/sys/block/*; do
    name=${block##*/}
    case $name in
      nvme*n*|sd*|vd*|xvd*|hd*|mmcblk*) ;;
      *) continue ;;   # loop, ram, zram, dm, md and optical drives are never install targets
    esac
    [[ $name == mmcblk*boot* || $name == mmcblk*rpmb ]] && continue
    sectors=$(hardware_read "$block/size")
    (( ${sectors:-0} > 0 )) || continue   # an empty card reader
    serial=$(hardware_read "$block/device/serial")
    if [[ -z $serial ]] && hardware_on_real_root && command -v lsblk >/dev/null; then
      serial=$(lsblk -dno SERIAL "/dev/$name" 2>/dev/null || true)
    fi
    HW_DISK_NAME+=("/dev/$name")
    HW_DISK_BYTES+=("$(( sectors * 512 ))")   # sysfs always counts 512-byte sectors
    HW_DISK_KIND+=("$(hardware_disk_kind "$block")")
    model=$(hardware_read "$block/device/model")
    [[ -n $model ]] || model=$(hardware_read "$block/device/name")   # SD cards and eMMC
    HW_DISK_MODEL+=("$(hardware_trim "$model")")
    HW_DISK_SERIAL+=("$(hardware_trim "$serial")")
    if [[ $(hardware_read "$block/removable") == 1 ]]; then HW_DISK_REMOVABLE+=(yes)
    else HW_DISK_REMOVABLE+=(no); fi
    if [[ $(hardware_read "$block/ro") == 1 ]]; then HW_DISK_READONLY+=(yes)
    else HW_DISK_READONLY+=(no); fi
  done
  HW_DISK_COUNT=${#HW_DISK_NAME[@]}
  return 0
}

# hardware_disk_label INDEX: one line describing a disk for people, like
# "1TB  EXAMPLE-NVME-1TB  (NVMe SSD, serial 0000000000)".
hardware_disk_label() {
  local index=$1 kind details
  case ${HW_DISK_KIND[index]} in
    nvme) kind="NVMe SSD" ;;   ssd) kind=SSD ;;   hdd) kind="hard drive" ;;
    usb)  kind="USB drive" ;;  mmc) kind="SD card or eMMC" ;;  *) kind="virtual disk" ;;
  esac
  details=$kind${HW_DISK_SERIAL[index]:+, serial ${HW_DISK_SERIAL[index]}}
  printf '%s  %s  (%s)' "$(hardware_size "${HW_DISK_BYTES[index]}")" \
    "${HW_DISK_MODEL[index]:-Unnamed drive}" "$details"
}

# ──────────────────────────────────────────────────────────────────────────── network, input ──
hardware_detect_network() {
  local interface name
  HW_WIFI_INTERFACES='' HW_ETHERNET_INTERFACES=''
  for interface in "$(hardware_root)"/sys/class/net/*; do
    name=${interface##*/}
    [[ $name == lo || ! -e $interface/device ]] && continue   # loopback and virtual links
    if [[ -e $interface/wireless || -e $interface/phy80211 ]]; then
      HW_WIFI_INTERFACES+=${HW_WIFI_INTERFACES:+ }$name
    elif [[ $(hardware_read "$interface/type") == 1 ]]; then
      HW_ETHERNET_INTERFACES+=${HW_ETHERNET_INTERFACES:+ }$name
    fi
  done
  if [[ -n $HW_WIFI_INTERFACES ]]; then HW_WIFI=yes; else HW_WIFI=no; fi
  HW_BLUETOOTH=no
  local adapter
  for adapter in "$(hardware_root)"/sys/class/bluetooth/hci*; do
    [[ -e $adapter ]] && { HW_BLUETOOTH=yes; break; }
  done
  return 0
}

# Touchpads and touchscreens, from the kernel's input device list. A touchpad is named like one
# or is a clickpad (pointer and buttonpad properties). A touchscreen reports direct touch with
# absolute positions and is not a pen. Virtual devices are skipped.
hardware_detect_input() {
  local line name='' properties=0 absolute=no virtual=no lower
  HW_TOUCHPAD=no HW_TOUCHSCREEN=no
  _hardware_input_device() {
    lower=${name,,}
    # Virtual devices, such as a remote desktop's pointer, are not part of the machine.
    if [[ $virtual == yes ]]; then name='' properties=0 absolute=no virtual=no; return; fi
    if [[ $lower == *touchpad* || $lower == *trackpad* || $lower == *glidepoint* ]] \
      || (( (properties & 5) == 5 )); then
      HW_TOUCHPAD=yes
    elif (( properties & 2 )) && [[ $absolute == yes ]] \
      && [[ $lower != *pen* && $lower != *stylus* ]]; then
      HW_TOUCHSCREEN=yes
    fi
    name='' properties=0 absolute=no virtual=no
  }
  while IFS= read -r line; do
    case $line in
      'N: Name='*)  name=${line#N: Name=}; name=${name//\"/} ;;
      'B: PROP='*)  properties=$(( 16#${line#B: PROP=} )) ;;
      'B: ABS='*)   absolute=yes ;;
      'S: Sysfs=/devices/virtual/'*) virtual=yes ;;
      '')           [[ -n $name ]] && _hardware_input_device ;;
    esac
  done < <(cat "$(hardware_root)/proc/bus/input/devices" 2>/dev/null || true; echo)
  unset -f _hardware_input_device
  return 0
}

# Monitors, from the kernel's display connectors, so it works with or without a desktop
# running. Best effort: a driver that doesn't report connectors simply shows none.
hardware_detect_monitors() {
  local connector name mode
  HW_MONITOR=()
  for connector in "$(hardware_root)"/sys/class/drm/card*-*; do
    [[ $(hardware_read "$connector/status") == connected ]] || continue
    name=${connector##*/}; name=${name#card*-}
    mode=$(hardware_read "$connector/modes")
    case $name in
      eDP*|LVDS*|DSI*) HW_MONITOR+=("$name ${mode:-unknown} internal") ;;
      *)               HW_MONITOR+=("$name ${mode:-unknown} external") ;;
    esac
  done
  HW_MONITOR_COUNT=${#HW_MONITOR[@]}
  return 0
}

# ──────────────────────────────────────────────────────────────────────────────────── detect ──
hardware_detect() {
  hardware_detect_virtualization
  hardware_detect_chassis
  hardware_detect_cpu
  hardware_detect_memory
  hardware_detect_gpus
  hardware_detect_kernels
  hardware_choose_gpu_packages "$HW_KERNELS"
  hardware_detect_boot
  hardware_detect_system
  hardware_detect_disks
  hardware_detect_network
  hardware_detect_input
  hardware_detect_monitors
  return 0
}

# ───────────────────────────────────────────────────────────────────────────── hardware.conf ──
# hardware_conf_line KEY VALUE: one KEY="value" line that bash can source safely.
hardware_conf_line() {
  local value=$2
  value=${value//\\/\\\\}; value=${value//\"/\\\"}
  value=${value//\$/\\\$}; value=${value//\`/\\\`}
  printf '%s="%s"\n' "$1" "$value"
}

# hardware_conf: print hardware.conf from the HW_* variables. Run hardware_detect first.
hardware_conf() {
  local index number
  cat <<'HEADER'
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Demiarch hardware file: what was detected on this machine. It is generated, so don't edit it;
# run "demiarch hardware --write" again instead. Personal choices belong in local.conf.
# ──────────────────────────────────────────────────────────────────────────────────────────────
HEADER
  hardware_conf_line HARDWARE_CONF_VERSION "$HARDWARE_CONF_VERSION"
  hardware_conf_line GENERATED "$(date '+%Y-%m-%dT%H:%M:%S%z')"
  echo
  echo '# Machine'
  hardware_conf_line MACHINE_VENDOR "$HW_MACHINE_VENDOR"
  hardware_conf_line MACHINE_MODEL "$HW_MACHINE_MODEL"
  hardware_conf_line CHASSIS "$HW_CHASSIS"
  hardware_conf_line CHASSIS_TYPE "$HW_CHASSIS_TYPE"
  hardware_conf_line BATTERY "$HW_BATTERY"
  hardware_conf_line VIRTUALIZATION "$HW_VIRTUALIZATION"
  hardware_conf_line BOOT_MODE "$HW_BOOT_MODE"
  hardware_conf_line UEFI_BITS "$HW_UEFI_BITS"
  echo
  echo '# Processor and memory'
  hardware_conf_line CPU_VENDOR "$HW_CPU_VENDOR"
  hardware_conf_line CPU_MODEL "$HW_CPU_MODEL"
  hardware_conf_line CPU_THREADS "$HW_CPU_THREADS"
  hardware_conf_line MICROCODE "$HW_MICROCODE"
  hardware_conf_line FIRMWARE "$HW_FIRMWARE"
  hardware_conf_line RAM_GIB "$HW_RAM_GIB"
  echo
  echo '# Graphics. GPU_n is "vendor pci-id slot boot-gpu name".'
  hardware_conf_line GPU_COUNT "$HW_GPU_COUNT"
  for index in "${!HW_GPU_VENDOR[@]}"; do
    number=$(( index + 1 ))
    hardware_conf_line "GPU_$number" "${HW_GPU_VENDOR[index]} ${HW_GPU_ID[index]} \
${HW_GPU_SLOT[index]} ${HW_GPU_BOOT[index]}${HW_GPU_NAME[index]:+ ${HW_GPU_NAME[index]}}"
  done
  hardware_conf_line GPU_VENDORS "$HW_GPU_VENDORS"
  hardware_conf_line GPU_PRIMARY "$HW_GPU_PRIMARY"
  hardware_conf_line GPU_HYBRID "$HW_GPU_HYBRID"
  hardware_conf_line GPU_OFFLOAD "$HW_GPU_OFFLOAD"
  hardware_conf_line NVIDIA_SUPPORTED "$HW_NVIDIA_SUPPORTED"
  hardware_conf_line NVIDIA_DRIVER "$HW_NVIDIA_DRIVER"
  hardware_conf_line GPU_PACKAGES "$HW_GPU_PACKAGES"
  hardware_conf_line GPU_PACKAGES_32BIT "$HW_GPU_PACKAGES_32BIT"
  hardware_conf_line LIB32_DRIVERS "$HW_LIB32_DRIVERS"
  hardware_conf_line GPU_AUR "$HW_GPU_AUR"
  hardware_conf_line HYPRLAND_ENV "$HW_HYPRLAND_ENV"
  hardware_conf_line KERNELS "$HW_KERNELS"
  echo
  echo '# Storage. DISK_n is "device bytes kind removable model / serial".'
  hardware_conf_line DISK_COUNT "$HW_DISK_COUNT"
  for index in "${!HW_DISK_NAME[@]}"; do
    number=$(( index + 1 ))
    hardware_conf_line "DISK_$number" "${HW_DISK_NAME[index]} ${HW_DISK_BYTES[index]} \
${HW_DISK_KIND[index]} ${HW_DISK_REMOVABLE[index]} \
${HW_DISK_MODEL[index]} / ${HW_DISK_SERIAL[index]}"
  done
  hardware_conf_line ROOT_FILESYSTEM "$HW_ROOT_FILESYSTEM"
  hardware_conf_line STORAGE_DISKS "$HW_STORAGE_DISKS"
  hardware_conf_line STORAGE_LAYOUT "$HW_STORAGE_LAYOUT"
  hardware_conf_line BOOTLOADER "$HW_BOOTLOADER"
  echo
  echo '# Network and input'
  hardware_conf_line WIFI "$HW_WIFI"
  hardware_conf_line WIFI_INTERFACES "$HW_WIFI_INTERFACES"
  hardware_conf_line ETHERNET_INTERFACES "$HW_ETHERNET_INTERFACES"
  hardware_conf_line BLUETOOTH "$HW_BLUETOOTH"
  hardware_conf_line TOUCHPAD "$HW_TOUCHPAD"
  hardware_conf_line TOUCHSCREEN "$HW_TOUCHSCREEN"
  echo
  echo '# Monitors connected when this was generated. MONITOR_n is "connector mode place".'
  hardware_conf_line MONITOR_COUNT "$HW_MONITOR_COUNT"
  for index in "${!HW_MONITOR[@]}"; do
    hardware_conf_line "MONITOR_$(( index + 1 ))" "${HW_MONITOR[index]}"
  done
}
