# Contributing

Thanks for looking at demiArch. A few notes that keep the tree safe to
ship and the tests honest:

- Run the quick tests and ShellCheck before opening a change (see the
  README). They need no root and do not touch disks. Do not run
  `install.sh` or `core/install.sh` without `--dry-run` except from an
  Arch ISO you intend to wipe.
- `core/tests/fixtures/` holds synthetic example machines, not dumps of
  real hardware. Keep vendor, product, CPU and serial strings obviously
  fake. See that folder's README.
- Please do not add personal hostnames, home paths, emails, or other
  machine-identifying details.
