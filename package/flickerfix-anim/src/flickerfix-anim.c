// SPDX-License-Identifier: GPL-2.0
/*
 * Scroll a picture sideways across the framebuffer, forever.
 *
 *   flickerfix-anim <picture.bgrx> [rows-to-leave-at-the-top] [pixels-per-frame]
 *
 * The picture is raw 32-bit pixels in the framebuffer's own size and layout.
 * The top rows are left alone: the console prints the test status there.
 * Frames are written with pwrite(), which is what makes the DRM framebuffer
 * emulation push them to the screen.
 */
#include <fcntl.h>
#include <linux/fb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	struct fb_var_screeninfo var;
	struct fb_fix_screeninfo fix;
	struct timespec frame = { 0, 25 * 1000 * 1000 };	/* 40 frames/s at most */
	unsigned char *pic, *out;
	size_t row, size, shift = 0;
	unsigned int top = 128, step = 8, y;
	struct stat st;
	int fb, in;

	if (argc < 2) {
		fprintf(stderr, "usage: %s <picture.bgrx> [top-rows] [step]\n", argv[0]);
		return 2;
	}
	if (argc > 2)
		top = atoi(argv[2]);
	if (argc > 3)
		step = atoi(argv[3]);

	fb = open("/dev/fb0", O_RDWR);
	if (fb < 0 || ioctl(fb, FBIOGET_VSCREENINFO, &var) || ioctl(fb, FBIOGET_FSCREENINFO, &fix)) {
		perror("/dev/fb0");
		return 1;
	}
	row = (size_t)var.xres * 4;
	size = row * var.yres;
	in = open(argv[1], O_RDONLY);
	if (in < 0 || fstat(in, &st)) {
		perror(argv[1]);
		return 1;
	}
	if (var.bits_per_pixel != 32 || fix.line_length != row ||
	    (size_t)st.st_size != size || top >= var.yres || step >= var.xres) {
		fprintf(stderr, "%s does not fit a %ux%u, %u bpp framebuffer\n",
			argv[1], var.xres, var.yres, var.bits_per_pixel);
		return 1;
	}
	pic = malloc(size);
	out = malloc(size);
	if (!pic || !out || read(in, pic, size) != (ssize_t)size) {
		fprintf(stderr, "cannot load %s\n", argv[1]);
		return 1;
	}

	for (;;) {
		/* Every row rotated left by "shift" bytes. */
		for (y = top; y < var.yres; y++) {
			memcpy(out + y * row, pic + y * row + shift, row - shift);
			memcpy(out + y * row + row - shift, pic + y * row, shift);
		}
		if (pwrite(fb, out + top * row, size - top * row, top * row) < 0) {
			perror("write to /dev/fb0");
			return 1;
		}
		shift = (shift + (size_t)step * 4) % row;
		nanosleep(&frame, NULL);
	}
}
