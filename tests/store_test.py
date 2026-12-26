"""Isolated integration tests. Run with python3 tests/store_test.py on macOS."""

import json
import os
import shutil
import sqlite3
import subprocess
import tempfile
import time
import unittest
import uuid
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
HARNESS = """
import Foundation

let store = MonitorStore(home: URL(fileURLWithPath: CommandLine.arguments[1]))
while let line = readLine() {
    do {
        let value = try line == "list" ? store.snapshot() : store.detail(id: line)
        let bytes = try JSONSerialization.data(withJSONObject: value)
        FileHandle.standardOutput.write(bytes + Data([10]))
    } catch {
        let bytes = try! JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
}
"""

STATE = """
PRAGMA journal_mode=WAL;
CREATE TABLE threads (
    id TEXT PRIMARY KEY, source TEXT, name TEXT, agent_nickname TEXT, agent_path TEXT,
    cwd TEXT DEFAULT '/projects/Widget', archived INTEGER DEFAULT 0,
    model TEXT DEFAULT 'local-test', reasoning_effort TEXT DEFAULT 'high',
    created_at_ms INTEGER, created_at INTEGER, updated_at INTEGER, updated_at_ms INTEGER,
    title TEXT DEFAULT '', preview TEXT DEFAULT '', first_user_message TEXT DEFAULT ''
);
CREATE TABLE thread_spawn_edges (
    parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT DEFAULT 'open'
);
"""
HISTORY = """
PRAGMA journal_mode=WAL;
CREATE TABLE thread_turns (
    thread_id TEXT, turn_id TEXT, rollout_ordinal INTEGER, status TEXT,
    started_at INTEGER, completed_at INTEGER, duration_ms INTEGER, root_turn_id TEXT,
    PRIMARY KEY(thread_id,turn_id)
);
CREATE TABLE thread_items (
    thread_id TEXT, turn_id TEXT, rollout_ordinal INTEGER, item_type TEXT,
    item_json TEXT, created_at_ms INTEGER, started_at_ms INTEGER, completed_at_ms INTEGER,
    PRIMARY KEY(thread_id,turn_id,rollout_ordinal)
);
"""


def uid():
    return str(uuid.uuid4())


class StoreTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        for file in ('Language.swift', 'Activity.swift', 'Metrics.swift', 'Store.swift'):
            shutil.copyfile(ROOT / file, cls.work / file)
        (cls.work / 'main.swift').write_text(HARNESS, encoding='utf-8')
        cls.binary = cls.work / 'store-check'
        subprocess.run([
            'xcrun', 'swiftc', '-swift-version', '5', '-whole-module-optimization',
            '-module-cache-path', 'modules',
            'Language.swift', 'Store.swift', 'Metrics.swift', 'Activity.swift', 'main.swift', '-lsqlite3', '-o', cls.binary
        ], cwd=cls.work, check=True)

    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=self.work, prefix='演示 data ')
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.state = self.open_db('state_10.sqlite', STATE)
        self.hist = self.open_db('thread_history_3.sqlite', HISTORY)
        # Selecting an obsolete version lexicographically would open an empty DB.
        (self.home / 'state_9.sqlite').touch()
        self.now = int(time.time())
        self.reader = subprocess.Popen([self.binary, self.home], cwd=self.work,
                                       text=True, encoding='utf-8',
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self.close_reader)

    def open_db(self, name, schema):
        db = sqlite3.connect(self.home / name, isolation_level=None)
        self.addCleanup(db.close)
        db.executescript(schema)
        return db

    def close_reader(self):
        self.reader.stdin.close()
        self.reader.wait(timeout=10)
        self.reader.stdout.close()
        self.assertEqual(self.reader.returncode, 0)

    def read(self, action='list'):
        self.reader.stdin.write(action + '\n')
        self.reader.stdin.flush()
        return json.loads(self.reader.stdout.readline())

    def thread(self, name, parent=None, path=None, *, age=30, archived=False,
               source='vscode', edge=True):
        thread = uid()
        when = self.now - age
        if parent:
            source = json.dumps({'subagent': {'thread_spawn': {'parent_thread_id': parent}}})
            if edge:
                self.state.execute('INSERT INTO thread_spawn_edges(parent_thread_id,child_thread_id) VALUES (?,?)',
                                   (parent, thread))
        self.state.execute('''INSERT INTO threads (id,source,name,agent_nickname,agent_path,
                             archived,created_at,created_at_ms,updated_at,updated_at_ms)
                             VALUES (?,?,?,?,?,?,?,?,?,?)''',
                           (thread, source, None if parent else name, name if parent else None,
                            path, archived, when, when * 1000, self.now, self.now * 1000))
        return thread

    def turn(self, thread, status='inProgress', *, age=25, ordinal=1):
        turn = uid()
        start = self.now - age
        closed = status != 'inProgress'
        self.hist.execute('INSERT INTO thread_turns VALUES (?,?,?,?,?,?,?,?)',
                          (thread, turn, ordinal, status, start, start+1 if closed else None,
                           1000 if closed else None, turn))
        return turn

    def item(self, thread, turn, index, kind, **fields):
        data = json.dumps({'type': kind, **fields}, ensure_ascii=False)
        self.hist.execute('INSERT INTO thread_items VALUES (?,?,?,?,?,?,?,?)',
                          (thread, turn, index, kind, data, self.now * 1000 + index, None, None))


    def test_rollout_metrics_and_sixty_second_speed(self):
        self.state.execute('ALTER TABLE threads ADD COLUMN tokens_used INTEGER')
        self.state.execute('ALTER TABLE threads ADD COLUMN rollout_path TEXT')
        root = self.thread('Metrics', age=150)
        turn = self.turn(root, age=100)
        self.item(root, turn, 1, 'commandExecution', status='completed')
        self.item(root, turn, 2, 'mcpToolCall', status='completed')
        file = self.home / 'data.jsonl'
        self.state.execute('UPDATE threads SET tokens_used=?, rollout_path=? WHERE id=?',
                           (2300, str(file), root))
        def event(age, output):
            return json.dumps({
                'type':'event_msg',
                'timestamp': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(self.now-age)),
                'payload': {'type': 'token_count', 'info': {
                    'total_token_usage': {'total_tokens':2000+output,'input_tokens':2000,
                        'output_tokens':output, 'reasoning_output_tokens':20,'cached_input_tokens':500},
                    'last_token_usage':{'total_tokens':360,'output_tokens':60},
                    'model_context_window':4096
                }}
            })
        file.write_text('\n'.join([event(80,120),event(30,240),event(10,300),event(8,300)]))
        node = self.read(root)['nodes'][0]
        for key, value in {'turns':1,'calls':2,'total':2300,'output':300,'cached':500,
                           'input':2000,'reasoning':20,'context':360,'window':4096,'rate':3}.items():
            self.assertEqual(node[key],value)

    def test_no_token_details_without_valid_record(self):
        self.state.execute('ALTER TABLE threads ADD COLUMN tokens_used INTEGER')
        self.state.execute('ALTER TABLE threads ADD COLUMN rollout_path TEXT')
        root = self.thread('Missing stats')
        self.turn(root)
        file = self.home / 'incomplete.jsonl'
        file.write_text('{"type":"event_msg","payload":{"type":"token_count"')
        self.state.execute('UPDATE threads SET tokens_used=?, rollout_path=? WHERE id=?',
                           (4097, str(file), root))
        node = self.read(root)['nodes'][0]
        self.assertEqual(node["total"], 4097)
        for key in ('cached','rate','window','context','output'):
            self.assertNotIn(key,node)

    def test_true_edges_and_visibility(self):
        root = self.thread('看板')
        self.turn(root)
        first = self.thread('Shared', root, '/root/other/incorrect/depth')
        second = self.thread('Shared', first, '/root/looks_like_a_sibling')
        self.turn(first, 'completed')
        self.turn(second)
        # Historical databases can have spawn metadata with no edge row.
        third = self.thread('Tail', second, '/root/other', edge=False)
        self.turn(third, 'failed')
        self.thread('Guardian review', source='{"subagent":{"other":"guardian"}}')
        self.thread('')
        old = self.thread('独立项目', archived=True, source='cli')
        self.turn(old, 'interrupted')
        sessions = {s['id']: s for s in self.read()['sessions']}
        self.assertEqual(set(sessions), {root, old})
        self.assertTrue(sessions[old]['archived'])
        self.assertEqual(sessions[old]['count'], 0)
        self.assertEqual(sessions[old]['status'], 'interrupted')
        self.assertEqual((sessions[root]['count'], sessions[root]['depth'], sessions[root]['active']),
                         (3, 3, 1))
        nodes = {n['id']: n for n in self.read(root)['nodes']}
        self.assertEqual({i: n['parentId'] for i, n in nodes.items()},
                         {root: None, first: root, second: first, third: second})
        self.assertEqual(nodes[third]['status'], 'failed')
        self.assertEqual(nodes[first]['durationMs'], 1000)
        self.assertIn('error', self.read(uid()))

    def test_updates_across_polls(self):
        root = self.thread('测试热更新')
        self.turn(root)
        self.assertEqual(len(self.read(root)['nodes']), 1)
        child = self.thread('Relay', root, '/root/relay')
        turn = self.turn(child)
        self.item(child, turn, 1, 'agentMessage', text='浏览日志', phase='commentary')
        time.sleep(.65)
        self.assertEqual(self.read()['sessions'][0]['active'], 1)
        self.assertEqual(self.read(root)['nodes'][1]['task'], '浏览日志')
        self.hist.execute("UPDATE thread_turns SET status='completed', completed_at=? WHERE turn_id=?",
                          (self.now, turn))
        time.sleep(.65)
        self.assertEqual(self.read()['sessions'][0]['active'], 0)
        self.assertEqual(self.read(root)['nodes'][1]['status'], 'completed')
        turn2 = self.turn(child, ordinal=2, age=0)
        self.item(child, turn2, 2, 'agentMessage', text='复核变更', phase='commentary')
        time.sleep(.65)
        node = self.read(root)['nodes'][1]
        self.assertEqual((node['status'], node['task']), ('inProgress', '复核变更'))
        self.assertNotIn('浏览日志', str(node))

    def test_labels_follow_language_without_translating_user_data(self):
        root = self.thread("中 English")
        turn = self.turn(root)
        self.item(root, turn, 1, 'userMessage', content=[{'type':'text', 'text':'检查文件 README'}])
        self.item(root, turn, 2, 'commandExecution', command='git diff', status='completed')
        self.item(root, turn, 3, 'fileChange', status='completed',
                  changes=[{'kind':{'type':'update'}, 'path':'/tmp/样例.swift'}])
        for lang, action, label in [('en', 'Edit', 'Compare Git changes'), ('zh', '修改', '比较 Git 改动')]:
            result = subprocess.run([self.binary, self.home], cwd=self.work, input=root+'\n',
                                    text=True, encoding='utf-8', capture_output=True, check=True,
                                    env={**os.environ, 'AGENT_TREE_LANGUAGE':lang})
            node = json.loads(result.stdout)['nodes'][0]
            self.assertEqual(node['name'], '中 English')
            self.assertEqual(node['task'], '检查文件 README')
            self.assertEqual(node['activity'], action + ' 样例.swift')
            self.assertEqual(node['events'][1]['text'], label)

    def test_public_activity_only(self):
        root = self.thread('隔离测试')
        turn = self.turn(root)
        self.item(root, turn, 1, 'userMessage', content=[{'type':'text', 'text':'检查屏幕布局'}])
        for i in range(2, 12):
            self.item(root, turn, i, 'agentMessage', text='更新记录 %d' % i, phase='commentary')
        self.item(root, turn, 12, 'agentMessage', text='验证 API_KEY=DO_NOT_SHOW', phase='commentary')
        self.item(root, turn, 13, 'reasoning', text='DO_NOT_SHOW')
        self.item(root, turn, 14, 'commandExecution', command='cat DO_NOT_SHOW',
                  aggregatedOutput='DO_NOT_SHOW', status='completed',
                  commandActions=[{'type':'read', 'path':'/DO_NOT_SHOW/test.swift'}])
        self.item(root, turn, 15, 'fileChange', status='completed',
                  changes=[{'kind':{'type':'update'},'path':'/tmp/demo.swift','diff':'DO_NOT_SHOW'}])
        node = self.read(root)['nodes'][0]
        self.assertEqual(node['task'], '检查屏幕布局')
        self.assertNotIn('DO_NOT_SHOW', str(node))
        self.assertIn('demo.swift', node['activity'])
        self.assertIn('test.swift', node['events'][1]['text'])
        times = [e['time'] for e in node['events']]
        self.assertEqual(times, sorted(times, reverse=True))
        self.assertLessEqual(len(times), 8)

    def test_fallback_titles_and_missing_public_events(self):
        root = self.thread('')
        self.state.execute('UPDATE threads SET first_user_message=? WHERE id=?',
                           ('## My request:\n检查输入 API_KEY=DO_NOT_SHOW', root))
        hidden = self.thread('Hidden', root, '/root/renderer_checks')
        turn = self.turn(hidden)
        self.item(hidden, turn, 1, 'reasoning', text='DO_NOT_SHOW')
        self.item(hidden, turn, 2, 'agentMessage', text='gAAAAADO_NOT_SHOW')
        summary = self.read()['sessions'][0]
        self.assertIn('检查输入', summary['title'])
        self.assertNotIn('DO_NOT_SHOW', str(summary))
        detail = self.read(root)
        self.assertNotIn('DO_NOT_SHOW', str(detail))
        self.assertIn('renderer', detail['nodes'][1]['task'])

    def test_stale_and_inherited_history(self):
        old = self.thread('旧轮次', age=4000)
        self.turn(old, age=3600)
        fork = self.thread('分叉')
        self.turn(fork, age=3600)
        statuses = {s['id']: s['status'] for s in self.read()['sessions']}
        self.assertEqual(statuses[old], 'stale')
        self.assertEqual(statuses[fork], 'unknown')


if __name__ == '__main__':
    unittest.main(verbosity=2)
