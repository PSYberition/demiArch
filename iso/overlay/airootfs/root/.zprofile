# demiArch: the guided installer starts by itself on tty1, the screen the stick boots to.
# tty2 and tty3 stay ordinary rescue shells. Leaving the installer's menu with "Open rescue
# shell" ends up at the prompt below. Boot with demiarch.shell on the kernel command line to
# get a plain shell on tty1.
if [[ $(tty) == /dev/tty1 && -z ${DEMIARCH_LIVE_STARTED:-} ]] \
    && ! grep -Fqw demiarch.shell /proc/cmdline; then
  export DEMIARCH_LIVE_STARTED=1
  demiarch-live
fi
