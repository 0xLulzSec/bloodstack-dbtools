# bloodstack-dbtools

SQLite database **snapshot / branch / backup** tooling in **pure Blood
Lang**: file-copy branching with manifests, SHA-256-verified
backup/restore, a migration ledger with drift detection, and a diff
for schema dumps. No FFI and no dependencies — everything goes through
the standard filesystem and crypto layers, and it works on any SQLite
database file regardless of which driver or ORM wrote it.

## Install

No release tag exists yet for this package (local development version 0.1.1), so there is no pinned `blood pkg add github:…@vX.Y.Z` install to copy today. Clone the repository next to your project and vendor it as a path dependency in `package.blood`:

```blood
Dep { name: "bloodstack_dbtools", source: .Path { path: "../bloodstack-dbtools" }, caps: [] }
```

Path dependencies must be workspace members: put a `workspace.blood`
at the common ancestor of your project and the clone, declaring both
(a bare `../bloodstack-dbtools` path dependency without it is refused by the
toolchain):

```blood
Workspace {
    members: ["app", "bloodstack-dbtools"]
    toolchain: "0.0.29"
}
```

That is, `app/` (your project; replace `app` with its directory name)
sits next to `bloodstack-dbtools/` under that ancestor, and the `Dep` above goes in
`app/package.blood`. If your layout differs, adjust the member names
and the `Dep` path together so both still resolve to workspace members.

## Layout on disk

A snapshot, branch or backup is one directory under a root you choose:

```
<root>/<name>/db.sqlite        copy of the database file
<root>/<name>/db.sqlite-wal    WAL sidecar copy, when present at capture
<root>/<name>/db.sqlite-shm    SHM sidecar copy, when present at capture
<root>/<name>/manifest.txt     kind, parent, source, sizes, SHA-256 sums,
                               plus a manifest_sha256 self-checksum
```

Copy-on-write is file copy: branching copies a verified snapshot's
files into a new directory, after which branch and parent are fully
independent — mutating or deleting one never touches the other. The
copy uses `std.sys.Fs.copy_file` (which may take a reflink /
`copy_file_range` fast path where the host offers one); checksums are
computed by streaming the file through SHA-256, never by loading it
whole.

> **Atomic capture and restore.** Capture copies into an
> exclusively-created staging directory inside the root, hashes the
> source database/`-wal`/`-shm` before and after the copy and the
> copies themselves, writes the manifest durably last, and only then
> renames staging onto `<root>/<name>` — a source that changes during
> capture, a hot `-journal`, or any copy failure publishes nothing.
> Restore verifies the snapshot first, refuses a target that resolves
> inside the snapshot root (symlinks included) or onto the backup
> itself, stages verified copies beside the target, moves the old
> target and its `-wal`/`-shm`/`-journal` aside as rollback backups,
> installs the staged WAL, and renames the staged database over the
> target last as the commit point; any in-process failure rolls the
> old files back, so the old target is never overwritten in place.
> Restore holds an exclusive advisory lock on the target for the swap
> (a `.<target>.lock` sentinel file remains beside it). Before moving
> anything, restore writes a durable journal
> (`.<target>.restore-journal`) naming the staged files, the rollback
> names and the new checksums. A process crash mid-swap leaves that
> journal behind: `restore_recover(target)` — also run automatically
> by the next restore under the target lock, and available as CLI
> `recover <target.db>` — rolls the old set back when the commit
> point was not reached, or cleans the rollback files up when it
> was. Run recovery before opening a database whose restore may have
> crashed: without it, an absent target beside a new `-wal` opens as
> an empty database. A tampered journal (rollback names escaping the
> target directory, two valid rollback names hand-swapped, or its
> `journal_sha256` self-checksum stripped or mismatched) is
> refused and kept for manual recovery; the checksum is unkeyed,
> like the manifest's, by the same owner decision. A directory or
> symlink planted at a journal-named rollback/staging path also
> refuses recovery instead of being renamed or deleted. Because
> the checksum is unkeyed, recovery additionally bounds a journal
> whose checksum was recomputed: staging/rollback names colliding
> with the target, its sidecars, the journal file or the lock
> sentinel refuse, the journal's old-set presence flags are
> enforced (a planted rollback file is never installed), and
> rollback refuses a lost old `-wal`/`-journal` or an appeared
> sidecar rather than rolling the old database back beside the
> new WAL. The journal also records the old set's SHA-256 sums:
> recovery accounts for content, not just presence, in every
> crash state -- a same-presence substitute at a rollback name
> or in a sidecar slot, a lost `-shm`, or a `-journal`/`-shm`
> standing beside the committed database all refuse and keep
> the journal instead of being installed, deleted or blessed.
> A journal written before those hash fields existed is refused
> the same way. Manifest and journal texts past 64 KiB refuse
> at a bounded read (fd stat + running total, NoFollow), so the
> cap bounds memory, not just decode; invalid UTF-8 refuses too.
>
> **Sidecars:** `-wal` is captured and restored with the database.
> `-shm` is captured for the record but never restored as data — the
> target's `-shm` is removed and SQLite rebuilds it from the WAL. A
> stale `-journal`/`-wal` at the target is removed on restore so it
> can never be replayed over the restored database, and capture
> refuses a source with a hot `-journal` (transaction in flight or
> crash recovery pending) instead of copying a possibly torn state.
>
> **Consistency limit:** this is file copy, not the SQLite Online
> Backup API. The before/after hash check detects a writer changing
> the database or WAL during capture and refuses the snapshot rather
> than publishing a torn one; checkpoint
> (`PRAGMA wal_checkpoint(TRUNCATE)`) and quiesce writers for a capture
> guaranteed to succeed. Header checks validate the SQLite page-size
> and length structure and the WAL header/frame alignment — they are
> not `PRAGMA integrity_check`. Manifests are bound to their
> directory (name/kind/parent/checksum fields strictly decoded) and
> end with a `manifest_sha256` self-checksum over every other field,
> so hand-editing `created_ms` to make prune evict the newest backup
> or rewriting a branch's `parent` to orphan it is detected. The
> checksum is unkeyed, like the ledger's, by owner decision
> (2026-12-31): it detects edits and torn writes, not a writer who
> recomputes it. Manifests written before the self-checksum existed
> still verify and restore (their data checksums are intact), but
> prune/delete refuse a root containing one until the operator
> explicitly re-signs it with `manifest_resign` / CLI `resign`,
> accepting its legacy metadata as-is.

Names become directory names, so they are restricted to
`[A-Za-z0-9._-]` (max 64 chars, no leading dot or dash). Sources are
checked for SQLite structure (header, page size, whole-page length; a
zero-length file counts as a valid empty database) so a typo'd path or
a truncated copy cannot become a silently useless backup. Symlinked
sources, snapshot directories, targets and sidecars are refused rather
than followed. A failed capture removes its staging directory.

## Library

```blood
namespace app

pub fn main() needs { std.sys.Fs, std.sys.Stdio } fails { std.sys.IoError } {
    let root = "backups"
    // Time is explicit (any epoch), keeping manifests deterministic.
    let snap = bloodstack_dbtools.snapshot_create(root, "before-migration", "app.db", 1000)
    let branch = bloodstack_dbtools.branch_create(root, "experiment", "before-migration", 2000)
    let report = bloodstack_dbtools.verify(root, "experiment")
    // Restore refuses a corrupted backup and an existing target
    // unless overwrite=true; the swap is staged and rolled back on
    // failure, never an in-place overwrite.
    let restored = bloodstack_dbtools.restore(root, "before-migration", "app.db", true)
    std.sys.Stdio.write_out("done\n")?
}
```

All fallible operations return `Result<T, str>` with a human-readable
error. API surface:

| Area | Functions |
| --- | --- |
| Capture | `snapshot_create`, `backup_create`, `branch_create` (parent verified first) |
| Inspect | `list_snapshots` (strict), `list_snapshots_detailed`, `read_manifest`, `verify` → `VerifyReport { ok, problems }` |
| Restore | `restore(root, name, target, overwrite)`, `restore_recover(target)`, `manifest_resign(root, name)` |
| Housekeeping | `snapshot_delete`, `prune(root, kind, keep, now_ms)`, `prune_all(root, kind, now_ms)` retention by `created_ms` |
| Hashing | `sha256_hex`, `sha256_hex_str`, `file_sha256` (streaming), `is_sqlite_file`, `valid_name` |
| Ledger | `Ledger.open/open_or_create/begin_apply/commit_apply/abort_apply/record/record_rollback/pending/verify_against`, `validate_migrations` |
| Schema diff | `parse_schema`, `diff_schema` (both `Result<_, str>`), `render_diff` |

### Migration ledger

`Ledger` records which migrations were applied, with the SHA-256 of
each migration's SQL. It persists to a plain-text, append-only event
log (`started`/`applied`/`rolled_back`/`aborted`, one tab-separated,
checksummed record per line, rewritten atomically); a hand-edited,
torn, backdated or impossible line (gap -- including a history
whose first event is above version 1, e.g. deleted head lines --
duplicate, non-top rollback) makes `Ledger.open` fail rather
than guess. Timestamps in the file never go backwards, which also
stops verbatim replay of an old line (its checksum still verifies,
its old timestamp does not). A clock that steps backwards (NTP, VM
snapshot) cannot strand a pending intent: resolving it
(`commit_apply`/`abort_apply`, a matching `record`,
`record_rollback`) clamps the event timestamp up to the last
event's, while starting/recording a *new* migration with a
backwards clock is still refused. Ledgers are capped fail-closed
at 16 MiB / 100,000 events / 1024-byte names, checked before
replay and before save, so a planted or runaway ledger cannot
make boot or every record unbounded. If a save fails, the
in-memory ledger resyncs from disk, or restores its pre-mutation
snapshot when the resync also fails — it never believes an event
that did not persist. The
checksum is unkeyed: it detects corruption and hand edits, not a
writer who rewrites the whole file and recomputes checksums. **Owner decision
(2026-12-31): the checksum stays unkeyed for now** — a keyed MAC
(HMAC) is not introduced silently; it waits for an explicit key
management design (where the key lives, rotation, recovery), and
until then authenticity against a whole-file rewriter is not
claimed. `open` requires an existing
non-empty file (a zero-byte ledger is a truncation to zero, not
a fresh start, and both opens refuse it), so a typo'd path
cannot make every migration look pending;
`open_or_create` starts one, and `open_or_create("")` is a volatile
in-memory ledger. Deserialization is bounded fail-closed: ledger
text past 16 MiB, a line past 4096 bytes, a migration name past
1024 bytes (live writers refuse it too) or over 100,000 events
refuse at open/parse, and the file read itself is capped the
same way. Every mutation holds an exclusive cross-process
lock on the ledger file and reloads it first, so concurrent recorders
cannot lose each other's entries. That reload is checked: if the
file was rewound to an older copy or forked, a holder that already
saw the longer/different history refuses instead of recording a
different migration over a version it knows was applied (a fresh
opener of a rewound file still cannot tell — see the unkeyed limit
above).

The ledger does not execute SQL (no driver, no FFI), so it cannot
commit inside the database's own transaction. Instead, apply is
two-phase and the crash window is explicit:

```blood
ledger.begin_apply(migration, now_ms)   // intent durable on disk
// run the migration SQL in a DB transaction and commit it
ledger.commit_apply(migration, now_ms)  // applied event durable
```

A crash after `begin_apply` leaves a pending intent (`ledger.intent`):
`pending` and recording anything else refuse until the caller resolves
it with `commit_apply` (SQL committed) or `abort_apply` (it did not) —
a migration is never silently repeated or skipped. `record` is the
one-step form for idempotent SQL and also completes a matching intent.
Recording the same version twice is refused — identical SQL reports a
duplicate, different SQL reports **drift**; out-of-order/gap versions
and rollback of a non-top version are refused, and rollback appends an
audit event instead of erasing history. `pending(all)` validates the
full shipped set (sorted, contiguous from version 1, unique
version/name) and refuses on drift; `verify_against(all)` reports
set-shape problems, pending intents, applied-but-unknown versions,
renames and checksum drift.

### Locking and retention safety

One advisory lock per snapshot root (sentinel `<root>/.dbtools-root.lock`):
create/branch/delete/prune hold it exclusively for their whole
read-modify-write, restore/verify/list hold it shared, so processes
cannot publish the same name twice, prune a parent mid-branch, or
delete a snapshot mid-restore. Every lock sentinel (root, ledger,
restore target) is refused by name when a non-regular file — FIFO,
symlink, directory, device — is pre-planted at its path, instead of
blocking on or locking through it. A ledger/target leaf longer than
249 bytes is legal but its `.<leaf>.lock` sentinel would exceed
NAME_MAX, so those lock a hashed stand-in
(`.dbtools-lock-<sha256(leaf)>.lock`) beside the file; shorter
leaves keep the exact legacy sentinel. Staging files are claimed
with `CreateNew` (`O_CREAT|O_EXCL`) and sources/manifests/journals/
ledgers are read `O_NOFOLLOW` with size caps, so a symlink planted
at a staging, journal or manifest name is refused, never followed;
the target/root/snapshot directory identity (dev+inode) is pinned
and re-verified immediately before every rename/remove, and staged
files are re-hashed before install. Honest residual: the Blood Fs
capability exposes no dir-fd/`renameat`, so an attacker who can
write the target parent and swaps it for a symlink inside the
final verify-to-rename window is not fully excluded — keep target
and root parents writable only by the owning account. The lock is an OS advisory lock (`flock`): it is released when the
holding process dies, so a sentinel file remaining after a crash is
not a stale lock and the next operation proceeds; a live holder
blocks waiters (there is no timeout), and deleting a sentinel while
its holder is alive would break exclusion, so sentinels are never
removed by this tool. A crashed capture's `.tmp-*` staging directory
is removed by the next exclusive-lock operation (create/branch/
delete/prune/resign), when no cooperating capture can be in flight.
Listing never silently skips a broken
manifest: `list_snapshots` fails naming every broken entry, and
`list_snapshots_detailed` returns the good manifests plus the
problems. `prune` refuses `keep=0` (deleting everything is the
explicit `prune_all`), an unknown kind, a root that does not exist
(a typo'd retention root fails loudly instead of reporting
"pruned: (none)"), any broken entry under the root, any legacy
manifest without the self-checksum (retention metadata untrusted
until `manifest_resign`), an entry dated in the future relative to
`now_ms`, and deleting a snapshot that is still the parent of a
surviving branch — all checked before anything is deleted.

### Schema diff

`diff_schema(before, after)` diffs two schema dumps (`.schema` output
or `SELECT sql FROM sqlite_master`) with a real tokenizer, and both
it and `parse_schema` return `Result<_, str>`: a dump that does not
lex to the end — unterminated quote, bracket identifier, block
comment or `CREATE TRIGGER` body — is an error naming the side and
byte offset, never a silently truncated schema that diffs as "no
change". Garbage, truncated (`CREATE TABLE t;`) or unsupported
statements, `ALTER`/`DROP` (schema changes this diff cannot
represent), and a duplicate `CREATE` without `OR REPLACE` are
errors for the same reason; only dump scaffolding/data (`PRAGMA`,
`BEGIN`/`COMMIT`, `INSERT`, …) is skipped. A virtual table reports
no columns — its parenthesised list is module arguments, not
declared columns — and single-quoted identifiers (`CREATE TABLE
't' ('x' …)`, as `sqlite_master` stores them) fold where an
identifier is required, while staying exact strings in expression
position. Statements
split on top-level semicolons only, so string literals, quoted and
bracket identifiers (`"my table"`, `[check]`), line/block comments,
and `CREATE TRIGGER ... BEGIN ...; ...; END` bodies (including
`CASE ... END` inside) never split into phantom objects. Objects are
keyed by (schema, kind, name) with case-insensitive identifier
comparison (`main.Users` is `users`; `aux.users` is a different
object), and equality uses a canonical form — comments stripped,
keywords/identifiers folded, string literals byte-exact — so
reformatting produces no diff. Numeric literals fold by exact value
and storage class (`01`/`0x1`/`1` are one integer, `1.50`/`1.5` one
real, `DEFAULT +1` is `DEFAULT 1`, but `1` and `1.0` stay distinct).
Double-quoted tokens fold by SQLite's DQS rule: an identifier where
an identifier belongs, the string where no column can stand (bare
`DEFAULT "abc"` is `DEFAULT 'abc'`, case exact; a non-column name in
a table's `CHECK` likewise), and in a view/trigger/index body —
where the referenced columns are not in the statement — an
ambiguous `"abc"` keeps its exact spelling rather than false-equal
the column `abc`, the string `'abc'` or `"ABC"` (it may false-diff
against an equivalent spelling, the safe direction). `IF NOT EXISTS`/`OR REPLACE` and a
`main.`/`temp.` qualifier are ignored only on the object name
itself: in a view/trigger body `FROM temp.t` stays distinct from
`FROM t`, because temp shadows main. Bare columns named `case` or
`end` inside a trigger body do not unbalance the tokenizer.
Added/removed objects are listed, and changed tables also report
added/removed column names. `sqlite_*` internals are ignored. It is a
textual diff, not a migration generator — it reports what changed, it
does not emit `ALTER` statements.

## CLI

```bash
blood run -- snapshot <root> <name> <source.db>
blood run -- backup   <root> <name> <source.db>
blood run -- branch   <root> <name> <parent-name>
blood run -- restore  <root> <name> <target.db> [--overwrite]
blood run -- recover  <target.db>
blood run -- resign   <root> <name>
blood run -- verify   <root> <name>
blood run -- list     <root>
blood run -- delete   <root> <name>
blood run -- prune    <root> <kind|-> <keep> [--all]
blood run -- sha256   <file>
blood run -- diff     <before.sql> <after.sql>
blood run -- ledger   <ledger-file> list
blood run -- ledger   <ledger-file> begin|commit|record <version> <name> <sql-file>
blood run -- ledger   <ledger-file> abort|rollback <version>
```

Exit codes are part of the interface: `0` success (diff: identical),
`1` operational error, `2` usage error, `3` check failed (verify
FAILED, broken list entries, deleting/rolling back something absent,
diff found differences). Errors go to stderr. A global `--json` flag
before the command prints one
`{"ok":bool,"code":N,"output":"...","error":"..."}` object on stdout
instead; the exit code is unchanged. `prune ... 0` is a usage error
unless `--all` confirms deleting everything.

The CLI stamps captures with the wall clock; the library takes
`now_ms` explicitly.

## Tests

```bash
blood test
```

62 tests against real temporary files (`std.test.TempDir`): capture
with sidecars and manifest checksums, refusal of non-SQLite/missing/
duplicate/bad-name inputs, branch independence and corrupted-parent
refusal, backup/restore round trip with overwrite guard and stale
sidecar removal, corrupted-backup restore refusal, verify problem
reporting, list/delete/prune retention, manifest escaping, restore
alias/symlink refusal, stale `-journal`/`-shm` handling, failed-restore
preservation of the old target, hot-journal/truncated/malformed-WAL
capture refusal, manifest directory binding and strict decoding,
large-file hashing across chunks, ledger
persistence/duplicate/drift/tamper detection, transactional
begin/commit/abort intents with crash recovery, strict ledger
open/parse/set validation, stale-copy reload under lock, schema diff
(added/removed/changed, columns, trigger bodies, comments, quoted
identifiers, case/schema qualification, unterminated
quote/comment/bracket/trigger refusal, DQS folding, numeric-literal
canonicalization), lock-sentinel non-regular refusal and long-leaf
hashed stand-in, prune keep=0/`prune_all`/
future/parent/broken-manifest rails, and root-lock
exclusion/sharing. Round 3 adds manifest self-checksum tamper
(backdated `created_ms`, rewritten branch parent) with the legacy
prune/delete rail and re-sign path, restore crash-journal recovery
(old set rolled back, committed set cleaned up, tampered journal
refused, next restore auto-recovers), prune missing-root refusal
and crashed-capture staging cleanup, ledger rewind/fork refusal by
a holder that saw the longer history, and schema-diff
garbage/duplicate/truncated refusal, virtual-table columns,
single-quoted identifiers and complex trigger/view bodies. Round 4
adds restore-journal self-checksum tamper (swapped rollback names,
stripped checksum, planted directory at a rollback name),
present-but-empty manifest checksum refusal, and ledger head-gap
refusal. Round 5 adds journal name-collision (target/journal/lock
sentinel), present-flag and lost/appeared-sidecar refusal, plus
broken-symlink and cleanup-tree symlink negative tests. Round 6
adds old-set content accounting in recovery (committed-state
appeared `-journal`/`-shm`, pre-move lost/swapped sidecars,
rollback-name substitutes, lost `-shm`, no-old-database sidecar
rollback), unlink-only file cleanup, snapshot delete claiming
its directory by rename before tree removal, zero-byte ledger
refusal, and 64 KiB manifest/journal decode bounds. Round 7
makes those bounds hold at read time (bounded NoFollow fd read
for manifest/journal/ledger, invalid UTF-8 refusal) and adds
ledger deserialization caps (16 MiB text, 4096-byte line,
1024-byte name, 100,000 events; oversize checksummed name and
oversize journal/manifest files refused, name at cap accepted).
The dbtools-01..05 audit round adds clock-regression intent
resolution, failed-save snapshot restore, planted-symlink stage
copy refusal, ledger caps and signed-zero schema diff; a further
fail-closed round adds checked-existence (an existence error is
not absence), header/hash identity refusal, and schema/SQL caps.
CLI exit
codes and cross-process contention
(exactly one winner for a same-name snapshot and a same-version
ledger record) were additionally verified with the built CLI.

Requires Blood toolchain 0.0.29, pinned in `workspace.blood` and CI.
Blood is pre-alpha; APIs may change with the language.

## Limits

What this package deliberately does not do, and where its guarantees
stop. Everything below is current behaviour, not a roadmap promise.

- **File copy, not the SQLite Online Backup API.** Capture hashes the
  source set before/after copying and refuses a torn snapshot, but a
  writer active throughout can make capture refuse repeatedly;
  checkpoint and quiesce writers for a capture guaranteed to
  succeed. There is no incremental/page-level backup, no
  compression, no encryption, and no remote/object storage — a
  snapshot is a full file copy under a local root you choose.
- **Structure checks, not integrity checks.** Header/page-size/WAL
  frame validation plus SHA-256 self-consistency is not
  `PRAGMA integrity_check`/`foreign_key_check`: a structurally valid
  file with corrupt pages, or a database whose WAL belongs to a
  different database with the same page size, can verify `ok`.
  `-shm` is captured for the record and never restored as data.
- **Checksums are unkeyed** (manifest, restore journal, ledger), by
  owner decision 2026-12-31. They detect torn writes and hand edits;
  a writer who recomputes them wins, including rewinding a ledger
  for a fresh opener. Authenticity needs a key-management design
  this package does not have.
- **The ledger does not execute SQL** and cannot commit inside the
  database's transaction. `begin_apply`/`commit_apply` makes the
  crash window explicit and resolvable, but only the caller knows
  whether the SQL committed; resolving wrongly records a lie the
  ledger cannot detect. Ledger history is capped fail-closed
  (16 MiB text, 100,000 events, 4096-byte lines, 1024-byte names,
  16 MiB migration SQL) — past that, open/record/save refuse rather
  than grow unbounded.
- **Schema diff is textual.** It reports added/removed/changed
  objects and column deltas; it does not emit `ALTER` statements,
  does not understand `ALTER`/`DROP` input (refused), virtual-table
  module arguments, or semantic equivalence beyond its
  canonicalization (an ambiguous double-quoted token in a
  view/trigger body may false-diff, the safe direction). Dumps past
  16 MiB refuse at parse.
- **Names and roots are bounded.** Snapshot names are
  `[A-Za-z0-9._-]{1,64}` with no leading dot/dash; a root past
  100,000 entries refuses to list. Manifest/journal texts cap at
  64 KiB at read and decode. Symlinked sources, snapshot
  directories, targets and sidecars are refused, not followed.
- **Locking is advisory and local.** `flock` sentinels exclude
  cooperating processes on one host/filesystem; they do not stop a
  non-cooperating writer, have no timeout (a live holder blocks
  waiters), and say nothing about NFS or multi-host roots. Directory
  identity is pinned and re-verified before renames, but with no
  dir-fd/`renameat` in the Fs capability, a parent swapped inside
  the final verify-to-rename window by someone who can already
  write that parent is a residual — keep root/target parents
  writable only by the owning account. Directory fsync after
  renames is best-effort: file contents and the restore journal are
  synced durably, but on a filesystem that refuses directory sync a
  power loss can still lose the rename itself.
- **Restore needs recovery after a crash.** A crash mid-swap leaves
  `.<target>.restore-journal`; opening the target before
  `restore_recover` (or the next restore, which auto-recovers) can
  see an absent database beside a new `-wal`. Recovery refuses
  states it cannot account for and keeps the journal for manual
  recovery instead of guessing.
- **No release tag yet.** Version 0.1.1 is vendored as a path
  dependency (see Install); Blood is pre-alpha and APIs may change
  with the language.

## License

MIT — see [LICENSE](LICENSE).
