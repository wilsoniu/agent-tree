"""Read-only Codex session reader. Use on the UI's serial polling worker."""
from __future__ import annotations

from collections import defaultdict
from contextlib import closing
from datetime import datetime
import json
import os
from pathlib import Path, PureWindowsPath
import re
import sqlite3
import time


def _object(value):
    return value if isinstance(value, dict) else {}


def _json(value):
    try:
        return _object(json.loads(value))
    except (ValueError, TypeError, RecursionError):
        return {}


def _clean(text, limit=200):
    if not isinstance(text, str):
        return ""
    text = text[:2800].split("## My request:")[-1].strip()
    if text.startswith(("gAAAAA", "<environment_context>", "# AGENTS.md instructions")):
        return ""
    text = re.sub(r"(?i)\b(?:\w*(?:api[_-]?key|token|secret|password)|authorization)\s*[:=]\s*(?:Bearer\s+)?\S+",
                  "[…]", text)
    text = re.sub(r"\b(?:sk-|gh[pousr]_|github_pat_)[\w-]{12,}", "[…]", text)
    return " ".join(text.replace("\x00", "").split())[:limit]


def _int(value):
    return value if type(value) is int and value >= 0 else None


def _time(row, key):
    return _int(row.get(key + "_ms")) or (_int(row.get(key)) or 0) * 1000


def _events(db, node, zh):
    """Return public activity only. Never show tool output, diffs or command lines."""
    args = node["id"], node["_turn"]
    event_sql = """
        SELECT item_type,created_at_ms,
               CASE WHEN length(CAST(item_json AS BLOB)) <= 524288 THEN item_json END
          FROM thread_items WHERE thread_id=? AND turn_id=? AND item_type IN """
    messages = "('userMessage','agentMessage')"
    tools = "('commandExecution','fileChange','mcpToolCall','webSearch','imageView','imageGeneration','dynamicToolCall')"
    public = messages[:-1] + ",'subAgentActivity','contextCompaction','sleep'," + tools[1:]
    first = event_sql + messages + " ORDER BY rollout_ordinal LIMIT 3"
    recent = event_sql + public + " ORDER BY rollout_ordinal DESC LIMIT 12"

    def describe(kind, item):
        def tr(en, cn):
            return cn if zh else en

        def part(key):
            items = item.get(key)
            return _object(items[0]) if isinstance(items, list) and items else {}

        if kind == "userMessage":
            content = item.get("content")
            if isinstance(content, list):
                return next((_clean(x.get("text")) for x in content if _object(x).get("type") == "text"), "")
            return ""
        if kind == "agentMessage":
            return _clean(item.get("text"))
        if kind in ("commandExecution", "fileChange"):
            change = kind == "fileChange"
            action = part("changes" if change else "commandActions")
            label = tr("Edit", "修改") if change else tr("Run command", "运行命令")
            if action.get("type") == "read":
                label = tr("Read", "读取")
            elif not change and _clean(item.get("command")).startswith("git diff"):
                label = tr("Compare Git changes", "比较 Git 改动")
            leaf = PureWindowsPath(_clean(action.get("path"), 1024)).name
            return (label + " " + leaf).strip()
        return {
            "mcpToolCall": tr("Call tool", "调用工具"),
            "webSearch": tr("Search web", "搜索网页"),
            "imageView": tr("View image", "查看图片"),
            "imageGeneration": tr("Generate image", "生成图片"),
            "dynamicToolCall": tr("Call tool", "调用工具"),
            "subAgentActivity": tr("Coordinate agents", "协调子 Agent"),
            "contextCompaction": tr("Compact context", "压缩上下文"),
            "sleep": tr("Wait", "等待"),
        }.get(kind, "")

    for kind, _, payload in db.execute(first, args):
        task = describe(kind, _json(payload))
        if task:
            node["task"] = task
            break
    for kind, stamp, payload in db.execute(recent, args):
        text = describe(kind, _json(payload))
        if text:
            node["events"].append(dict(kind=kind, time=stamp, text=text))
        if len(node["events"]) == 8:
            break
    if node["events"]:
        node["activity"] = node["events"][0]["text"]
    node["turns"], node["calls"] = db.execute("""
        SELECT count(*), coalesce(sum((SELECT count(*) FROM thread_items i
           WHERE i.thread_id=t.thread_id AND i.turn_id=t.turn_id AND i.item_type IN """
        + tools + """)), 0) FROM thread_turns t WHERE t.thread_id=? AND t.started_at>=?""",
        (node["id"], node["createdAt"] // 1000)).fetchone()


def _usage(file, size, created, now):
    """Bound disk reads and retain only numeric fields, not the transcript."""
    with file.open("rb") as stream:
        start = max(0, size - 262144)
        stream.seek(start)
        data = stream.read(262144)
    if start:
        data = data.partition(b"\n")[2]
    fields, samples, previous = {}, [], None
    for line in data.splitlines():
        if len(line) > 32768 or b'"token_count"' not in line:
            continue
        entry = _json(line)
        payload = _object(entry.get("payload"))
        if entry.get("type") != "event_msg" or payload.get("type") != "token_count":
            continue
        try:
            stamp = round(datetime.fromisoformat(entry["timestamp"].replace("Z", "+00:00")).timestamp() * 1000)
        except (KeyError, ValueError, AttributeError, OSError, OverflowError):
            continue
        info = _object(payload.get("info"))
        totals = _object(info.get("total_token_usage"))
        last = _object(info.get("last_token_usage"))
        output = _int(totals.get("output_tokens"))
        if output is None or not created <= stamp <= now:
            continue
        delta = _int(last.get("output_tokens")) if previous is None else max(0, output - previous)
        previous = output
        if delta is not None and stamp > now - 60000:
            samples.append((stamp, delta))
        fields = dict(total=_int(totals.get("total_tokens")), input=_int(totals.get("input_tokens")),
                      output=output, cached=_int(totals.get("cached_input_tokens")),
                      reasoning=_int(totals.get("reasoning_output_tokens")),
                      context=_int(last.get("total_tokens")), window=_int(info.get("model_context_window")))
    return fields, samples


class Reader:
    def __init__(self, home: Path | None = None, language="en"):
        self.home = Path(home or os.getenv("CODEX_HOME") or Path.home() / ".codex").expanduser().resolve()
        self.language = language
        self._cache = {}

    def _database(self, prefix):
        candidates = []
        for path in self.home.glob(prefix + "_*.sqlite"):
            version = path.stem[len(prefix) + 1:]
            if version.isdecimal() and path.is_file() and path.resolve().parent == self.home:
                candidates.append((int(version), path))
        return max(candidates)[1] if candidates else None

    def _metrics(self, node, now):
        raw = node["_rollout"]
        if not raw or not raw.lower().endswith(".jsonl"):
            return
        try:
            path = Path(raw)
            if os.name == "nt" and raw.startswith(("\\\\", "//")):
                # Rust may store absolute local paths using the extended prefix.
                if not re.match(r"^\\\\\?\\[a-zA-Z]:\\", raw):
                    return
                path = Path(raw[4:])
            path = (self.home / path).resolve()
            if not path.is_relative_to(self.home) or not path.is_file():
                return
            stat = path.stat()
            key = path, stat.st_size, stat.st_mtime_ns, node["createdAt"]
            cached = self._cache.get(node["id"])
            if not cached or cached[0] != key:
                cached = key, _usage(path, stat.st_size, node["createdAt"], now)
                self._cache[node["id"]] = cached
            fields, samples = cached[1]
            if (fields.get("total") or 0) >= (node["total"] or 0):
                node.update(fields)
                recent = [delta for stamp, delta in samples if stamp > now - 60000]
                if recent:
                    node["rate"] = sum(recent) / 60
        except (OSError, ValueError, RuntimeError):
            pass  # Missing or rotated log. Keep the state database token count.

    def sessions(self):
        return self._read(None)

    def detail(self, session_id):
        return self._read(session_id) if session_id else []

    def _read(self, session_id):
        state = self._database("state")
        if not state:
            return []
        history = self._database("thread_history")
        now = time.time_ns() // 1_000_000
        zh = self.language == "zh"
        with closing(sqlite3.connect(state.as_uri() + "?mode=ro", uri=True, timeout=.35)) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA query_only=ON")
            db.execute("PRAGMA trusted_schema=OFF")
            if history:
                db.execute("ATTACH DATABASE ? AS history", (history.as_uri() + "?mode=ro",))
            nodes = self._threads(db, bool(history), now)
            children = defaultdict(list)
            for node in nodes.values():
                children[node["parentId"]].append(node)
            roots = children[None] if session_id is None else [nodes[session_id]] if session_id in nodes else []
            summaries = []
            for root in roots:
                if not root["name"] and not children[root["id"]]:
                    continue
                stack, members, visited = [(root, 0)], [], set()
                depth = 0
                while stack:
                    node, level = stack.pop()
                    if node["id"] in visited:
                        continue
                    visited.add(node["id"])
                    members.append(node)
                    depth = max(depth, level)
                    stack.extend((child, level + 1) for child in reversed(children[node["id"]]))
                if session_id is not None:
                    for node in members:
                        if node["_turn"]:
                            _events(db, node, zh)
                        if not node["task"] and node["parentId"]:
                            role = PureWindowsPath(node["path"]).name.replace("_", " ")
                            node["task"] = _clean(role, 100)
                        node["task"] = node["task"] or node["name"]
                    break
                summaries.append(dict(id=root["id"], title=root["name"] or ("未命名" if zh else "Untitled"),
                                      project=root["project"], cwd=root["cwd"], archived=root["archived"],
                                      status=root["status"], startedAt=root["startedAt"], depth=depth,
                                      updatedAt=max(n["updatedAt"] for n in members), count=len(members)-1,
                                      active=sum(n["status"] == "inProgress" for n in members[1:])))
            else:
                return sorted(summaries, key=lambda s: (-s["updatedAt"], s["id"]))
        # No SQLite transaction or file handle survives the query.
        self._cache = {k: v for k, v in self._cache.items() if k in visited}
        for node in members:
            if not node["_inherited"]:
                self._metrics(node, now)
            for key in ("_turn", "_rollout", "_inherited"):
                del node[key]
        return members

    @staticmethod
    def _threads(db, history, now):
        def columns(table):
            return {r[1] for r in db.execute("PRAGMA table_info(" + table + ")")}

        cols = columns("threads")
        if "id" not in cols:
            raise sqlite3.DatabaseError("Unsupported Codex state schema")
        fields = ["id", "source", "name", "agent_nickname", "agent_path", "cwd", "archived",
                  "model", "reasoning_effort", "created_at_ms", "created_at", "updated_at_ms",
                  "updated_at", "rollout_path", "tokens_used", "title", "preview", "first_user_message"]
        sql = ["t." + key if key != "first_user_message" else "substr(t.first_user_message,1,2800) AS first_user_message"
               for key in fields if key in cols]
        joins = " FROM threads t"
        if columns("thread_spawn_edges"):
            sql.append("e.parent_thread_id AS parent")
            joins += " LEFT JOIN thread_spawn_edges e ON e.child_thread_id=t.id"
        if history:
            sql.extend(["u.turn_id", "u.status", "u.started_at", "u.completed_at", "u.duration_ms",
                        """CASE WHEN u.status='inProgress' THEN
                            (SELECT max(coalesce(i.created_at_ms,0),coalesce(i.started_at_ms,0),coalesce(i.completed_at_ms,0))
                             FROM history.thread_items i WHERE i.thread_id=t.id AND i.turn_id=u.turn_id
                             ORDER BY i.rollout_ordinal DESC LIMIT 1) END AS latest"""])
            joins += """ LEFT JOIN history.thread_turns u ON u.rowid=(
                          SELECT rowid FROM history.thread_turns WHERE thread_id=t.id
                          ORDER BY rollout_ordinal DESC LIMIT 1)"""
        result = {}
        projects = {}
        if columns("project_roots") and columns("projects"):
            projects.update(db.execute("""SELECT r.path,p.name FROM project_roots r
                JOIN projects p ON p.id=r.project_id WHERE r.position=0"""))
        for raw in db.execute("SELECT " + ",".join(sql) + joins):
            row = dict(raw)
            source = row.get("source") or ""
            meta = _json(source) if source.startswith("{") else {}
            spawn = _object(_object(meta.get("subagent")).get("thread_spawn"))
            parent = row.get("parent") or spawn.get("parent_thread_id") or None
            if not parent and source not in ("", "cli", "exec", "vscode", "appServer") and meta.get("custom") not in ("chatgpt", "atlas"):
                continue
            if parent is not None and not isinstance(parent, str):
                continue
            path = (row.get("agent_path") or "") if parent else "/root"
            task = "" if parent else _clean(row.get("first_user_message"))
            title = (row.get("agent_nickname") or PureWindowsPath(path).name or "Agent") if parent else (
                row.get("name") or row.get("title") or row.get("preview") or task)
            cwd = row.get("cwd") or ""
            created = _time(row, "created_at")
            started = _time(row, "started_at") or created
            inherited = started + 1999 < created
            if inherited:
                started = created
            ended = None if inherited else _time(row, "completed_at") or None
            updated = max(created, started, ended or 0, 0 if inherited else row.get("latest") or 0)
            if not history:
                updated = max(updated, _time(row, "updated_at"))
            status = row.get("status")
            if inherited or status not in ("inProgress", "completed", "failed", "interrupted"):
                status = "unknown"
            if status == "inProgress" and now - updated > 900000:
                status = "stale"
            duration = None if inherited else _int(row.get("duration_ms"))
            if duration is None and (ended or status == "inProgress"):
                duration = max(0, (ended or now) - started)
            result[row["id"]] = dict(
                id=row["id"], name=_clean(title, 100), path=path, parentId=parent,
                project=projects.get(cwd) or PureWindowsPath(cwd).name, cwd=cwd, archived=bool(row.get("archived")),
                model=row.get("model") or "", effort=row.get("reasoning_effort") or "",
                _turn=None if inherited else row.get("turn_id"), _inherited=inherited,
                _rollout=row.get("rollout_path") or "", createdAt=created, startedAt=started,
                updatedAt=updated, endedAt=ended, durationMs=duration, status=status,
                task=task, activity="", events=[], calls=None, turns=None,
                total=None if inherited else _int(row.get("tokens_used")), input=None, output=None,
                cached=None, reasoning=None, context=None, window=None, rate=None)
        return dict(sorted(result.items(), key=lambda pair: (pair[1]["createdAt"], pair[0])))
