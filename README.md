<div align="center">
  <img src="Artwork/preview.png" width="92" alt="Agent Tree app icon">
  <h1>Agent Tree</h1>
  <p><strong>See who spawned whom in Codex. Jump straight to the thread that needs you.</strong></p>
  <p>
    <a href="https://github.com/wilsoniu/agent-tree/releases/latest"><img src="https://img.shields.io/github/v/release/wilsoniu/agent-tree?label=Download&color=17795a" alt="Latest release"></a>
    <a href="https://github.com/wilsoniu/agent-tree/actions/workflows/ci.yml"><img src="https://github.com/wilsoniu/agent-tree/actions/workflows/ci.yml/badge.svg" alt="macOS CI"></a>
    <img src="https://img.shields.io/badge/macOS-26%2B-25272c?logo=apple" alt="macOS 26 or later">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-5865bc" alt="MIT license"></a>
  </p>
  <p><a href="https://github.com/wilsoniu/agent-tree/releases/latest"><strong>Download for Apple silicon</strong></a> · <a href="https://github.com/wilsoniu/agent-tree/releases"><strong>Windows x64 beta</strong></a> · <a href="#try-it-in-one-session">Quick start</a> · <a href="README.zh-CN.md">简体中文</a></p>
</div>

![Agent Tree showing a Codex session split into nested branches with individual status indicators](docs/images/tree.png)

You ask Codex to ship a feature. The UI agent starts a test agent. The backend agent finishes. One check fails three levels down. **Which conversation do you open?**

Agent Tree turns the local records of a Codex session into a live map. Follow the branch, click a card to read its latest activity, then double-click to open that exact conversation in Codex.

## Keep your place while work runs

- **Trace ownership.** Hover over an agent to follow its parents. Collapse the branches you have already checked.
- **Catch a failure.** Status symbols and colors distinguish running, completed, interrupted and failed work. A quiet thread can be marked stale without being declared failed.
- **Keep the sidebar steady.** New active sessions join at the end. While the pointer is over the sidebar, rows stay put and their values keep updating.

## Find the expensive branch

![Indented metrics table with agent status, latest activity, token counts and runtime](docs/images/list.png)

Press **⌘2** to compare elapsed time, tokens, output speed and context use. Sorting keeps siblings together. Click an agent to inspect its activity and usage breakdown, then press **⌘1** to return to the graph.

Token totals can include inherited history. Adding every row may double-count it. Speed is a 60-second average that includes waiting, and context usage comes from the last recorded call. Missing values appear as a dash. Use these numbers for diagnosis, not billing.

## Choose your platform

| Platform | Getting started |
| --- | --- |
| Apple silicon · macOS 26+ | Download the Apple Silicon ZIP. The native SwiftUI app includes the optional setup guide. |
| Windows x64 · beta | [Find the Windows beta](https://github.com/wilsoniu/agent-tree/releases), extract **all** files and start **AgentTree.exe**. Keep `_internal` beside it. The portable build is unsigned. [Windows guide](windows/README.md) |

Both editions follow your system language, with Simplified Chinese for Chinese locales and English everywhere else. You can switch languages manually. The Windows beta reads local sessions, displays branches and metrics, and opens threads if Windows has a handler for `codex://`. It has a separate interface. The screenshots below and keyboard shortcuts are for macOS.

**Built by [Wilson (@wilsoniu)](https://github.com/wilsoniu).** If this helped you find a lost thread, [star the repo](https://github.com/wilsoniu/agent-tree) or [credit the project](CREDITS.md) when you share it.

## Try it in one session

1. [Download the Apple silicon ZIP](https://github.com/wilsoniu/agent-tree/releases/latest) on **macOS 26 or later**. Unzip it and drag **Agent Tree.app** into Applications. The build is ad hoc signed and has no Apple notarization. If macOS blocks it, [build from source](#build-from-source).
2. Open Agent Tree. You can skip configuration. Start a local Codex conversation in a project you know and try this prompt.

   > Have three subagents independently check project structure, build steps and test coverage. Keep the review read-only. Summarize their findings with file paths.

3. Press **⌘K** to select the session. Try **⌘F** to find an agent, **⌘0** to fit the tree and **⌘9** for actual size. Pinch to zoom or drag to pan.

<div align="center"><img src="docs/images/welcome.png" width="530" alt="Setup guide with an editable concurrency limit and task presets"></div>

The optional guide reads your global configuration and looks for delegation instructions. Pick a suggested limit or enter your own. **Draft in Codex** opens a new unsent prompt for review. Only send it if you want Codex to change your settings. Higher concurrency can increase usage. The presets are suggestions, and a configured cap does not guarantee available slots. [Codex subagent settings](https://learn.chatgpt.com/docs/agent-configuration/subagents)

All screenshots use synthetic tasks.

## What stays on your computer

Agent Tree reads local SQLite records and recent session logs from `~/.codex` or the `CODEX_HOME` inherited at launch. It uses recorded spawn edges and parent metadata to reconstruct the tree. It has no telemetry, server or account of its own. Opening threads and drafting prompts hands control to the local Codex app.

Only sessions recorded on this computer can appear. Codex storage formats can change. Review screenshots before sharing them, as task titles, file paths and activity can reveal private work.

## Build from source

For [Windows builds](windows/README.md), use Python 3.12 with Tk. On macOS, install Xcode with the macOS 26 SDK or newer. The app uses SwiftUI, AppKit, Core Graphics and SQLite with no third-party runtime packages.

```sh
git clone https://github.com/wilsoniu/agent-tree.git
cd agent-tree
./build.sh
open "build/Agent Tree.app"
```

[Contributing](CONTRIBUTING.md) · [Report a vulnerability](SECURITY.md) · [MIT license](LICENSE)

An independent project by [Wilson](https://github.com/wilsoniu). Unaffiliated with OpenAI.
