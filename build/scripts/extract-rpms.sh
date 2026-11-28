#!/bin/sh
# Extract the downloaded aarch64 RPMs into build/fedora43 without root.
# cpio --no-preserve-owner avoids the chown() calls that fail unprivileged.
set -e
cd "$(dirname "$0")/.."
DEST=fedora43
mkdir -p "$DEST"
count=0
for r in rpms/*.rpm; do
	rpm2cpio "$r" | ( cd "$DEST" && cpio -idm --no-preserve-owner --quiet ) || {
		echo "WARN: failed $r" >&2
	}
	count=$((count + 1))
done
echo "extracted $count rpms into $DEST"
