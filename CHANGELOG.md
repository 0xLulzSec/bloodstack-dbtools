# Changelog

## Unreleased

- Differential-review round 2. **Breaking:** `parse_schema` and
  `diff_schema` now return `Result<_, str>` — an unterminated quote,
  bracket identifier, block comment or `CREATE TRIGGER` body is an
  error (naming side and byte offset; CLI `diff` exits 1) instead of
  a silently truncated schema. Schema-diff canonical form folds
  numeric literals by exact value and storage class (01/0x1/1,
  1.50/1.5, DEFAULT +1; 1 vs 1.0 distinct) and double-quoted tokens
  by SQLite's DQS rule (identifier positions and own-table columns
  fold as identifiers, bare DEFAULT/non-column CHECK names fold as
  case-exact strings, ambiguous body tokens keep exact spelling and
  never false-equal a column/string/case variant). Lock sentinels
  (root/ledger/restore target) refuse a pre-planted non-regular
  file (FIFO/symlink/dir/device) by name; a leaf over 249 bytes
  locks a hashed `.dbtools-lock-<sha256>.lock` stand-in instead of
  failing ENAMETOOLONG on `.<leaf>.lock`. Ledger checksum stays
  unkeyed SHA-256 by owner decision (2026-12-31); HMAC waits for an
  explicit key-management design and is not introduced silently.

- Differential-review hardening: symlinked `manifest.txt` refused;
  manifest numbers/escapes strictly canonical; `snapshot_delete`
  refuses to orphan a surviving branch or act on a broken root;
  prune deletes children before parents (topological) and refuses
  cyclic branch parents before deleting anything; restore rechecks
  the alias guard inside the locked swap so a parent directory
  swapped for a symlink into the root cannot redirect it onto the
  backup; prune/ledger no longer trap on u64-extreme timestamps or
  versions; ledger timestamps are monotonic, refusing backdated and
  verbatim-replayed lines; schema-diff canonical form drops
  `IF NOT EXISTS`/`OR REPLACE`/schema qualifiers only in the object
  head (body qualifiers stay significant), quoted identifiers with
  spaces no longer collide with word pairs, blob hex case folds,
  trigger bodies survive bare `case`/`end` columns and comments
  before the closing `END;`, spaced qualifier dots (`main . t`)
  parse, `key` is reported as a column, and CTAS reports no
  invented columns.

- Transactional migration ledger: append-only event log
  (started/applied/rolled_back/aborted, legacy lines replay as
  applied) with two-phase begin_apply/commit_apply/abort_apply
  intents that survive a crash and block progress until resolved;
  strict open (missing file is an error) vs open_or_create; strict
  field/transition parsing; migration-set validation (sorted,
  contiguous from 1, unique) in pending/verify_against; out-of-order,
  gap and non-top-rollback refusal; every mutation locks the ledger
  file cross-process and reloads before writing.
- Schema diff tokenizer: CREATE TRIGGER bodies, comments, quoted and
  bracket identifiers no longer split or diff falsely; objects keyed
  by (schema, kind, name) case-insensitively with canonical statement
  equality (IF NOT EXISTS/OR REPLACE/case/comments ignored, string
  literals exact).
- CLI exit codes (0 success, 1 operational, 2 usage, 3 check failed),
  errors on stderr, global --json output, ledger begin/commit/abort
  commands, prune --all confirmation for keep=0.
- Prune/list safety: broken manifests are reported, never skipped
  (list_snapshots strict, list_snapshots_detailed for problems);
  prune refuses keep=0 (use prune_all), unknown kinds, broken
  entries, future-dated entries, and deleting a surviving branch's
  parent. prune/prune_all take now_ms explicitly.
- Cross-process root locking: create/branch/delete/prune exclusive,
  restore/verify/list shared (sentinel `<root>/.dbtools-root.lock`).

- Atomic restore/snapshot: capture stages in an exclusive directory
  inside the root with before/after source hashing (a changing source
  or a hot `-journal` refuses the capture) and publishes by rename;
  restore stages verified copies beside the target, moves the old
  target and its `-wal`/`-shm`/`-journal` aside as rollback backups,
  installs WAL then database (commit point), and rolls back on any
  failure. Targets resolving inside the snapshot root or through
  symlinks are refused, `-shm` is never restored as data, stale
  `-journal`/`-wal` at the target is removed, and restore holds an
  exclusive advisory lock on the target.
- SQLite/WAL structure checks (page size, whole-page length, WAL
  magic/version/frame alignment) in capture and verify; manifest
  strictly decoded and bound to its directory name/kind; manifest
  gains journal fields (old manifests decode with journal absent);
  `file_sha256` no longer treats a short read as EOF.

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
