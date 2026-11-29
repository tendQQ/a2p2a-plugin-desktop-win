# @a2p2a/plugin-desktop-win

## 安装与启用

需要 a2p2a-agents `>=0.1.1`、插件 API `1`，以及宿主要求的 Node.js `>=22.5`。

```sh
a2p2a plugin install github:tendQQ/a2p2a-plugin-desktop-win
```

使用支持 `github:` 安装源的宿主构建，并在 `PATH` 中提供 Git。仓库上线后，此命令将插件安装到宿主数据目录的 `plugins/desktop-win/`。支持此安装源的源码构建会优先加载用户目录中的同 ID 插件。

离线时可解包 tgz，将 `package/` 内文件放到 `<A2P2A_HOME>/plugins/desktop-win/`，使 `shen-plugin.json` 直接位于插件目录。2026-12-06 打包的 0.1.1 便携版只支持 catalog 安装，并优先加载同 ID 的内置插件。使用该构建验证独立包时，请选用隔离的宿主副本并保证只有独立包可被发现。

```sh
a2p2a plugins enable desktop-win
a2p2a plugins show desktop-win
```

默认禁用。启用后重启宿主，或在支持的环境中重载该插件。

## 能力与配置

支持主屏、前台窗口和区域截屏，窗口定位及移动，鼠标点击、拖拽及滚动，键盘、剪贴板，以及 UI Automation 的查询、调用、设值、选择和等待。`desktop_click_text` 使用 Windows OCR 定位坐标。运行环境需要可交互的 Windows 桌面和 Windows PowerShell 5.1（`powershell.exe`）。文本识别按需安装对应 Windows OCR 语言。无插件专属配置。

## Desktop capture and drag

`desktop_screenshot` saves a PNG without overwriting. With no `region` or window selector it captures the **primary display**, not the whole virtual desktop. Existing `hwnd` or exact `title` still selects a visible foreground window.

- Region example: `{"path":"C:/temp/part.png","region":{"x":100,"y":100,"w":400,"h":300}}`.
- `region` uses integer physical screen pixels, with `w` and `h` greater than zero. Secondary displays may have negative `x`/`y`. A region is clipped to the virtual desktop's bounding rectangle, or to the visible window bounds if `hwnd`/`title` is supplied. A region spanning displays produces a single rectangular PNG; gaps are not separate images. No visible intersection returns an error.
- `region` in the result is the captured `{x,y,w,h}`. `clipped:true` means the requested rectangle was reduced. `path`, `width`, `height`, `bytes` and `method:"dotnet"` are retained.

`desktop_drag` moves the mouse with the left button held. Use exactly one coordinate form:

- `{"fromX":100,"fromY":100,"toX":500,"toY":100}`
- `{"from":{"x":100,"y":100},"to":{"x":500,"y":100},"hwnd":"12345"}`

Coordinates are integer physical screen pixels. `durationMs`: 1–10000 ms (default 300). `steps`: 1–200 moves (default 20). Optional `hwnd` is a decimal handle from `desktop_window`; sampled points must hit that top-level window, including its child controls. No foreground window or an off-screen point returns an error. If a guard fails mid-drag, the button is released; movement already sent is not undone. Success returns `ok`, `method:"coords"`, `from`, `to`, `steps` and `durationMs`; it does not verify the application's response to the drag.

## 许可

插件代码采用 BSD-3-Clause。宿主和第三方依赖各自保有原有许可。见 [LICENSE](LICENSE)。
