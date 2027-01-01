# objc

Objective-C interop handles, `MainThread` / main-queue dispatch helpers, and the compiler-emitted `stelc_objc_try` exception guards for Darwin (macOS and Apple app targets including iOS; `Foundation`).

## Files

- `objc.stelc`, `retained.stelc`, `block.stelc` — Objective-C handles, retention, and blocks
- `cg.stelc` — CoreGraphics 64-bit Darwin geometry types (`CgPoint`, `CgSize`, `CgRect`)
- `class_builder.stelc` — runtime class registration
- `main_thread.stelc` — main-thread affinity and `libdispatch` main-queue helpers (`dispatch_get_main_queue`, `dispatch_async_f`, `dispatch_async_main_f`)
- `try.stelc` — `NSException` guard bridge over compiler-emitted `stelc_objc_try`
- `weak.stelc` — address-stable zeroing weak references (`Weak<T>`, `WeakSys`, `weak_new`, `weak_upgrade`, `weak_drop`)

## Block example

A minimal macOS package that captures a value in a repeatable block, runs it on an `NSOperationQueue` worker thread, and releases both the block and the queue (`ObjcBlock` and `Retained` are `linear`).

`package.stelc` (omit `source: .Stelc` when `objc` is a member of the same workspace):

```stelc
Package {
    name: "demo"
    entry: "demo.main"
    deps: [Dep { name: "objc", source: .Stelc, allow_ffi: true }]
    ffi: Ffi {
        symbols: [
            "NSOperationQueue",
            "new",
            "addOperationWithBlock:",
            "waitUntilAllOperationsAreFinished",
            "_Block_copy",
            "pthread_main_np",
        ]
    }
}
```

`main.stelc`:

```stelc
namespace demo

priv extern service Queue {
    @objc_class("NSOperationQueue") fn cls() -> objc.ObjcClass
    @objc("new") fn new(cls: objc.ObjcClass) -> objc.Retained<objc.AnyObj>
    @objc("addOperationWithBlock:") fn add(q: objc.Id<objc.AnyObj>, b: objc.ObjcBlock<fn() -> ()>)
    @objc("waitUntilAllOperationsAreFinished") fn wait(q: objc.Id<objc.AnyObj>)
    @objc_block("repeatable") fn block(f: () -> ()) -> objc.ObjcBlock<fn() -> ()>
    fn on_main() -> i32 = "pthread_main_np"
}

pub fn main() needs { std.sys.Stdio } {
    provide {
        Queue,
        objc.BlockSys,
        objc.DarwinBlockRuntime,
        objc.Runtime,
        objc.TryRuntime,
        objc.ArcRuntime,
        objc.DarwinArc,
    } {
        let base: u64 = 41
        let b = Queue.block() {
            std.sys.Stdio.eprintln("block: ${base + 1}, main: ${Queue.on_main()}")
        }
        defer objc.block_release(move b)

        let q = Queue.new(Queue.cls())
        defer objc.release(move q)

        objc.with_id(q) { id =>
            Queue.add(id, b)
            Queue.wait(id)
        }
    }
}
```

Run with:

```sh
stelc pkg lock
stelc check main.stelc
stelc build demo.main -o demo && ./demo
# block: 42, main: 0
```

- `objc` already links `Foundation` on macOS, so `demo` only lists its own selectors/classes, `pthread_main_np`, and `"_Block_copy"` (required by `@objc_block`).
- The `@objc_block` parameter uses a closure type (`() -> ()`), while the `ObjcBlock<...>` / `OnceBlock<...>` type argument must be a function type (`fn() -> ()`) because closures are second-class.
- For a single-shot block (traps on a second call; may also move owned captures), switch to `@objc_block("once")`, `objc.OnceBlock<fn() -> ()>`, and `objc.once_block_release(move b)`.
- External packages currently hit `std.Unsafe` refusals on 7 unused helpers in `class_builder.stelc` under bare `stelc check`; check `main.stelc` directly or run `stelc build` (inside the workspace, `stelc check demo/` passes).

## Tests

```sh
stelc check pkg/objc/
stelc test pkg/objc/
```
