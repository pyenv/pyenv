# python-build

python-build is a [pyenv](https://github.com/pyenv/pyenv) plugin that
provides a `pyenv install` command to compile and install different versions
of Python on UNIX-like systems.

You can also use python-build without pyenv in environments where you need
precise control over Python version installation.

See the [list of releases](https://github.com/pyenv/pyenv/releases)
for changes in each version.


## Installation

### Installing as a pyenv plugin (recommended)

Since python-build is bundled with pyenv by
default, you do not need to do anything.

### Installing as a standalone program (advanced)

Installing python-build as a standalone program will give you access to the
`python-build` command for precise control over Python version installation. If you
have pyenv installed, you will also be able to use the `pyenv install` command.

    git clone https://github.com/pyenv/pyenv.git
    cd pyenv/plugins/python-build
    ./install.sh

This will install python-build into `/usr/local`. If you do not have write
permission to `/usr/local`, you will need to run `sudo ./install.sh` instead.
You can install to a different prefix by setting the `PREFIX` environment
variable.

To update python-build after it has been installed, run `git pull` in your cloned
copy of the repository, then re-run the install script.

### Installing with Homebrew (for OS X users)

Mac OS X users can install python-build with the [Homebrew](http://brew.sh)
package manager. This will give you access to the `python-build` command. If you
have pyenv installed, you will also be able to use the `pyenv install` command.

*This is the recommended method of installation if you installed pyenv with
Homebrew.*

    brew install pyenv

Or, if you would like to install the latest development release:

    brew install --HEAD pyenv


## Usage

On Ubuntu, Debian, Mint, Fedora, and Arch Linux, install the recommended build dependencies with:

    pyenv install-prerequisites

For other environments, see our [build environment recommendations](https://github.com/pyenv/pyenv/wiki#suggested-build-environment).

### Using `pyenv install` with pyenv

To install a Python version for use with pyenv, run `pyenv install` with
exact name of the version you want to install. For example,

    pyenv install 2.7.4

Python versions will be installed into a directory of the same name under
`~/.pyenv/versions`.

To install a version under a different name -- for instance, to keep several
builds of the same version side by side -- append `:<alias>` to the version:

    pyenv install 3.12.0:3.12-custom

This installs into `~/.pyenv/versions/3.12-custom`.

To see a list of all available Python versions, run `pyenv install --list`. You
may also tab-complete available Python versions if your pyenv installation is
properly configured.

### Using `python-build` standalone

If you have installed python-build as a standalone program, you can use the
`python-build` command to compile and install Python versions into specific
locations.

Run the `python-build` command with the exact name of the version you want to
install and the full path where you want to install it. For example,

    python-build 2.7.4 ~/local/python-2.7.4

To see a list of all available Python versions, run `python-build --definitions`.

Pass the `-v` or `--verbose` flag to `python-build` as the first argument to see
what's happening under the hood.

### Custom definitions

Both `pyenv install` and `python-build` accept a path to a custom definition file
in place of a version name. Custom definitions let you develop and install
versions of Python that are not yet supported by python-build.

See the [python-build built-in definitions](https://github.com/pyenv/pyenv/tree/master/plugins/python-build/share/python-build) as a starting point for
custom definition files.

#### Adding definitions with a Pyenv plugin

You can add your own definitions with a [Pyenv plugin](https://github.com/pyenv/pyenv?tab=readme-ov-file#pyenv-plugins) by placing them under
`$PYENV_ROOT/plugins/your_plugin_name/share/python-build`.

### Default build configuration

Without the user customizing the build with environment variables (see below),
`python-build` builds Python with mostly default Configure options
to maintain the principle of the least surprise.

The exceptions -- non-default options that are set by default -- are listed below:

| Option/Behavior | Rationale |
|-----------------|-----------|
| `--enable-shared` is on by default. Pass `--disable-shared` to Configure options to override | The official CPython Docker image uses it. It's required to embed CPython. |
| argument to `--enable-universalsdk` is ignored and set to `/` | 
| `--with-universal-archs` defaults to `universal2` on ARM64 architecture | the only dual-architecture Macs in use today are Apple Silicon which can only build that one |
| argument to `--enable-framework` is ignored and set to a specific value | CPython's build logic requires a very specific argument to avoid installing the `Applications` part globally |
| argument to `--enable-unicode` in non-MacOS is overridden to `ucs4` for 2.x-3.3 |
| `MACOSX_DEPLOYMENT_TARGET` defaults to the running MacOS version |


#### Integration with 3rd-party package ecosystems

##### Homebrew

Homebrew is used to find dependency packages if `brew` is found on `PATH`:
* In MacOS, or
* If the running Pyenv itself is installed with Homebrew

Set `PYTHON_BUILD_USE_HOMEBREW` or `PYTHON_BUILD_SKIP_HOMEBREW` to override this default.

When Homebrew is used, its `include` and `lib` paths are added to compiler search path (the latter is also set as `rpath`),
and also Python dependencies that are typically keg-only are searched for in the Homebrew installation and added individually.

**NOTE:** Homebrew is not used in Linux by default because it's rolling-release which causes a problem.
Upgrading a Python dependency in Homebrew to a new major version (that `brew` does without warning)
would break all Pyenv-managed installations that depend on it.
You can use a [community plugin `fix-version`](https://github.com/pyenv/pyenv/wiki/Plugins#community-plugins)
to fix installations in such a case.

##### MacPorts

MacPorts Homebrew is used to find dependency packages if `port` is found on `PATH` in MacOS.

Set `PYTHON_BUILD_USE_MACPORTS` or `PYTHON_BUILD_SKIP_MACPORTS` to override this default.

###### Interaction with Homebrew

If both Homebrew and MacPorts are installed and allowed to be used, Homebrew takes preference.
There first ecosystem where any of the required dependency packages is found is used.

##### Portage

In FreeBSD, if `pkg` is on PATH, Ports are searched for some dependencies that Configure is known to not search for via `pkg-config`.
(Later versions of CPython search for more packages via `pkg-config` so this may eventually become redundant.)


### Special environment variables

You can set certain environment variables to control the build process.

* `TMPDIR` sets the location where python-build stores temporary files.
* `PYTHON_BUILD_BUILD_PATH` sets the location in which sources are downloaded and
  built. By default, this is a subdirectory of `TMPDIR`.
* `PYTHON_BUILD_CACHE_PATH`, if set, specifies a directory to use for caching
  downloaded package files.
* `PYTHON_BUILD_MIRROR_URL` overrides the default mirror URL root to one of your
  choosing, or maps the original download URLs to mirrors with `<prefix>|<replacement>` pairs
  (see [Package download mirrors](#package-download-mirrors)).
* `PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM`, if set, changes the expected mirror structure
  to a regular mirror of https://www.python.org/ftp/python or of a different site specified in `URL_BASE`.
* `PYTHON_BUILD_SKIP_MIRROR`, if set, forces python-build to download packages from
  their original source URLs instead of using a mirror.
* `PYTHON_BUILD_MIRROR_NO_FALLBACK`, if set together with a custom
  `PYTHON_BUILD_MIRROR_URL`, makes python-build fail instead of falling back to
  the original source URLs when a package can't be fetched from the mirror.
* `PYTHON_BUILD_HTTP_CLIENT`, explicitly specify the HTTP client type to use. `aria2`, `curl` and `wget` are the supported values and by default, are searched in that order.
* `PYTHON_BUILD_CURL_OPTS`, `PYTHON_BUILD_WGET_OPTS`, `PYTHON_BUILD_ARIA2_OPTS` pass additional parameters to the corresponding HTTP client.
* `PYTHON_BUILD_SKIP_HOMEBREW`, if set, will not search for libraries installed by Homebrew when it normally would.
* `PYTHON_BUILD_USE_HOMEBREW`, if set, will search for libraries installed by Homebrew when it normally wouldn't.
* `PYTHON_BUILD_HOMEBREW_OPENSSL_FORMULA`, override the Homebrew OpenSSL formula to use.
* `PYTHON_BUILD_MACPORTS_OPENSSL_FORMULA`, override the MacPorts OpenSSL formula to use. The default is `openssl3 openssl`.
* `PYTHON_BUILD_HOMEBREW_TCLTK_FORMULA`, override the Homebrew Tcl/Tk formula to use.
* `PYTHON_BUILD_SKIP_MACPORTS`, if set, will not search for libraries installed by MacPorts when it normally would.
* `PYTHON_BUILD_USE_MACPORTS`, if set, will search for libraries installed by MacPorts when it normally wouldn't.
* `PYTHON_BUILD_ROOT` overrides the default location from where build definitions
  in `share/python-build/` are looked up.
* `PYTHON_BUILD_DEFINITIONS` can be a list of colon-separated paths that get
  additionally searched when looking up build definitions.
* `CC` sets the path to the C compiler.
* `CONFIGURE_OPTS` lets you pass additional options to `./configure`.
* `MAKE` lets you override the command to use for `make`. Useful for specifying
  GNU make (`gmake`) on some systems.
* `MAKE_OPTS` (or `MAKEOPTS`) lets you pass additional options to `make`.
* `MAKE_INSTALL_OPTS` lets you pass additional options to `make install`.
* `<PACKAGE>_CFLAGS`, `<PACKAGE>_CPPFLAGS`, `<PACKAGE>_LDFLAGS` let you pass additional options to `CFLAGS`/`CPPFLAGS`/`LDFLAGS` specifically for building `<package>` (Python itself or a dependency library) from source as part of the build script. `<PACKAGE>` should be a capitalized name of the package without version (technically, capitalized first argument to `install_package` without version). E.g. for CPython, it's "`PYTHON`", for Readline, "`READLINE`", for PyPy (only applies when building it from source), "`PYPY`". Check the source of the build script you're using if unsure.
* `<PACKAGE>_CONFIGURE_OPTS`, `<PACKAGE>_MAKE_OPTS`, `<PACKAGE>_MAKE_INSTALL_OPTS`, `<PACKAGE>_MAKE_INSTALL_TARGET` allow
  you to specify configure and make options for building `<package>` (same as above). "Make install target" would replace "`install`" in the `make install` invocation.

#### Flags quoting

In `*_OPTS` special environment variables (`CONFIGURE_OPTS`, `MAKE_OPTS`, `MAKE_INSTALL_OPTS`, `PYTHON_BUILD_*_OPTS`, etc.),
you can use POSIX shell style quoting and backslash-escaping to represent arguments that contain whitespace and shell special
characters (`\"`, `\\`, `\$`, \`, and `\<newline>`). `python-build` parses them into arrays, passes them directly as command
arguments, and re-quotes entries when filtering `*_OPTS` variables.

In `*FLAGS` variables (`CFLAGS`, `CPPFLAGS`, `LDFLAGS`, `LIBS`), `python-build` also recognizes POSIX quoting and escaping when
inspecting user-supplied values, but does **not** add shell quotes around flags it prepends or appends:

* Compilers (GCC/Clang) do not read `CFLAGS`/`CPPFLAGS`/`LDFLAGS` directly; these
  variables are parsed by downstream build tools and passed to the compilers as
  command line arguments.
* Autoconf `./configure` runs compiler/linker checks via a single `eval "$ac_link"`
  pass where `$CFLAGS`, `$CPPFLAGS`, `$LDFLAGS`, and `$LIBS` are unquoted parameter
  expansions. POSIX shells perform word splitting and pathname expansion on expanded
  values, not quote removal, so literal quotes inside `*FLAGS` are passed verbatim
  to the compiler/linker.
* GNU/BSD `make` executes recipes via `/bin/sh -c` (POSIX shell quoting).
* CPython `sysconfig`/`distutils` splits flag vars with `shlex.split(posix=True)`.
* Compiler `@file` response files (GNU `libiberty` `buildargv` / LLVM
  `TokenizeGNUCommandLine`) also support single/double quotes and backslashes.

### Applying patches to Python before compiling

Both `pyenv install` and `python-build` support the `--patch` (`-p`) flag that
signals that a patch from stdin should be applied to Python, Jython or PyPy
source code before the `./configure` and compilation steps.

Example usage:

```sh
# applying a single patch
$ pyenv install --patch 2.7.10 < /path/to/python.patch

# applying a patch from HTTP
$ pyenv install --patch 2.7.10 < <(curl -sSL https://example.com/python.patch)

# applying multiple patches
$ cat fix1.patch fix2.patch | pyenv install --patch 2.7.10
```


### Building for maximum performance

Building CPython with `--enable-optimizations` will result in a faster
interpreter at the cost of significantly longer build times. Most notably, this
enables PGO (profile guided optimization). While your mileage may vary, it is
common for performance improvement from this to be in the ballpark of 30%.

```sh
env PYTHON_CONFIGURE_OPTS='--enable-optimizations --with-lto' PYTHON_CFLAGS='-march=native -mtune=native' pyenv install --verbose 3.6.0
```

You can also customize the task used for profile guided optimization by setting
the `PROFILE_TASK` environment variable, for instance, `PROFILE_TASK='-m
test.regrtest --pgo -j0'` will run much faster than the default task.

### Checksum verification

If you have the `shasum`, `openssl`, or `sha256sum` tool installed, python-build will
automatically verify the SHA2 checksum of each downloaded package before
installing it.

Checksums are optional and specified as anchors on the package URL in each
definition. (All bundled definitions include checksums.)

### Package download mirrors

Python-build will first attempt to download package files from
[a mirror hosted on GitHub Pages](https://pyenv.github.io/pythons/).
If this fails, it will fall back to the official URL specified in the definition file.

You can point python-build to another mirror by specifying the
`PYTHON_BUILD_MIRROR_URL` environment variable.

#### Mirror structure

Package mirror URLs are constructed by joining
`$PYTHON_BUILD_MIRROR_URL` with the SHA2 checksum of the package file as specified in the URL
in the installation script (the part after the hash sign). E.g.:

```
https://mycache.example.com/0419e9085bf51b7a672009b3f50dbf1859acdf18ba725d0ec19aa5c8503f0ea3
```

If you have replicated the directory structure of an official site, the easiest way to set up
would be to make symlinks at the mirror's root:

```
0419e9085bf51b7a672009b3f50dbf1859acdf18ba725d0ec19aa5c8503f0ea3 -> 3.10.10/Python-3.10.10.tar.xz
```

The rationale is to abstract away difference between directory structures of sites
of various Python flavors and their occasional changes as well as to accommodate
people who only wish to cache some select downloads. This also allows to mirror multiple sites at once.

As a workaround, with `PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM` set, the expected mirror structure
changes to a regular mirror of https://www.python.org/ftp/python, or of a different site specified by `URL_BASE`.
The name is a historical misnomer, coming from the idea that with it,
file hash is not appended to the mirror download URL.
This feature is considered for deprecation in favor of the URL prefix pairs described below.

#### Mirrors with the original directory structure

If your mirror replicates the directory structure of the original site,
set `PYTHON_BUILD_MIRROR_URL` to one or more `<prefix>|<replacement>` pairs separated by whitespace.
A download URL that starts with `<prefix>` is fetched from the URL with that prefix replaced with `<replacement>`. E.g.:

```sh
export PYTHON_BUILD_MIRROR_URL='https://www.python.org/ftp/python/|https://mirror.example.com/python/'
```

makes python-build fetch `https://www.python.org/ftp/python/3.13.1/Python-3.13.1.tar.xz`
from `https://mirror.example.com/python/3.13.1/Python-3.13.1.tar.xz`.

* The pairs are checked in the order given and the first one with a matching prefix wins.
* `<prefix>` is replaced as is: if it ends with a `/`, `<replacement>` must end with one, too.
  Don't put spaces around the `|`, either: they split the pair into separate entries.
  With either mistake, the file isn't fetched from your mirror, and by default python-build downloads it
  from the original URL without a warning.
* An entry without a `|` is a mirror with the structure described in [Mirror structure](#mirror-structure),
  so you can combine both kinds of mirrors in one list.
  It applies to packages that have a checksum, at its position in the list,
  so only the first such entry is ever used.
* URLs that no entry applies to are fetched from their original location.
  The default mirror is not used when `PYTHON_BUILD_MIRROR_URL` is set,
  and `PYTHON_BUILD_MIRROR_NO_FALLBACK` doesn't block these downloads since no mirror was tried for them.
* Checksums are still verified for files downloaded from a mirror, and packages without a checksum
  can be mirrored this way, too.
* `PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM` has no effect when there are pairs in `PYTHON_BUILD_MIRROR_URL`.

`|` and whitespace are not allowed in URLs as is (they must be percent-encoded), so they can't be confused with a part of one.

#### Mirroring logic details

Python-build will skip the download mirror and use official URLs
if the `PYTHON_BUILD_SKIP_MIRROR` environment variable is set,
or if no supported SHA-256 implementation is available
(`shasum`, `openssl` or `sha256sum`; `PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM` and `<prefix>|<replacement>` pairs bypass this check).

Python-build will not fall back to official URLs after trying a mirror if the
`PYTHON_BUILD_MIRROR_NO_FALLBACK` environment variable is set together with
a custom `PYTHON_BUILD_MIRROR_URL`.

The mirroring logic doesn't apply to code fetched from version control repositories,
any downloads made by the package's internal build logic as well as some small rolling-release auxiliary downloads.
As of this writing, the latter include `get-pip.py` (used as fallback if `ensurepip` fails or is missing),
`ez_setup.py` (used very rarely, look for "`ez_setup`" in the build script)
(point `GET_PIP` and `EZ_SETUP` at local files if need to redirect them) and version lookup logic in `graalpy-dev`.

### Package download cache

Python-build will keep a cache of downloaded package files
at the location specified by the `PYTHON_BUILD_CACHE_PATH` environment variable
if it exists. The default is `~/.pyenv/cache`, so you can
enable caching by just creating that directory.

The name of the would-be cached file is reported by Pyenv in the "Downloading &lt;filename&gt;..." message.
It's possible to warm up the cache by manually putting the file there under an appropriate name.

### Keeping the build directory after installation

Both `python-build` and `pyenv install` accept the `-k` or `--keep` flag, which
tells python-build to keep the downloaded source after installation. This can be
useful if you need to use `gdb` and `memprof` with Python.

Source code will be kept in a parallel directory tree `~/.pyenv/sources` when
using `--keep` with the `pyenv install` command. You should specify the
location of the source code with the `PYTHON_BUILD_BUILD_PATH` environment
variable when using `--keep` with `python-build`.


## Getting Help

Please see the [pyenv wiki](https://github.com/pyenv/pyenv/wiki) for solutions to common problems.

[wiki]: https://github.com/pyenv/pyenv/wiki

If you can't find an answer on the wiki, open an issue on the [issue
tracker](https://github.com/pyenv/pyenv/issues). Be sure to include
the full build log for build failures.

## Contributing

### Testing new python versions

If you are contributing a new python version for python-build,
you can test the build in a [docker](https://www.docker.com/) container based on Ubuntu 18.04.

With docker installed:

```sh
docker build -t my_container .
docker run my_container pyenv install <my_version>
```

To enter a shell which will allow you to build and then test a python version,
replace the second line with

```sh
docker run -it my_container
```

The container will need to be rebuilt whenever you change the repo,
but after the first build, this will be very fast,
as the layer including the build dependencies will be cached.

Changes made inside the container will not be persisted.

To test *all* new versions since a particular revision (e.g. `master`), `cd` to the root of your `pyenv` repo, and run this script:

```sh
set -e
set -x

docker build -t pyenv-test-container .

git diff --name-only master \
  | grep '^plugins/python-build/share/python-build/' \
  | awk -F '/' '{print $NF}' \
  | xargs -I _ docker run pyenv-test-container pyenv install _
```

- Build the docker image with the **t**ag pyenv-test-container
- Look for the names files changed since revision `master`
- Filter out any which don't live where python-build keeps its build scripts
- Look only at the file name (i.e. the python version name)
- Run a new docker container for each, building that version
