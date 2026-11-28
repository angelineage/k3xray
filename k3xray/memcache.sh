#!/bin/sh
# K3 Xray runtime memory cache
# Keep the sampling toolchain in /tmp (tmpfs) so the polling loop never has to
# re-read squashfs (/dev/root -> mtdblock4) on a cold page cache.
#
# One busybox copy plus symlinks covers every applet the scripts use; separate
# copies would waste 554KB each and still miss the applet that matters.
# curl/socat/jq are real binaries and are copied as-is.

MEMDIR=/tmp/k3xray-mem
rebuild=0
[ -x "$MEMDIR/bin/busybox" ] || rebuild=1
[ -x "$MEMDIR/bin/curl" ] || rebuild=1
[ -f "$MEMDIR/lib/libcurl.so.4" ] || rebuild=1
[ -f "$MEMDIR/etc/ca-certificates.crt" ] || rebuild=1
# Applets added after the first build must be linked too, otherwise they fall
# back to /bin/<applet> on squashfs and cost a full busybox read per exec.
[ -L "$MEMDIR/bin/usleep" ] || rebuild=1

if [ "$rebuild" = 1 ]; then
    mkdir -p "$MEMDIR/bin" "$MEMDIR/lib" "$MEMDIR/etc" 2>/dev/null
    cp /bin/busybox "$MEMDIR/bin/busybox" 2>/dev/null
    chmod 755 "$MEMDIR/bin/busybox" 2>/dev/null
    for a in sh sleep usleep mv nc cat ls rm mkdir cp sed tr cut grep base64 flock awk printf; do
        ln -sf busybox "$MEMDIR/bin/$a" 2>/dev/null
    done
    cp /usr/sbin/curl "$MEMDIR/bin/curl" 2>/dev/null
    cp /usr/sbin/socat "$MEMDIR/bin/socat" 2>/dev/null
    cp /koolshare/k3xray/jq "$MEMDIR/bin/jq" 2>/dev/null
    for l in /usr/lib/libcurl.so.4 /usr/lib/libssl.so.1.1 /usr/lib/libcrypto.so.1.1 \
             /usr/lib/libz.so.1 /usr/lib/libiconv.so.2 /usr/lib/libuuid.so.1 \
             /lib/libc.so.0 /lib/libgcc_s.so.1 /lib/libdl.so.0 \
             /lib/libpthread.so.0 /lib/ld-uClibc.so.0; do
        [ -f "$l" ] && cp "$l" "$MEMDIR/lib/" 2>/dev/null
    done
    # Every HTTPS request re-reads the 208KB CA bundle from squashfs (~410
    # sectors); the site-latency probe does 9 of them per sweep.
    cp /etc/ssl/certs/ca-certificates.crt "$MEMDIR/etc/ca-certificates.crt" 2>/dev/null
fi

export LD_LIBRARY_PATH="$MEMDIR/lib"
export CURL_CA_BUNDLE="$MEMDIR/etc/ca-certificates.crt"
export SSL_CERT_FILE="$MEMDIR/etc/ca-certificates.crt"
export PATH="$MEMDIR/bin:/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin"
