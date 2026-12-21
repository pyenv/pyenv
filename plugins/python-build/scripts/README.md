# Scripts for updating python-build

Install dependencies with `pip install -r requirements.txt`.

## add_miniconda.py

```_add_miniconda
usage: add_miniconda.py [-h] [-d] [-v]

Script to add non-"latest" miniconda releases. Written for python 3.7. Checks
the miniconda download archives for new versions, then writes a build script
for any which do not exist locally, saving it to plugins/python-
build/share/python-build. Ignores releases below 4.3.30. Also ignores sub-
patch releases if that major.minor.patch already exists, but otherwise, takes
the latest sub-patch release for given OS/arch. Assumes all miniconda3
releases < 4.7 default to python 3.6, and anything else 3.7.

optional arguments:
  -h, --help     show this help message and exit
  -d, --dry-run  Do not write scripts, just report them to stdout
  -v, --verbose  Increase verbosity of logging
```

## add_graalpy.py

Run `python add_graalpy.py --dry-run` to preview missing GraalPy definitions.
Omit `--dry-run` to write them and print the new definition names, one per line.
Existing definitions are left untouched.

The script reads the [Oracle GraalPy releases](https://github.com/oracle/graalpython/releases)
and their published SHA-256 digests. It handles stable native releases starting at
25.0.3. The archive name determines the version to install, which can differ from
the release tag. A release without Community archives only gets an Oracle definition.

Each build needs Linux x86-64, Linux AArch64 and macOS AArch64 archives.
The script also includes macOS x86-64 if published. An incomplete build or a missing
digest stops generation before any files are written.

Exit codes are 0 for new definitions, 1 if up to date and 2 on error.
Run the offline tests with `python -m unittest test_add_graalpy` from this directory.
