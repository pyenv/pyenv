#!/usr/bin/env bats

load test_helper

_setup() {
  export PYTHON_BUILD_CACHE_PATH="$BATS_TEST_TMPDIR/cache"
  export MAKE=make
  export MAKE_OPTS="-j 2"
  export CC=cc
  export -n PYTHON_CONFIGURE_OPTS
  export -n CONFIGURE_OPTS
  export -n CPPFLAGS
  export -n PYTHON_CPPFLAGS
  export -n CFLAGS
  export -n PYTHON_CFLAGS
  export -n LDFLAGS
  export -n PYTHON_LDFLAGS
  export -n PKG_CONFIG_PATH
  export -n PKG_CONFIG_LIBDIR
  export -n CPATH
  export -n C_INCLUDE_PATH
  export -n OPENSSLDIR
  export -n PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA
  export -n PYTHON_BUILD_MACPORTS_OPENSSL_FORMULA
  export -n PYTHON_BUILD_USE_HOMEBREW
  export -n PYTHON_BUILD_SKIP_HOMEBREW
  export -n PYTHON_BUILD_USE_MACPORTS
  export -n PYTHON_BUILD_SKIP_MACPORTS

  mkdir -p "$INSTALL_ROOT"
  stub md5 false
  stub curl false
}

executable() {
  local file="$1"
  mkdir -p "${file%/*}"
  cat > "$file"
  chmod +x "$file"
}

cached_tarball() {
  mkdir -p "$PYTHON_BUILD_CACHE_PATH"
  pushd "$PYTHON_BUILD_CACHE_PATH" >/dev/null
  tarball "$@"
  popd >/dev/null
}

tarball() {
  local name="$1"
  shift
  local path="$PWD/$name"
  local configure="${1:-configure}"
  shift || true

  executable "$path/$configure" <<OUT
#!$BASH
echo "$name: CFLAGS=\"\$CFLAGS\" CPPFLAGS=\"\$CPPFLAGS\" LDFLAGS=\"\$LDFLAGS\" PKG_CONFIG_PATH=\"\$PKG_CONFIG_PATH\" KERNEL_BITS=\"\$KERNEL_BITS\"" >> build.log
echo "$name:" "\$@" >> build.log
OUT

  tar czf "${path}.tar.gz" -C "${path%/*}" "$name"
}

stub_make_install() {
  stub "$MAKE" \
    " : echo \"$MAKE \$@\" >> build.log" \
    "${1:-install} : echo \"$MAKE \$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"
}

stub_pkg_config() {
  local version="$1"
  local includedir="${2:-}"
  executable "$BATS_TEST_TMPDIR/bin/pkg-config" <<OUT
#!$BASH
if [ "\$1" = "--modversion" ] && [ "\$2" = "openssl" ]; then
  if [ -n "$version" ]; then
    echo "$version"
    exit 0
  fi
  exit 1
elif [ "\$1" = "--variable=includedir" ] && [ "\$2" = "openssl" ]; then
  if [ -n "$includedir" ]; then
    echo "$includedir"
    exit 0
  fi
  exit 1
fi
exit 1
OUT
}

stub_system_openssl_dir() {
  local sys_ssl="$BATS_TEST_TMPDIR/sys-ssl"
  mkdir -p "$sys_ssl/certs"
  printf '%s\n' "FAKE-CA-BUNDLE" > "$sys_ssl/cert.pem"
  executable "$BATS_TEST_TMPDIR/bin/openssl" <<OUT
#!$BASH
if [ "\$1" = "version" ] && [ "\$2" = "-d" ]; then
  echo 'OPENSSLDIR: "$sys_ssl"'
  exit 0
fi
exit 1
OUT
  echo "$sys_ssl"
}

write_opensslv_h() {
  local incdir="$1"
  mkdir -p "$incdir/openssl"
  cat > "$incdir/openssl/opensslv.h"
}

assert_build_log() {
  run cat "$INSTALL_ROOT/build.log"
  assert_output
}

@test "macOS: compatible system OpenSSL does not fall through to bundled build" {
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
echo "brew-called" >&2
exit 1
OUT
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "OpenSSL 3.2.0 23 Nov 2023"; }
has_broken_mac_openssl && echo "bare-broken" || echo "bare-ok"
prefer_openssl3
has_broken_mac_openssl && echo "prefer3-broken" || echo "prefer3-ok"
DEF
  assert_success
  assert_output <<'OUT'
bare-ok
prefer3-ok
OUT
  unstub uname
  unstub sw_vers
}

@test "macOS: incompatible Homebrew OpenSSL falls back to bundled build and exports keychain certs" {
  cached_tarball "openssl-3.6.1" "config"
  cached_tarball "Python-3.12.13"

  local brew_ssl4="$BATS_TEST_TMPDIR/homebrew-openssl4"
  mkdir -p "$brew_ssl4"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = "--prefix openssl@4" ]; then
  echo "$brew_ssl4"
else
  exit 1
fi
OUT
  executable "$BATS_TEST_TMPDIR/bin/security" <<OUT
#!$BASH
echo "CERT:\$*"
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'
  export PYTHON_BUILD_SKIP_MACPORTS=1
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub make

  run cat "$INSTALL_ROOT/openssl/ssl/cert.pem"
  assert_success
  assert_output <<'OUT'
CERT:find-certificate -a -p /Library/Keychains/System.keychain
CERT:find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain
OUT

  assert_build_log <<OUT
openssl-3.6.1: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS="64"
openssl-3.6.1: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl --libdir=lib zlib-dynamic no-ssl3 shared no-docs no-apps no-tests
make -j 2
make install
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS="64"
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl=${INSTALL_ROOT}/openssl --with-openssl-rpath=${INSTALL_ROOT}/openssl/lib
make -j 2
make install
OUT
}

@test "macOS: incompatible system OpenSSL 4.0 under prefer_openssl3 selects Homebrew openssl@3" {
  local brew_ssl3="$BATS_TEST_TMPDIR/homebrew-openssl3"
  mkdir -p "$brew_ssl3"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = "--prefix openssl@3" ]; then
  echo "$brew_ssl3"
else
  exit 1
fi
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "OpenSSL 4.0.0 1 Jan 2026"; }
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
has_broken_mac_openssl && echo "bundled" || echo "reused"
printf '%s\n' "${PYTHON_CONFIGURE_OPTS_ARRAY[@]}"
DEF
  assert_success
  assert_output <<OUT
python-build: use openssl@3 from homebrew
reused
--enable-shared
--libdir=${INSTALL_ROOT}/lib
--with-openssl=${brew_ssl3}
OUT

  unstub uname
  unstub sw_vers
}

@test "Linux: compatible OpenSSL 3.x via pkg-config skips bundled build under prefer_openssl3" {
  cached_tarball "Python-3.12.13"
  stub uname '-s : echo Linux'
  stub_pkg_config "3.2.0"
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT
}

@test "Linux: OpenSSL 4.0 via pkg-config is compatible under prefer_openssl3_to_4" {
  cached_tarball "Python-3.14.6"
  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3_to_4
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
install_package "openssl-4.0.3" "http://example.com/openssl-4.0.3.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.14.6" "http://example.com/Python-3.14.6.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.14.6: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.14.6: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT
}

@test "Linux: OpenSSL 1.1.1w is compatible under prefer_openssl3 and prefer_openssl11" {
  stub uname '-s : echo Linux'
  stub_pkg_config "1.1.1w"

  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "p3-broken" || echo "p3-ok"
unset PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA _PYTHON_BUILD_OPENSSL_MIN_VERSION
prefer_openssl11
has_broken_mac_openssl && echo "p11-broken" || echo "p11-ok"
DEF
  assert_success
  assert_output <<'OUT'
p3-ok
p11-ok
OUT
  unstub uname
}

@test "Linux: OpenSSL 3.x is compatible under require_openssl3" {
  stub uname '-s : echo Linux'
  stub_pkg_config "3.5.5"

  run_inline_definition <<'DEF'
require_openssl3
has_broken_mac_openssl && echo "broken" || echo "ok"
DEF
  assert_success "ok"
  unstub uname
}

@test "Linux: PKG_CONFIG_PATH overrides incompatible system pkg-config" {
  stub uname '-s : echo Linux'
  local custom_pc="$BATS_TEST_TMPDIR/custom-pc"
  mkdir -p "$custom_pc"
  cat > "$custom_pc/openssl.pc" <<'PC'
Name: OpenSSL
Version: 3.2.0
PC
  executable "$BATS_TEST_TMPDIR/bin/pkg-config" <<OUT
#!$BASH
if [ "\$1" = "--modversion" ] && [ "\$2" = "openssl" ]; then
  if [ -n "\$PKG_CONFIG_PATH" ] && [ -r "\$PKG_CONFIG_PATH/openssl.pc" ]; then
    sed -n 's/^Version:[[:space:]]*//p' "\$PKG_CONFIG_PATH/openssl.pc"
  else
    echo "4.0.0"
  fi
  exit 0
fi
exit 1
OUT
  export PKG_CONFIG_PATH="$custom_pc"

  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "broken" || echo "ok"
DEF
  assert_success "ok"
  unstub uname
}

@test "Linux: OpenSSL 4.0 under prefer_openssl3 triggers bundled OpenSSL 3.x build with rpath and CA links" {
  cached_tarball "openssl-3.6.1" "config"
  cached_tarball "Python-3.12.13"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  local sys_ssl
  sys_ssl="$(stub_system_openssl_dir)"
  executable "$BATS_TEST_TMPDIR/bin/security" <<OUT
#!$BASH
echo "security-must-not-run" >&2
exit 99
OUT
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert [ -L "$INSTALL_ROOT/openssl/ssl/cert.pem" ]
  assert_equal "$(readlink "$INSTALL_ROOT/openssl/ssl/cert.pem")" "$sys_ssl/cert.pem"
  assert [ -L "$INSTALL_ROOT/openssl/ssl/certs" ]
  assert_equal "$(readlink "$INSTALL_ROOT/openssl/ssl/certs")" "$sys_ssl/certs"

  assert_build_log <<OUT
openssl-3.6.1: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-3.6.1: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl --libdir=lib zlib-dynamic no-ssl3 shared no-docs no-apps no-tests -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl=${INSTALL_ROOT}/openssl --with-openssl-rpath=${INSTALL_ROOT}/openssl/lib
make -j 2
make install
OUT
}

@test "Linux: OpenSSL 1.0.2 under prefer_openssl3 (CPython 3.10) triggers bundled build with LDFLAGS rpath" {
  cached_tarball "openssl-3.6.5" "config"
  cached_tarball "Python-3.10.22"

  stub uname '-s : echo Linux'
  stub_pkg_config "1.0.2u"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.5" "http://example.com/openssl-3.6.5.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.10.22" "http://example.com/Python-3.10.22.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
openssl-3.6.5: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-3.6.5: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl --libdir=lib zlib-dynamic no-ssl3 shared no-docs no-apps no-tests -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-3.10.22: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-3.10.22: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl=${INSTALL_ROOT}/openssl
make -j 2
make install
OUT
}

@test "Linux: OpenSSL 1.1.0 under prefer_openssl3 triggers bundled fallback" {
  stub uname '-s : echo Linux'
  stub_pkg_config "1.1.0j"

  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "broken" || echo "ok"
DEF
  assert_success "broken"
  unstub uname
}

@test "Linux: OpenSSL 1.1.1 and 4.0 under require_openssl3 trigger bundled fallback" {
  cached_tarball "openssl-3.6.5" "config"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub_pkg_config "1.1.1w"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
require_openssl3
install_package "openssl-3.6.5" "http://example.com/openssl-3.6.5.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.6.2" "http://example.com/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
openssl-3.6.5: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-3.6.5: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl --libdir=lib zlib-dynamic no-ssl3 shared no-docs no-apps no-tests -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-3.6.2: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  run_inline_definition <<'DEF'
require_openssl3
has_broken_mac_openssl && echo "broken" || echo "ok"
DEF
  assert_success "broken"
  unstub uname
}

@test "Linux: OpenSSL 3.x under 2.7.18 formula triggers bundled OpenSSL 1.1.1 build" {
  cached_tarball "openssl-1.1.1v" "config"
  cached_tarball "Python-2.7.18"

  stub uname '-s : echo Linux'
  stub_pkg_config "3.2.0"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="${PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA:-openssl@1.1 openssl@1.0}"
install_package "openssl-1.1.1v" "http://example.com/openssl-1.1.1v.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-2.7.18" "http://example.com/Python-2.7.18.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
openssl-1.1.1v: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-1.1.1v: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl zlib-dynamic no-ssl3 shared no-tests -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-2.7.18: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-2.7.18: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT
}

@test "Linux: OpenSSL 3.x with openssl-1.0.* definition triggers bundled OpenSSL 1.0.2 build while 1.0.2 skips it" {
  cached_tarball "openssl-1.0.2k" "config"
  cached_tarball "Python-3.4.7"

  stub uname '-s : echo Linux'
  stub_pkg_config "3.2.0"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
install_package "openssl-1.0.2k" "http://example.com/openssl-1.0.2k.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.4.7" "http://example.com/Python-3.4.7.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
openssl-1.0.2k: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-1.0.2k: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl zlib-dynamic no-ssl3 shared no-ssl2 no-krb5 -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-3.4.7: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-3.4.7: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT

  rm -f "$INSTALL_ROOT/build.log"
  stub uname '-s : echo Linux'
  stub_pkg_config "1.0.2u"
  stub_make_install

  run_inline_definition <<'DEF'
install_package "openssl-1.0.2k" "http://example.com/openssl-1.0.2k.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.4.7" "http://example.com/Python-3.4.7.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.4.7: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.4.7: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT
}

@test "Linux: LibreSSL via header or pkg-config includedir triggers bundled fallback" {
  local libressl_inc="$BATS_TEST_TMPDIR/libressl-inc"
  write_opensslv_h "$libressl_inc" <<'HDR'
#define LIBRESSL_VERSION_NUMBER 0x3080200fL
#define LIBRESSL_VERSION_TEXT   "LibreSSL 3.8.2"
#define OPENSSL_VERSION_NUMBER  0x20000000L
#define OPENSSL_VERSION_TEXT    LIBRESSL_VERSION_TEXT
HDR

  stub uname '-s : echo Linux'
  stub_pkg_config ""
  export CPPFLAGS="-I${libressl_inc}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "hdr-broken" || echo "hdr-ok"
DEF
  assert_success "hdr-broken"
  unstub uname

  unset CPPFLAGS
  stub uname '-s : echo Linux'
  stub_pkg_config "3.8.2" "$libressl_inc"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "pc-broken" || echo "pc-ok"
DEF
  assert_success "pc-broken"
  unstub uname
}

@test "Linux: parses OPENSSL_VERSION_MAJOR/MINOR/PATCH (3.x and 4.x) from header without pkg-config" {
  local inc3="$BATS_TEST_TMPDIR/inc-355"
  write_opensslv_h "$inc3" <<'HDR'
# define OPENSSL_VERSION_MAJOR  3
# define OPENSSL_VERSION_MINOR  5
# define OPENSSL_VERSION_PATCH  5
# define OPENSSL_VERSION_STR "3.5.5"
# define OPENSSL_VERSION_NUMBER          \
    ( (OPENSSL_VERSION_MAJOR<<28)        \
      |(OPENSSL_VERSION_MINOR<<20)       \
      |(OPENSSL_VERSION_PATCH<<4)        \
      |0x0L )
HDR

  local inc4="$BATS_TEST_TMPDIR/inc-400"
  write_opensslv_h "$inc4" <<'HDR'
# define OPENSSL_VERSION_MAJOR  4
# define OPENSSL_VERSION_MINOR  0
# define OPENSSL_VERSION_PATCH  0
# define OPENSSL_VERSION_STR "4.0.0"
HDR

  stub uname '-s : echo Linux'
  stub_pkg_config ""

  export CPPFLAGS="-I${inc3}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "v3-broken" || echo "v3-ok"
DEF
  assert_success "v3-ok"
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc4}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "v4-p3-broken" || echo "v4-p3-ok"
unset PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA _PYTHON_BUILD_OPENSSL_MIN_VERSION
prefer_openssl3_to_4
has_broken_mac_openssl && echo "v4-p34-broken" || echo "v4-p34-ok"
DEF
  assert_success
  assert_output <<'OUT'
v4-p3-broken
v4-p34-ok
OUT
  unstub uname
}

@test "Linux: parses OPENSSL_VERSION_NUMBER hex macros and OPENSSL_VERSION_STR without pkg-config" {
  local inc111="$BATS_TEST_TMPDIR/inc-111"
  write_opensslv_h "$inc111" <<'HDR'
# define OPENSSL_VERSION_NUMBER  0x1010117fL
# define OPENSSL_VERSION_TEXT    "OpenSSL 1.1.1w  11 Sep 2023"
HDR

  local inc110="$BATS_TEST_TMPDIR/inc-110"
  write_opensslv_h "$inc110" <<'HDR'
#define OPENSSL_VERSION_NUMBER 0x101000afL /* 1.1.0j */
HDR

  local inc102="$BATS_TEST_TMPDIR/inc-102"
  write_opensslv_h "$inc102" <<'HDR'
#define OPENSSL_VERSION_NUMBER 0x100020bfL
HDR

  local inc098="$BATS_TEST_TMPDIR/inc-098"
  write_opensslv_h "$inc098" <<'HDR'
#define OPENSSL_VERSION_NUMBER 0x009081ffL
HDR

  local inc_str="$BATS_TEST_TMPDIR/inc-str"
  write_opensslv_h "$inc_str" <<'HDR'
#define OPENSSL_VERSION_STR "4.0.1"
HDR

  stub uname '-s : echo Linux'
  stub_pkg_config ""

  export CPPFLAGS="-I${inc111}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "111-broken" || echo "111-ok"
DEF
  assert_success "111-ok"
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc110}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "110-broken" || echo "110-ok"
DEF
  assert_success "110-broken"
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc102}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "102-p3-broken" || echo "102-p3-ok"
export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="openssl@1.0"
unset _PYTHON_BUILD_OPENSSL_MIN_VERSION
has_broken_mac_openssl && echo "102-f10-broken" || echo "102-f10-ok"
DEF
  assert_success
  assert_output <<'OUT'
102-p3-broken
102-f10-ok
OUT
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc098}"
  run_inline_definition <<'DEF'
has_broken_mac_openssl && echo "098-broken" || echo "098-ok"
DEF
  assert_success "098-broken"
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc_str}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "str-p3-broken" || echo "str-p3-ok"
unset PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA _PYTHON_BUILD_OPENSSL_MIN_VERSION
prefer_openssl3_to_4
has_broken_mac_openssl && echo "str-p34-broken" || echo "str-p34-ok"
DEF
  assert_success
  assert_output <<'OUT'
str-p3-broken
str-p34-ok
OUT
  unstub uname
}

@test "Linux: user CPPFLAGS header takes precedence over incompatible system pkg-config" {
  cached_tarball "Python-3.12.13"

  local custom_inc="$BATS_TEST_TMPDIR/custom-ssl/include"
  local custom_lib="$BATS_TEST_TMPDIR/custom-ssl/lib"
  write_opensslv_h "$custom_inc" <<'HDR'
# define OPENSSL_VERSION_MAJOR 3
# define OPENSSL_VERSION_MINOR 2
# define OPENSSL_VERSION_PATCH 0
HDR
  mkdir -p "$custom_lib"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  stub_make_install
  export CPPFLAGS="-I${custom_inc}"
  export LDFLAGS="-L${custom_lib}"

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include -I${custom_inc}" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib -L${custom_lib}" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib
make -j 2
make install
OUT
}

@test "Linux: explicit --with-openssl in CONFIGURE_OPTS and PYTHON_CONFIGURE_OPTS bypasses detection" {
  cached_tarball "Python-3.12.13"
  local custom_ssl="$BATS_TEST_TMPDIR/custom-openssl"
  mkdir -p "$custom_ssl"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  stub_make_install
  export CONFIGURE_OPTS="--with-openssl=${custom_ssl}"

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl=${custom_ssl}
make -j 2
make install
OUT

  unset CONFIGURE_OPTS
  rm -f "$INSTALL_ROOT/build.log"
  stub uname '-s : echo Linux'
  stub_make_install
  export PYTHON_CONFIGURE_OPTS="--with-openssl ${custom_ssl}"

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl ${custom_ssl}
make -j 2
make install
OUT
}

@test "Linux: PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA override controls version compatibility" {
  stub uname '-s : echo Linux'
  stub_pkg_config "3.2.0"

  export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="openssl@1.1"
  run_inline_definition <<'DEF'
prefer_openssl11
has_broken_mac_openssl && echo "f11-broken" || echo "f11-ok"
DEF
  assert_success "f11-broken"
  unstub uname

  stub uname '-s : echo Linux'
  export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="openssl@3.5"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "f35-on-32-broken" || echo "f35-on-32-ok"
DEF
  assert_success "f35-on-32-broken"
  unstub uname

  stub uname '-s : echo Linux'
  stub_pkg_config "3.5.5"
  export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="openssl@3.5"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "f35-on-35-broken" || echo "f35-on-35-ok"
DEF
  assert_success "f35-on-35-ok"
  unstub uname
}

@test "Linux: custom OPENSSLDIR with existing cert.pem is preserved during bundled build" {
  cached_tarball "openssl-3.6.1" "config"
  cached_tarball "Python-3.12.13"

  local custom_ssldir="$BATS_TEST_TMPDIR/custom-openssldir"
  mkdir -p "$custom_ssldir"
  printf '%s\n' "USER-CUSTOM-CA" > "$custom_ssldir/cert.pem"
  export OPENSSLDIR="$custom_ssldir"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  run cat "$custom_ssldir/cert.pem"
  assert_success "USER-CUSTOM-CA"
  run cat "$INSTALL_ROOT/build.log"
  assert_output_contains "openssl-3.6.1: --prefix=${INSTALL_ROOT}/openssl --openssldir=${custom_ssldir}"
}

@test "Linux: bundled OpenSSL build preserves user CPPFLAGS and LDFLAGS ahead of system flags" {
  cached_tarball "openssl-3.6.1" "config"
  cached_tarball "Python-3.12.13"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  stub_system_openssl_dir >/dev/null
  stub_make_install
  stub_make_install

  export CPPFLAGS="-I${BATS_TEST_TMPDIR}/extra/include"
  export LDFLAGS="-L${BATS_TEST_TMPDIR}/extra/lib"

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
openssl-3.6.1: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/include -I${BATS_TEST_TMPDIR}/extra/include" LDFLAGS="-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib -L${BATS_TEST_TMPDIR}/extra/lib" PKG_CONFIG_PATH="" KERNEL_BITS=""
openssl-3.6.1: --prefix=${INSTALL_ROOT}/openssl --openssldir=${INSTALL_ROOT}/openssl/ssl --libdir=lib zlib-dynamic no-ssl3 shared no-docs no-apps no-tests -Wl,-rpath,${INSTALL_ROOT}/openssl/lib
make -j 2
make install
Python-3.12.13: CFLAGS="" CPPFLAGS="-I${INSTALL_ROOT}/openssl/include -I${INSTALL_ROOT}/include -I${BATS_TEST_TMPDIR}/extra/include" LDFLAGS="-L${INSTALL_ROOT}/openssl/lib -Wl,-rpath,${INSTALL_ROOT}/openssl/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib -L${BATS_TEST_TMPDIR}/extra/lib" PKG_CONFIG_PATH="${INSTALL_ROOT}/openssl/lib/pkgconfig" KERNEL_BITS=""
Python-3.12.13: --prefix=${INSTALL_ROOT} --enable-shared --libdir=${INSTALL_ROOT}/lib --with-openssl=${INSTALL_ROOT}/openssl --with-openssl-rpath=${INSTALL_ROOT}/openssl/lib
make -j 2
make install
OUT
}

@test "Linux: detects OpenSSL headers via CONFIGURE_OPTS CPPFLAGS, CFLAGS -isystem, and CPATH" {
  local inc3="$BATS_TEST_TMPDIR/hdr-320"
  write_opensslv_h "$inc3" <<'HDR'
# define OPENSSL_VERSION_MAJOR 3
# define OPENSSL_VERSION_MINOR 2
# define OPENSSL_VERSION_PATCH 0
HDR

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  export CONFIGURE_OPTS="CPPFLAGS=-I${inc3}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "cfg-broken" || echo "cfg-ok"
DEF
  assert_success "cfg-ok"
  unstub uname

  unset CONFIGURE_OPTS
  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  export CFLAGS="-isystem ${inc3}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "isystem-broken" || echo "isystem-ok"
DEF
  assert_success "isystem-ok"
  unstub uname

  unset CFLAGS
  stub uname '-s : echo Linux'
  stub_pkg_config ""
  export CPATH=":${inc3}:"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "cpath-broken" || echo "cpath-ok"
DEF
  assert_success "cpath-ok"
  unstub uname
}

@test "Linux: Homebrew OpenSSL is used on incompatible system OpenSSL when Homebrew is enabled" {
  local brew_ssl3="$BATS_TEST_TMPDIR/linuxbrew-openssl3"
  mkdir -p "$brew_ssl3"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = "--prefix openssl@3" ]; then
  echo "$brew_ssl3"
else
  exit 1
fi
OUT
  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  export PYTHON_BUILD_USE_HOMEBREW=1

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
has_broken_mac_openssl && echo "bundled" || echo "brew-used"
printf '%s\n' "${PYTHON_CONFIGURE_OPTS_ARRAY[@]}"
DEF
  assert_success
  assert_output <<OUT
python-build: use openssl@3 from homebrew
brew-used
--enable-shared
--libdir=${INSTALL_ROOT}/lib
--with-openssl=${brew_ssl3}
OUT

  unstub uname
}

@test "Linux: header parser handles C++ comments on hex version and LibreSSL mentions in comments" {
  local inc_cpp="$BATS_TEST_TMPDIR/hdr-cpp-comment"
  write_opensslv_h "$inc_cpp" <<'HDR'
#define OPENSSL_VERSION_NUMBER 0x1000215fL// 1.0.2u
HDR

  local inc_txt="$BATS_TEST_TMPDIR/hdr-text-comment"
  write_opensslv_h "$inc_txt" <<'HDR'
#define OPENSSL_VERSION_TEXT "OpenSSL 3.2.0 23 Nov 2023" /* not LibreSSL */
HDR

  stub uname '-s : echo Linux'
  stub_pkg_config ""

  export CPPFLAGS="-I${inc_cpp}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "cpp-p3-broken" || echo "cpp-p3-ok"
export PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA="openssl@1.0"
unset _PYTHON_BUILD_OPENSSL_MIN_VERSION
has_broken_mac_openssl && echo "cpp-f10-broken" || echo "cpp-f10-ok"
DEF
  assert_success
  assert_output <<'OUT'
cpp-p3-broken
cpp-f10-ok
OUT
  unstub uname

  stub uname '-s : echo Linux'
  export CPPFLAGS="-I${inc_txt}"
  run_inline_definition <<'DEF'
prefer_openssl3
has_broken_mac_openssl && echo "txt-broken" || echo "txt-ok"
DEF
  assert_success "txt-ok"
  unstub uname
}

@test "Linux: trailing-slash OPENSSLDIR matching system SSL dir does not create a self-referential symlink" {
  cached_tarball "openssl-3.6.1" "config"
  cached_tarball "Python-3.12.13"

  stub uname '-s : echo Linux'
  stub_pkg_config "4.0.0"
  local sys_ssl
  sys_ssl="$(stub_system_openssl_dir)"
  export OPENSSLDIR="${sys_ssl}/"
  stub_make_install
  stub_make_install

  run_inline_definition <<'DEF'
prefer_openssl3
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
install_package "openssl-3.6.1" "http://example.com/openssl-3.6.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.12.13" "http://example.com/Python-3.12.13.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert [ -d "$sys_ssl/certs" ]
  refute test -L "$sys_ssl/certs"
  run cat "$sys_ssl/cert.pem"
  assert_success "FAKE-CA-BUNDLE"
}
