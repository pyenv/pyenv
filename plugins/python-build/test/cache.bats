#!/usr/bin/env bats

load test_helper
_setup() {
  export PYTHON_BUILD_SKIP_MIRROR=1
  export PYTHON_BUILD_CACHE_PATH="$BATS_TEST_TMPDIR/cache"
  mkdir "$PYTHON_BUILD_CACHE_PATH"
}

install_rolling_script() {
  run_inline_definition <<DEF
export PYTHON_BUILD_ROLLING_RELEASE=1
install_script "script-latest" "http://example.com/script-latest.sh" copy
DEF
}


@test "packages are saved to download cache" {
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/without-checksum

  assert_success
  assert [ -e "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" ]

  unstub curl
}


@test "cached package without checksum" {
  stub curl

  cp "${FIXTURE_ROOT}/package-1.0.0.tar.gz" "$PYTHON_BUILD_CACHE_PATH"

  install_fixture definitions/without-checksum

  assert_success
  assert [ -e "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" ]

  unstub curl
}


@test "cached package with valid checksum" {
  stub shasum true "echo ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  stub curl

  cp "${FIXTURE_ROOT}/package-1.0.0.tar.gz" "$PYTHON_BUILD_CACHE_PATH"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert [ -e "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" ]

  unstub curl
  unstub shasum
}


@test "cached package with invalid checksum falls back to mirror and updates cache" {
  export PYTHON_BUILD_SKIP_MIRROR=
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo invalid" "echo $checksum"
  stub curl "-*I* * : true" \
    "-q -o * -*S* https://?*/$checksum : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  touch "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert [ -e "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" ]
  assert diff -q "${PYTHON_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" "${FIXTURE_ROOT}/package-1.0.0.tar.gz"

  unstub curl
  unstub shasum
}


@test "cached rolling release is used if there's no newer version" {
  stub curl "-q -o script-latest.sh -*S* -R -z script-latest.sh http://example.com/* : true"

  echo cached > "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh"

  install_rolling_script

  assert_success
  assert [ "$(cat "${INSTALL_ROOT}/script-latest.sh")" = cached ]
  assert [ "$(cat "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh")" = cached ]

  unstub curl
}


@test "cached rolling release is replaced with a newer version" {
  stub curl "-q -o script-latest.sh -*S* -R -z script-latest.sh http://example.com/* : echo newer > \$3"

  echo cached > "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh"

  install_rolling_script

  assert_success
  assert [ "$(cat "${INSTALL_ROOT}/script-latest.sh")" = newer ]
  assert [ "$(cat "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh")" = newer ]

  unstub curl
}


@test "cached rolling release is kept but not used if the server can't be reached" {
  stub curl "-q -o script-latest.sh -*S* -R -z script-latest.sh http://example.com/* : echo incomplete > \$3; false"

  echo cached > "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh"

  install_rolling_script

  assert_failure
  assert [ ! -e "${INSTALL_ROOT}/script-latest.sh" ]
  assert [ "$(cat "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh")" = cached ]

  unstub curl
}


@test "rolling release is saved to download cache with the server's modification time" {
  stub curl "-q -o script-latest.sh -*S* -R http://example.com/* : echo current > \$3; touch -t 202601020000 \$3"
  touch -t 202601010000 "${BATS_TEST_TMPDIR}/older"
  touch -t 202601030000 "${BATS_TEST_TMPDIR}/newer"

  install_rolling_script

  assert_success
  assert [ "$(cat "${INSTALL_ROOT}/script-latest.sh")" = current ]
  assert [ "$(cat "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh")" = current ]
  assert [ "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh" -nt "${BATS_TEST_TMPDIR}/older" ]
  assert [ "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh" -ot "${BATS_TEST_TMPDIR}/newer" ]

  unstub curl
}


@test "aria2c only downloads a newer version of a cached rolling release" {
  export PYTHON_BUILD_HTTP_CLIENT=aria2c
  stub aria2c "--allow-overwrite=true --no-conf=true -d . -o script-latest.sh --conditional-get=true --remote-time=true http://example.com/* : true"

  echo cached > "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh"

  install_rolling_script

  assert_success
  assert [ "$(cat "${INSTALL_ROOT}/script-latest.sh")" = cached ]

  unstub aria2c
}


@test "wget only downloads a newer version of a cached rolling release" {
  export PYTHON_BUILD_HTTP_CLIENT=wget
  stub wget "-nv -N http://example.com/script-latest.sh : true"

  echo cached > "${PYTHON_BUILD_CACHE_PATH}/script-latest.sh"

  install_rolling_script

  assert_success
  assert [ "$(cat "${INSTALL_ROOT}/script-latest.sh")" = cached ]

  unstub wget
}


@test "cached package with a checksum is used as is in a rolling release" {
  export PYTHON_BUILD_ROLLING_RELEASE=1
  stub shasum true "echo ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  stub curl

  cp "${FIXTURE_ROOT}/package-1.0.0.tar.gz" "$PYTHON_BUILD_CACHE_PATH"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "nonexistent cache directory is ignored" {
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  export PYTHON_BUILD_CACHE_PATH="${BATS_TEST_TMPDIR}/nonexistent"

  install_fixture definitions/without-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  refute [ -d "$PYTHON_BUILD_CACHE_PATH" ]

  unstub curl
}
