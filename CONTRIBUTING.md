# Contributing to Agent Tree

Fork the repository and open a pull request against `main`. English and Chinese are both welcome. Wilson (@wilsoniu) handles merges. A passing build does not merge a pull request automatically.

For Windows, see [the Windows build and smoke tests](windows/README.md). Pull requests run both platform jobs.

For macOS, use an Apple silicon Mac with macOS 26 or newer, Xcode with the macOS 26 SDK or newer, and Python 3. From the repository root, run the same checks as CI.

```sh
bash scripts/check.sh
bash scripts/package.sh
```

Use synthetic data for fixtures and screenshots. Never commit real sessions, database files, logs or configuration. For UI work, check both languages, light and dark appearance and keyboard navigation. Use `tr("English", "中文")` for visible copy. Preserve user text verbatim.

To reproduce the documentation images, run `bash Artwork/render.sh`. The screenshot renderer uses local sample data. The optional performance tests are `bash tests/graph_bench.sh` and `bash tests/reader_bench.sh`.

## 中文

从个人 Fork 提交 PR 到 `main`，由 @wilsoniu 合并。请注明 macOS、芯片、Xcode 和 Codex 版本，并运行上面的检查。界面修改需核对中英文、深浅色和键盘操作。截图和测试请用模拟数据，勿上传真实对话、配置、数据库或日志。
