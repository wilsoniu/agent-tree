"""Windows reader integration tests with disposable Codex-compatible databases."""
from datetime import datetime, timezone
import json
from pathlib import Path
import sqlite3
import tempfile
import time
import unittest

if __package__:
    from .reader import Reader
else:
    from reader import Reader


class ReaderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name) / "测试 #1"
        self.home.mkdir()
        self.reader = Reader(self.home)
        (self.home / "state_9.sqlite").touch()
        self.state = self.open_db("state_10.sqlite", """
            CREATE TABLE threads(id TEXT PRIMARY KEY, name TEXT, agent_nickname TEXT,
                source TEXT, created_at_ms INTEGER, cwd TEXT DEFAULT 'C:\\Demo\\Widget',
                agent_path TEXT, archived INTEGER DEFAULT 0, tokens_used INTEGER, rollout_path TEXT);
            CREATE TABLE thread_spawn_edges(parent_thread_id TEXT,child_thread_id TEXT PRIMARY KEY);
        """)
        self.hist = self.open_db("thread_history_2.sqlite", """
            CREATE TABLE thread_turns(thread_id TEXT, turn_id TEXT, rollout_ordinal INTEGER,
                status TEXT, started_at INTEGER, completed_at INTEGER, duration_ms INTEGER);
            CREATE TABLE thread_items(thread_id TEXT, turn_id TEXT, rollout_ordinal INTEGER,
                item_type TEXT, item_json TEXT, created_at_ms INTEGER, started_at_ms INTEGER, completed_at_ms INTEGER);
        """)
        self.now = int(time.time())
        self.node("a")

    def open_db(self, file, sql):
        db = sqlite3.connect(self.home / file, isolation_level=None)
        self.addCleanup(db.close)
        db.executescript("PRAGMA journal_mode=WAL;" + sql)
        return db

    def node(self, name, parent=None, status="inProgress", age=150):
        src = "cli" if not parent else json.dumps({"subagent": {"thread_spawn": {"parent_thread_id": parent}}})
        self.state.execute("""INSERT INTO threads(id,name,agent_nickname,source,created_at_ms,agent_path)
            VALUES (?,?,?,?,?,?)""", (name, name, "Shared", src, (self.now-age)*1000, "/root/fake"))
        self.hist.execute("INSERT INTO thread_turns VALUES (?,?,1,?,?,NULL,NULL)",
                          (name, name, status, self.now-age))

    def item(self, ordinal, kind, **kwargs):
        self.hist.execute("INSERT INTO thread_items VALUES ('a','a',?,?,?,?,NULL,NULL)",
                          (ordinal, kind, json.dumps(kwargs), self.now*1000 + ordinal))

    def test_edges_and_refresh(self):
        self.assertEqual(self.reader.sessions()[0]["count"], 0)
        self.node("b", "a", "completed")
        self.node("c", "a")
        self.state.execute("INSERT INTO thread_spawn_edges VALUES ('b','c')")
        self.node("d", "c", "failed")
        self.node("missing", "orphan")
        self.node("loop", "loop")
        info, = self.reader.sessions()
        self.assertEqual((info["project"], info["active"], info["count"], info["depth"]), ("Widget", 1, 3, 3))
        nodes = self.reader.detail("a")
        self.assertEqual([n["parentId"] for n in nodes], [None, "a", "b", "c"])
        self.assertEqual(nodes[-1]["status"], "failed")
        self.assertEqual(nodes[-1]["task"], "fake")
        self.hist.execute("UPDATE thread_turns SET status='interrupted' WHERE thread_id='c'")
        self.assertEqual(self.reader.sessions()[0]["active"], 0)
        self.assertEqual(self.reader.detail("not present"), [])

    def test_activity(self):
        self.item(1, "userMessage", content=[{"type": "text", "text": "检查 README"}])
        self.item(2, "agentMessage", text="Work API_KEY=HIDDEN")
        self.item(3, "reasoning", text="HIDDEN")
        self.item(4, "commandExecution", command="echo HIDDEN", aggregatedOutput="HIDDEN")
        self.item(5, "fileChange", changes=[{"path": r"C:\private\样例.swift", "diff": "HIDDEN"}])
        node, = self.reader.detail("a")
        self.assertNotIn("HIDDEN", str(node))
        self.assertEqual((node["task"], node["activity"], node["calls"]), ("检查 README", "Edit 样例.swift", 2))
        self.reader.language = "zh"
        self.assertEqual(self.reader.detail("a")[0]["activity"], "修改 样例.swift")

    def test_stale_and_inherited(self):
        self.node("old", age=1800)
        self.hist.execute("UPDATE thread_turns SET started_at=? WHERE thread_id='a'", (self.now-1800,))
        self.assertEqual(self.reader.detail("a")[0]["status"], "unknown")
        self.assertEqual(self.reader.detail("old")[0]["status"], "stale")

    def test_rollout(self):
        file = self.home / "example.jsonl"
        self.state.execute("UPDATE threads SET tokens_used=2300,rollout_path=?", (str(file),))
        rows = []
        for age, output in [(80, 120), (30, 240), (10, 300)]:
            info = dict(total_token_usage=dict(total_tokens=2000+output, output_tokens=output),
                        last_token_usage=dict(total_tokens=360, output_tokens=60), model_context_window=4096)
            rows.append(json.dumps(dict(type="event_msg", payload=dict(type="token_count", info=info),
                                       timestamp=datetime.fromtimestamp(self.now-age, timezone.utc).isoformat())))
        file.write_text("\n".join(rows) + '\n{"type":"event_msg"', encoding="utf-8")
        node, = self.reader.detail("a")
        self.assertEqual((node["total"], node["context"], node["window"], node["rate"]), (2300,360,4096,3))
        other = file.rename(self.home.parent / "elsewhere.jsonl")
        self.state.execute("UPDATE threads SET rollout_path=?", (str(other),))
        node, = self.reader.detail("a")
        self.assertEqual(node["total"], 2300)
        self.assertIsNone(node["window"])

    def test_no_databases(self):
        missing = self.home / "missing"
        self.assertEqual(Reader(missing).sessions(), [])
        self.assertFalse(missing.exists())


if __name__ == "__main__":
    unittest.main()
