# game-view-mcp

A small local MCP server (stdio) that lets a coding agent see the running game window and send it
key presses and mouse-button clicks. It is one self-contained script with PEP 723 inline
dependencies, registered as `game-view` in the repo's `.mcp.json`:

```
uv run --script tools/game-view-mcp/server.py
```

Windows only. It finds the game's main window by process name
(`CrabChampions-Win64-Shipping.exe`; set the `GAME_VIEW_PROCESS` env var to target another one).

## Tools

| Tool | What it does |
| --- | --- |
| `window_info()` | Title, client size, position, whether the window is foreground or minimized. |
| `screenshot(max_width=1280, region=None)` | Captures only the game's client area and returns it as an image (PNG, or JPEG when the PNG is over ~900 KB). `region` is `[left, top, right, bottom]` as fractions 0..1 of the client area. |
| `press_key(key, hold_ms=50, modifiers=[], dry_run=False)` | Sends a key with `SendInput` scan codes. Keys: `A`-`Z`, `0`-`9`, `F1`-`F12`, `ESC`, `ENTER`, `SPACE`, `TAB`, `TILDE`, `UP`, `DOWN`, `LEFT`, `RIGHT`. Modifiers: `CTRL`, `SHIFT`, `ALT`. `hold_ms` is capped at 5000. |
| `key_sequence(steps, dry_run=False)` | Runs up to 20 steps `{key, hold_ms?, modifiers?, wait_ms_after?}` in order. Focuses once and stops with an error if focus is lost midway. Waits are capped at 5000 ms. |
| `click(button="left", hold_ms=50, dry_run=False)` | Presses and releases `left`, `right` or `middle` at the current cursor position. The cursor never moves. `hold_ms` is capped at 5000. |
| `focus_window()` | Brings the game to the foreground, restoring it if minimized. |

Input is only sent while the game is the foreground window. `press_key`, `key_sequence` and
`click` focus the game first, using `SetForegroundWindow` with the `AttachThreadInput` workaround,
wait 150 ms, and check focus again. If the game still is not in front they return an error and send
nothing. `dry_run` validates the request and lists the events it would send, without focusing
anything.

## CLI

The same functions work without MCP (run from the repo root):

```
python tools/game-view-mcp/server.py window-info
python tools/game-view-mcp/server.py screenshot shot.png [--max-width 1280] [--region 0 0 0.5 0.5]
python tools/game-view-mcp/server.py press-key L --modifier CTRL [--hold-ms 50] [--dry-run]
python tools/game-view-mcp/server.py key-sequence "[{\"key\": \"W\", \"hold_ms\": 1000, \"wait_ms_after\": 200}]" [--dry-run]
python tools/game-view-mcp/server.py click [--button left] [--hold-ms 50] [--dry-run]
```

The CLI needs `mcp`, `pillow` and `pywin32` (plus optionally `mss`) in the Python you run it with,
or use `uv run --script tools/game-view-mcp/server.py <command> ...`.

## Limits

- Capture uses `PrintWindow` with `PW_RENDERFULLCONTENT`, which works while the game is in the
  background or partly covered. If that comes back blank (for example in exclusive fullscreen), it
  falls back to a screen grab of the window rectangle. The result text says which method was used,
  The fallback only runs while the game is the foreground window; otherwise `screenshot`
  returns an error, so other windows are never captured.
- A minimized window cannot be captured: `screenshot` returns an error instead of restoring it.
- Windows' foreground-lock rules can refuse focus changes. If focus fails, click the game once by hand.
- Input to a game running as administrator is blocked (UIPI) unless the server also runs elevated.
- Key and click input is real input: while it is held, it also reaches whatever is in front if
  focus changes. Only US-layout scan-code positions are mapped. There is no mouse movement.
