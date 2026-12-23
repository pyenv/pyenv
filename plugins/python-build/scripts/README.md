# Scripts for updating python-build

Install dependencies with `pip install -r requirements.txt`.

`.github/workflows/add_version.yml` runs the `add_*` scripts listed in it on a schedule and makes a pull request for each flavor that has something new.
For that, a script should:

* accept `--verbose`
* print the versions it has added to stdout, one per line
* exit with 0 if it has added something, 1 if there is nothing new and 2 if there was an error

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
