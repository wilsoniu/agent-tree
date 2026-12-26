#!/bin/bash
# Usage: tests/reader_bench.sh [source directory]   (e.g. ../original2)
set -euo pipefail
cd "$(dirname "$0")/.."
src="${1:-.}"
out="$PWD/build/reader-bench"
mkdir -p "$out"
run="$(mktemp -d "$out/run.XXXXXX")"
# Always use the same schema and deterministic data for both releases.
python3 -B - "$run" <<'PY'
import sys, sqlite3, time
from pathlib import Path
sys.path.insert(0, "tests")
from store_test import STATE, HISTORY
p = Path(sys.argv[1])
s, h = (sqlite3.connect(p / f) for f in ("state_5.sqlite", "thread_history_1.sqlite"))
s.executescript(STATE + """
ALTER TABLE threads ADD COLUMN tokens_used INTEGER DEFAULT 1200;
ALTER TABLE threads ADD COLUMN rollout_path TEXT DEFAULT '';
CREATE INDEX idx_threads_updated_at_ms ON threads(updated_at_ms DESC);
CREATE TABLE projects (id TEXT PRIMARY KEY,name TEXT);
CREATE TABLE project_roots (project_id TEXT,path TEXT,position INTEGER);
""")
h.executescript(HISTORY + """
ALTER TABLE thread_items ADD COLUMN updated_at_ordinal INTEGER DEFAULT 0;
CREATE INDEX by_turn ON thread_turns(thread_id, rollout_ordinal);
""")
now = int(time.time())
for i in range(288):
    child, live = i >= 240, i == 0 or 240 <= i < 256
    tid, start = str(i), now-120
    if child:
        parent = "0" if i < 248 else str(240 + i%8)
        s.execute('INSERT INTO thread_spawn_edges VALUES (?,?,"open")', (parent, tid))
    s.execute("""INSERT INTO threads (id,source,name,agent_path,agent_nickname,created_at,created_at_ms)
        VALUES (?,?,?,?,?,?,?)""", (tid,'{"subagent":{"thread_spawn":{}}}' if child else 'vscode',
        'Session '+tid, '/root/worker'+tid, 'Worker '+tid,start,start*1000))
    h.execute("INSERT INTO thread_turns VALUES (?,?,1,?,?,?,?,?)",
              (tid,tid,'inProgress' if live else 'completed',start,None if live else start+1,None if live else 1000,'0'))
    h.executemany("""INSERT INTO thread_items(thread_id,turn_id,rollout_ordinal,item_type,item_json,created_at_ms,updated_at_ordinal)
      VALUES (?,?,?,'agentMessage','{"text":"Checking the build"}',?,?)""",
      [(tid,tid,j,(now-60)*1000+j,j) for j in range(1,17)])
s.commit(); h.commit(); s.close(); h.close()
PY
sources=("$src"/{Store,Activity,Metrics}.swift)
if [[ -f "$src/Language.swift" ]]; then sources+=("$src/Language.swift"); fi
flags=""
if grep -q 'var snapshotRevision' "$src/Store.swift"; then flags=-DREVISIONS; fi
xcrun swiftc -swift-version 5 -whole-module-optimization -Onone -module-cache-path "$out/modules" \
    $flags "${sources[@]}" tests/ReaderBench.swift -lsqlite3 -o "$run/reader"
"$run/reader" "$run" | tee "$run/results.txt"
