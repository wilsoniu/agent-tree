# Agent Tree for Windows · x64 beta

Built by Wilson (@wilsoniu) · https://github.com/wilsoniu/agent-tree
If this helps you find a lost thread, a GitHub star or a mention is appreciated.

1. Extract the entire ZIP to a folder on a Windows x64 PC. Keep _internal next to AgentTree.exe.
2. Run AgentTree.exe. This beta is unsigned. Verify the published SHA256SUMS or run from source if you prefer.
3. Start a local Codex session with subagents on the same PC. Select a session, click a node to inspect it and double-click to open its conversation. Direct links require an app registered for codex:// on Windows.

Agent Tree reads your local Codex data. By default it looks in %USERPROFILE%\.codex. Set CODEX_HOME to use a different directory. Sessions stored only in WSL or the cloud may be missing. Windows has its own interface. The macOS configuration assistant is not included.

## Run from source

With 64-bit Python 3.12 including Tcl/Tk, run these commands at the repository root.

    py -3.12 windows/agent_tree.py
    py -3.12 -m unittest discover -s windows
    py -3.12 windows/agent_tree.py --smoke-test

For packaging, install the PyInstaller version pinned in .github/workflows/ci.yml and run windows/package.py.

## 简体中文

Wilson 制作。欢迎在 GitHub 点星或分享时注明出处。完整解压 ZIP 后运行 AgentTree.exe，请保留同目录的 _internal 文件夹。此测试版未签名。只读取本机 Codex 数据，双击跳转需要系统已关联 codex://。Windows 版暂不包含 Mac 的并发配置向导。
