# debian-13-amd64.manifest.json: provenance

A complete copy of ../package.manifest.json (the packager reads one manifest; lists replace rather than merge), one
folder deeper, with `backends.appimage.validation.allowedSystemLibraries` filled in for Debian 13 (trixie) amd64.
These libraries stay on the user's system; none is bundled. Keep the two manifests in step.

The list is gnustep-packager's from its last Debian 13 build (of 508b079), with package versions read on its Debian 13
host on 2026-12-29. It has 77 entries (the covering message said 79; 77 were listed). New dependencies since 508b079 may
need more entries: the strict check names any that are missing.

libc6 2.41-12+deb13u6 (ld-linux-x86-64.so.2, libc, libm, libresolv); libgcc-s1, libstdc++6 14.2.0-19; libavahi-client3,
libavahi-common3 0.8-16; libbrotli1 1.1.0-2+deb13u1; libbz2-1.0 1.0.8-6; libcairo2 1.18.4-1+b1; libcap2 1:2.75-10+deb13u1+b3;
libcom-err2 1.47.2-3+b12; libssl3t64 3.5.10-1~deb13u1; libcurl3t64-gnutls 8.14.1-2+deb13u7; libdbus-1-3 1.16.6-0+deb13u1;
libdeflate0 1.23-2; libexpat1 2.9.0-1~deb13u1; libffi8 3.4.8-2; libfontconfig1 2.15.0-2.3; libfreetype6 2.13.3+dfsg-1+deb13u2;
libgmp10 2:6.3.0+dfsg-3; libgnutls30t64 3.8.9-3+deb13u4; libgssapi-krb5-2, libk5crypto3, libkrb5-3, libkrb5support0
1.21.3-5+deb13u2; libhogweed6t64, libnettle8t64 3.10.1-1; libicu76 76.1-4; libidn2-0 2.3.8-2; libjbig0 2.1-6.1+b2;
libjpeg62-turbo 1:2.1.5-4; libkeyutils1 1.6.3-6; libldap2 2.6.10+dfsg-1; liblerc4 4.0.0+ds-5; liblzma5 5.8.1-1+deb13u2;
libnghttp2-14 1.64.0-1.1+deb13u2; libnghttp3-9 1.8.0-1; libngtcp2-16, libngtcp2-crypto-gnutls8 1.11.0-1+deb13u1;
libp11-kit0 0.25.5-3; libpixman-1-0 0.44.0-3; libpng16-16t64 1.6.48-1+deb13u6; libpsl5t64 0.21.2-1.1+b1;
librtmp1 2.4+20151223.gitfa8646d.1-2+b5; libsasl2-2 2.1.28+dfsg1-9; libssh2-1t64 1.11.1-1+deb13u2; libsystemd0 257.13-1~deb13u1;
libtasn1-6 4.20.0-2+deb13u1; libtiff6 4.7.0-3+deb13u3; libunistring5 1.3-2; libuuid1 2.41.5-0+deb13u1; libwebp7, libsharpyuv0
1.5.0-0.1; libxml2 2.12.7+dfsg+really2.9.14-2.1+deb13u3; libxslt1.1 1.1.35-1.2+deb13u3; zlib1g 1:1.3.dfsg+really1.3.1-1+deb13u1;
libzstd1 1.5.7+dfsg-1+deb13u1; libice6 2:1.1.1-1; libsm6 2:1.2.6-1; libx11-6 2:1.8.12-1; libxau6 1:1.0.11-1; libxcb1,
libxcb-render0, libxcb-shm0 1.17.0-2+b1; libxdmcp6 1:1.1.5-1; libxext6 2:1.3.4-1+b3; libxfixes3 1:6.0.0-2+b4; libxft2
2.3.6-1+b4; libxrender1 1:0.9.12-1; libxt6t64 1:1.2.1-1.2+b2.

Added for 0.1.1 (gnustep-packager, from its build of the Adwaita theme at the pinned commit with this toolchain,
2026-12-30): libglib-2.0.so.0, libgobject-2.0.so.0, libgio-2.0.so.0, libgmodule-2.0.so.0, libmount.so.1,
libselinux.so.1, libblkid.so.1, libpcre2-8.so.0 and libatomic.so.1, which the Adwaita theme links through glib. A Debian
desktop has them all. Package versions not recorded yet.
