# bloodstack-dbtools

SQLite database **snapshot / branch / backup** tooling in **pure Blood
Lang**: file-copy branching with manifests, SHA-256-verified
backup/restore, a migration ledger with drift detection, and a diff
for schema dumps. No FFI and no dependencies — everything goes through
the standard filesystem and crypto layers, and it works on any SQLite
database file regardless of which driver or ORM wrote it.

## Layout on disk

A snapshot, branch or backup is one directory under a root you choose:

```
<root>/<name>/db.sqlite        copy of the database file
<root>/<name>/db.sqlite-wal    WAL sidecar copy, when present at capture
<root>/<name>/db.sqlite-shm    SHM sidecar copy, when present at capture
<root>/<name>/manifest.txt     kind, parent, source, sizes, SHA-256 sums
```

Copy-on-write is file copy: branching copies a verified snapshot's
files into a new directory, after which branch and parent are fully
independent — mutating or deleting one never touches the other. The
copy uses `std.sys.Fs.copy_file` (which may take a reflink /
`copy_file_range` fast path where the host offers one); checksums are
computed by streaming the file through SHA-256 in 64 KiB chunks, never
by loading it whole.

> **Consistency:** a file copy is only as consistent as the moment it
> was taken. For a live database, checkpoint first
> (`PRAGMA wal_checkpoint(TRUNCATE)`) and quiesce writers, or capture
> while no writer is active. The `-wal`/`-shm` sidecars are copied
> alongside the main file so a hot WAL is not silently dropped, and
> restore removes stale sidecars at the target when the backup has
> none (a leftover WAL would otherwise be replayed over the restore).

Names become directory names, so they are restricted to
`[A-Za-z0-9._-]` (max 64 chars, no leading dot or dash). Sources are
checked for the `SQLite format 3` header (a zero-length file counts as
a valid empty database) so a typo'd path cannot become a silently
useless backup. A failed capture removes its partial directory.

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
    // unless overwrite=true; the restored file is re-hashed.
    let restored = bloodstack_dbtools.restore(root, "before-migration", "app.db", true)
    std.sys.Stdio.write_out("done\n")?
}
```

All fallible operations return `Result<T, str>` with a human-readable
error. API surface:

| Area | Functions |
| --- | --- |
| Capture | `snapshot_create`, `backup_create`, `branch_create` (parent verified first) |
| Inspect | `list_snapshots`, `read_manifest`, `verify` → `VerifyReport { ok, problems }` |
| Restore | `restore(root, name, target, overwrite)` |
| Housekeeping | `snapshot_delete`, `prune(root, kind, keep)` retention by `created_ms` |
| Hashing | `sha256_hex`, `sha256_hex_str`, `file_sha256` (streaming), `is_sqlite_file`, `valid_name` |
| Ledger | `Ledger.open/record/record_rollback/pending/verify_against/is_applied/current_version` |
| Schema diff | `parse_schema`, `diff_schema`, `render_diff` |

### Migration ledger

`Ledger` records which migrations were applied, with the SHA-256 of
each migration's SQL. It persists to a plain-text file (one
tab-separated, checksummed record per line, rewritten atomically);
a hand-edited or torn line makes `Ledger.open` fail rather than guess.
Recording the same version twice is refused — identical SQL reports a
duplicate, different SQL reports **drift**. `pending(all)` returns the
not-yet-applied migrations and `verify_against(all)` flags
applied-but-unknown versions, renames and checksum drift. An empty
path gives a volatile in-memory ledger.

### Schema diff

`diff_schema(before, after)` diffs two schema dumps (`.schema` output
or `SELECT sql FROM sqlite_master`): statements are split on top-level
semicolons (quotes respected), whitespace-normalized and keyed by
object kind + name, so reformatting produces no diff. Added/removed
objects are listed, and changed tables also report added/removed
column names. `sqlite_*` internals are ignored. It is a textual diff,
not a migration generator — it reports what changed, it does not emit
`ALTER` statements.

## CLI

```bash
blood run -- snapshot <root> <name> <source.db>
blood run -- backup   <root> <name> <source.db>
blood run -- branch   <root> <name> <parent-name>
blood run -- restore  <root> <name> <target.db> [--overwrite]
blood run -- verify   <root> <name>
blood run -- list     <root>
blood run -- delete   <root> <name>
blood run -- prune    <root> <kind|-> <keep>
blood run -- sha256   <file>
blood run -- diff     <before.sql> <after.sql>
blood run -- ledger   <ledger-file> list
blood run -- ledger   <ledger-file> record <version> <name> <sql-file>
blood run -- ledger   <ledger-file> rollback <version>
```

The CLI stamps captures with the wall clock; the library takes
`now_ms` explicitly.

## Tests

```bash
blood test
```

15 tests against real temporary files (`std.test.TempDir`): capture
with sidecars and manifest checksums, refusal of non-SQLite/missing/
duplicate/bad-name inputs, branch independence and corrupted-parent
refusal, backup/restore round trip with overwrite guard and stale
sidecar removal, corrupted-backup restore refusal, verify problem
reporting, list/delete/prune retention, manifest escaping, ledger
persistence/duplicate/drift/tamper detection, and schema diff
(added/removed/changed, columns, quoting, semicolons in strings).

## License

MIT — see [LICENSE](LICENSE).
