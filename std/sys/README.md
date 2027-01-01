# System services (`std/sys`)

`std/sys/` holds the standard library's granular capability services (`Fs`, `Net`, `Poll`, `Signals`, `Env`, and others), together with their machine layers, platform PALs, and focused test layers. It is a plain subfolder of `std` with no nested `package.stelc`. The `Process` service itself is declared in sibling `../sys.stelc`, while `process.stelc` provides `SystemProcess` and `Process.Test`. Production (non-test) `.stelc` files keep flat `namespace` headers (`std`, `std.sys`, or `std.rt`), though `dns.stelc`, `shared_rw_map.stelc`, and `uring.stelc` switch between them mid-file; `*_tests.stelc` files may use dedicated test namespaces. `Host` is not a separate service: it is a composite layer bundle in `host.stelc`.

## Subfolders

| Folder | Role |
| --- | --- |
| `fs/` | Host filesystem helpers (`os.stelc`, `stat.stelc`, `tree.stelc`), exposed through the `fs.stelc` facade |
| `host/` | Host directory helpers, exposed through the `host.stelc` facade |
| `pal/watch/` | Recursive filesystem-watch backends: `darwin.stelc`, `linux.stelc`, `linux_guard.stelc`, `windows.stelc`, fronted by the `pal/watch.stelc` facade |
| `pal/win/` | Windows PAL modules: `fs/`, `host/`, `net/`, `kernel`, `paths`, `poll`, `signals`, `tls_roots`, with sibling facades `fs.stelc`, `host.stelc`, and `net.stelc` beside `fs/`, `host/`, and `net/` |
| `poll/` | Readiness-queue backend and in-memory test layer (`poll.stelc` facade) |
| `process/` | Cross-platform child-process spawn and stream-capture entry points (with `.Windows`/`.Wasm` guards and dispatch) alongside the POSIX spawn path (`capture/`, `process.stelc` facade) |
| `signals/` | POSIX signal, SIGPIPE, and Linux TID handling with a test layer (`signals.stelc` facade) |
| `win_process/` | Windows process launch, overlapped pipes, batching, and offline helpers (`argv_env.stelc`, `batch.stelc`, `pipes.stelc`, `read_pipe.stelc`, `run.stelc`, `spawn.stelc`) backing root `win_process.stelc` |

## Top-level modules

- Filesystem: `fs.stelc`
- Networking: `net.stelc`, `dns.stelc`, `ip.stelc`, `socket_addr.stelc`, `unix.stelc`, `tls_roots.stelc`, `darwin_tls_roots.stelc`
- Async and shared I/O: `uring.stelc`, `advise.stelc`, `shared_map.stelc`, `shared_rw_map.stelc`, `timer_heap.stelc`
- Processes and shell: `env.stelc`, `sh.stelc`, `read_pipe.stelc`
- Terminal: `color.stelc`
- Threads: `thread.stelc` (`Threads`, `Thread<T>`, `ThreadId`; backed by `../rt/thread.stelc`, excluded from `Host`)
- Runtime and capabilities: `caps.stelc`, `telemetry.stelc`
- Other top-level services and facades: `host.stelc`, `poll.stelc`, `process.stelc`, `signals.stelc`, `win_process.stelc`

Each root facade fronts the folder of the same name:

- `fs.stelc` fronts `fs/`
- `host.stelc` fronts `host/`
- `poll.stelc` fronts `poll/`
- `process.stelc` fronts `process/`
- `signals.stelc` fronts `signals/`
- `win_process.stelc` fronts `win_process/`

## `read_pipe.stelc` layering

The three `read_pipe.stelc` files are not duplicates (paths relative to `std/sys/`):

- `process/capture/read_pipe.stelc` — defines `ReadPipeChild` and the cross-platform public entry points (`spawn_stdout_raw`, `ReadPipeChild.read_some`, `ReadPipeChild.close`, `ReadPipeChild.abort`, and `run_raw_inherit`), guarding `.Wasm`, dispatching `.Windows` to `win_process/read_pipe.stelc`, and running POSIX inline
- `read_pipe.stelc` — adds `ReadPipeChild.pid`, `ReadPipeChild.read_within`, and POSIX-only `read_fd_within` (`ENOSYS` on Windows and Wasm)
- `win_process/read_pipe.stelc` — holds the private `win_*` Windows helpers, including `win_read_pipe_until` backing `read_within` (note `win_run_raw_inherit` runs with `iocp = 0` rather than IOCP)

## Test layers

`poll/test_layer.stelc` and `signals/test_layer.stelc` provide fake or test layers beside their services. Broader filesystem, environment, and network test and simulation layers live in `std/test/`, `std/sim/fs.stelc`, `std/sim/env.stelc`, and `std/sim/net.stelc`.

## Check

```sh
stelc check std/sys/
stelc test std/sys/process_tests.stelc   # narrow; use --all-reaching std/sys/ for the full folder
```
