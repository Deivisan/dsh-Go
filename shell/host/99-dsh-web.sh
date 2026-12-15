#!/system/bin/sh
# 99-dsh-web.sh — sobe o dsh-web (porta fixa 3080) no boot via KernelSU service.d.
# Reversível: rm /data/adb/service.d/99-dsh-web.sh
LOG=/data/local/tmp/dsh-web-boot.log
(
  i=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ $i -lt 120 ]; do
    i=$((i+1)); sleep 2
  done
  sleep 5
  echo "$(date '+%F %T') dsh-web-boot start" >> "$LOG"
  [ -x /data/adb/arch-enter ] && /data/adb/arch-enter -c "/home/deivi/Projetos/dsh-go/shell/host/dsh-web-serve.sh" >> "$LOG" 2>&1
  echo "$(date '+%F %T') dsh-web-boot fim rc=$?" >> "$LOG"
) >/dev/null 2>&1 &
