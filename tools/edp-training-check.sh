#!/usr/bin/env bash
# Check how the laptop's internal eDP panel trains its link on an AMD GPU.
#
# Turns the internal screen off and on again in a loop and, after each time,
# reads from the kernel log which link rate and drive settings the link
# training ended on. Built to look for one specific fault: on the HP ZBook
# Ultra G1a 14 with the Samsung OLED panel (SDC 0x41B3), a training at HBR3
# now and then ends at pre-emphasis 1 instead of 2, and the screen then
# flickers until it is turned off and on again.
#
#   ./edp-training-check.sh            600 cycles, about 40 minutes
#   ./edp-training-check.sh 100        100 cycles
#
# Run it as your normal user, in a terminal on the desktop of the laptop
# itself (not over ssh), with no external monitor attached. It asks for your
# sudo password. Leave the machine alone while it runs: the screen goes dark
# for a second in every cycle. Ctrl+C stops it and puts things back.
#
# What it changes while it runs, and puts back at the end:
#   - the DRM debug level (/sys/module/drm/parameters/debug), so that the
#     kernel logs the result of each link training;
#   - the screen's power state.
# Nothing is installed and nothing else is written, apart from the report
# file edp-training-check-<date>.txt in the current directory. The report
# holds the laptop model, kernel version, panel model and one line per
# cycle; no serial numbers.
#
# Works with KDE Plasma, GNOME (Ubuntu's default), sway, Hyprland and X11
# sessions, and on a text console. Needs: bash, sudo, dmesg, awk, sed.
set -u

CYCLES=${1:-600}
OFF_SECS=1		# how long the screen stays off
SETTLE_SECS=2		# wait after switching it on again
REPORT=$PWD/edp-training-check-$(date +%Y%m%d-%H%M%S).txt
DEBUG_PARAM=/sys/module/drm/parameters/debug

die() { echo "edp-training-check: $*" >&2; exit 1; }

case $CYCLES in ''|*[!0-9]*) die "usage: $0 [number of cycles]" ;; esac
[ "$(id -u)" -ne 0 ] || die "run it as your normal user, not as root (it calls sudo itself)"
[ -e "$DEBUG_PARAM" ] || die "no $DEBUG_PARAM: is this a Linux system with DRM graphics?"

EDP=$(ls -d /sys/class/drm/card*-eDP-* 2>/dev/null | head -n1)
[ -n "$EDP" ] || die "no internal eDP panel found"
grep -qi amdgpu "$EDP/device/device/uevent" 2>/dev/null ||
	die "the internal panel is not driven by amdgpu; this test is for AMD graphics"
OUTPUT=${EDP##*/card[0-9]-}

# --- How to turn the screen off and on in this session ----------------------

desktop=$(echo "${XDG_CURRENT_DESKTOP:-}" | tr '[:upper:]' '[:lower:]')
if [ "${XDG_SESSION_TYPE:-tty}" = tty ] && [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
	METHOD=console
elif command -v kscreen-doctor >/dev/null && [[ $desktop == *kde* ]]; then
	METHOD=kde
elif command -v busctl >/dev/null && [[ $desktop == *gnome* || $desktop == *unity* ]]; then
	METHOD=gnome
elif command -v swaymsg >/dev/null && [ -n "${SWAYSOCK:-}" ]; then
	METHOD=sway
elif command -v hyprctl >/dev/null && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
	METHOD=hyprland
elif command -v xset >/dev/null && [ -n "${DISPLAY:-}" ] && [ "${XDG_SESSION_TYPE:-}" = x11 ]; then
	METHOD=x11
else
	die "do not know how to turn the screen off on this desktop (${XDG_CURRENT_DESKTOP:-unknown}).
Switch to a text console (Ctrl+Alt+F3), log in and run the script there."
fi

gnome_power() {	# 3 = off, 0 = on
	busctl --user set-property org.gnome.Mutter.DisplayConfig \
		/org/gnome/Mutter/DisplayConfig org.gnome.Mutter.DisplayConfig \
		PowerSaveMode i "$1"
}

screen() {	# screen off|on
	case $METHOD:$1 in
	kde:*)		kscreen-doctor --dpms "$1" >/dev/null 2>&1 ;;
	gnome:off)	gnome_power 3 ;;
	gnome:on)	gnome_power 0 ;;
	sway:*)		swaymsg "output * power $1" >/dev/null ;;
	hyprland:*)	hyprctl dispatch dpms "$1" >/dev/null ;;
	x11:*)		xset dpms force "$1" ;;
	console:off)	echo 4 | sudo tee /sys/class/graphics/fb0/blank >/dev/null ;;
	console:on)	echo 0 | sudo tee /sys/class/graphics/fb0/blank >/dev/null ;;
	esac
}

# --- Kernel log --------------------------------------------------------------

klog() { sudo dmesg --color=never 2>/dev/null || sudo dmesg; }

# Training results logged after the given marker line, one per line, as
# rate:result:VS/PE, for example HBR3x4:pass:1/2
results_since() {	# results_since <marker>
	klog | awk -v m="$1" 'index($0, m) { seen = 1; next } seen' |
		sed -n 's/.*\] \([A-Z0-9.]*x[0-9]\) \([A-Za-z ]*\) VS=\([0-9]\), PE=\([0-9]\).*/\1:\2:\3\/\4/p' |
		tr ' ' '_'
}

# Symbol error count per lane from the panel (DPCD 0x210-0x217), if the
# kernel offers the AUX device. Reading clears the counters.
AUX=$(ls -d "$EDP"/drm_dp_aux* 2>/dev/null | head -n1)
AUX=${AUX:+/dev/${AUX##*/}}
errors() {
	[ -n "$AUX" ] && [ -c "$AUX" ] || { echo "n/a"; return; }
	set -- $(sudo dd if="$AUX" bs=1 skip=$((0x210)) count=8 2>/dev/null | od -An -tx1)
	[ $# -eq 8 ] || { echo "n/a"; return; }
	echo "$(( (0x$2 << 8 | 0x$1) & 0x7fff )),$(( (0x$4 << 8 | 0x$3) & 0x7fff )),$(( (0x$6 << 8 | 0x$5) & 0x7fff )),$(( (0x$8 << 8 | 0x$7) & 0x7fff ))"
}

# --- Machine description -----------------------------------------------------

panel_id() {	# manufacturer letters and product code from the EDID, e.g. SDC 0x41B3
	set -- $(od -An -tu1 -j8 -N4 "$EDP/edid" 2>/dev/null)
	[ $# -eq 4 ] || { echo unknown; return; }
	local m=$(( $1 << 8 | $2 ))
	printf "%b%b%b 0x%02X%02X\n" \
		"\\$(printf %03o $(( (m >> 10 & 31) + 64 )))" \
		"\\$(printf %03o $(( (m >> 5 & 31) + 64 )))" \
		"\\$(printf %03o $(( (m & 31) + 64 )))" "$4" "$3"
}

power() {
	local ac bat t max=0
	ac=$(cat /sys/class/power_supply/A*/online 2>/dev/null | head -n1)
	bat=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1)
	for t in $(cat /sys/class/thermal/thermal_zone*/temp /sys/class/hwmon/hwmon*/temp*_input 2>/dev/null); do
		[ "$t" -gt "$max" ] 2>/dev/null && max=$t
	done
	echo "ac=${ac:-?} battery=${bat:-?}% temp=$((max / 1000))C"
}

# --- Run ---------------------------------------------------------------------

echo "This turns the internal screen off and on $CYCLES times (about $(( CYCLES * (OFF_SECS + SETTLE_SECS + 1) / 60 + 1 )) minutes)."
echo "It needs sudo to read the kernel log."
sudo -v || die "sudo is needed"

ORIG_DEBUG=$(cat "$DEBUG_PARAM")
cleanup() {
	echo "$ORIG_DEBUG" | sudo tee "$DEBUG_PARAM" >/dev/null 2>&1
	screen on
}
trap 'cleanup; echo; echo "Stopped. Report so far: $REPORT"; exit 130' INT TERM
# 0x100: DisplayPort messages, which include the link training result.
echo 0x100 | sudo tee "$DEBUG_PARAM" >/dev/null || die "cannot set the DRM debug level"

{
	echo "edp-training-check report, $(date '+%F %T')"
	echo "machine:  $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) $(cat /sys/class/dmi/id/product_name 2>/dev/null)"
	echo "bios:     $(cat /sys/class/dmi/id/bios_version 2>/dev/null)"
	echo "kernel:   $(uname -r)"
	echo "distro:   $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}")"
	echo "desktop:  ${XDG_CURRENT_DESKTOP:-none} (${XDG_SESSION_TYPE:-tty}), screen switched through: $METHOD"
	echo "panel:    $OUTPUT, $(panel_id)"
	echo "errors:   $([ -n "$AUX" ] && echo "read from $AUX" || echo "not available (no DP AUX device)")"
	echo "start:    $(power)"
	echo
} | tee "$REPORT"

bad=0 hbr3=0 other=0 none=0
for i in $(seq 1 "$CYCLES"); do
	marker="edp-training-check cycle $i/$$"
	echo "$marker" | sudo tee /dev/kmsg >/dev/null
	screen off
	sleep "$OFF_SECS"
	screen on
	sleep "$SETTLE_SECS"
	res=$(results_since "$marker" | tr '\n' ' ')
	res=${res% }
	errors >/dev/null
	sleep 1
	err=$(errors)

	verdict=ok
	case " $res " in
	"  ")	verdict="NO TRAINING LOGGED"; none=$((none + 1)) ;;
	*" HBR3x"?":pass:"?"/"[01]" "*)	verdict="BAD: HBR3 below pre-emphasis 2"; bad=$((bad + 1)); hbr3=$((hbr3 + 1)) ;;
	*" HBR3x"*)	hbr3=$((hbr3 + 1)) ;;
	*)	other=$((other + 1)) ;;
	esac
	line="cycle $i: ${res:-none}  errors/lane: $err  $(power)  $verdict"
	echo "$line" | tee -a "$REPORT"
	if [ "$verdict" != ok ] && [ "$verdict" != "NO TRAINING LOGGED" ]; then
		echo "    Look at the screen now: is it flickering? (pausing 15 s)" | tee -a "$REPORT"
		sleep 15
		echo "    errors/lane over those 15 s: $(errors)" | tee -a "$REPORT"
	fi
	sudo -v
done
cleanup
trap - INT TERM

{
	echo
	echo "Summary"
	echo "  cycles:                              $CYCLES"
	echo "  trained at HBR3:                     $hbr3"
	echo "  of those, ended below pre-emphasis 2: $bad"
	echo "  trained at another rate:             $other"
	echo "  no training in the kernel log:       $none"
	if [ "$bad" -gt 0 ]; then
		echo "  Result: the fault was seen $bad time(s)."
	elif [ "$hbr3" -eq 0 ]; then
		echo "  Result: nothing to say. The link never trained at HBR3 here, so this"
		echo "  run could not show the fault. On a desktop that drives the panel at 8"
		echo "  bits per colour the link uses a lower rate. Try again from a text"
		echo "  console: Ctrl+Alt+F3, log in, run the script there."
	else
		echo "  Result: the fault was not seen in $hbr3 trainings at HBR3."
	fi
	echo "  end:    $(power)"
} | tee -a "$REPORT"
echo
echo "Report written to $REPORT"
