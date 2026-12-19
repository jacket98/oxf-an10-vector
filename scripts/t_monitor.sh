echo "boot_id=$(cat /proc/sys/kernel/random/boot_id) uptime=$(cut -d. -f1 /proc/uptime) load=$(cut -d' ' -f1-3 /proc/loadavg)"
echo "root: uid=$(id -u) adbd=$(pidof adbd)"
echo "relay/keeper:"
for d in /proc/[0-9]*; do c=$(cat $d/comm 2>/dev/null) || continue; case "$c" in cve*) echo "  ${d#/proc/} $c cg=$(cat $d/cgroup | tail -1)";; esac; done
echo "daemons:"
for n in zn-daemon vectord; do for p in $(pidof $n); do echo "  $n/$p cg=$(cat /proc/$p/cgroup | tail -1)"; done; done
echo "zygote: $(getprop init.svc.zygote) / $(getprop init.svc.zygote_secondary)"
for p in $(pidof zygote64 zygote); do echo "  zygote/$p zygisk=$(grep -ci zygisk /proc/$p/maps 2>/dev/null) vector=$(grep -ci vector /proc/$p/maps 2>/dev/null)"; done
echo "system_server=$(pidof system_server) vector_maps=$(grep -ci vector /proc/$(pidof system_server)/maps 2>/dev/null)"
echo "cli: $(/data/adb/modules/zygisk_vector/cli status 2>&1 | tr '\n' ' ')"
echo "zn: $(/data/adb/modules/zygisksu/bin/zygiskd status 2>&1 | grep -E 'zygote_states|inject_state|modules64' | tr '\n' ' ')"
echo "wlan0 routes: $(ip route show table wlan0 2>/dev/null | tr '\n' ';')"
echo "rootrelays:"
for p in $(ps -A -o PID,PPID,NAME | awk '$2==1 && $3=="sh" {print $1}'); do echo "  sh/$p cg=$(cat /proc/$p/cgroup | tail -1)"; done
echo "recent crash/errors:"
logcat -d -t 400 2>/dev/null | grep -aiE 'FATAL EXCEPTION|system_server.*died|VectorDaemon.*(crash|fatal)|SIGSEGV' | tail -5
