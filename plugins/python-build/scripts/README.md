# Scripts for updating python-build

Install dependencies with `pip install -r requirements.txt`.

## add_miniconda.py

Running `python add_miniconda.py` checks both the Miniconda and Anaconda installer
indexes and writes missing definitions to `plugins/python-build/share/python-build`.

Use `--flavor miniconda` or `--flavor anaconda` to check a single index.
When writing files for a single distribution, the script prints the release
numbers it added, separated by commas. With `--dry-run`, it prints the proposed
file contents. When all definitions already exist, stdout is empty.
