#!/bin/bash
# Cycle the internal panel off/on under KDE and log what each eDP link
# training ended on. Looking for HBR3 trainings that end at PE < 2.
#
# usage: ./edp-training-check.sh [cycles]     (default 600, ~40 min)
# Run as your user in a Plasma session, no external monitor. Needs sudo.

n=${1:-600}
dbg=/sys/module/drm/parameters/debug
out=edp-training-check-$(date +%Y%m%d-%H%M%S).txt

command -v kscreen-doctor >/dev/null || { echo "kscreen-doctor not found" >&2; exit 1; }
sudo -v || exit 1

old=$(cat $dbg)
restore() { echo "$old" | sudo tee $dbg >/dev/null; kscreen-doctor --dpms on >/dev/null 2>&1; }
trap 'restore; exit 130' INT TERM
echo 0x100 | sudo tee $dbg >/dev/null	# DP debug: logs training results

temp() {
	cat /sys/class/thermal/thermal_zone*/temp /sys/class/hwmon/hwmon*/temp*_input 2>/dev/null |
		sort -n | tail -1 | awk '{print int($1 / 1000)}'
}

{
	echo "$(cat /sys/class/dmi/id/product_name), kernel $(uname -r)"
	echo "start: battery $(cat /sys/class/power_supply/BAT*/capacity | head -1)%, $(temp)C"
} | tee "$out"

bad=0
for i in $(seq "$n"); do
	mark="edp-check $$ $i"
	echo "$mark" | sudo tee /dev/kmsg >/dev/null
	kscreen-doctor --dpms off >/dev/null 2>&1
	sleep 1
	kscreen-doctor --dpms on >/dev/null 2>&1
	sleep 2

	# log lines since the mark that look like
	#   ... [drm:dp_log_training_result] HBR3x4 pass VS=1, PE=2, DS=...
	res=$(sudo dmesg | sed "1,/$mark/d" | grep 'VS=' |
		sed 's/.*] //; s/, DS=.*//' | tr '\n' ';')

	flag=
	if echo "$res" | grep -q 'HBR3[^;]*PE=[01]'; then
		flag="  <-- BAD"
		bad=$((bad + 1))
	fi
	echo "$i: ${res:-no training logged} $(temp)C$flag" | tee -a "$out"
	[ -n "$flag" ] && sleep 15	# time to look for flicker
	sudo -v
done
restore

echo "bad: $bad of $n" | tee -a "$out"
echo "report: $out"
