#!/usr/bin/env bats

load test_helper

_setup() {
  prerequisites="make build-essential libssl-dev zlib1g-dev libbz2-dev \
libreadline-dev libsqlite3-dev curl git \
libncursesw5-dev xz-utils tk-dev libxml2-dev libxmlsec1-dev libffi-dev \
liblzma-dev libzstd-dev"

  optional="libgdbm-dev libmpdec-dev"
  optional_ubuntu24="libgdbm-dev"

  prerequisites_fedora="make gcc patch zlib-devel bzip2 bzip2-devel readline-devel \
sqlite sqlite-devel tk8-devel libffi-devel xz-devel libuuid-devel gdbm-libs \
libnsl2 libzstd-devel"
  optional_fedora="gdbm-devel mpdecimal-devel"

  prerequisites_arch="base-devel openssl zlib xz tk zstd"

  prerequisites_opensuse="gcc bzip2 libbz2-devel xz xz-devel libopenssl-devel \
ncurses-devel readline-devel zlib-devel tk-devel libffi-devel sqlite3-devel \
make findutils patch gawk libzstd-devel libuuid-devel"

  stub_detect_platform
}

stub_detect_platform() {
  create_stub "python-build" <<!
[[ \$1 != "--lib" ]] && exit 1
echo 'detect_platform() {
  os="Linux"
  distro="${1:-ubuntu 26.04}"
  read -r distro_name distro_version <<< "\$distro"
  arch="hal9000"
}
'
!
}

@test "completions" {
  stub apt-get

  run pyenv-install-prerequisites --complete

  assert_success <<!
--all
!
  unstub apt-get
}

@test "supports help" {
  stub pyenv-help 'install-prerequisites : echo "Usage: pyenv install-prerequisites"'

  run pyenv-install-prerequisites --help

  assert_success "Usage: pyenv install-prerequisites"
  unstub pyenv-help
}

@test "invalid arguments" {
  stub pyenv-help 'install-prerequisites : echo "Usage: pyenv install-prerequisites"'

  run pyenv-install-prerequisites unexpected

  assert_failure "Usage: pyenv install-prerequisites"
  unstub pyenv-help
}

@test "installs with apt-get as root" {
  stub id '-u : echo 0'
  stub apt-get \
    'update -q : true' \
    "install -yq ${prerequisites} : true"

  run pyenv-install-prerequisites

  assert_success
  unstub apt-get
  unstub id
}

@test "installs with sudo as non-root" {
  stub id '-u : echo 1000'
  stub apt-get
  stub sudo \
    'apt-get update -q : true' \
    "apt-get install -yq ${prerequisites} : true"

  run pyenv-install-prerequisites

  assert_success
  unstub sudo
  unstub apt-get
  unstub id
}

@test "installs optional prerequisites with --all" {
  stub id '-u : echo 0'
  stub apt-get \
    'update -q : true' \
    "install -yq ${prerequisites} ${optional} : true"

  run pyenv-install-prerequisites --all

  assert_success
  unstub apt-get
  unstub id
}

@test "excludes mpdecimal in Ubuntu 24.04 with --all" {
  stub_detect_platform "ubuntu 24.04"
  stub id '-u : echo 0'
  stub apt-get \
    'update -q : true' \
    "install -yq ${prerequisites} ${optional_ubuntu24} : true"

  run pyenv-install-prerequisites --all

  assert_success
  unstub apt-get
  unstub id
}

@test "installs with apt-get in derivatives of Debian and Ubuntu" {
  stub_detect_platform "linuxmint 22.2"
  stub id '-u : echo 0'
  stub dnf
  stub apt-get \
    'update -q : true' \
    "install -yq ${prerequisites} : true"

  run pyenv-install-prerequisites

  assert_success
  unstub dnf
  unstub apt-get
  unstub id
}

@test "installs with dnf in Fedora" {
  stub_detect_platform "fedora 44"
  stub id '-u : echo 1000'
  stub apt-get
  stub dnf
  stub sudo "dnf install -yq ${prerequisites_fedora} openssl-devel : true"

  run pyenv-install-prerequisites

  assert_success
  unstub sudo
  unstub dnf
  unstub apt-get
  unstub id
}

@test "installs OpenSSL 3 and optional prerequisites with --all in Fedora 45" {
  stub_detect_platform "fedora 45"
  stub id '-u : echo 0'
  stub dnf "install -yq ${prerequisites_fedora} openssl3-devel ${optional_fedora} : true"

  PATH="$(path_without apt-get)" run pyenv-install-prerequisites --all

  assert_success
  unstub dnf
  unstub id
}

@test "installs with pacman on Arch Linux" {
  stub_detect_platform "arch "
  stub id '-u : echo 1000'
  stub pacman
  stub sudo 'echo "$@"'

  run pyenv-install-prerequisites

  assert_success "pacman -S --needed --noconfirm ${prerequisites_arch}"
  unstub sudo
  unstub pacman
  unstub id
}

@test "installs optional prerequisites with --all on Arch Linux" {
  stub_detect_platform "arch 20261220.0.641360"
  stub id '-u : echo 0'
  stub pacman "-S --needed --noconfirm ${prerequisites_arch} gdbm mpdecimal : true"

  run pyenv-install-prerequisites --all

  assert_success
  unstub pacman
  unstub id
}

@test "installs with zypper on openSUSE Leap" {
  stub_detect_platform "opensuse-leap 16.1"
  stub id '-u : echo 1000'
  stub zypper
  stub sudo 'echo "$@"'

  run pyenv-install-prerequisites

  assert_success "zypper --non-interactive install ${prerequisites_opensuse}"
  unstub sudo
  unstub zypper
  unstub id
}

@test "installs optional prerequisites with --all on openSUSE Tumbleweed" {
  stub_detect_platform "opensuse-tumbleweed 20261225"
  stub id '-u : echo 0'
  stub zypper "--non-interactive install ${prerequisites_opensuse} gdbm-devel mpdecimal-devel : true"

  run pyenv-install-prerequisites --all

  assert_success
  unstub zypper
  unstub id
}

@test "ignores dnf, pacman, and zypper on unsupported distros" {
  stub_detect_platform "almalinux 9.8"
  stub dnf
  stub pacman
  stub zypper

  PATH="$(path_without apt-get)" run pyenv-install-prerequisites

  assert_failure "pyenv: installing build prerequisites is not supported on this system"
  unstub zypper
  unstub pacman
  unstub dnf
}

@test "fails when no supported package manager is available" {
  PATH="$(path_without apt-get dnf pacman zypper)" run pyenv-install-prerequisites

  assert_failure "pyenv: installing build prerequisites is not supported on this system"
}

@test "fails when sudo is unavailable for an unprivileged user" {
  stub id '-u : echo 1000'
  stub apt-get

  PATH="$(path_without sudo)" run pyenv-install-prerequisites

  assert_failure "pyenv: sudo is required to install build prerequisites"
  unstub apt-get
  unstub id
}
