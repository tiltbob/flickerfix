#!/bin/bash
# Cycle the internal panel off/on and log what each eDP link
# training ended on. Looking for HBR3 trainings that end at PE < 2.
#
# usage: ./edp-training-check.sh [cycles]     (default 600, ~40 min)
# Run as your user in a desktop session, no external monitor. Needs sudo.
# Set up for KDE Plasma; see blank_screen/restore_screen for other desktops.

n=${1:-600}
dbg=/sys/module/drm/parameters/debug
out=edp-training-check-$(date +%Y%m%d-%H%M%S).txt

sudo -v || exit 1

# These three are for KDE Plasma. Change them for your desktop.
blank_screen() { kscreen-doctor --dpms off >/dev/null 2>&1; }
restore_screen() { kscreen-doctor --dpms on >/dev/null 2>&1; }
no_screen_lock() { kde-inhibit --screenSaver "$@"; }

# keep the machine from suspending or locking until this script exits
until_exit="tail --pid=$$ -f /dev/null"
systemd-inhibit --what=sleep:idle:handle-lid-switch --why="edp-training-check" $until_exit &
no_screen_lock $until_exit &

old=$(sudo cat $dbg)
restore() { echo "$old" | sudo tee $dbg >/dev/null; restore_screen; }
trap 'restore; exit 130' INT TERM
echo 0x100 | sudo tee $dbg >/dev/null	# DP debug: logs training results

temp() {
	cat /sys/class/thermal/thermal_zone*/temp /sys/class/hwmon/hwmon*/temp*_input 2>/dev/null |
		sort -n | tail -1 | awk '{print int($1 / 1000)}'
}

# panel's symbol error counters (DPCD 0x210-0x217): two bytes per lane,
# low byte first, top bit of the second is a "valid" flag. Reading resets them.
lane_errors() {
	set -- $(sudo dd if=/dev/drm_dp_aux0 bs=1 skip=528 count=8 2>/dev/null | od -An -tu1)
	echo $(( ($2 & 127) * 256 + $1 )) $(( ($4 & 127) * 256 + $3 )) \
	     $(( ($6 & 127) * 256 + $5 )) $(( ($8 & 127) * 256 + $7 ))
}

model=$(cat /sys/class/dmi/id/product_name)
echo "$model, kernel $(uname -r)" | tee "$out"

bad=0
for i in $(seq "$n"); do
	mark="edp-check $$ $i"
	echo "$mark" | sudo tee /dev/kmsg >/dev/null
	blank_screen
	sleep 1
	restore_screen
	sleep 2

	# last training result since the mark, e.g.
	#   ... [drm:dp_log_training_result] HBR3x4 pass VS=1, PE=2, DS=...
	line=$(sudo dmesg | grep -A 100000 "$mark" | grep 'VS=' | tail -1)
	res=${line##*] }

	flag=
	if echo "$res" | grep -q 'HBR3.*PE=[01]'; then
		flag="  <-- BAD"
		bad=$((bad + 1))
	fi
	battery=$(cat /sys/class/power_supply/BAT*/capacity)
	echo "$i: ${res:-no training logged}, battery $battery%, $(temp)C$flag" | tee -a "$out"
	if [ -n "$flag" ]; then
		lane_errors >/dev/null
		sleep 15	# time to look for flicker
		echo "     errors per lane in 15s: $(lane_errors)" | tee -a "$out"
	fi
done
restore

echo "bad: $bad of $n" | tee -a "$out"
echo "report: $out"
