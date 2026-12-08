#!/bin/sh
# Runs after the root filesystem is assembled, before it is packed into the
# kernel's initramfs.
set -eu
TARGET_DIR=$1

# Nothing variant-specific goes in here: both kernels embed this same root
# filesystem.

# Nothing in this image uses the network, and no log daemon should compete
# with the test for the kernel log.
for s in S40network S01syslogd S02klogd S50crond; do
	rm -f "$TARGET_DIR/etc/init.d/$s"
done

# The full-screen picture the test shows, so that flicker can be seen.
# board/flickerfix/background.jpg is used if it exists (needs python3-pil);
# otherwise a test picture is generated.
BOARD_DIR=$(dirname "$0")
mkdir -p "$TARGET_DIR/usr/share/flickerfix"
if [ -f "$BOARD_DIR/background.jpg" ]; then
	python3 "$BOARD_DIR/mkbackground.py" "$TARGET_DIR/usr/share/flickerfix/background.bgrx" "$BOARD_DIR/background.jpg"
else
	python3 "$BOARD_DIR/mkbackground.py" "$TARGET_DIR/usr/share/flickerfix/background.bgrx"
fi
