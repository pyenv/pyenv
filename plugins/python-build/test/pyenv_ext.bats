#!/usr/bin/env bats

load test_helper

_setup() {
  export PYTHON_BUILD_CACHE_PATH="$BATS_TEST_TMPDIR/cache"
  export MAKE=make
  export MAKE_OPTS="-j 2"
  export CC=cc
  export PYTHON_BUILD_HTTP_CLIENT="curl"
  export TMP_FIXTURES="$BATS_TEST_TMPDIR/fixtures"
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
  local path="$PWD/$name"
  local configure="$path/configure"
  shift 1

  executable "$configure" <<OUT
#!$BASH
echo "$name: CPPFLAGS=\\"\$CPPFLAGS\\" LDFLAGS=\\"\$LDFLAGS\\"" >> build.log
echo "$name: \$@" \${PYTHONOPT:+PYTHONOPT=\$PYTHONOPT} >> build.log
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
    "install : echo \"$MAKE \$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"
}

assert_build_log() {
  run cat "$INSTALL_ROOT/build.log"
  assert_output
}

install_patch() {
  local name="$1"
  local patch="$2"
  [ -n "$patch" ] || patch="python.patch"

  mkdir -p "${TMP_FIXTURES}/${name%/*}/patches/${name##*/}/${patch%/*}"
  cat > "${TMP_FIXTURES}/${name%/*}/patches/${name##*/}/${patch}"
}

install_tmp_fixture() {
  local args

  while [ "${1#-}" != "$1" ]; do
    args="$args $1"
    shift 1
  done

  local name="$1"
  local destination="$2"
  [ -n "$destination" ] || destination="$INSTALL_ROOT"

  # Copy fixture to temporary path
  mkdir -p "${TMP_FIXTURES}/${name%/*}"
  cp "${FIXTURE_ROOT}/${name}" "${TMP_FIXTURES}/${name}"

  run python-build $args "$TMP_FIXTURES/$name" "$destination"
}

resolve_link() {
  $(type -P greadlink readlink | head -n1) "$1"
}

run_inline_definition_with_name() {
  local definition_name="build-definition"
  case "$1" in
  "--name="* )
    local definition_name="${1#--name=}"
    shift 1
    ;;
  esac
  local definition="${BATS_TEST_TMPDIR}/${definition_name}"
  cat > "$definition"
  run python-build "$definition" "${1:-$INSTALL_ROOT}"
}

@test "apply built-in python patch before building" {
  cached_tarball "Python-3.6.2"

  stub brew false
  stub_make_install
  stub patch ' : echo patch "$@" | sed -E "s/\.[[:alnum:]]+$/.XXX/" >> build.log'

  echo | install_patch definitions/vanilla-python "Python-3.6.2/empty.patch"

  # yyuu/pyenv#257
  stub uname '-s : echo Linux'
  stub uname '-s : echo Linux'

  TMPDIR="$BATS_TEST_TMPDIR" install_tmp_fixture definitions/vanilla-python < /dev/null
  assert_success

  assert_build_log <<OUT
patch -p0 --force -i $BATS_TEST_TMPDIR/python-patch.XXX
Python-3.6.2: CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT

  unstub make
  unstub patch
}

@test "apply built-in python patches should be sorted by its name" {
  cached_tarball "Python-3.6.2"

  for i in {1..2}; do stub brew '* : false'; done
  stub_make_install
  stub patch ' : for arg; do [[ "$arg" == "-"* ]] || sed -e "s/^/patch: /" "$arg"; done >> build.log'

  echo "foo" | install_patch definitions/vanilla-python "Python-3.6.2/foo.patch"
  echo "bar" | install_patch definitions/vanilla-python "Python-3.6.2/bar.patch"
  echo "baz" | install_patch definitions/vanilla-python "Python-3.6.2/baz.patch"

  stub uname '-s : echo Linux'

  TMPDIR="$BATS_TEST_TMPDIR" install_tmp_fixture definitions/vanilla-python < /dev/null
  assert_success

  assert_build_log <<OUT
patch: bar
patch: baz
patch: foo
Python-3.6.2: CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make install
OUT

  unstub make
  unstub patch
}

@test "allow custom make install target" {
  cached_tarball "Python-3.6.2"

  stub brew false
  stub "$MAKE" \
    " : echo \"$MAKE \$@\" >> build.log" \
    " : echo \"$MAKE \$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"

  stub uname '-s : echo Darwin'

  PYTHON_MAKE_INSTALL_TARGET="altinstall" TMPDIR="$BATS_TEST_TMPDIR" install_tmp_fixture definitions/vanilla-python < /dev/null
  assert_success

  assert_build_log <<OUT
Python-3.6.2: CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib
make -j 2
make altinstall
OUT

  unstub make
}

@test "ensurepip without altinstall" {
  mkdir -p "${INSTALL_ROOT}/bin"
  cat <<OUT > "${INSTALL_ROOT}/bin/python"
#!$BASH
echo "python \$@" >> "${INSTALL_ROOT}/build.log"
OUT
  chmod +x "${INSTALL_ROOT}/bin/python"

  PYTHON_MAKE_INSTALL_TARGET= TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_ensurepip
OUT
  assert_success

  assert_build_log <<OUT
python -I -m ensurepip
OUT
}

@test "ensurepip with altinstall" {
  mkdir -p "${INSTALL_ROOT}/bin"
  cat <<OUT > "${INSTALL_ROOT}/bin/python"
#!$BASH
echo "python \$@" >> "${INSTALL_ROOT}/build.log"
OUT
  chmod +x "${INSTALL_ROOT}/bin/python"

  PYTHON_MAKE_INSTALL_TARGET="altinstall" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_ensurepip
OUT
  assert_success

  assert_build_log <<OUT
python -I -m ensurepip --altinstall
OUT
}

@test "python3-config" {
  mkdir -p "${INSTALL_ROOT}/bin"
  touch "${INSTALL_ROOT}/bin/python3"
  chmod +x "${INSTALL_ROOT}/bin/python3"
  touch "${INSTALL_ROOT}/bin/python3.4"
  chmod +x "${INSTALL_ROOT}/bin/python3.4"
  touch "${INSTALL_ROOT}/bin/python3-config"
  chmod +x "${INSTALL_ROOT}/bin/python3-config"
  touch "${INSTALL_ROOT}/bin/python3.4-config"
  chmod +x "${INSTALL_ROOT}/bin/python3.4-config"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
verify_python 3.4
OUT
  assert_success

  [ -L "${INSTALL_ROOT}/bin/python" ]
  [ -L "${INSTALL_ROOT}/bin/python-config" ]
  [[ "$(resolve_link "${INSTALL_ROOT}/bin/python")" == "python3.4" ]]
  [[ "$(resolve_link "${INSTALL_ROOT}/bin/python-config")" == "python3.4-config" ]]
}

@test "pyston: create python* symlinks" {
  mkdir -p "${BATS_TEST_TMPDIR}/pyston_2.3.5/bin"
  cd "${BATS_TEST_TMPDIR}/pyston_2.3.5"
  executable bin/real_interpreter_name <<OUT
#!$BASH
echo 3.8
OUT
  ln -s real_interpreter_name bin/pyston
  ln -s real_interpreter_name bin/pyston3

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_pyston
verify_python 3.8
OUT
  assert_success

  for name in python python3 python3.8; do
    assert_equal "$(resolve_link "${INSTALL_ROOT}/bin/$name")" "real_interpreter_name"
  done
}

@test "pypy: create pypy* and python* symlinks" {
  mkdir -p "${BATS_TEST_TMPDIR}/pypy/bin"
  cd "${BATS_TEST_TMPDIR}/pypy"
  executable bin/pypywhatever <<OUT
#!$BASH
echo 3.11
OUT

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_pypy
build_package_verify_py311
OUT
  assert_success

  for name in pypy pypy3 pypy3.11 python python3 python3.11; do
    assert_equal "$(resolve_link "${INSTALL_ROOT}/bin/$name")" "pypywhatever"
  done
}

@test "rustpython: install stdlib and create python* symlinks" {
  mkdir -p "${BATS_TEST_TMPDIR}/rustpython/target/release" "${BATS_TEST_TMPDIR}/rustpython/Lib"
  cd "${BATS_TEST_TMPDIR}/rustpython"
  executable target/release/rustpython <<OUT
#!$BASH
[[ \$* == *abiflags* ]] && printf t || echo 3.15
OUT
  touch Lib/os.py
  stub cargo "build --release --locked --target-dir target : true"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_rustpython
OUT
  assert_success
  assert_line "=> cargo build --release --locked --target-dir target"
  unstub cargo

  [ -f "${INSTALL_ROOT}/lib/python3.15/os.py" ]
  assert_equal "$(resolve_link "${INSTALL_ROOT}/lib/python3.15t")" "python3.15"
  for name in python python3 python3.15; do
    assert_equal "$(resolve_link "${INSTALL_ROOT}/bin/$name")" "rustpython"
  done

  # installing again over the same prefix doesn't put a link inside the stdlib
  stub cargo "build --release --locked --target-dir target : true"
  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_rustpython
OUT
  assert_success
  unstub cargo
  [ ! -L "${INSTALL_ROOT}/lib/python3.15/python3.15" ]
  assert_equal "$(resolve_link "${INSTALL_ROOT}/lib/python3.15t")" "python3.15"
}

@test "rustpython: no ABI-tagged stdlib link without abiflags" {
  mkdir -p "${BATS_TEST_TMPDIR}/rustpython/target/release" "${BATS_TEST_TMPDIR}/rustpython/Lib"
  cd "${BATS_TEST_TMPDIR}/rustpython"
  executable target/release/rustpython <<OUT
#!$BASH
[[ \$* == *abiflags* ]] || echo 3.15
OUT
  touch Lib/os.py
  stub cargo "build --release --locked --target-dir target : true"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
build_package_rustpython
OUT
  assert_success
  unstub cargo

  [ -f "${INSTALL_ROOT}/lib/python3.15/os.py" ]
  assert_equal "$(ls "${INSTALL_ROOT}/lib")" "python3.15"
}

@test "enable framework" {
  framework_path="${INSTALL_ROOT}/Library/Frameworks/Python.framework/Versions/Current/bin"
  mkdir -p "$framework_path"
  for executable in python3{,.4}{,-config}; do
    touch "$framework_path/$executable"
    chmod +x "$framework_path/$executable"
  done
  unset framework_path executable

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'

  PYTHON_CONFIGURE_OPTS="--enable-framework" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(\${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
echo "PYTHON_CONFIGURE_OPTS=(\${PYTHON_CONFIGURE_OPTS})"
echo "CONFIGURE_OPTS=(\${CONFIGURE_OPTS})"
verify_python 3.4
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--libdir=${BATS_TEST_TMPDIR}/install/lib --enable-framework=${BATS_TEST_TMPDIR}/install/Library/Frameworks)
PYTHON_CONFIGURE_OPTS=()
CONFIGURE_OPTS=()
EOS

  [ -L "${INSTALL_ROOT}/Library/Frameworks/Python.framework/Versions/Current/bin/python" ]
  [ -L "${INSTALL_ROOT}/Library/Frameworks/Python.framework/Versions/Current/bin/python-config" ]
}

@test "enable universalsdk" {

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'
  stub arch "echo x86_64"

  PYTHON_CONFIGURE_OPTS="--enable-universalsdk" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(\${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
echo "PYTHON_CONFIGURE_OPTS=(\${PYTHON_CONFIGURE_OPTS})"
echo "CONFIGURE_OPTS=(\${CONFIGURE_OPTS})"
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --enable-universalsdk=/)
PYTHON_CONFIGURE_OPTS=()
CONFIGURE_OPTS=()
EOS
}

@test "enable universalsdk on Apple Silicon" {

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 11.7'
  stub arch "echo arm64"

  PYTHON_CONFIGURE_OPTS="--enable-universalsdk" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(\${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
echo "PYTHON_CONFIGURE_OPTS=(\${PYTHON_CONFIGURE_OPTS})"
echo "CONFIGURE_OPTS=(\${CONFIGURE_OPTS})"
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --enable-universalsdk=/ --with-universal-archs=universal2)
PYTHON_CONFIGURE_OPTS=()
CONFIGURE_OPTS=()
EOS
}

@test "enable universalsdk with explicit archs argument" {

  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 11.7'

  PYTHON_CONFIGURE_OPTS="--enable-universalsdk --with-universal-archs=foo" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(\${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --enable-universalsdk=/)
EOS
}

@test "enable framework filters quoted path with spaces and keeps other options" {
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'

  PYTHON_CONFIGURE_OPTS="--enable-framework='/my path/Frameworks' --with-tcltk-libs='-L/a b/lib -ltcl8.6 -ltk8.6' --with-lto" \
    TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<'OUT'
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
parse_flags remaining "$PYTHON_CONFIGURE_OPTS"
printf 'remaining(%d)\n' "${#remaining[@]}"
for a in "${remaining[@]}"; do printf '[%s]\n' "$a"; done
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--libdir=${BATS_TEST_TMPDIR}/install/lib --enable-framework=${BATS_TEST_TMPDIR}/install/Library/Frameworks)
remaining(2)
[--with-tcltk-libs=-L/a b/lib -ltcl8.6 -ltk8.6]
[--with-lto]
EOS
}

@test "enable universalsdk filters quoted path with spaces in CONFIGURE_OPTS" {
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 11.7'

  CONFIGURE_OPTS="--enable-universalsdk='/Library/My SDKs/MacOSX.sdk' --with-universal-archs='universal2' --with-lto" \
    TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<'OUT'
echo "PYTHON_CONFIGURE_OPTS_ARRAY=(${PYTHON_CONFIGURE_OPTS_ARRAY[@]})"
parse_flags remaining "$CONFIGURE_OPTS"
printf 'remaining(%d)\n' "${#remaining[@]}"
for a in "${remaining[@]}"; do printf '[%s]\n' "$a"; done
OUT
  assert_success
  assert_output <<EOS
PYTHON_CONFIGURE_OPTS_ARRAY=(--enable-shared --libdir=${BATS_TEST_TMPDIR}/install/lib --enable-universalsdk=/)
remaining(2)
[--with-universal-archs=universal2]
[--with-lto]
EOS
}

@test "unmatched quote in PYTHON_CONFIGURE_OPTS fails fast" {
  PYTHON_CONFIGURE_OPTS="--with-lto 'unclosed" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<'OUT'
echo "should not reach definition"
OUT
  assert_failure
  assert_output_contains "unmatched quote"
}

@test "enable custom unicode configuration in CONFIGURE_OPTS" {
  stub uname '-s : echo Linux'

  CONFIGURE_OPTS="--enable-unicode=ucs2" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_with_name --name="2.7.18" <<'OUT'
printf '%s\n' "${PYTHON_CONFIGURE_OPTS_ARRAY[@]}"
OUT
  assert_success
  assert_output <<OUT
--enable-shared
--libdir=${INSTALL_ROOT}/lib
OUT
  unstub uname
}

@test "enable custom unicode configuration" {
  cached_tarball "Python-3.6.2"

  for i in {1..4}; do stub brew false; done
  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : echo \"$MAKE \$@\" >> build.log" \
    " : echo \"$MAKE \$@\" >> build.log && cat build.log >> '$INSTALL_ROOT/build.log'"

  PYTHON_CONFIGURE_OPTS="--enable-unicode=ucs2" TMPDIR="$BATS_TEST_TMPDIR" install_tmp_fixture definitions/vanilla-python < /dev/null
  assert_success

  assert_build_log <<OUT
Python-3.6.2: CPPFLAGS="-I${BATS_TEST_TMPDIR}/install/include" LDFLAGS="-L${BATS_TEST_TMPDIR}/install/lib -Wl,-rpath,${BATS_TEST_TMPDIR}/install/lib"
Python-3.6.2: --prefix=$INSTALL_ROOT --enable-shared --libdir=$INSTALL_ROOT/lib --enable-unicode=ucs2
make -j 2
make install
OUT

  unstub make
  unstub uname
}

@test "default MACOSX_DEPLOYMENT_TARGET" {
  # yyuu/pyenv#257
  stub uname '-s : echo Darwin'
  stub sw_vers '-productVersion : echo 10.10'

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "\${MACOSX_DEPLOYMENT_TARGET}"
OUT
  assert_success
  assert_output "10.10"
}

@test "use custom MACOSX_DEPLOYMENT_TARGET if defined" {
  # yyuu/pyenv#257
  stub uname '-s : echo Darwin'

  stub uname '-s : echo Darwin'

  MACOSX_DEPLOYMENT_TARGET="10.4" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<OUT
echo "\${MACOSX_DEPLOYMENT_TARGET}"
OUT
  assert_success
  assert_output "10.4"
}

@test "use the default EZ_SETUP_URL by default" {
  run_inline_definition <<OUT
echo "\${EZ_SETUP_URL}"
OUT
  assert_output "https://bootstrap.pypa.io/ez_setup.py"
  assert_success
}

@test "use the default GET_PIP_URL by default" {
  run_inline_definition <<OUT
echo "\${GET_PIP_URL}"
OUT
  assert_output "https://bootstrap.pypa.io/get-pip.py"
  assert_success
}

@test "use custom GET_PIP_URLs" {

  declare -a name_subdir=(\
  2.6
  2.7
  3.2
  3.3
  3.4
  3.5
  3.6
  3.7
  3.8
  3.9

  "pypy2.7-7.3.12   2.7"
  "pypy-c-jit-latest-linux    2.7"
  "pypy3.5-7.0.0    3.5"
  "pypy3.6-7.3.3    3.6"
  "pypy3.7-7.3.3    3.7"
  "pypy3.8-7.3.8    3.8"
  "pypy3.9-7.3.16   3.9"

  "pyston-2.3.5     3.8"
  )

  for item_s in "${name_subdir[@]}"; do
    item=($item_s)
    name="${item[0]}"
    subdir="${item[1]:-$name}"
    run_inline_definition_with_name --name="$name" <<OUT
echo "\${DEFINITION_PATH##*/}:\${GET_PIP_URL}"
OUT
    assert_output "$name:https://bootstrap.pypa.io/pip/$subdir/get-pip.py"
    assert_success
  done
}

stub_verify_python() {
  local ver="$1"
  shift
  local missing=" $* "
  mkdir -p "${INSTALL_ROOT}/bin"
  executable "${INSTALL_ROOT}/bin/python${ver}" <<OUT
#!$BASH
if [ "\$1" = "-c" ] && [ "\$#" -ge 3 ]; then
  case "$missing" in
    *" \$3 "* )
      echo "ModuleNotFoundError: No module named '\$3'" >&2
      exit 1
      ;;
  esac
fi
exit 0
OUT
}

run_inline_definition_args() {
  local -a args=()
  while [ "${1#-}" != "$1" ]; do
    args[${#args[@]}]="$1"
    shift 1
  done
  local definition="${BATS_TEST_TMPDIR}/build-definition"
  cat > "$definition"
  run python-build ${args[@]+"${args[@]}"} "$definition" "${1:-$INSTALL_ROOT}"
}

@test "default mode warns but succeeds when optional extensions are missing" {
  stub_verify_python 3.10 ctypes sqlite3

  DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
DEF
  assert_success
  assert_output_contains "WARNING: The Python ctypes extension was not compiled. Missing the libffi lib?"
  assert_output_contains "WARNING: The Python sqlite3 extension was not compiled. Missing the SQLite3 lib?"
}

@test "--strict keeps missing optional dependencies as warnings during verify_py*" {
  stub_verify_python 3.10 ctypes sqlite3 readline tkinter

  DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
DEF
  assert_success
  assert_output_contains "WARNING: The Python ctypes extension was not compiled. Missing the libffi lib?"
  assert_output_contains "WARNING: The Python sqlite3 extension was not compiled. Missing the SQLite3 lib?"
  assert_output_contains "WARNING: The Python readline extension was not compiled. Missing the GNU readline lib?"

  DISPLAY=":0" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
DEF
  assert_success
  assert_output_contains "WARNING: The Python tkinter extension was not compiled and GUI subsystem has been detected. Missing the Tk toolkit?"
}

@test "PYTHON_BUILD_STRICT_EXTENSIONS supports boolean values and --strict precedence" {
  for val in 0 FALSE no; do
    PYTHON_BUILD_STRICT_EXTENSIONS="$val" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
echo "mode=${STRICT_EXTENSION_MODE}"
DEF
    assert_success "mode="
  done

  for val in 1 True ALL; do
    PYTHON_BUILD_STRICT_EXTENSIONS="$val" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
echo "mode=${STRICT_EXTENSION_MODE}"
DEF
    assert_success "mode=all"
  done

  cached_tarball "Python-3.10.0"
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  stub uname '-s : echo Linux' '-s : echo Linux' '-s : echo Linux'
  stub lsb_release '-sir : echo Linux' '-sir : echo Linux'
  stub "$MAKE" \
    " : printf 'Failed to build these modules:\n_ctypes\n\n'" \
    "install : true" \
    " : printf 'Failed to build these modules:\n_ctypes\n\n'" \
    " : printf 'Failed to build these modules:\n_ctypes\n\n'"

  PYTHON_BUILD_STRICT_EXTENSIONS="false" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_success

  PYTHON_BUILD_STRICT_EXTENSIONS="True" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_failure
  assert_output_contains "ERROR: Failed to build or import Python extension modules: _ctypes"

  PYTHON_BUILD_STRICT_EXTENSIONS="false" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_failure
  assert_output_contains "ERROR: Failed to build or import Python extension modules: _ctypes"

  unstub uname
  unstub lsb_release
  unstub make
}

@test "PYTHON_BUILD_STRICT_EXTENSIONS enforces selected modules, _mod aliases, and extra modules" {
  stub_verify_python 3.10 bz2
  PYTHON_BUILD_STRICT_EXTENSIONS="ctypes, sqlite3" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
verify_strict_python_modules
DEF
  assert_success
  assert_output_contains "WARNING: The Python bz2 extension was not compiled. Missing the bzip2 lib?"

  stub_verify_python 3.10 ctypes
  touch "${INSTALL_ROOT}/keep-me"
  PYTHON_BUILD_STRICT_EXTENSIONS="_ctypes" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
verify_strict_python_modules
DEF
  assert_failure
  assert_output_contains "ERROR: The Python ctypes extension was not compiled. Missing the libffi lib?"
  assert_output_contains "https://github.com/pyenv/pyenv/wiki/Common-build-problems"
  assert_output_contains "BUILD FAILED"
  assert [ -f "${INSTALL_ROOT}/keep-me" ]

  stub_verify_python 3.10 tkinter
  PYTHON_BUILD_STRICT_EXTENSIONS="ctypes,tkinter" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
verify_strict_python_modules
DEF
  assert_failure
  assert_output_contains "ERROR: The Python tkinter extension was not compiled. Missing the tkinter?"

  PYTHON_BUILD_STRICT_EXTENSIONS="tkinter" DISPLAY=":0" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
verify_strict_python_modules
DEF
  assert_failure
  assert_output_contains "ERROR: The Python tkinter extension was not compiled and GUI subsystem has been detected. Missing the Tk toolkit?"

  stub_verify_python 3.10 _decimal
  PYTHON_BUILD_STRICT_EXTENSIONS="_decimal" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package_verify_py310
verify_strict_python_modules
DEF
  assert_failure
  assert_output_contains "ERROR: The Python _decimal extension was not compiled. Missing the _decimal?"
}

@test "build_package verify_py* closes _mod aliases without false positives or duplicate checks" {
  local import_log="${BATS_TEST_TMPDIR}/imports.log"
  mkdir -p "${INSTALL_ROOT}/bin"
  executable "${INSTALL_ROOT}/bin/python3.10" <<OUT
#!$BASH
if [ "\$1" = "-c" ] && [ "\$#" -ge 3 ]; then
  echo "\$3" >> "$import_log"
  case "\$3" in
    _readline | _zlib | _decimal )
      echo "ModuleNotFoundError: No module named '\$3'" >&2
      exit 1
      ;;
  esac
fi
exit 0
OUT

  PYTHON_BUILD_STRICT_EXTENSIONS="_readline,_zlib,_ctypes" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package "Python-3.10.0" verify_py310
DEF
  assert_success
  refute grep -qx '_readline' "$import_log"
  refute grep -qx '_zlib' "$import_log"
  refute grep -qx '_ctypes' "$import_log"
  assert_equal "$(grep -cx 'ctypes' "$import_log")" "1"

  PYTHON_BUILD_STRICT_EXTENSIONS="_decimal" DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
PYTHON_BIN="${PREFIX_PATH}/bin/python3.10"
build_package "Python-3.10.0" verify_py310
DEF
  assert_failure
  assert_output_contains "ERROR: The Python _decimal extension was not compiled. Missing the _decimal?"
}

@test "PYTHON_BUILD_STRICT_EXTENSIONS rejects invalid or injected module names fail-fast" {
  local pwned="${BATS_TEST_TMPDIR}/pwned"
  for bad in "ctypes;touch_${pwned}" '*' '123bad' '.ctypes' 'a..b' '$(touch pwned)' 'foo-bar'; do
    PYTHON_BUILD_STRICT_EXTENSIONS="$bad" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args <<'DEF'
echo "should not execute"
DEF
    assert_failure
    assert_output_contains "invalid module name in PYTHON_BUILD_STRICT_EXTENSIONS"
    refute [ -e "$pwned" ]
  done
}

@test "--strict fails when CPython make logs failed or unimportable extensions" {
  cached_tarball "Python-3.10.0"
  touch "${INSTALL_ROOT}/keep-me"
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  stub uname '-s : echo Linux'
  stub lsb_release '-sir : echo Linux'
  stub "$MAKE" " : printf 'Failed to build these modules:\n_ctypes\n\n'"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_failure
  assert_output_contains "ERROR: Failed to build or import Python extension modules: _ctypes"
  assert_output_contains "BUILD FAILED"
  assert [ -f "${INSTALL_ROOT}/keep-me" ]

  unstub uname
  unstub lsb_release
  unstub make
}

@test "--strict fails when CPython make logs extensions removed on failed import" {
  cached_tarball "Python-3.10.0"
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  stub uname '-s : echo Linux'
  stub lsb_release '-sir : echo Linux'
  stub "$MAKE" " : printf 'Following modules built successfully but were removed because they could not be imported:\n_ctypes   _sqlite3\n\n'"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_failure
  assert_output_contains "ERROR: Failed to build or import Python extension modules: _ctypes _sqlite3"

  unstub uname
  unstub lsb_release
  unstub make
}

@test "--strict ignores missing-optional-bits messages and prior dependency build logs" {
  cached_tarball "yaml-0.1.6"
  cached_tarball "Python-3.10.0"
  export PYTHON_BUILD_SKIP_HOMEBREW=1
  export PYTHON_BUILD_SKIP_MACPORTS=1
  stub uname '-s : echo Linux'
  stub "$MAKE" \
    " : printf 'Failed to build these modules:\n_ctypes\n\n'" \
    "install : true" \
    " : printf 'The necessary bits to build these optional modules were not found:\n_tkinter\n\n'" \
    "install : true"

  TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition_args --strict <<'DEF'
install_package "yaml-0.1.6" "http://pyyaml.org/download/libyaml/yaml-0.1.6.tar.gz" standard
install_package "Python-3.10.0" "http://python.org/ftp/python/3.10.0/Python-3.10.0.tar.gz" standard
DEF
  assert_success

  unstub uname
  unstub make
}

@test "non-CPython PyPy default verification succeeds when optional extensions are missing" {
  mkdir -p "${BATS_TEST_TMPDIR}/pypy-opt/bin"
  cd "${BATS_TEST_TMPDIR}/pypy-opt"
  executable bin/pypy3.11 <<'OUT'
#!/usr/bin/env bash
if [ "$1" = "-c" ] && [ "$#" -ge 3 ]; then
  case "$3" in
    bz2 | ctypes | tkinter ) exit 1 ;;
  esac
  exit 0
fi
echo 3.11
OUT

  DISPLAY="" TMPDIR="$BATS_TEST_TMPDIR" run_inline_definition <<'OUT'
build_package_pypy
build_package_verify_py311
OUT
  assert_success
  assert_output_contains "WARNING: The Python ctypes extension was not compiled. Missing the libffi lib?"
}
