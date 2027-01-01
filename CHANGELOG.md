# Changelog

## [Unreleased]

- Fail-closed residual round: existence errors (permission/I/O) no
  longer masquerade as absence in kind/hot-journal/staging-name
  decisions (`exists_checked`); the two capped text readers are
  unified into one NoFollow reader with post-read inode re-check;
  header reads propagate I/O errors instead of returning empty;
  `file_sha256` refuses a file that changes size or identity while
  hashing; directory pinning refuses inode-0 instead of silently
  disabling identity checks; snapshot delete refuses an empty
  claim name; schema dumps and migration SQL cap at 16 MiB at
  parse/record/validate and in the CLI read; snapshot roots past
  100,000 entries refuse to list. README gains an honest Limits
  section. Integration note: this tree unions main's differential
  rounds with the hardening branch's dbtools-01..05 fixes (the
  branch snapshot alone had silently dropped six main tests).

- Audit hardening (dbtools-01..05): clock regression no longer
  strands a pending ledger intent (resolution clamps to the last
  event ms; new backdated records and replayed lines still refuse);
  a failed ledger save resyncs from disk or restores the
  pre-mutation snapshot instead of leaving mutated in-memory state;
  restore/stage/delete are symlink-TOCTOU hardened (CreateNew
  staging claims, O_NOFOLLOW capped reads, directory-identity
  pinning re-verified before every rename/remove, staged re-hash
  before install, `fresh_sibling` never returns an existing path;
  residual final-window parent swap documented in README, no
  dir-fd/renameat in the Fs capability); ledger caps 16 MiB /
  100,000 events / 1024-byte names fail closed; schema diff treats
  `-0.0` as distinct from `0.0`. CI pinned to checkout v4.4.0 SHA
  on ubuntu-24.04 and checks `examples/` too.

## [0.1.1] - 2027-01-01

### Changed

- Workspace toolchain pin moved from Blood 0.0.28 to Blood 0.0.29; package patch version bumped for the 0.0.29 retest. SHA256SUMS regenerated (workflow file excluded; it is landed separately).

## [0.1.0] - 2026-12-31

- Differential-review round 7 (bounded-read / ledger-cap residual).
  The round-6 64 KiB manifest/journal caps only refused at decode,
  after `read_text` had loaded the whole planted file; manifest,
  restore-journal and ledger reads now go through a bounded
  NoFollow/non-blocking fd read (fd stat kind+size, running-total
  re-check, invalid UTF-8 refusal), so the cap bounds memory.
  The ledger, previously uncapped, refuses text past 16 MiB, a
  line past 4096 bytes, a migration name past 1024 bytes (live
  writers refuse it too, so a written ledger always reopens) and
  over 100,000 events, at parse and at read. Probed and ruled
  out: a symlink inside a crashed `.tmp-*` capture tree is
  unlinked, never followed, by the root-lock cleanup. Checksums
  stay unkeyed by the same owner decision (2026-12-31).
- Differential-review round 6 (recovery sidecar accounting /
  cleanup swap / truncation residual). **Breaking:** the restore
  journal now records `old_db_sha256`/`old_wal_sha256`/
  `old_shm_sha256`/`old_journal_sha256`; a journal written
  before this round is refused by recovery and kept for manual
  recovery, like the round-4 checksum. Recovery accounts for
  content, not just presence, in every crash state: a
  `-journal`/`-shm` standing beside the committed database, a
  lost old `-wal`/`-shm`/`-journal` before anything moved, a
  same-presence substitute in a sidecar slot or at a rollback
  name, a planted slot sidecar beside its rollback file, and a
  lost old `-shm` in the rollback branch all refuse instead of
  being installed, deleted or blessed; a crash with no old
  database but sidecars already aside now rolls the sidecars
  back. File cleanup unlinks (`Fs.remove`) instead of
  tree-removing after its regular-file re-check, so a directory
  swapped in between stands and a swapped-in symlink is
  unlinked, never followed. Snapshot delete claims its
  directory by renaming it to a `.tmp-delete-*` sibling and
  re-verifying the manifest binding before tree removal. A
  zero-byte ledger file (truncation to zero; no writer emits
  one) is refused by both opens. Manifest/journal decode
  refuses texts past 64 KiB and journal names past NAME_MAX.
  Probed and ruled out: snapshot names colliding with internal
  files (`manifest.txt`, `db.sqlite`, `dbtools-root`, case
  variants), create over a broken-symlink name, ledger
  field-count/overflow/partial-tail/blank-line lines, and
  journal extra/duplicate fields. Tail truncation of the
  ledger to a shorter valid history remains the documented
  unkeyed-checksum rewind limit for a fresh opener (a holder
  that saw the longer history still refuses). Checksums stay
  unkeyed by the same owner decision (2026-12-31).
- Differential-review round 5 (cleanup/regular-file/unkeyed
  residual). Recovery now bounds even a journal whose unkeyed
  checksum was recomputed: a staging/rollback name colliding with
  the target, its sidecars, the journal file or the lock sentinel
  is refused (committed cleanup could otherwise delete the
  restored database/WAL, rollback could rename the journal onto
  the target, cleanup could unlink the held lock sentinel), the
  journal's `old_*_present` flags are enforced (a planted rollback
  file where none was moved is never installed or deleted), and
  rollback refuses a lost old `-wal`/`-journal` or an appeared
  sidecar instead of rolling the old database back beside the new
  WAL or a planted hot journal. File cleanup in restore/recovery
  re-checks the regular-file kind at removal time, so a directory
  swapped onto a staging/rollback name is left standing rather
  than recursively deleted; tree removal remains only for crashed
  `.tmp-*` capture staging and snapshot delete (a symlink inside
  either tree is unlinked, never followed). Broken symlinks were
  probed and already refused everywhere by the lstat-based kind
  checks. The checksums stay unkeyed by the same owner decision
  (2026-12-31); no key management is introduced silently.
- Differential-review round 4 (manifest/restore/ledger data
  integrity). **Breaking:** a ledger history whose first event is
  above version 1 is now refused as a head gap (live `record`/
  `begin_apply` and `Ledger.open` alike; re-applying version 1
  after rolling everything back still works), and a restore
  journal written before this round (no `journal_sha256`) is
  refused by recovery and kept for manual recovery. The restore
  journal now ends with `journal_sha256`, an unkeyed self-checksum
  over every other field (same owner decision, 2026-12-31, as the
  manifest/ledger checksums; a writer who recomputes it still
  wins): hand-swapping two valid rollback names -- which would
  have installed the old WAL as the database -- or stripping the
  checksum is detected, and recovery refuses a directory/symlink
  planted at any journal-named rollback/staging path instead of
  renaming or recursively deleting it. A present-but-empty
  `manifest_sha256=` is corruption, not a legacy manifest.
- Audit fixes: multi-byte UTF-8 no longer panics in manifest
  escape/unescape or schema normalize/canonicalize; a final
  `CREATE TRIGGER ... END` followed only by whitespace/comments
  to EOF (no `;`) parses as a complete statement.

- Toolchain: Blood 0.0.28, pinned in `workspace.blood` and CI;
  package version remains 0.1.0 in `package.blood` (no release
  tag yet).
- Differential-review round 3. **Breaking:** `Manifest` gains a
  `manifest_checksum_present` field (literal constructors must set
  it); `prune`/`prune_all` on a nonexistent root are an error instead
  of an empty success; `prune` and `snapshot_delete` refuse a root
  containing a legacy manifest without the new self-checksum (below)
  until it is re-signed; `parse_schema`/`diff_schema` refuse garbage,
  truncated (`CREATE TABLE t;`) or unsupported statements,
  `ALTER`/`DROP`, and duplicate `CREATE`s without `OR REPLACE`
  (dump scaffolding/data such as `PRAGMA`/`BEGIN`/`INSERT` is still
  skipped), and a virtual table reports no invented columns.
  Manifests now end with `manifest_sha256`, an unkeyed self-checksum
  over every other field — backdating `created_ms` so prune evicts
  the newest backup, or rewriting a branch's `parent` so delete
  orphans it, is detected; legacy manifests still verify/restore,
  and the new `manifest_resign` (CLI `resign`) upgrades one after
  its stored files verify, as the operator's explicit acceptance of
  its metadata. The checksum stays unkeyed by the same owner
  decision (2026-12-31) as the ledger's; a writer who recomputes it
  still wins. Restore now journals the swap durably before moving
  anything (`.<target>.restore-journal`): a crash mid-swap is
  recovered by the new `restore_recover` (CLI `recover`, also run
  automatically by the next restore under the target lock), rolling
  the old set back before the commit point or cleaning up after it,
  instead of leaving an absent target beside a new WAL and anonymous
  `.dbtools-old-*` files; a tampered journal is refused and kept.
  A crashed capture's `.tmp-*` staging directory is removed by the
  next exclusive-root-lock operation. Ledger mutations now refuse a
  ledger file that was rewound or forked relative to the history
  the holder has already seen, instead of silently recording over
  it (a fresh opener of a rewound file still cannot tell). Schema
  diff folds single-quoted identifiers where an identifier is
  required (as `sqlite_master` stores them) and quoted columns in a
  trigger's `UPDATE OF` head, while keeping single-quoted strings
  exact in expression position.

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

- Initial release: SQLite file snapshot/branch/backup directories with
  manifests and streaming SHA-256 checksums, WAL/SHM sidecar handling,
  verified restore with overwrite guard and stale-sidecar removal,
  list/delete/prune retention.
- Migration ledger with per-record checksums, duplicate/drift refusal,
  pending computation and drift verification against a migration set.
- Schema dump diff (added/removed/changed objects, column deltas for
  changed tables) with a text renderer.
- CLI front end covering all of the above.

Tested with Blood toolchain 0.0.28.
