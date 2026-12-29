"""Agent Tree for Windows. Only the Tk event loop touches UI objects."""
from __future__ import annotations

import ctypes
import locale
import os
import queue
import sys
import threading
import time
import tkinter as tk
import uuid
import zlib
from tkinter import font, ttk

from reader import Reader

BG, PANEL, CARD, EDGE = "#101317", "#191d24", "#212731", "#394554"
FG, MUTED, BLUE, TEAL = "#f5f8ff", "#b9c5d8", "#83cfff", "#67edc5"
REPO = "https://github.com/wilsoniu/agent-tree"
STATES = {
    "inProgress": ("Running", "运行中", TEAL),
    "completed": ("Done", "完成", "#84b6ff"),
    "interrupted": ("Stopped", "中断", "#ffc371"),
    "failed": ("Failed", "失败", "#ff9393"),
    "stale": ("Stale", "待确认", "#cca5ff"),
    "unknown": ("Unknown", "未知", MUTED),
}


def system_language():
    try:
        # Use display language, not the country or regional number format.
        return "zh" if ctypes.windll.kernel32.GetUserDefaultUILanguage() & 1023 == 4 else "en"
    except (AttributeError, OSError):
        return "zh" if (locale.getlocale()[0] or "").lower().startswith("zh") else "en"


def thread_url(key):
    return "codex://threads/" + str(uuid.UUID(key))


def compact(n):
    if n is None:
        return "—"
    return f"{n / 1e6:.2f}M" if n >= 1e6 else f"{n / 1000:.1f}k" if n >= 1000 else str(n)


def metrics(node):
    ms = node.get("durationMs")
    if ms is None and node.get("status") == "inProgress" and node.get("startedAt"):
        ms = 1000 * time.time() - node["startedAt"]
    elapsed = "—" if ms is None else "%02d:%02d" % divmod(max(0, int(ms / 1000)), 60)
    context, width, speed = (node.get(key) for key in ("context", "window", "rate"))
    percent = f"{context / width:.0%}" if context is not None and width else "—"
    return compact(node.get("total")), f"{speed:.1f}" if speed is not None else "—", percent, elapsed


def hierarchy(nodes):
    """Preorder traversal. Recover orphaned and cyclic rows as additional roots."""
    children = {}
    for key, row in nodes.items():
        children.setdefault(row.get("parentId"), []).append(key)
    seen = set()
    for start in [k for k, n in nodes.items() if n.get("parentId") not in nodes] + list(nodes):
        stack = [(start, None, 0)]
        while stack:
            key, parent, depth = stack.pop()
            if key not in seen:
                seen.add(key)
                yield key, parent, depth
                stack.extend((child, key, depth + 1) for child in reversed(children.get(key, [])))


def read_snapshot(results, selection, language):
    # A reader and its SQLite connections never cross thread boundaries.
    try:
        reader = Reader()
        reader.language = language
        sessions = reader.sessions()
        wanted = selection if any(r["id"] == selection for r in sessions) else (
            sessions[0]["id"] if sessions else None)
        nodes = reader.detail(wanted) if wanted else []
        results.put((selection, language, sessions, wanted, nodes, None))
    except Exception as error:
        results.put((selection, language, [], None, [], type(error).__name__))


class App:
    def __init__(self, root, smoke=False):
        self.root, self.smoke = root, smoke
        self.lang = system_language()
        self.sessions, self.nodes, self.rows = {}, {}, []
        self.selection = self.focus = None
        self.scale, self.tx, self.ty = 1, 0, 0
        self.positions = {}
        self.mode, self.drag = "graph", None
        self.results, self.busy, self.refresh_again = queue.Queue(), False, False
        self.search = tk.StringVar()
        self.notice = tk.StringVar()
        self.fonts = {}
        self.unit = max(1, root.winfo_fpixels("1i") / 96)
        root.title("Agent Tree 2.5.0 Beta · by Wilson")
        root.configure(bg=BG)
        w, h = min(self.p(1380), root.winfo_screenwidth()-50), min(self.p(840), root.winfo_screenheight()-90)
        root.geometry(f"{w}x{h}")
        root.minsize(min(self.p(920), w), min(self.p(520), h))
        root.option_add("*Font", "{Segoe UI} 10")
        self.style()
        self.build()
        self.search.trace_add("write", lambda *_: self.show_sessions())
        root.bind("<Control-k>", lambda _: self.field.focus_set())
        root.bind("<Control-1>", lambda _: self.view("graph"))
        root.bind("<Control-2>", lambda _: self.view("list"))
        root.bind("<Control-0>", lambda _: self.fit())
        root.bind("<F5>", lambda _: self.request())
        if not smoke:
            self.poll()
            self.periodic()

    def p(self, value):
        return round(self.unit * value)

    def t(self, en, zh):
        return zh if self.lang == "zh" else en

    def state(self, node):
        a, b, color = STATES.get(node.get("status"), STATES["unknown"])
        return self.t(a, b), color

    def title(self, node):
        if not node.get("parentId"):
            return self.t("Main agent", "主 Agent")
        return node.get("name") or node["id"][:8]

    def style(self):
        s = ttk.Style(self.root)
        s.theme_use("clam")
        s.configure("Treeview", background=BG, fieldbackground=BG, foreground=FG,
                    borderwidth=0, rowheight=self.p(31), font=("Segoe UI", 10))
        s.configure("Treeview.Heading", background=CARD, foreground=FG, borderwidth=0,
                    font=("Segoe UI", 9, "bold"))
        s.map("Treeview.Heading", background=[("active", EDGE)])
        s.map("Treeview", background=[("selected", "#204468")])
        s.configure("TScrollbar", background=EDGE, troughcolor=BG, arrowcolor=MUTED,
                    borderwidth=0, lightcolor=EDGE, darkcolor=EDGE)

    def label(self, parent, text, color=FG, size=10, weight="normal", **options):
        return tk.Label(parent, text=text, bg=parent["bg"], fg=color, anchor="w",
                        font=("Segoe UI", size, weight), **options)

    def button(self, parent, text, command, color=FG):
        btn = tk.Button(parent, text=text, command=command, bg=CARD, fg=color,
                        activebackground=EDGE, activeforeground=FG, cursor="hand2",
                        relief="flat", borderwidth=0, padx=self.p(10), pady=self.p(5))
        btn.pack(side="left", padx=2)
        return btn

    def build(self):
        for child in self.root.winfo_children():
            child.destroy()
        t = self.t
        side = tk.Frame(self.root, bg=PANEL, width=self.p(236))
        side.pack(side="left", fill="y")
        side.pack_propagate(False)
        self.label(side, "Agent Tree", FG, 17, "bold").pack(fill="x", padx=15, pady=(15, 0))
        self.label(side, "2.5.0 Beta · by Wilson", MUTED, 9).pack(fill="x", padx=16)
        self.label(side, t("Sessions", "会话"), BLUE, 10, "bold").pack(fill="x", padx=16, pady=(21, 5))
        self.field = tk.Entry(side, textvariable=self.search, bg=CARD, fg=FG,
                              insertbackground=BLUE, relief="flat", highlightthickness=1,
                              highlightcolor=BLUE, highlightbackground=EDGE)
        self.field.pack(fill="x", padx=13, ipady=self.p(5))
        self.label(side, t("Ctrl+K  Search", "Ctrl+K  搜索"), MUTED, 9).pack(fill="x", padx=14, pady=4)
        links = tk.Frame(side, bg=PANEL)
        links.pack(side="bottom", pady=13)
        self.button(links, "★ GitHub", lambda: self.launch(REPO), TEAL)
        self.button(links, t("中文", "English"), self.toggle)
        self.sidebar = tk.Listbox(side, bg=PANEL, fg=FG, font=("Segoe UI", 11), selectbackground="#234563",
                                  selectforeground=FG, activestyle="none", borderwidth=0,
                                  highlightthickness=0, exportselection=False)
        self.sidebar.pack(fill="both", expand=True, padx=9, pady=4)
        self.sidebar.bind("<<ListboxSelect>>", self.choose_session)
        body = tk.Frame(self.root, bg=BG)
        body.pack(fill="both", expand=True, padx=12, pady=12)
        tools = tk.Frame(body, bg=BG)
        tools.pack(fill="x", pady=(0, 10))
        self.graph_btn = self.button(tools, t("Tree", "关系图"), lambda: self.view("graph"))
        self.list_btn = self.button(tools, t("Metrics", "指标表"), lambda: self.view("list"))
        self.button(tools, "−", lambda: self.zoom(1/1.18))
        self.reset_btn = self.button(tools, "100%", lambda: self.zoom(1/self.scale))
        self.button(tools, "+", lambda: self.zoom(1.18))
        self.button(tools, t("Fit", "适应窗口"), self.fit)
        self.button(tools, t("Refresh", "刷新"), self.request)
        self.label(tools, "", MUTED, 9, textvariable=self.notice).pack(side="right")
        self.session_title = self.label(body, "", FG, 13, "bold")
        self.session_title.pack(fill="x", pady=(1, 9))
        footer = tk.Frame(body, bg=PANEL, padx=12, pady=9)
        footer.pack(side="bottom", fill="x", pady=(9, 0))
        self.open_btn = self.button(footer, t("Open in Codex ↗", "在 Codex 中打开 ↗"), self.open_focus, BLUE)
        self.description = tk.Text(footer, height=4, wrap="word", bg=PANEL, fg=FG,
                                   relief="flat", padx=10, highlightthickness=0)
        self.description.pack(fill="x", expand=True)
        self.canvas = tk.Canvas(body, bg=BG, highlightthickness=0)
        c = self.canvas
        c.bind("<Configure>", lambda _: self.draw())
        c.bind("<ButtonPress-1>", self.press)
        c.bind("<B1-Motion>", self.move)
        c.bind("<ButtonRelease-1>", self.release)
        c.bind("<Double-Button-1>", self.double)
        c.bind("<MouseWheel>", lambda e: self.zoom(1.12 if e.delta > 0 else 1/1.12, e.x, e.y))
        self.table_box = tk.Frame(body, bg=BG)
        table = self.table = ttk.Treeview(self.table_box, columns=("state","task","tokens","speed","context","time"),
                                           selectmode="browse")
        for col, text, width in zip(("#0", *table["columns"]),
            ("Agent", t("State","状态"), t("Activity","最近活动"), "Tokens", "Tok/s", t("Context","上下文"), t("Time","时长")),
            (200, 95, 310, 85, 70, 85, 80)):
            table.heading(col, text=text, anchor="w")
            table.column(col, width=self.p(width), stretch=col in ("#0", "task"))
        for name, (_, _, color) in STATES.items():
            table.tag_configure(name, foreground=color)
        for axis, side_name in (("y", "right"), ("x", "bottom")):
            scroll = ttk.Scrollbar(self.table_box, orient="vertical" if axis == "y" else "horizontal",
                                    command=getattr(table, axis+"view"))
            table.configure(**{axis+"scrollcommand": scroll.set})
            scroll.pack(side=side_name, fill=axis)
        table.pack(fill="both", expand=True)
        table.bind("<<TreeviewSelect>>", self.choose_table)
        table.bind("<Double-Button-1>", self.open_row)
        self.show_sessions()
        self.update_data()
        self.view(self.mode)

    def toggle(self):
        self.lang = "zh" if self.lang == "en" else "en"
        self.build()
        self.request()

    def periodic(self):
        self.request()
        self.root.after(3000, self.periodic)

    def request(self):
        if self.smoke:
            return
        if self.busy:
            self.refresh_again = True
            return
        self.busy = True
        threading.Thread(target=read_snapshot, args=(self.results, self.selection, self.lang),
                         daemon=True).start()

    def poll(self):
        try:
            requested, lang, sessions, wanted, nodes, error = self.results.get_nowait()
        except queue.Empty:
            pass
        else:
            self.busy = False
            if requested == self.selection and lang == self.lang:
                if error:
                    self.notice.set(self.t("Read error · ", "读取失败 · ") + error)
                else:
                    self.apply(sessions, wanted, nodes)
            if self.refresh_again:
                self.refresh_again = False
                self.request()
        self.root.after(100, self.poll)

    def apply(self, sessions, wanted, nodes):
        current = {s["id"]: s for s in sessions}
        self.sessions = {k: current[k] for k in self.sessions if k in current}
        self.sessions.update(current)
        if wanted != self.selection:
            self.reset(wanted)
        current = {n["id"]: n for n in nodes}
        self.nodes = {k: current[k] for k in self.nodes if k in current}
        self.nodes.update(current)
        self.show_sessions()
        self.update_data()

    def reset(self, selection):
        self.selection, self.focus = selection, None
        self.nodes, self.positions = {}, {}
        self.scale, self.tx, self.ty = 1, 0, 0
        self.drag = None

    def show_sessions(self):
        q = self.search.get().casefold()
        self.rows = [k for k, s in self.sessions.items() if q in
                     f"{s.get('project', '')} {s.get('title','')} {k}".casefold()]
        box = self.sidebar
        labels = []
        for key in self.rows:
            s = self.sessions[key]
            live = s.get("active") or s.get("status") == "inProgress"
            title = (s.get("title") or key).replace("\n", " ")[:110]
            labels.append(("● " if live else "○ ") + title)
        if tuple(labels) != box.get(0, "end"):
            scroll = box.yview()[0]
            box.delete(0, "end")
            if labels:
                box.insert("end", *labels)
            for i, label in enumerate(labels):
                if label.startswith("●"):
                    box.itemconfigure(i, fg=TEAL)
            box.yview_moveto(scroll)
        if self.selection in self.rows:
            i = self.rows.index(self.selection)
            if box.curselection() != (i,):
                box.selection_clear(0, "end")
                box.selection_set(i)

    def choose_session(self, _):
        indices = self.sidebar.curselection()
        if indices and self.rows[indices[0]] != self.selection:
            self.reset(self.rows[indices[0]])
            self.update_data()
            self.request()

    def update_data(self):
        self.notice.set(f"{len(self.nodes)} " + self.t("threads", "个线程"))
        self.session_title.configure(text=self.sessions.get(self.selection, {}).get("title") or
                                     self.t("Start a local Codex session to see it here", "请先在本机启动 Codex 会话"))
        if self.focus not in self.nodes:
            self.focus = next(iter(self.nodes), None)
        self.order = list(hierarchy(self.nodes))
        self.place()
        table = self.table
        old = table.get_children()
        if old and any(table.exists(k) and table.parent(k) != (p or "") for k,p,_ in self.order):
            table.delete(*old)
        for key in set(getattr(self,"table_keys", ())) - self.nodes.keys():
            if table.exists(key):
                table.delete(key)
        self.table_keys = set(self.nodes)
        for key, parent, _ in self.order:
            n = self.nodes[key]
            args = dict(text=self.title(n), values=(self.state(n)[0], n.get("activity") or n.get("task") or "", *metrics(n)),
                        tags=(n.get("status") or "unknown",))
            if table.exists(key):
                table.item(key, **args)
            else:
                table.insert(parent or "", "end", iid=key, open=True, **args)
        self.select(self.focus)

    def select(self, key):
        self.focus = key
        n = self.nodes.get(key)
        if n:
            if self.table.selection() != (key,):
                self.table.selection_set(key)
            values = metrics(n)
            text = "   ·   ".join(v for v in (self.title(n), self.state(n)[0], n.get("model"),
                    values[0]+" tok", values[1]+" tok/s", self.t("Context ","上下文 ")+values[2], values[3]) if v)
            text += "\n" + "\n".join(dict.fromkeys(x for x in (n.get("task"), n.get("activity")) if x))
        else:
            text = self.t("Click to inspect · Double-click to open in Codex · Drag to pan · Scroll to zoom",
                          "单击查看详情 · 双击打开对话 · 拖动画布平移 · 滚轮缩放")
        self.open_btn.configure(state="normal" if n else "disabled")
        if self.description.get("1.0","end-1c") != text:
            self.description.configure(state="normal")
            self.description.delete("1.0","end")
            self.description.insert("end", text)
            self.description.configure(state="disabled")
        self.draw()

    def choose_table(self, _):
        selected = self.table.selection()
        if selected and selected[0] in self.nodes and selected[0] != self.focus:
            self.select(selected[0])

    def open_row(self, event):
        key = self.table.identify_row(event.y)
        if key in self.nodes and "indicator" not in self.table.identify_element(event.x, event.y):
            self.select(key)
            self.open_focus()
            return "break"

    def launch(self, url):
        if self.smoke:
            self.last_url = url
            return
        try:
            os.startfile(url)
        except (AttributeError, OSError):
            self.notice.set(self.t("No app for this link", "未找到关联应用"))

    def open_focus(self):
        if self.focus in self.nodes:
            try:
                self.launch(thread_url(self.focus))
            except ValueError:
                self.notice.set(self.t("Invalid thread ID", "对话 ID 无效"))

    def view(self, mode):
        self.mode = mode
        self.graph_btn.configure(bg="#224f77" if mode == "graph" else CARD)
        self.list_btn.configure(bg="#224f77" if mode == "list" else CARD)
        self.canvas.pack_forget()
        self.table_box.pack_forget()
        (self.canvas if mode == "graph" else self.table_box).pack(fill="both", expand=True)

    def place(self):
        # Each root child starts a branch. Keep its descendants in the same lane.
        if not self.order:
            self.positions = {}
            return
        root = self.order[0][0]
        lanes = min(4, max(1, sum(p == root or p is None and k != root for k,p,_ in self.order)))
        if len(self.positions) > 1:
            lanes = self.lanes
        self.lanes = lanes
        heights = [0] * lanes
        assigned = {}
        result = {root: ((lanes - 1)*165+24, 12)}
        for k,p,d in self.order[1:]:
            lane = assigned.get(p, min(range(lanes), key=heights.__getitem__))
            assigned[k] = lane
            result[k] = (24 + lane*330 + min(max(0,d-1),4)*14, 122+heights[lane]*90)
            heights[lane] += 1
        self.positions = result

    def fit(self):
        self.view("graph")
        self.root.update_idletasks()
        if self.positions:
            w = max(x for x,y in self.positions.values()) + 282
            h = max(y for x,y in self.positions.values()) + 88
            self.scale = max(.1, min(1.5, self.canvas.winfo_width()/w/self.unit, self.canvas.winfo_height()/h/self.unit))
            self.tx = (self.canvas.winfo_width() - w*self.scale*self.unit)/2
            self.ty = 0
            self.draw()

    def zoom(self, ratio, x=None, y=None):
        if self.mode != "graph":
            self.view("graph")
        old = self.scale
        self.scale = min(5, max(.1, old*ratio))
        if x is None:
            x,y = self.canvas.winfo_width()/2, self.canvas.winfo_height()/2
        self.tx = x - (x-self.tx)*self.scale/old
        self.ty = y - (y-self.ty)*self.scale/old
        self.draw()

    def hit(self, event):
        z = self.scale*self.unit
        dx,dy = (event.x-self.tx)/z, (event.y-self.ty)/z
        return next((k for k,(x,y) in self.positions.items() if x <= dx <= x+264 and y <= dy <= y+78),None)

    def press(self, e):
        self.drag = e.x,e.y,self.tx,self.ty,self.hit(e)

    def move(self, e):
        if self.drag:
            x,y,tx,ty,_ = self.drag
            self.tx,self.ty = tx+e.x-x,ty+e.y-y
            self.draw()

    def release(self, e):
        if self.drag:
            x,y,_,_,key = self.drag
            if key is not None and abs(e.x-x)+abs(e.y-y) < 5 and key == self.hit(e):
                self.select(key)
        self.drag = None

    def double(self, e):
        self.drag = None
        key = self.hit(e)
        if key and key == self.focus:
            self.open_focus()

    def draw(self):
        if self.mode != "graph":
            return
        c = self.canvas
        c.delete("all")
        self.reset_btn.configure(text=f"{self.scale:.0%}")
        z = self.unit*self.scale
        boxes = {k:(x*z+self.tx,y*z+self.ty) for k,(x,y) in self.positions.items()}
        for k,p,d in self.order:
            if p not in boxes:
                continue
            x,y = boxes[k]
            px,py = boxes[p]
            branch = x - 8*z
            start = (px+132*z,py+78*z,px+132*z,py+92*z,branch,py+92*z) if d == 1 else (px+6*z,py+74*z,branch,py+74*z)
            c.create_line(*start,branch,y+39*z,x,y+39*z,fill=BLUE if k==self.focus else "#647389",width=max(1,z*1.4))
        if len(self.fonts) > 100:
            self.fonts.clear()
        for key,(x,y) in boxes.items():
            if not self.smoke and (x+264*z < 0 or y+78*z < 0 or x > c.winfo_width() or y > c.winfo_height()):
                continue
            n = self.nodes[key]
            status,color = self.state(n)
            c.create_rectangle(x,y,x+264*z,y+78*z,fill=CARD,outline=BLUE if key == self.focus else EDGE,
                               width=max(1,z*(2 if key==self.focus else 1)))
            c.create_rectangle(x+z,y+z,x+4*z,y+77*z,fill=color,outline="")
            hue = zlib.crc32(key.encode())
            avatar = (BLUE, TEAL, "#ffc880", "#bcafff", "#ffa5d1")[hue%5]
            for j,bits in enumerate(("0100010","1111111","1011101","1011101","1111111","0101010")):
                for i,bit in enumerate(bits):
                    if bit=="1":
                        ax,ay=x+(12+i*3)*z,y+(10+j*3)*z
                        c.create_rectangle(ax,ay,ax+3*z,ay+3*z,fill=avatar,outline="")

            def line(dx,dy,value,width,ink,size=12,bold=False):
                spec = max(5,round(size*z)), "bold" if bold else "normal"
                if spec not in self.fonts:
                    self.fonts[spec] = font.Font(family="Segoe UI",size=-spec[0],weight=spec[1])
                face = self.fonts[spec]
                message = " ".join(str(value)[:180].split())
                if face.measure(message) > width*z:
                    lo,hi = 0,len(message)
                    while lo < hi:
                        mid = (lo+hi+1)//2
                        if face.measure(message[:mid]+"…") <= width*z:
                            lo=mid
                        else:
                            hi=mid-1
                    message = message[:lo]+"…"
                c.create_text(x+dx*z,y+dy*z,anchor="w",fill=ink,text=message,font=face)
            line(40,18,self.title(n),139,FG,14,True)
            line(183,18,status,78,color,12,True)
            if self.scale >= .48:
                line(12,39,n.get("activity") or n.get("task") or "—",245,FG)
                tokens,rate,pct,elapsed = metrics(n)
                line(12,62,f"{elapsed}    {tokens} tok    {rate}/s    {pct}",245,MUTED)


def smoke_test(root):
    root.withdraw()
    errors = []
    root.report_callback_exception = lambda *args: errors.append(args)
    app = App(root, smoke=True)
    keys = [str(uuid.UUID(int=i+1)) for i in range(49)]
    sessions = [{"id": keys[0], "title":"Test", "status":"inProgress"}]
    nodes = [dict(id=k, name=f"Agent {i}", status="completed" if i%2 else "inProgress",
                  parentId=keys[(i-1)//6] if i else None, activity="Test 测试", total=i*1000)
             for i,k in enumerate(keys)]
    for lang in ["en","zh"]:
        if app.lang != lang:
            app.toggle()
        app.apply(sessions,keys[0],nodes)
        app.view("list")
        app.select(keys[-1])
        app.open_focus()
        assert app.last_url == thread_url(keys[-1])
        assert app.table.parent(keys[-1]) == nodes[-1]["parentId"]
        assert app.title(nodes[0]) == ("Main agent" if lang=="en" else "主 Agent")
        app.view("graph")
        app.zoom(1.2)
        app.fit()
        root.update()
        assert len(app.positions)==49 and len(app.canvas.find_all()) > 49
        app.apply(sessions, keys[0], [])
        assert not app.table.get_children()
    assert not errors, errors
    root.destroy()


def main():
    if os.name == "nt":
        ctypes.windll.user32.SetProcessDPIAware()
    root = tk.Tk()
    if "--smoke-test" in sys.argv:
        smoke_test(root)
    else:
        App(root)
        root.mainloop()


if __name__ == "__main__":
    main()
