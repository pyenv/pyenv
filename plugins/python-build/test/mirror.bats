#!/usr/bin/env bats

load test_helper

_setup() {
  export PYTHON_BUILD_SKIP_MIRROR=
  export PYTHON_BUILD_CACHE_PATH=
  export PYTHON_BUILD_MIRROR_URL=http://mirror.example.com
}

@test "package URL without checksum bypasses mirror" {
  stub shasum true
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/without-checksum
  echo "$output" >&2

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL with checksum but no shasum support bypasses mirror" {
  stub shasum false
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL with checksum hits mirror first" {
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package is fetched from original URL if mirror download fails" {
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : false" \
    "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}

@test "package is fetched from mirror when checksum is invalid if SKIP_CHECKSUM set" {
  export PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1
  export PYTHON_BUILD_MIRROR_URL=https://custom.mirror.org
  export URL_BASE=example.com
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum false
  stub curl "-*I* : true" \
    "-q -o * -*S* https://custom.mirror.org/* : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3" \

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
  unset PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM
}


@test "package is fetched from original URL if mirror download checksum is invalid" {
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true "echo invalid" "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3" \
    "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum
  echo "$output" >&2

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "default mirror URL" {
  export PYTHON_BUILD_MIRROR_URL=
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-*I* : true" \
    "-q -o * -*S* https://?*/$checksum : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3" \

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL with ruby-lang CDN with default mirror URL will bypasses mirror" {
  export PYTHON_BUILD_MIRROR_URL=
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* https://www.python.org/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  run_inline_definition <<DEF
install_package "package-1.0.0" "https://www.python.org/packages/package-1.0.0.tar.gz#ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5" copy
DEF

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL with checksum hits mirror if NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package is not fetched from original URL if mirror is unreachable and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true
  stub curl "-*I* $mirror_url : false"

  install_fixture definitions/with-checksum

  assert_failure
  refute [ -f "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "failed to download package-1.0.0.tar.gz from the mirror, not falling back to http://example.com/"

  unstub curl
  unstub shasum
}


@test "package is not fetched from original URL if mirror download fails and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : false"

  install_fixture definitions/with-checksum

  assert_failure
  refute [ -f "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "failed to download package-1.0.0.tar.gz from the mirror, not falling back to http://example.com/"

  unstub curl
  unstub shasum
}


@test "package is not fetched from original URL if mirror download checksum is invalid and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="${PYTHON_BUILD_MIRROR_URL}/$checksum"

  stub shasum true "echo invalid"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_failure
  refute [ -f "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "failed to download package-1.0.0.tar.gz from the mirror, not falling back to http://example.com/"

  unstub curl
  unstub shasum
}


@test "package URL without checksum still bypasses mirror if NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1

  stub shasum true
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/without-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "no shasum support still bypasses mirror if NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1

  stub shasum false
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package is fetched from mirror path if checksum is not on mirror and SKIP_CHECKSUM and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  export PYTHON_BUILD_MIRROR_URL=https://custom.mirror.org
  export URL_BASE=example.com

  stub shasum false
  stub curl "-*I* : false" \
    "-q -o * -*S* https://custom.mirror.org/* : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package outside URL_BASE is not fetched from original URL if SKIP_CHECKSUM and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  export PYTHON_BUILD_MIRROR_URL=https://custom.mirror.org
  export URL_BASE=other.example.org

  stub shasum false
  stub curl "-*I* : false"

  install_fixture definitions/with-checksum

  assert_failure
  refute [ -f "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "failed to download package-1.0.0.tar.gz from the mirror, not falling back to http://example.com/"

  unstub curl
  unstub shasum
}


@test "NO_FALLBACK has no effect with default mirror URL" {
  export PYTHON_BUILD_MIRROR_URL=
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* https://www.python.org/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  run_inline_definition <<DEF
install_package "package-1.0.0" "https://www.python.org/packages/package-1.0.0.tar.gz#ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5" copy
DEF

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "PYTHON_BUILD_MIRROR_NO_FALLBACK has no effect"

  unstub curl
  unstub shasum
}


@test "package URL matching a prefix pair is fetched from the mirror with the prefix replaced" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "first prefix pair that matches wins, pairs can be separated by any whitespace" {
  export PYTHON_BUILD_MIRROR_URL=$'http://other.example.com/|https://wrong.example.org/\n\thttp://example.com/|https://first.example.org/ http://example.com/packages/|https://second.example.org/'
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="https://first.example.org/packages/package-1.0.0.tar.gz"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL matching no prefix pair is fetched from original URL, not from the default mirror" {
  export PYTHON_BUILD_MIRROR_URL="http://other.example.com/|https://mirror.example.org/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "unpaired entry next to prefix pairs is a mirror with checksum structure" {
  export PYTHON_BUILD_MIRROR_URL="http://other.example.com/|https://mirror.example.org/ http://mirror.example.com/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="http://mirror.example.com/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package URL without checksum is fetched from the mirror of a prefix pair" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/without-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
}


@test "package is fetched from original URL if checksum of the download from a prefix pair mirror is invalid" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub shasum true "echo invalid" "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3" \
    "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "package is not fetched from original URL if prefix pair mirror is unreachable and NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub curl "-*I* $mirror_url : false"

  install_fixture definitions/with-checksum

  assert_failure
  refute [ -f "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "failed to download package-1.0.0.tar.gz from the mirror, not falling back to http://example.com/"

  unstub curl
}


@test "SKIP_CHECKSUM has no effect with prefix pairs" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  export PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1
  export URL_BASE=example.com
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert_output_contains "PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM has no effect"

  unstub curl
  unstub shasum
}


@test "package URL matching no prefix pair is fetched from original URL if NO_FALLBACK set" {
  export PYTHON_BUILD_MIRROR_URL="http://other.example.com/|https://mirror.example.org/"
  export PYTHON_BUILD_MIRROR_NO_FALLBACK=1
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "only the first of several entries without a pipe is used" {
  export PYTHON_BUILD_MIRROR_URL="http://mirror.example.com/ http://second.example.com"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="http://mirror.example.com/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : false" \
    "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "prefix pair mirror is used without shasum support" {
  export PYTHON_BUILD_MIRROR_URL="http://example.com/|https://mirror.example.org/python/"
  local mirror_url="https://mirror.example.org/python/packages/package-1.0.0.tar.gz"

  stub shasum false
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  refute grep -qF "BUILD FAILED" <<<"$output"

  unstub curl
  unstub shasum
}


@test "entry without a pipe next to prefix pairs is skipped without shasum support" {
  export PYTHON_BUILD_MIRROR_URL="http://other.example.com/|https://mirror.example.org/ http://mirror.example.com"

  stub shasum false
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  refute grep -qF "BUILD FAILED" <<<"$output"

  unstub curl
  unstub shasum
}


@test "prefix pair with an empty prefix is ignored" {
  export PYTHON_BUILD_MIRROR_URL="|https://mirror.example.org/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "whitespace-only mirror URL uses no mirror" {
  export PYTHON_BUILD_MIRROR_URL=$' \t '
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"

  stub shasum true "echo $checksum"
  stub curl "-q -o * -*S* http://example.com/* : cp $FIXTURE_ROOT/\${5##*/} \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}


@test "single mirror URL with a trailing slash works as before" {
  export PYTHON_BUILD_MIRROR_URL="http://mirror.example.com/"
  local checksum="ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
  local mirror_url="http://mirror.example.com/$checksum"

  stub shasum true "echo $checksum"
  stub curl "-*I* $mirror_url : true" \
    "-q -o * -*S* $mirror_url : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$3"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub shasum
}
