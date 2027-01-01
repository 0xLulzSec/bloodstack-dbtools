#!/usr/bin/env bash
# CI smoke for bloodstack-dbtools: CLI exit codes (success / usage /
# operational / check-failed are interface), a real
# backup -> verify -> list -> restore round trip on a SQLite file
# created in $TMP, negative cases (invalid source, missing snapshot,
# differing schema), and a clean consumer package using the library
# through a path dependency exactly as the README install snippet
# shapes it. Deterministic, offline, writes only inside $TMP.
set -u
set +e +x
while IFS= read -r _fn; do builtin unset -f "$_fn"; done < <(builtin compgen -A function)
builtin unset _fn
# Fixed PATH (never $HOME/.blood/bin first: planted tools there must
# not shadow coreutils); BLOOD_BIN from the gate wrapper wins.
export PATH="/usr/local/bin:/usr/bin:/bin"
if [ -z "${BLOOD_BIN:-}" ]; then
  if [ -x "${HOME:-/nonexistent}/.blood/bin/blood" ]; then
    BLOOD_BIN="$HOME/.blood/bin/blood"
  else
    BLOOD_BIN="blood"
  fi
fi
cd "$(dirname "$0")" || exit 1
TMP="$(mktemp -d /tmp/bloodstack-dbtools-smoke.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fails=0
expect_rc() { # wanted label command...
  local want="$1" label="$2"; shift 2
  "$@" > "$TMP/out.txt" 2> "$TMP/err.txt"
  local rc=$?
  if [ "$rc" -ne "$want" ]; then
    echo "SMOKE FAIL: $label: exit $rc, want $want"
    cat "$TMP/out.txt" "$TMP/err.txt"
    fails=$((fails+1))
  else
    echo "ok: $label (exit $rc)"
  fi
}
expect_out() { # fixed-string label
  if ! grep -qF "$1" "$TMP/out.txt"; then
    echo "SMOKE FAIL: $2: stdout missing: $1"
    cat "$TMP/out.txt" "$TMP/err.txt"
    fails=$((fails+1))
  fi
}

# Caps surface must not inflate: library root stays caps: [].
if ! grep -qE '^[[:space:]]*caps: \[\][[:space:]]*$' package.blood; then
  echo "SMOKE FAIL: root package.blood no longer declares caps: []"
  fails=$((fails+1))
fi

cli() { (cd examples && timeout 300 "$BLOOD_BIN" run -- "$@"); }

# Usage errors exit 2 (no args, unknown command).
expect_rc 2 "cli no args" cli
expect_rc 2 "cli unknown command" cli bogus

# sha256 subcommand agrees with coreutils on a known file.
printf 'bloodstack-dbtools smoke\n' > "$TMP/known.txt"
expect_rc 0 "cli sha256" cli sha256 "$TMP/known.txt"
want_hash="$(sha256sum "$TMP/known.txt" | cut -d' ' -f1)"
expect_out "$want_hash  $TMP/known.txt" "cli sha256 output"

# Real round trip on a real SQLite file.
python3 - "$TMP/source.db" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("create table t (id integer)")
c.execute("insert into t values (1)")
c.commit()
c.close()
PY
expect_rc 0 "cli backup" cli backup "$TMP/root" snap1 "$TMP/source.db"
expect_out "backup snap1 " "cli backup output"
expect_rc 0 "cli verify" cli verify "$TMP/root" snap1
expect_out "ok snap1" "cli verify output"
expect_rc 0 "cli list" cli list "$TMP/root"
expect_out "backup snap1 " "cli list output"
expect_rc 0 "cli restore" cli restore "$TMP/root" snap1 "$TMP/restored.db"
src_hash="$(sha256sum "$TMP/source.db" | cut -d' ' -f1)"
dst_hash="$(sha256sum "$TMP/restored.db" | cut -d' ' -f1)"
if [ "$src_hash" != "$dst_hash" ]; then
  echo "SMOKE FAIL: restored db hash $dst_hash != source $src_hash"
  fails=$((fails+1))
fi

# Negative: invalid source, missing snapshot, differing schema.
printf 'not a database\n' > "$TMP/bad.db"
expect_rc 1 "cli backup invalid source" cli backup "$TMP/root" bad "$TMP/bad.db"
expect_rc 1 "cli verify missing snapshot" cli verify "$TMP/root" missing
printf 'CREATE TABLE a (id INTEGER);\n' > "$TMP/a.sql"
cp "$TMP/a.sql" "$TMP/b.sql"
expect_rc 0 "cli diff identical" cli diff "$TMP/a.sql" "$TMP/b.sql"
expect_out "(no schema changes)" "cli diff identical output"
printf 'CREATE TABLE b (id INTEGER);\n' > "$TMP/b.sql"
expect_rc 3 "cli diff differing" cli diff "$TMP/a.sql" "$TMP/b.sql"

# Clean consumer through a path dependency (README install shape).
mkdir -p "$TMP/ws/app"
cp -r "$PWD" "$TMP/ws/bloodstack-dbtools"
rm -rf "$TMP/ws/bloodstack-dbtools/.git"
cat > "$TMP/ws/workspace.blood" <<'EOF'
Workspace {
    members: ["app", "bloodstack-dbtools"]
    toolchain: "0.0.29"
}
EOF
cat > "$TMP/ws/app/package.blood" <<'EOF'
Package {
    name: "app"
    version: "0.1.0"
    entry: "app.main"
    caps: [.Stdio]
    deps: [
        Dep { name: "bloodstack_dbtools", source: .Path { path: "../bloodstack-dbtools" }, caps: [] }
    ]
}
EOF
cat > "$TMP/ws/app/main.blood" <<'EOF'
namespace app

pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {
    let digest = bloodstack_dbtools.sha256_hex_str("abc")
    std.sys.Stdio.write_out("${digest}\n")?
}
EOF
run_consumer() { (cd "$TMP/ws/app" && timeout 300 "$BLOOD_BIN" run); }
expect_rc 0 "clean consumer blood run" run_consumer
# SHA-256("abc"), the FIPS 180-4 example digest.
expect_out "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" \
  "clean consumer sha256_hex_str"

echo "dbtools smoke: $fails failure(s)"
[ "$fails" -eq 0 ]
