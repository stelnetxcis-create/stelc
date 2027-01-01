# terminal

Terminal cell model, diff frame encoder, streaming input decoder, and synchronous host layer (`namespace terminal`; depends on `ansi` and `ui.tokens`). On macOS and Linux, host wait/wake/winsize live in `std/rt/term_exit/host.stelc` and abnormal-exit cleanup lives in `std/rt/term_exit/` (zero POSIX C); on Windows, `win_console.stelc` calls `kernel32` directly and pairs with `std/rt/term_exit/win_exit.stelc` for abnormal-exit cleanup (zero Windows C).

## Key files

- `cell.stelc`, `grid.stelc`, `draw.stelc`, `subcell.stelc` — packed two-lane 16-byte cell grid, scissor-clipped drawing, and sub-cell glyphs
- `encode.stelc`, `scroll.stelc`, `screen.stelc` — damaged-row diff encoder, scroll-band detection, and persistent `Screen`
- `color_caps.stelc`, `sanitize.stelc` — capability probing/fallback, root ground and palette policy, and escape-sequence sanitizer
- `input.stelc`, `input/` (`escape.stelc`, `replies.stelc`, `stream.stelc`) — streaming input decoder for Kitty keyboard, CSI/SS3, mouse, bracketed paste, and replies
- `host.stelc`, `wake.stelc`, `win_console.stelc` — synchronous `Host` wait/present edge, cross-thread wake pipe, and Win32 Console backend
- [`AGENTS.md`](AGENTS.md) — package working notes and host-mode invariants
- `*_tests.stelc` — unit and conformance tests

## Check & test

```sh
stelc check pkg/terminal/
stelc test pkg/terminal/
```
