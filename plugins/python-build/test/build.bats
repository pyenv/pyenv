#!/usr/bin/env bats

load test_helper
_setup() {
  export PYTHON_BUILD_CACHE_PATH="$BATS_TEST_TMPDIR/cache"
  export MAKE=make
  export MAKE_OPTS="-j 2"
  export CC=cc
  export -n PYTHON_CONFIGURE_OPTS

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
  local configure="$1"
  if [[ ${configure:0:1} == "-" ]]; then configure=; fi
  configure="$path/${configure:-configure}"
  shift || true
  local extra_vars var_name
  if [[ $# -gt 0 ]]; then
    for var_name in "$@"; do
      extra_vars="${extra_vars:+$extra_vars }$var_name=\$$var_name"
    done
  fi

  executable "$configure" <<OUT
#!$BASH
echo "$name: CFLAGS=\\"\$CFLAGS\\" CPPFLAGS=\\"\$CPPFLAGS\\" LDFLAGS=\\"\$LDFLAGS\\" PKG_CONFIG_PATH=\\"\$PKG_CONFIG_PATH\\"" >> build.log
echo "$name:" "\$@" \${PYTHONOPT:+PYTHONOPT=\$PYTHONOPT} >> build.log
${extra_vars:+echo $name: $extra_vars >>build.log}
OUT

  for file; do
    mkdir -p "$(dirname "${path}/${file}")"
    touch "${path}/${file}"
  done

  tar czf "${path}.tar.gz" -C "${path%/*}" "$name"
}

stub_make_install() {
  stub "$MAKE" \
    " : echo \"$MAKE \$@\" >> build.log" \
    "${1:-install} : echo \"$MAKE \$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"
}

assert_build_log() {
  run cat "$INSTALL_ROOT/build.log"
  assert_output
}

stub_tcltk() {
  local tcltk_prefix="${1:?}"
  mkdir -p "$tcltk_prefix/lib"
  cat >"$tcltk_prefix/lib/tclConfig.sh" <<!
TCL_INCLUDE_SPEC='-I${tcltk_prefix}/include'
TCL_LIB_SPEC='-L${tcltk_prefix}/lib -ltclX.Y'
!
  cat >"$tcltk_prefix/lib/tkConfig.sh" <<!
TK_INCLUDE_SPEC='-I${tcltk_prefix}/include'
TK_LIB_SPEC='-L${tcltk_prefix}/lib -ltkX.Y'
!

}

@test "yaml is installed for python" {
  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install

  install_fixture definitions/needs-yaml
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
yaml-0.1.6: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
yaml-0.1.6: --prefix=$INSTALL_ROOT
make -j 2
make install
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "apply global and package-specific flags, package flags come later to have precedence" {
  local yaml_configure="yaml_configure"

  export YAML_CONFIGURE="./$yaml_configure"
  export YAML_PREFIX_PATH=yaml_prefix_path
  export YAML_CONFIGURE_OPTS="yaml_configure_opt1 yaml_configure_opt2"
  export YAML_MAKE_OPTS="yaml_make_opt1 yaml_make_opt2"
  export YAML_CFLAGS="yaml_cflag1 yaml_cflag2"
  export YAML_CPPFLAGS="yaml_cppflag1 yaml_cppflag2"
  export YAML_LDFLAGS="yaml_ldflag1 yaml_ldflag2"
  export CONFIGURE_OPTS="configure_opt1 configure_opt2"
  export MAKE_OPTS="make_opt1 make_opt2"
  export MAKE_INSTALL_OPTS="make_install_opt1 make_install_opt2"
  export PYTHON_MAKE_INSTALL_OPTS="python_make_install_opt1 python_make_install_opt2"
  export PYTHON_MAKE_INSTALL_TARGET="python_make_install_target"

  cached_tarball "yaml-0.1.6" "$yaml_configure"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install "$PYTHON_MAKE_INSTALL_TARGET"


  install_fixture definitions/needs-yaml
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
yaml-0.1.6: CFLAGS="yaml_cflag1 yaml_cflag2" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include yaml_cppflag1 yaml_cppflag2" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib yaml_ldflag1 yaml_ldflag2" PKG_CONFIG_PATH=""
yaml-0.1.6: --prefix=yaml_prefix_path configure_opt1 configure_opt2 yaml_configure_opt1 yaml_configure_opt2
make make_opt1 make_opt2 yaml_make_opt1 yaml_make_opt2
make install make_install_opt1 make_install_opt2
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib configure_opt1 configure_opt2
make make_opt1 make_opt2
make python_make_install_target make_install_opt1 make_install_opt2 python_make_install_opt1 python_make_install_opt2
OUT
}

@test "configure and make commands are written to the build log with the build variables" {
  export TMPDIR="$BATS_TEST_TMPDIR"
  export YAML_CFLAGS="yaml_cflag1 yaml_cflag2"
  export CONFIGURE_OPTS="configure_opt1"

  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install

  install_fixture definitions/needs-yaml
  assert_success

  unstub uname
  unstub make

  local log
  log="$(cat "$BATS_TEST_TMPDIR"/python-build.*.log)"

  run grep -F "python-build: running: " <<<"$log"
  assert_success
  # 2 packages x (configure, make, make install)
  [ "${#lines[@]}" -eq 6 ]

  # yaml: package flags are shown on its configure line, quoted so it can be pasted back
  run grep -F "./configure --prefix=$INSTALL_ROOT configure_opt1" <<<"$log"
  assert_success
  assert_output_contains "CC=cc "
  assert_output_contains "CFLAGS=yaml_cflag1\\ yaml_cflag2 "
  assert_output_contains "CPPFLAGS=-I${BATS_TEST_TMPDIR}/install/include "

  # Python: no package flags of its own, so no CFLAGS
  run grep -F "./configure --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib configure_opt1" <<<"$log"
  assert_success
  assert_output_contains "CC=cc "
  refute grep -qF "CFLAGS=" <<<"$output"

  run grep -F " make -j 2" <<<"$log"
  assert_success
  run grep -F " make install" <<<"$log"
  assert_success
}

@test "configure and make commands are printed to the console without the build variables" {
  export TMPDIR="$BATS_TEST_TMPDIR"
  export YAML_CFLAGS="yaml_cflag1 yaml_cflag2"
  export CONFIGURE_OPTS="configure_opt1"

  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install

  install_fixture definitions/needs-yaml
  assert_success
  assert_line "=> ./configure --prefix=$INSTALL_ROOT configure_opt1"
  assert_line "=> ./configure --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib configure_opt1"
  assert_line "=> make -j 2"
  assert_line "=> make install"
  refute grep -qF "CC=" <<<"$output"

  unstub uname
  unstub make
}

@test "configure and make commands are not printed to the console twice in verbose mode" {
  export TMPDIR="$BATS_TEST_TMPDIR"
  export CONFIGURE_OPTS="configure_opt1"

  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install

  install_fixture -v definitions/needs-yaml
  assert_success
  refute_line "=> ./configure --prefix=$INSTALL_ROOT configure_opt1"
  refute_line "=> make -j 2"

  unstub uname
  unstub make
}

@test "apply python patch before building" {
  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install
  stub patch ' : echo patch "$@" | sed -E "s/\.[[:alnum:]]+$/.XXX/" >> build.log'

  TMPDIR="$BATS_TEST_TMPDIR" install_fixture --patch definitions/needs-yaml <<<""
  assert_success

  unstub uname
  unstub make
  unstub patch

  assert_build_log <<OUT
yaml-0.1.6: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
yaml-0.1.6: --prefix=$INSTALL_ROOT
make -j 2
make install
patch -p0 --force -i $BATS_TEST_TMPDIR/python-patch.XXX
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "apply python patch from git diff before building" {
  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub_make_install
  stub_make_install
  stub patch ' : echo patch "$@" | sed -E "s/\.[[:alnum:]]+$/.XXX/" >> build.log'

  TMPDIR="$BATS_TEST_TMPDIR" install_fixture --patch definitions/needs-yaml <<<"diff --git a/script.py"
  assert_success

  unstub uname
  unstub make
  unstub patch

  assert_build_log <<OUT
yaml-0.1.6: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
yaml-0.1.6: --prefix=$INSTALL_ROOT
make -j 2
make install
patch -p1 --force -i $BATS_TEST_TMPDIR/python-patch.XXX
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "Homebrew and port are tried if both are present in PATH in MacOS" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew-prefix"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  for i in {1..5}; do stub brew false; done
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  for i in {1..3}; do stub port false; done
  stub_make_install

  export PYENV_DEBUG=1
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I$BREW_PREFIX/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L$BREW_PREFIX/lib -Wl,-rpath,$BREW_PREFIX/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "homebrew with uncommon prefix is added to search path" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew-prefix"
  mkdir -p "$BREW_PREFIX"
  export PYTHON_BUILD_SKIP_MACPORTS=1

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  for i in {1..5}; do stub brew false; done
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub brew
  unstub uname
  unstub sw_vers
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I$BREW_PREFIX/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L$BREW_PREFIX/lib -Wl,-rpath,$BREW_PREFIX/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "Macports are used in MacOS if Homebrew was not picked" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew-prefix"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  for i in {1..3}; do stub port false; done
  stub_make_install
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  PORT_PREFIX="$(which port)"
  PORT_PREFIX="${PORT_PREFIX%/bin/port}"

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I$PORT_PREFIX/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L$PORT_PREFIX/lib -Wl,-rpath,$PORT_PREFIX/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/lib/pkgconfig"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "yaml is linked from Homebrew" {
  cached_tarball "Python-3.6.2"

  brew_libdir="$BATS_TEST_TMPDIR/homebrew-yaml"
  mkdir -p "$brew_libdir"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew "--prefix libyaml : echo '$brew_libdir'"
  stub brew '--prefix openssl : false'
  for i in {1..6}; do stub brew false; done
  stub_make_install

  install_fixture definitions/needs-yaml
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I$brew_libdir/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L$brew_libdir/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "readline is linked from Homebrew" {
  cached_tarball "Python-3.6.2"

  readline_libdir="$BATS_TEST_TMPDIR/homebrew-readline"
  mkdir -p "$readline_libdir"
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  for i in {1..2}; do stub brew false; done
  stub brew "--prefix readline : echo '$readline_libdir'"
  for i in {1..3}; do stub brew false; done
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I$readline_libdir/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L$readline_libdir/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "ncurses is linked from Homebrew" {
  cached_tarball "Python-3.6.2"

  ncurses_libdir="$BATS_TEST_TMPDIR/homebrew-ncurses"
  mkdir -p "$ncurses_libdir"
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  for i in {1..3}; do stub brew false; done
  stub brew "--prefix ncurses : echo '$ncurses_libdir'"
  for i in {1..2}; do stub brew false; done
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I$ncurses_libdir/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L$ncurses_libdir/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "yaml is linked from MacPorts" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub port "-q installed libyaml : echo '  libyaml @0.2.5_0 (active)'"
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  for i in {1..3}; do stub port false; done
  stub_make_install
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  PORT_PREFIX="$(which port)"
  PORT_PREFIX="${PORT_PREFIX%/bin/port}"

  install_fixture definitions/needs-yaml
  assert_success

  unstub uname
  unstub sw_vers
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/lib/pkgconfig"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "readline is linked from MacPorts" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  stub port "-q installed readline : echo '  readline @8.2.013_0 (active)'"
  for i in {1..2}; do stub port false; done
  stub_make_install
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  PORT_PREFIX="$(which port)"
  PORT_PREFIX="${PORT_PREFIX%/bin/port}"

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/lib/pkgconfig"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "ncurses is linked from MacPorts" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  stub port false
  stub port "-q installed ncurses : echo '$ncurses_libdir'"
  stub port false
  stub_make_install
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  PORT_PREFIX="$(which port)"
  PORT_PREFIX="${PORT_PREFIX%/bin/port}"

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/lib/pkgconfig"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "openssl is linked from Ports in FreeBSD if present" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo FreeBSD'
  stub uname '-r : echo 11.0-RELEASE'
  stub sysctl '-n hw.ncpu : echo 1'

  stub pkg "info -e openssl : true"
  for in in {1..2}; do stub pkg false; done

  stub_make_install

  export -n MAKE_OPTS
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make
  unstub pkg
  unstub sysctl

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib --with-openssl=/usr/local
make -j 1
make install
OUT
}

@test "readline and sqlite3 are linked from Ports in FreeBSD" {
  cached_tarball "Python-3.6.2"

  for lib in readline sqlite3; do

    stub uname '-s : echo FreeBSD'
    stub uname '-r : echo 11.0-RELEASE'
    stub sysctl '-n hw.ncpu : echo 1'

    stub pkg false
    stub pkg "$([[ $lib == readline ]] && echo "info -e $lib : true" || echo false)"
    if [[ $lib == sqlite3 ]]; then stub pkg "info -e $lib : true"; fi

    stub_make_install

    export -n MAKE_OPTS
    run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
    assert_success

    unstub uname
    unstub make
    unstub pkg
    unstub sysctl

    assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I/usr/local/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L/usr/local/lib -Wl,-rpath,/usr/local/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 1
make install
OUT
    rm "$INSTALL_ROOT/build.log"
  done
}

@test "homebrew is not touched if PYTHON_BUILD_SKIP_HOMEBREW is set" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew true; brew
  stub port false
  stub_make_install
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "MacPorts is not touched if PYTHON_BUILD_SKIP_MACPORTS is set" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew false
  stub port true; port
  stub_make_install
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "MacPorts is not touched in Linux" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub port true; port
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "MacPorts is used in Linux if PYTHON_BUILD_USE_MACPORTS is set" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub brew false
  stub port '-q installed openssl3 : false' '-q installed openssl : false'
  for i in {1..3}; do stub port false; done
  PORT_PREFIX="$(which port)"
  PORT_PREFIX="${PORT_PREFIX%/bin/port}"
  stub_make_install
  export PYTHON_BUILD_USE_MACPORTS=1

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub port
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/include -I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/lib -L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/lib/pkgconfig"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "homebrew is used in Linux if PYTHON_BUILD_USE_HOMEBREW is set" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew-prefix"
  mkdir -p "$BREW_PREFIX"

  stub uname '-s : echo Linux'
  stub brew '--prefix openssl : false'
  for i in {1..5}; do stub brew false; done
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub_make_install
  export PYTHON_BUILD_USE_HOMEBREW=1

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I$BREW_PREFIX/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L$BREW_PREFIX/lib -Wl,-rpath,$BREW_PREFIX/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "homebrew is used in Linux if Pyenv is installed with Homebrew" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$(type -p python-build)"
  BREW_PREFIX="${BREW_PREFIX%/*}"
  BREW_PREFIX="${BREW_PREFIX%/*}"

  stub uname '-s : echo Linux'
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub brew '--prefix openssl : false'
  for i in {1..5}; do stub brew false; done
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I$BREW_PREFIX/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L$BREW_PREFIX/lib -Wl,-rpath,$BREW_PREFIX/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "homebrew is not used in Linux if Pyenv is not installed with Homebrew" {
  cached_tarball "Python-3.6.2"

  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew-prefix"
  mkdir -p "$BREW_PREFIX"

  stub uname '-s : echo Linux'
  stub brew "--prefix : echo '$BREW_PREFIX'"
  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

assert_explicit_openssl() {
  local configure_opts="$1"
  local definition_opts="$2"
  cached_tarball "Python-3.6.2"

  local openssl_libdir="$BATS_TEST_TMPDIR/homebrew-openssl"
  mkdir -p "$openssl_libdir"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = '--prefix openssl' ]; then
  echo '$openssl_libdir'
else
  exit 1
fi
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub_make_install
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<DEF
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL_RPATH=1
$definition_opts
install_package "openssl-1.1.1" "https://example.com/openssl-1.1.1.tar.gz" mac_openssl --if has_broken_mac_openssl
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success
  [[ "$output" != *"use openssl from homebrew"* ]]

  unstub uname
  unstub sw_vers
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib $configure_opts
make -j 2
make install
OUT
}

@test "explicit OpenSSL in CONFIGURE_OPTS bypasses automatic selection" {
  export CONFIGURE_OPTS="--with-openssl=$BATS_TEST_TMPDIR/custom-openssl"
  assert_explicit_openssl "$CONFIGURE_OPTS"
}

@test "explicit OpenSSL in PYTHON_CONFIGURE_OPTS bypasses automatic selection" {
  export PYTHON_CONFIGURE_OPTS="--with-openssl=$BATS_TEST_TMPDIR/custom-openssl"
  assert_explicit_openssl "$PYTHON_CONFIGURE_OPTS"
}

@test "explicit OpenSSL with a separate argument bypasses automatic selection" {
  export PYTHON_CONFIGURE_OPTS="--with-openssl $BATS_TEST_TMPDIR/custom-openssl"
  assert_explicit_openssl "$PYTHON_CONFIGURE_OPTS"
}

@test "explicit OpenSSL in package options bypasses automatic selection" {
  local openssl_libdir="$BATS_TEST_TMPDIR/custom openssl"
  assert_explicit_openssl "--with-openssl=$openssl_libdir" \
    "package_option python configure '--with-openssl=$openssl_libdir'"
}

assert_standard_build_openssl_selection() {
  local manager="$1"
  local expected_opts="$2"
  local definition_opts="$3"
  local preceding_check="$4"
  local expected_searches="${5:-0}"
  local openssl_libdir="$BATS_TEST_TMPDIR/automatic-openssl"
  cached_tarball "Python-3.6.2"
  mkdir -p "$openssl_libdir"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = '--prefix openssl' ]; then
  echo called >> '$BATS_TEST_TMPDIR/openssl-search'
  echo '$openssl_libdir'
else
  exit 1
fi
OUT
  executable "$BATS_TEST_TMPDIR/bin/port" <<OUT
#!$BASH
if [ "\$*" = '-q installed openssl3' ]; then
  echo called >> '$BATS_TEST_TMPDIR/openssl-search'
  echo 'openssl3 @3.0.0 (active)'
else
  exit 1
fi
OUT
  if [ "$manager" = homebrew ]; then
    export PYTHON_BUILD_USE_HOMEBREW=1
    export PYTHON_BUILD_SKIP_MACPORTS=1
  else
    export PYTHON_BUILD_SKIP_HOMEBREW=1
    export PYTHON_BUILD_USE_MACPORTS=1
  fi
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub_make_install

  run_inline_definition <<DEF
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
$definition_opts
$preceding_check
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success
  unstub uname
  unstub sw_vers
  unstub make

  run cat "$INSTALL_ROOT/build.log"
  assert_output_contains "Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib $expected_opts"
  if [ "$expected_searches" -eq 0 ]; then
    refute test -e "$BATS_TEST_TMPDIR/openssl-search"
  else
    run cat "$BATS_TEST_TMPDIR/openssl-search"
    assert_success "called"
  fi
}

@test "explicit OpenSSL bypasses Homebrew selection in a standard build" {
  export CONFIGURE_OPTS="--with-openssl=$BATS_TEST_TMPDIR/custom-openssl"
  assert_standard_build_openssl_selection homebrew "$CONFIGURE_OPTS"
}

@test "explicit OpenSSL bypasses MacPorts selection in a standard build" {
  export PYTHON_CONFIGURE_OPTS="--with-openssl $BATS_TEST_TMPDIR/custom-openssl"
  assert_standard_build_openssl_selection macports "$PYTHON_CONFIGURE_OPTS"
}

@test "explicit package OpenSSL bypasses repeated Homebrew selection" {
  local configure_opts="--with-openssl=$BATS_TEST_TMPDIR/custom openssl"
  assert_standard_build_openssl_selection homebrew "$configure_opts" \
    "package_option python configure '$configure_opts'" \
    'has_broken_mac_openssl || true'
}

@test "explicit package OpenSSL bypasses repeated MacPorts selection" {
  local configure_opts="--with-openssl=$BATS_TEST_TMPDIR/custom openssl"
  assert_standard_build_openssl_selection macports "$configure_opts" \
    "package_option python configure '$configure_opts'" \
    'has_broken_mac_openssl || true'
}

@test "standard build selects Homebrew OpenSSL without a broken-system check" {
  assert_standard_build_openssl_selection homebrew \
    "--with-openssl=$BATS_TEST_TMPDIR/automatic-openssl" '' '' 1
}

@test "standard build selects MacPorts OpenSSL without a broken-system check" {
  assert_standard_build_openssl_selection macports \
    "--with-openssl=$BATS_TEST_TMPDIR" '' '' 1
}

@test "standard build does not probe Homebrew OpenSSL again after selection" {
  assert_standard_build_openssl_selection homebrew \
    "--with-openssl=$BATS_TEST_TMPDIR/automatic-openssl" '' \
    'has_broken_mac_openssl || true' 1
}

@test "standard build does not probe MacPorts OpenSSL again after selection" {
  assert_standard_build_openssl_selection macports \
    "--with-openssl=$BATS_TEST_TMPDIR" '' \
    'has_broken_mac_openssl || true' 1
}

@test "OpenSSL rpath alone does not bypass Homebrew selection" {
  local openssl_libdir="$BATS_TEST_TMPDIR/homebrew-openssl"
  mkdir -p "$openssl_libdir"
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew "--prefix openssl : echo '$openssl_libdir'"
  export PYTHON_CONFIGURE_OPTS="--with-openssl-rpath=auto"

  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
export PYTHON_BUILD_CONFIGURE_WITH_OPENSSL=1
has_broken_mac_openssl || true
printf '%s\n' "${PYTHON_CONFIGURE_OPTS_ARRAY[@]}"
DEF
  assert_success
  assert_output <<OUT
python-build: use openssl from homebrew
--enable-shared
--libdir=$INSTALL_ROOT/lib
--with-openssl=$openssl_libdir
OUT
  unstub uname
  unstub sw_vers
  unstub brew
}

@test "bundled OpenSSL is still needed without an explicit or package-manager installation" {
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  export PYTHON_BUILD_SKIP_MACPORTS=1

  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
has_broken_mac_openssl && echo "bundled OpenSSL needed"
DEF
  assert_success "bundled OpenSSL needed"
  unstub uname
  unstub sw_vers
  unstub brew
}

@test "readline is not linked from Homebrew when explicitly defined" {
  cached_tarball "Python-3.6.2"

  readline_libdir="$BATS_TEST_TMPDIR/custom"
  mkdir -p "$readline_libdir/include/readline"
  touch "$readline_libdir/include/readline/rlconf.h"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  for i in {1..5}; do stub brew false; done
  stub_make_install

  export PYTHON_CONFIGURE_OPTS="CPPFLAGS=-I$readline_libdir/include LDFLAGS=-L$readline_libdir/lib"
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib CPPFLAGS=-I$readline_libdir/include LDFLAGS=-L$readline_libdir/lib
make -j 2
make install
OUT
}

assert_custom_header_flags() {
  local flags_source="$1"
  local custom_prefix="$BATS_TEST_TMPDIR/custom-dependency"
  mkdir -p "$custom_prefix/include/dependency"
  touch "$custom_prefix/include/dependency/header.h"

  run_inline_definition <<DEF
case "$flags_source" in
  global) CPPFLAGS="-DOTHER -I$custom_prefix/include" ;;
  package) PYTHON_CPPFLAGS="-DOTHER -I$custom_prefix/include" ;;
  configure) CONFIGURE_OPTS="CPPFLAGS=-I$custom_prefix/include" ;;
  package-configure) PYTHON_CONFIGURE_OPTS="CPPFLAGS=-I$custom_prefix/include" ;;
  configure-array) package_option python configure "CPPFLAGS=-I$custom_prefix/include -DOTHER" ;;
  make-array) package_option python make "CPPFLAGS=-I$custom_prefix/include" ;;
esac
configured_with_package_dir python dependency/header.h
DEF
}

@test "custom dependency headers are found in global CPPFLAGS" {
  assert_custom_header_flags global
  assert_success
}

@test "custom dependency headers are found in package CPPFLAGS" {
  assert_custom_header_flags package
  assert_success
}

@test "custom dependency headers are found in global configure options" {
  assert_custom_header_flags configure
  assert_success
}

@test "custom dependency headers are found in package configure options" {
  assert_custom_header_flags package-configure
  assert_success
}

@test "custom dependency headers are found in configure option arrays" {
  assert_custom_header_flags configure-array
  assert_success
}

@test "make option arrays do not configure custom dependency headers" {
  assert_custom_header_flags make-array
  assert_failure
}

@test "custom include directories without the requested header do not bypass detection" {
  mkdir -p "$BATS_TEST_TMPDIR/custom/include"
  run_inline_definition <<DEF
CPPFLAGS="-I$BATS_TEST_TMPDIR/custom/include"
configured_with_package_dir python dependency/header.h
DEF
  assert_failure
}

@test "custom header detection uses the requested package" {
  mkdir -p "$BATS_TEST_TMPDIR/custom/include"
  touch "$BATS_TEST_TMPDIR/custom/include/dependency.h"
  run_inline_definition <<DEF
package_option dependency configure "CPPFLAGS=-I$BATS_TEST_TMPDIR/custom/include"
configured_with_package_dir dependency dependency.h
DEF
  assert_success
}

@test "global custom readline flags are not overridden by Homebrew" {
  local custom_prefix="$BATS_TEST_TMPDIR/custom-readline"
  local brew_prefix="$BATS_TEST_TMPDIR/homebrew-readline"
  mkdir -p "$custom_prefix/include/readline" "$brew_prefix/include"
  touch "$custom_prefix/include/readline/rlconf.h"
  stub brew "--prefix readline : echo '$brew_prefix'"
  export CPPFLAGS="-I$custom_prefix/include"
  export LDFLAGS="-L$custom_prefix/lib"

  run_inline_definition <<'DEF'
can_use_homebrew() { return 0; }
use_homebrew_readline
printf '%s\n' "$CPPFLAGS" "$LDFLAGS"
DEF
  assert_success
  assert_output <<OUT
-I${INSTALL_ROOT}/include -I$custom_prefix/include
-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib -L$custom_prefix/lib
OUT
  [ ! -e "$BREW_STUB_LOG" ]
}

@test "Homebrew readline is still selected when custom headers are absent" {
  local custom_prefix="$BATS_TEST_TMPDIR/custom-readline"
  local brew_prefix="$BATS_TEST_TMPDIR/homebrew-readline"
  mkdir -p "$custom_prefix/include" "$brew_prefix/include"
  stub brew "--prefix readline : echo '$brew_prefix'"
  export CPPFLAGS="-I$custom_prefix/include"

  run_inline_definition <<'DEF'
can_use_homebrew() { return 0; }
use_homebrew_readline
printf '%s\n' "$CPPFLAGS"
DEF
  assert_success
  assert_output <<OUT
python-build: use readline from homebrew
-I$brew_prefix/include -I${INSTALL_ROOT}/include -I$custom_prefix/include
OUT
  unstub brew
}

@test "tcl-tk is linked from Homebrew via --with-tcl-*" {
  cached_tarball "Python-3.6.2"
  stub_tcltk "${tcl_tk_libdir:=$BATS_TEST_TMPDIR/homebrew-tcl-tk}"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk@8 : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --with-tcltk-includes=-I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include --with-tcltk-libs=-L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltclX.Y -L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltkX.Y
make -j 2
make install
OUT
}

@test "tcl-tk with external libtommath is linked from Homebrew via --with-tcl-*" {
  cached_tarball "Python-3.6.2"
  stub_tcltk "${tcl_tk_libdir:=$BATS_TEST_TMPDIR/homebrew-tcl-tk}"
  cat >>"$tcl_tk_libdir/lib/tclConfig.sh" <<!
TCL_DEFS='-DSMTH -DTCL_WITH_EXTERNAL_TOMMATH=1 -DSMTH_ELSE'
!

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk@8 : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="-DTCL_WITH_EXTERNAL_TOMMATH=1" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --with-tcltk-includes=-I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include --with-tcltk-libs=-L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltclX.Y -L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltkX.Y
make -j 2
make install
OUT
}

test_tcltk_var() {
  local var="${1:?}"
  cached_tarball "Python-3.6.2"

  stub_tcltk "${tcl_tk_libdir:=$BATS_TEST_TMPDIR/homebrew-tcl-tk}"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk-custom : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
$var=tcl-tk-custom
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --with-tcltk-includes=-I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include --with-tcltk-libs=-L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltclX.Y -L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltkX.Y
make -j 2
make install
OUT
}

@test "tcl-tk is linked from Homebrew with PYTHON_BUILD_HOMEBREW_TCLTK_FORMULA" {
  test_tcltk_var PYTHON_BUILD_HOMEBREW_TCLTK_FORMULA
}

@test "tcl-tk is linked from Homebrew with PYTHON_BUILD_TCLTK_FORMULA" {
  test_tcltk_var PYTHON_BUILD_TCLTK_FORMULA
}

@test "PYTHON_BUILD_TCLTK_FORMULA produces a deprecation warning" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk-custom : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
PYTHON_BUILD_TCLTK_FORMULA=tcl-tk-whatever
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success
  assert_line "warning: the PYTHON_BUILD_TCLTK_FORMULA envvar has been renamed to PYTHON_BUILD_HOMEBREW_TCLTK_FORMULA"
}

@test "tcl-tk is linked from Homebrew via pkg-config and override vars" {
  cached_tarball "Python-3.6.2" - TCLTK_CFLAGS TCLTK_LIBS
  stub_tcltk "${tcl_tk_libdir:=$BATS_TEST_TMPDIR/homebrew-tcl-tk}"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk@8 : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
PYTHON_BUILD_TCLTK_USE_PKGCONFIG=1
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib
Python-3.6.2: TCLTK_CFLAGS=-I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include TCLTK_LIBS=-L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltclX.Y -L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltkX.Y
make -j 2
make install
OUT
}

@test "tcl-tk with external libtommath is linked from Homebrew via pkg-config and override vars" {
  cached_tarball "Python-3.6.2" - TCLTK_CFLAGS TCLTK_LIBS
  stub_tcltk "${tcl_tk_libdir:=$BATS_TEST_TMPDIR/homebrew-tcl-tk}"
  cat >>"$tcl_tk_libdir/lib/tclConfig.sh" <<!
TCL_DEFS='-DSMTH -DTCL_WITH_EXTERNAL_TOMMATH=1 -DSMTH_ELSE'
!

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk@8 : echo '$tcl_tk_libdir'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
PYTHON_BUILD_TCLTK_USE_PKGCONFIG=1
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib
Python-3.6.2: TCLTK_CFLAGS=-I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -I${BATS_TEST_TMPDIR}/homebrew-tcl-tk/include -DTCL_WITH_EXTERNAL_TOMMATH=1 TCLTK_LIBS=-L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltclX.Y -L${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib -ltkX.Y
make -j 2
make install
OUT
}

@test "tcl-tk is not linked from Homebrew when explicitly defined" {
  cached_tarball "Python-3.6.2"

  # python build
  tcl_tk_version_long="8.6.10"
  tcl_tk_version="${tcl_tk_version_long%.*}"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  stub brew '--prefix openssl : false'
  for i in {1..4}; do stub brew false; done
  stub_make_install

  export PYTHON_CONFIGURE_OPTS="--with-tcltk-libs='-L${BATS_TEST_TMPDIR}/custom-tcl-tk/lib -ltcl$tcl_tk_version -ltk$tcl_tk_version'"
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib --with-tcltk-libs=-L${BATS_TEST_TMPDIR}/custom-tcl-tk/lib -ltcl8.6 -ltk8.6
make -j 2
make install
OUT
}

@test "tcl-tk is linked from Homebrew via pkgconfig only when envvar is set" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'

  tcl_tk_libdir="$BATS_TEST_TMPDIR/homebrew-tcl-tk"
  mkdir -p "$tcl_tk_libdir/lib"

  stub brew '--prefix openssl : false'
  stub brew "--prefix tcl-tk@8 : echo '${tcl_tk_libdir}'"
  for i in {1..4}; do stub brew false; done

  stub_make_install

  run_inline_definition <<DEF
export PYTHON_BUILD_TCLTK_USE_PKGCONFIG=1
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH="${BATS_TEST_TMPDIR}/homebrew-tcl-tk/lib/pkgconfig"
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib
make -j 2
make install
OUT
}

@test "number of CPU cores defaults to 2" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'
  stub brew '--prefix openssl : false'
  for i in {1..6}; do stub brew false; done

  stub sysctl false
  stub_make_install

  export -n MAKE_OPTS
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "number of CPU cores is detected on Mac" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'
  stub brew '--prefix openssl : false'
  for i in {1..6}; do stub brew false; done

  stub sysctl '-n hw.ncpu : echo 4'
  stub_make_install

  export -n MAKE_OPTS
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sw_vers
  unstub brew
  unstub sysctl
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 4
make install
OUT
}

@test "number of CPU cores is detected on FreeBSD" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo FreeBSD'
  stub uname '-r : echo 11.0-RELEASE'
  for i in {1..3}; do stub pkg false; done

  stub sysctl '-n hw.ncpu : echo 1'
  stub_make_install

  export -n MAKE_OPTS
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub sysctl
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 1
make install
OUT
}

@test "setting PYTHON_MAKE_INSTALL_OPTS to a multi-word string" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'

  stub "$MAKE" \
    " : echo \"$MAKE \$@\" >> build.log" \
    "install : echo \"$MAKE \$@\" >> build.log && printf 'argc=%d\\n' \"\$#\" >> build.log && printf '[%s]\\n' \"\$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"

  export PYTHON_MAKE_INSTALL_OPTS="DOGE=\"such wow\""
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install DOGE=such wow
argc=2
[install]
[DOGE=such wow]
OUT
}

@test "--enable-shared is not added if --disable-shared is passed" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'

  stub_make_install

  export PYTHON_CONFIGURE_OPTS='--disable-shared'
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --libdir=$INSTALL_ROOT/lib --disable-shared
make -j 2
make install
OUT
}

@test "configuring with dSYM in MacOS" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 1010'
  stub brew '--prefix openssl : false'
  for i in {1..6}; do stub brew false; done
  stub_make_install

  run_inline_definition <<DEF
export PYTHON_BUILD_CONFIGURE_WITH_DSYMUTIL=1
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub sw_vers
  unstub uname
  unstub brew
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --with-dsymutil
make -j 2
make install
OUT
}

@test "configuring with dSYM has no effect in non-MacOS" {
  cached_tarball "Python-3.6.2"

  stub uname '-s : echo Linux'
  stub_make_install

  run_inline_definition <<DEF
export PYTHON_BUILD_CONFIGURE_WITH_DSYMUTIL=1
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib
make -j 2
make install
OUT
}

@test "custom relative install destination" {
  export PYTHON_BUILD_CACHE_PATH="$FIXTURE_ROOT"

  cd "$BATS_TEST_TMPDIR"
  install_fixture definitions/without-checksum ./here
  assert_success
  assert [ -x ./here/bin/package ]
}

@test "make on FreeBSD 9 defaults to gmake" {
  cached_tarball "Python-3.6.2"

  stub uname "-s : echo FreeBSD"
  stub uname "-r : echo 9.1"

  MAKE=gmake stub_make_install

  MAKE= install_fixture definitions/vanilla-python
  assert_success

  unstub gmake
  unstub uname
}

@test "make on FreeBSD 10" {
  cached_tarball "Python-3.6.2"

  stub uname "-s : echo FreeBSD"
  stub uname "-r : echo 10.0-RELEASE"

  stub_make_install

  MAKE= install_fixture definitions/vanilla-python
  assert_success

  unstub uname
}

@test "make on FreeBSD 11" {
  cached_tarball "Python-3.6.2"

  stub uname "-s : echo FreeBSD"
  stub uname "-r : echo 11.0-RELEASE"

  stub_make_install

  MAKE= install_fixture definitions/vanilla-python
  assert_success

  unstub uname
}

@test "can use PYTHON_CONFIGURE to apply a patch" {
  cached_tarball "Python-3.6.2"

  executable "${BATS_TEST_TMPDIR}/custom-configure" <<CONF
#!$BASH
apply -p1 -i /my/patch.diff
exec ./configure "\$@"
CONF

  stub uname '-s : echo Linux'
  stub apply 'echo apply "$@" >> build.log'
  stub_make_install

  export PYTHON_CONFIGURE="${BATS_TEST_TMPDIR}/custom-configure"
  run_inline_definition <<DEF
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success

  unstub uname
  unstub make
  unstub apply

  assert_build_log <<OUT
apply -p1 -i /my/patch.diff
Python-3.6.2: CFLAGS="" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT
}

@test "copy strategy forces overwrite" {
  export PYTHON_BUILD_CACHE_PATH="$FIXTURE_ROOT"

  mkdir -p "$INSTALL_ROOT/bin"
  touch "$INSTALL_ROOT/bin/package"
  chmod -w "$INSTALL_ROOT/bin/package"
  skip_if_nonposix_security -w "$INSTALL_ROOT/bin/package"

  install_fixture definitions/without-checksum
  assert_success

  run "$INSTALL_ROOT/bin/package" "world"
  assert_success "hello world"
}

@test "non-writable BATS_TEST_TMPDIRDIR aborts build" {
  export TMPDIR="${BATS_TEST_TMPDIR}/build"
  mkdir -p "$TMPDIR"
  chmod -w "$TMPDIR"
  skip_if_nonposix_security -w "$TMPDIR"

  touch "${BATS_TEST_TMPDIR}/build-definition"
  run python-build "${BATS_TEST_TMPDIR}/build-definition" "$INSTALL_ROOT"
  assert_failure "python-build: TMPDIR=$TMPDIR is set to a non-accessible location"
}

@test "non-executable TMPDIR aborts build" {
  export TMPDIR="${BATS_TEST_TMPDIR}/build"
  mkdir -p "$TMPDIR"
  chmod -x "$TMPDIR"
  skip_if_nonposix_security -x "$TMPDIR"

  touch "${BATS_TEST_TMPDIR}/build-definition"
  run python-build "${BATS_TEST_TMPDIR}/build-definition" "$INSTALL_ROOT"
  assert_failure "python-build: TMPDIR=$TMPDIR is set to a non-accessible location"
}

@test "parse_flags handles quotes, escapes, empty tokens, and special flags" {
  run_inline_definition <<'DEF'
assert_parsed() {
  local input="$1"
  local -a parsed=()
  parse_flags parsed "$input"
  printf 'count=%d\n' "${#parsed[@]}"
  local item
  for item in ${parsed[@]+"${parsed[@]}"}; do
    printf '[%s]\n' "$item"
  done
}

assert_parsed ""
assert_parsed "   	  "
assert_parsed "-n -e -E"
assert_parsed '--foo "" --bar '\'''\'''
assert_parsed "--with-tcltk-libs='-L/my path/lib -ltcl8.6 -ltk8.6' --opt=\"a b\"'c d'"
assert_parsed 'CFLAGS="-DFOO=\"bar\" -DBACK=\\x -DKEEP=\a"'
assert_parsed '--with-openssl=/my\ path/ssl --glob=*'
DEF
  assert_success
  assert_output <<'OUT'
count=0
count=0
count=3
[-n]
[-e]
[-E]
count=4
[--foo]
[]
[--bar]
[]
count=2
[--with-tcltk-libs=-L/my path/lib -ltcl8.6 -ltk8.6]
[--opt=a bc d]
count=1
[CFLAGS=-DFOO="bar" -DBACK=\x -DKEEP=\a]
count=2
[--with-openssl=/my path/ssl]
[--glob=*]
OUT
}

@test "parse_flags does not execute command substitutions or expand globs" {
  local marker="$BATS_TEST_TMPDIR/should-not-exist"
  touch "$BATS_TEST_TMPDIR/file1.txt" "$BATS_TEST_TMPDIR/file2.txt"

  run_inline_definition <<DEF
cd "$BATS_TEST_TMPDIR"
parsed=()
parse_flags parsed '--a="\$(touch $marker)" --b="\`touch $marker\`" --c=*.txt --d=*'
printf '%s\n' "\${parsed[@]}"
# Exercise unquoted fast path (no quotes/backslashes) with extglob, set -f, and custom IFS
IFS=:
parse_flags parsed '--e=\$(>$marker) --f=\`>$marker\` *.txt +(file1.txt)'
printf '%s\n' "\${parsed[@]}"
[ "\$IFS" = ":" ]
case "\$-" in *f* ) exit 1 ;; esac
set -f
parse_flags parsed "--keep-noglob *"
case "\$-" in *f* ) ;; * ) exit 1 ;; esac
set +f
DEF
  assert_success
  assert_output <<OUT
--a=\$(touch $marker)
--b=\`touch $marker\`
--c=*.txt
--d=*
--e=\$(>$marker)
--f=\`>$marker\`
*.txt
+(file1.txt)
OUT
  [ ! -e "$marker" ]
}

@test "parse_flags rejects unmatched quotes" {
  run_inline_definition <<'DEF'
parsed=()
parse_flags parsed "--foo 'unterminated"
DEF
  assert_failure
  assert_output_contains "unmatched quote"

  run_inline_definition <<'DEF'
parsed=()
parse_flags parsed '--foo "unterminated'
DEF
  assert_failure
  assert_output_contains "unmatched quote"
}

@test "parse_flags -a and flags_match handle appending, empty arrays, and multiple patterns" {
  run_inline_definition <<'DEF'
empty=()
! flags_match empty '--enable-shared' '--enable-shared=*'

acc=(--first)
parse_flags -a acc ""
parse_flags -a acc "--opt='a b' --enable-shared=yes"
[ "${#acc[@]}" -eq 3 ]
[ "${acc[0]}" = "--first" ]
[ "${acc[1]}" = "--opt=a b" ]
[ "${acc[2]}" = "--enable-shared=yes" ]

flags_match acc '--enable-framework' '--enable-shared=*'
! flags_match acc '--enable-framework' '--enable-framework=*'

# Verify parse_flags without -a replaces existing elements
parse_flags acc "--only"
[ "${#acc[@]}" -eq 1 ]
[ "${acc[0]}" = "--only" ]
DEF
  assert_success
}

@test "quote_flag and parse_flags round-trip special characters" {
  run_inline_definition <<'DEF'
input="it's a \"quoted\" \\ \$path with spaces *"
quote_flag quoted "$input"
parse_flags parsed "$quoted"
[ "${#parsed[@]}" -eq 1 ]
[ "${parsed[0]}" = "$input" ]
quote_flag quoted ""
parse_flags parsed "$quoted"
[ "${#parsed[@]}" -eq 1 ]
[ "${parsed[0]}" = "" ]
quote_flag quoted "-I/opt/josé/include"
[ "$quoted" = "-I/opt/josé/include" ]
quote_flag quoted "-I/opt/josé/my include"
[ "$quoted" = "'-I/opt/josé/my include'" ]
parse_flags parsed "$quoted"
[ "${#parsed[@]}" -eq 1 ]
[ "${parsed[0]}" = "-I/opt/josé/my include" ]
DEF
  assert_success
}

@test "quoted configure, make, and make install flags preserve arguments with spaces" {
  local pkg_dir="$BATS_TEST_TMPDIR/pkg"
  local args_log="$BATS_TEST_TMPDIR/args.log"
  mkdir -p "$pkg_dir"

  executable "$pkg_dir/configure" <<OUT
#!$BASH
printf 'CONFIGURE(%d)\n' "\$#" >> "$args_log"
for a in "\$@"; do printf '  [%s]\n' "\$a" >> "$args_log"; done
OUT

  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : printf 'MAKE(%d)\\n' \"\$#\" >> '$args_log'; for a in \"\$@\"; do printf '  [%s]\\n' \"\$a\" >> '$args_log'; done" \
    "install : printf 'INSTALL(%d)\\n' \"\$#\" >> '$args_log'; for a in \"\$@\"; do printf '  [%s]\\n' \"\$a\" >> '$args_log'; done"

  export CONFIGURE_OPTS="--with-tcltk-includes='-I/my path/include' --opt=\"hello world\""
  export PYTHON_CONFIGURE_OPTS="--with-tcltk-libs='-L/my path/lib -ltcl8.6 -ltk8.6'"
  export MAKE_OPTS="-j 2 'VAR=one two'"
  export PYTHON_MAKE_OPTS='EXTRA="three four"'
  export MAKE_INSTALL_OPTS="DESTDIR='/dest dir'"
  export PYTHON_MAKE_INSTALL_OPTS='DOGE="such wow"'

  run_inline_definition <<DEF
cd "$pkg_dir"
build_package_standard Python-3.12.0
DEF
  assert_success

  unstub uname
  unstub make

  run cat "$args_log"
  assert_success
  assert_output <<OUT
CONFIGURE(6)
  [--prefix=$INSTALL_ROOT]
  [--enable-shared]
  [--libdir=$INSTALL_ROOT/lib]
  [--with-tcltk-includes=-I/my path/include]
  [--opt=hello world]
  [--with-tcltk-libs=-L/my path/lib -ltcl8.6 -ltk8.6]
MAKE(4)
  [-j]
  [2]
  [VAR=one two]
  [EXTRA=three four]
INSTALL(3)
  [install]
  [DESTDIR=/dest dir]
  [DOGE=such wow]
OUT
}

@test "quoted tcl-tk flags in CONFIGURE_OPTS bypass Homebrew tcl-tk" {
  local tcltk_libdir="$BATS_TEST_TMPDIR/homebrew-tcl-tk"
  local tcltk_called="$BATS_TEST_TMPDIR/tcltk-called"
  stub_tcltk "$tcltk_libdir"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$1" = '--prefix' ] && [[ "\$2" == tcl-tk* ]]; then
  echo called >> '$tcltk_called'
  echo '$tcltk_libdir'
else
  exit 1
fi
OUT

  export CONFIGURE_OPTS="--with-tcltk-includes='-I/my path/include' --with-tcltk-libs='-L/my path/lib -ltcl8.6 -ltk8.6'"
  run_inline_definition <<'DEF'
can_use_homebrew() { return 0; }
configured_with_tcltk || use_homebrew_tcltk
DEF
  assert_success
  [ ! -e "$tcltk_called" ]
}

@test "quoted OpenSSL flags with spaces bypass automatic selection" {
  local custom_ssl="$BATS_TEST_TMPDIR/custom openssl"
  export CONFIGURE_OPTS="--with-openssl='$custom_ssl'"
  run_inline_definition <<'DEF'
configured_with_openssl
DEF
  assert_success

  export CONFIGURE_OPTS="'--with-openssl=$custom_ssl'"
  run_inline_definition <<'DEF'
configured_with_openssl
DEF
  assert_success
}

@test "custom dependency headers are found with quoted and escaped paths with spaces" {
  local custom_prefix="$BATS_TEST_TMPDIR/custom dependency"
  mkdir -p "$custom_prefix/include/dependency"
  touch "$custom_prefix/include/dependency/header.h"

  run_inline_definition <<DEF
CPPFLAGS='-I"$custom_prefix/include"'
configured_with_package_dir python dependency/header.h
DEF
  assert_success

  run_inline_definition <<DEF
CPPFLAGS='-I "$custom_prefix/include"'
configured_with_package_dir python dependency/header.h
DEF
  assert_success

  run_inline_definition <<DEF
CONFIGURE_OPTS="CPPFLAGS='-I\"$custom_prefix/include\" -DOTHER'"
configured_with_package_dir python dependency/header.h
DEF
  assert_success

  run_inline_definition <<DEF
PYTHON_CPPFLAGS="-I${custom_prefix// /\\ }/include"
configured_with_package_dir python dependency/header.h
DEF
  assert_success
}

@test "install prefix with shell metacharacters does not quote CPPFLAGS, LDFLAGS, or LIBS" {
  local special_prefix="${BATS_TEST_TMPDIR}/pfx[a~#b]/py"
  mkdir -p "$special_prefix"
  local args_log="${BATS_TEST_TMPDIR}/ac-link-args.log"
  local pkg_dir="${BATS_TEST_TMPDIR}/pkg"
  mkdir -p "$pkg_dir"

  # Simulate Autoconf ./configure's single-pass `eval "$ac_link"` expansion of
  # $CFLAGS/$CPPFLAGS/$LDFLAGS/$LIBS: parameter expansion does not strip literal quotes.
  executable "$pkg_dir/configure" <<OUT
#!$BASH
ac_link='printf "[%s]\\n" \$CPPFLAGS \$LDFLAGS \$LIBS'
eval "\$ac_link" > "$args_log"
OUT

  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : true" \
    "install : true"

  export -n CFLAGS CPPFLAGS LDFLAGS LIBS
  run_inline_definition "$special_prefix" <<DEF
cd "$pkg_dir"
build_package_standard Python-3.12.0
DEF
  assert_success

  unstub uname
  unstub make

  run cat "$args_log"
  assert_success
  assert_output <<OUT
[-I${special_prefix}/include]
[-L${special_prefix}/lib]
[-Wl,-rpath,${special_prefix}/lib]
[-L${special_prefix}/lib]
[-Wl,-rpath,${special_prefix}/lib]
OUT
}

@test "append_flags and prepend_flags join unquoted non-empty flags" {
  run_inline_definition <<'DEF'
unset TEST_FLAGS
append_flags TEST_FLAGS "-I/tmp/pfx[a/include" "" "-I/tmp/pfx~#b/include"
prepend_flags TEST_FLAGS "-I/tmp/first[0]/include" ""
printf '%s\n' "$TEST_FLAGS"
DEF
  assert_success
  assert_output "-I/tmp/first[0]/include -I/tmp/pfx[a/include -I/tmp/pfx~#b/include"
}

@test "Xcode SDK zlib passes SDKROOT unquoted in CFLAGS and LDFLAGS" {
  export SDKROOT="${BATS_TEST_TMPDIR}/Xcode[15]/MacOSX.sdk"
  mkdir -p "$SDKROOT"

  run_inline_definition <<'DEF'
osx_using_default_compiler() { return 0; }
unset CFLAGS LDFLAGS
use_xcode_sdk_zlib
printf '%s\n' "$CFLAGS" "$LDFLAGS"
DEF
  assert_success
  assert_output <<OUT
python-build: use zlib from xcode sdk
-isysroot $SDKROOT
-isysroot $SDKROOT
OUT
}

@test "use_homebrew detects -isysroot in CFLAGS and PYTHON_CFLAGS" {
  local brew_prefix="/usr/local"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
if [ "\$*" = '--prefix' ]; then
  echo '$brew_prefix'
else
  exit 1
fi
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'

  export PYTHON_CFLAGS="-O2	-isysroot '/Applications/Xcode 15.app/SDK'"
  run_inline_definition <<'DEF'
can_use_homebrew() { return 0; }
osx_using_default_compiler() { return 0; }
use_homebrew
printf '%s\n' "$CPPFLAGS"
DEF
  assert_success "-I${INSTALL_ROOT}/include -I/usr/local/include"
  unstub uname
  unstub sw_vers
}

@test "PYTHON_LDFLAGS with -rpath= suppresses default rpath" {
  export PYTHON_LDFLAGS="-Wl,-rpath=/custom/lib"
  run_inline_definition <<'DEF'
printf '%s\n' "$LDFLAGS"
DEF
  assert_success
  assert_output "-L${INSTALL_ROOT}/lib"
}

@test "make and make install for Python do not inherit configure CFLAGS, CPPFLAGS, or LDFLAGS" {
  cached_tarball "Python-3.6.2"
  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : echo \"make \$@: CFLAGS=\\\"\$CFLAGS\\\" CPPFLAGS=\\\"\$CPPFLAGS\\\" LDFLAGS=\\\"\$LDFLAGS\\\" LIBS=\\\"\$LIBS\\\"\" >> build.log" \
    "install : echo \"make \$@: CFLAGS=\\\"\$CFLAGS\\\" CPPFLAGS=\\\"\$CPPFLAGS\\\" LDFLAGS=\\\"\$LDFLAGS\\\" LIBS=\\\"\$LIBS\\\"\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"

  export CFLAGS="-O2"
  export CPPFLAGS="-I/custom/include"
  export LDFLAGS="-L/custom/lib"
  run_inline_definition <<'DEF'
install_package "Python-3.6.2" "http://python.org/ftp/python/3.6.2/Python-3.6.2.tar.gz"
DEF
  assert_success
  unstub uname
  unstub make

  assert_build_log <<OUT
Python-3.6.2: CFLAGS="-O2" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I/custom/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L/custom/lib" PKG_CONFIG_PATH=""
Python-3.6.2: --prefix=${BATS_TEST_TMPDIR}/install --enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib
make -j 2: CFLAGS="" CPPFLAGS="" LDFLAGS="" LIBS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
make install: CFLAGS="" CPPFLAGS="" LDFLAGS="" LIBS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
OUT
}

@test "make for non-Python packages still inherits CFLAGS, CPPFLAGS, and LDFLAGS" {
  cached_tarball "yaml-0.1.6"
  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : echo \"make \$@: CFLAGS=\\\"\$CFLAGS\\\" CPPFLAGS=\\\"\$CPPFLAGS\\\" LDFLAGS=\\\"\$LDFLAGS\\\"\" >> build.log" \
    "install : echo \"make \$@: CFLAGS=\\\"\$CFLAGS\\\" CPPFLAGS=\\\"\$CPPFLAGS\\\" LDFLAGS=\\\"\$LDFLAGS\\\"\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"

  export CFLAGS="-O2"
  export CPPFLAGS="-I/custom/include"
  export LDFLAGS="-L/custom/lib"
  run_inline_definition <<'DEF'
install_package "yaml-0.1.6" "http://pyyaml.org/download/libyaml/yaml-0.1.6.tar.gz"
DEF
  assert_success
  unstub uname
  unstub make

  assert_build_log <<OUT
yaml-0.1.6: CFLAGS="-O2" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I/custom/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L/custom/lib" PKG_CONFIG_PATH=""
yaml-0.1.6: --prefix=${BATS_TEST_TMPDIR}/install
make -j 2: CFLAGS="-O2" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I/custom/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L/custom/lib"
make install: CFLAGS="-O2" CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include -I/custom/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib -L/custom/lib"
OUT
}

@test "prepend_flags and append_flags do not add duplicate flags or option-value pairs" {
  run_inline_definition <<'DEF'
TEST_FLAGS="-L/opt/homebrew/opt/readline/lib -isysroot '/Applications/Xcode 15.app/SDK'"
prepend_flags TEST_FLAGS "-L/opt/homebrew/opt/readline/lib" "-Wl,-rpath,/opt/homebrew/lib"
append_flags TEST_FLAGS "-Wl,-rpath,/opt/homebrew/lib" -isysroot "/Applications/Xcode 15.app/SDK"
append_flags TEST_FLAGS -isysroot "/Applications/Xcode 16.app/SDK"
printf '%s\n' "$TEST_FLAGS"
DEF
  assert_success
  assert_output "-Wl,-rpath,/opt/homebrew/lib -L/opt/homebrew/opt/readline/lib -isysroot '/Applications/Xcode 15.app/SDK' -isysroot /Applications/Xcode 16.app/SDK"
}

@test "use_homebrew_openssl and use_homebrew_readline do not duplicate flags when invoked twice" {
  local brew_root="$BATS_TEST_TMPDIR/homebrew"
  local ssl_prefix="$brew_root/opt/openssl@3"
  local rl_prefix="$brew_root/opt/readline"
  mkdir -p "$ssl_prefix/include" "$ssl_prefix/lib/pkgconfig" "$rl_prefix/include" "$rl_prefix/lib"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
case "\$*" in
"--prefix openssl") echo "$ssl_prefix" ;;
"--prefix readline") echo "$rl_prefix" ;;
*) exit 1 ;;
esac
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'

  export PYTHON_BUILD_USE_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  run_inline_definition <<'DEF'
function /usr/bin/openssl() { echo "LibreSSL 3.3.6"; }
has_broken_mac_openssl || true
use_homebrew_openssl || true
has_broken_mac_readline || true
use_homebrew_readline || true
printf 'CPPFLAGS=%s\nLDFLAGS=%s\nPKG_CONFIG_PATH=%s\n' "$CPPFLAGS" "$LDFLAGS" "$PKG_CONFIG_PATH"
DEF
  assert_success
  assert_output <<OUT
python-build: use openssl from homebrew
python-build: use readline from homebrew
CPPFLAGS=-I$rl_prefix/include -I$ssl_prefix/include -I${INSTALL_ROOT}/include
LDFLAGS=-L$rl_prefix/lib -L$ssl_prefix/lib -Wl,-rpath,$ssl_prefix/lib -L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib
PKG_CONFIG_PATH=$ssl_prefix/lib/pkgconfig/:
OUT
  unstub uname
  unstub sw_vers
}

@test "duplicate flags already in user LDFLAGS and CPPFLAGS are not repeated by Homebrew helpers" {
  local brew_root="$BATS_TEST_TMPDIR/homebrew"
  local ncurses_prefix="$brew_root/opt/ncurses"
  mkdir -p "$brew_root/include" "$brew_root/lib" "$ncurses_prefix/include" "$ncurses_prefix/lib"
  executable "$BATS_TEST_TMPDIR/bin/brew" <<OUT
#!$BASH
case "\$*" in
"--prefix") echo "$brew_root" ;;
"--prefix ncurses") echo "$ncurses_prefix" ;;
*) exit 1 ;;
esac
OUT
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 14.0'

  export PYTHON_BUILD_USE_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  export CPPFLAGS="-I$ncurses_prefix/include -I$brew_root/include"
  export LDFLAGS="-L$ncurses_prefix/lib -L$brew_root/lib -Wl,-rpath,$brew_root/lib"
  run_inline_definition <<'DEF'
use_homebrew_ncurses || true
use_homebrew || true
printf 'CPPFLAGS=%s\nLDFLAGS=%s\n' "$CPPFLAGS" "$LDFLAGS"
DEF
  assert_success
  assert_output <<OUT
python-build: use ncurses from homebrew
CPPFLAGS=-I${INSTALL_ROOT}/include -I$ncurses_prefix/include -I$brew_root/include
LDFLAGS=-L${INSTALL_ROOT}/lib -Wl,-rpath,${INSTALL_ROOT}/lib -L$ncurses_prefix/lib -L$brew_root/lib -Wl,-rpath,$brew_root/lib
OUT
  unstub uname
  unstub sw_vers
}
