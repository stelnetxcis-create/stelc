# Examples

Start with [Get started](../README.md#get-started) in the root README. `stelc new hello` makes a
project that checks, tests and builds. Then read these examples, smallest first.

## Starter programs

The small single-file starters live with the Stelc skill, where
`stelc-dev check-examples` checks them and runs their tests:

| Example | What it shows |
|---|---|
| [`hello.stelc`](../skills/stelc/examples/hello.stelc) | A `main` that writes to stdout and passes on an I/O error with `?`, and a `test` |
| [`cli/main.stelc`](../skills/stelc/examples/cli/main.stelc) | `@derive(cli.Command)` argv parsing, flags with defaults, usage reporting, and an exit code from `try`/`catch` |
| [`io.stelc`](../skills/stelc/examples/io.stelc) | Reading stdin with `std.sys.Stdio`, counting words in a `Map`, and serving TCP with `std.sys.Net` |
| [`top3.stelc`](../skills/stelc/examples/top3.stelc) | Parsing `name,score` lines, summing in a `Map`, sorting, and typed failures |
| [`tour.stelc`](../skills/stelc/examples/tour.stelc) | Derives (generic ones too), structs, generics, failures, `Vec` and `Option` |

The [skill examples folder](../skills/stelc/examples/) has the rest. For JSON, the comment at the top of
[`std/json.stelc`](../std/json.stelc) says which function to use.

## Standalone examples in this folder

The standalone examples in this folder sit outside the root `workspace.stelc`. Each README gives
its own build steps.

| Folder | What it shows |
|---|---|
| [`c-library/`](c-library/README.md) | Calling a small C library, with a callback from C into Stelc |
| [`c-host/`](c-host/README.md) | Calling a Stelc library from a C program: buffers, callbacks, threads and traps |
| [`easyracer/`](easyracer/README.md) | All 15 [EasyRacer](https://github.com/jamesward/easyracer) structured-concurrency scenarios on `std.tasks.PoolTasks` and `pkg/http` |
| [`llm-gateway/`](llm-gateway/README.md) | Streaming LLM reverse proxy on `pkg/http` with a 1,024-stream loopback self-test |

CI does not build this folder. Use the steps in each README to try it.

## Everyday API benchmark apps

Three complete workspace-member apps live in [`bench/everyday/`](../bench/everyday/README.md) (included in the root `workspace.stelc`):

| Folder | What it shows |
|---|---|
| [`bench/everyday/todobackend/`](../bench/everyday/todobackend/) | Todo-Backend REST API, HTMX fragments, and offline dark-mode browser UI on `http.App` and `bsqlite` |
| [`bench/everyday/etl/`](../bench/everyday/etl/) | Paginated HTTP fetch with retries, streaming RFC 4180 CSV, SQLite load, and atomic outputs |
| [`bench/everyday/webhook-hub/`](../bench/everyday/webhook-hub/) | HMAC-SHA256 webhook ingress, idempotent SQLite queue, and signed outbound delivery |

Check, run the offline unit tests, and lint from the repository root:

```sh
stelc check bench/everyday/etl/ bench/everyday/todobackend/ bench/everyday/webhook-hub/
stelc test bench/everyday/etl/ bench/everyday/todobackend/ bench/everyday/webhook-hub/
stelc lint --json bench/everyday/etl/ bench/everyday/todobackend/ bench/everyday/webhook-hub/
```

To build and open the TodoMVC app at http://127.0.0.1:3000 (creates `todos.db` in the current working directory):

```sh
stelc build --dev bench.everyday.todobackend.main -o /tmp/todobackend
/tmp/todobackend
```

Unlike `examples/`, upstream CI runs `check`, offline unit `test`, `lint`, and `build --dev` for all three apps when `bench/everyday/` or their `pkg/` dependencies change.
