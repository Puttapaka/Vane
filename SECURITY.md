# Security

Vane installs a small helper that runs as an administrator, so security reports matter.

Please report problems privately with **Report a vulnerability** on this repository's Security tab, not in a public issue. Include your macOS version and the steps to reproduce it. Only the latest release gets fixes.

The parts to look at first are `Sources/VaneHelper/main.swift`, which runs as root, and `Sources/Vane/SMC/PrivilegedWriter.swift`, which installs it.
