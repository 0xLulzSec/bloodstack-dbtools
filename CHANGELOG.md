# Changelog

## Unreleased

- Library shape for registry listing (bloodbank): removed `entry` from the
  library manifest, declared `caps: []` (smallest true set; see manifest),
  moved the example program to the `examples/` workspace member, and pinned
  the toolchain in `workspace.blood`.

## 0.1.0

- Initial release: SQLite file snapshot/branch/backup directories with
  manifests and streaming SHA-256 checksums, WAL/SHM sidecar handling,
  verified restore with overwrite guard and stale-sidecar removal,
  list/delete/prune retention.
- Migration ledger with per-record checksums, duplicate/drift refusal,
  pending computation and drift verification against a migration set.
- Schema dump diff (added/removed/changed objects, column deltas for
  changed tables) with a text renderer.
- CLI front end covering all of the above.
