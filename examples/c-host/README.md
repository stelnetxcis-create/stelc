# Call Stelc from C

A C program that links a small Stelc library and calls it from several threads.

```sh
cd examples/c-host
stelc build words --release --emit staticlib --emit-header words.h -o libwords.a
cc host.c libwords.a -pthread -ldl -o host
./host
```

It prints:

```text
tidy: the quick brown fox
letters: 16
average: 0, trap: division_by_zero in words:words.average at words.stelc:31
words counted on 4 threads: 12
```

| File | What it shows |
|---|---|
| `package.stelc` | `symbols` lists the names C can call. `"@indirect"` lets Stelc call a function pointer from C |
| `words.stelc` | The library. Its `@export` functions take slices, fill the caller's buffer and call back into C |
| `host.c` | The C program. `stelc build` writes the `words.h` it includes |

## Rules for the host

These rules are for native libraries. `stelc guide ffi` covers WebAssembly.

- **Linking.** Only glibc older than 2.34 needs `-pthread -ldl`. On Linux, a library that calculates with floating-point numbers can also need `-lm`. If the package, or a dependency with `allow_ffi: true`, sets `libs`, `lib_dirs`, `frameworks` or `ld_flags` for the target, it can't become a static library. A shared one (`--emit cdylib`) links them itself. [`docs/targets.md`](../../docs/targets.md) says which systems have `staticlib` and which have `cdylib`.
- **Threads.** Any thread can call the library, and several can at once. You don't have to call `stelc_thread_enter()`. Stelc keeps some memory for each thread that calls it and normally frees it when the thread ends. A thread can free it earlier with `stelc_thread_leave()`, but only between two calls, never in a callback. `std.tasks.PoolTasks` and `std.sync.Mutex` work inside a call.
- **Memory.** Stelc normally frees what a call allocated before the call returns, so don't return a pointer to it. Let the caller pass a buffer and return the size it needs, as `words_tidy` does.
- **Callbacks.** Pass a context pointer next to the function, as `words_each` does. A callback can call the library again. For the other direction, C can use the name of any `@export` function as a function pointer and call it on any thread.
- **Traps.** A trap in an exported function normally ends the call, not the program. The call returns a zero result, or nothing if it has none. Check `stelc_last_trap_code()` on the same thread right after the call, because the next call overwrites it. In a callback, check before you return: once the outer call ends normally, the code is 0 again. A trap skips the rest of the call, also its `defer`s, and leaks the heap memory it still held. Some traps still end the program, such as one in a plain `fn` or closure that the library passed to C as a callback (exit code 101).
- **Two Stelc libraries.** Build each with its own `--rt-prefix`, such as `--rt-prefix words`. Its header then declares `words_last_trap_code()` instead of `stelc_last_trap_code()`. Without it, two static libraries don't link. Two shared ones do, but `stelc_last_trap_code()` then only knows the calls of one of them.
- **Rust.** Run `stelc build` in `build.rs`, then print `cargo:rustc-link-search=native=DIR` and `cargo:rustc-link-lib=static=words`. Declare the functions as in `words.h`: a slice is a pointer and a `usize`, with `*const u8` for input and `*mut u8` for a buffer that Stelc fills. `visit` is an `extern "C" fn(*mut c_void, *const u8, usize)` and `context` a `*mut c_void`.

[`c-library/`](../c-library/README.md) shows the opposite, a Stelc program that calls C. `stelc guide ffi` lists the types you can pass.
