# Standard library

> [!WARNING]
> **`std.crypto` and Stelc's BLAKE3 implementation in `std.hash` are early pre-alpha and unaudited. Do not use them in production.** Their APIs will change. See [`crypto/`](crypto/README.md).

Stelc's standard library (`std`). Run `stelc map 'std.path.*' --docs` to list a namespace. For services such as `std.sys.Fs`, see [`stelc guide effects`](../docs/guide/effects.md); for conventions, see the [style guide](../docs/style.md).

## Layout

Core types, facades, and single-file modules live at the root of `std/` (such as `vec.stelc`,
`map.stelc`, `sort.stelc`, `log.stelc`, `slot_map.stelc`, `soa.stelc`, and `worklist.stelc`),
alongside focused subdirectories:

| Area | Subdirectories |
| --- | --- |
| Collections & data structures | `algebra/`, `btree/`, `bytes/`, `heap/`, `map/`, `patch/`, `vec/` |
| Text, encoding & web formats | `enc/`, `json/`, `mime/`, `parse/`, `text/`, `url/`, `utf16/` |
| Math & numerics | `bigint/`, `math/` |
| Compression, crypto & serialization | `bind/`, `bit/`, `compress/`, `crypto/` |
| OS, host services & FFI | `cpu/`, `ffi/`, `io/`, `mem/`, `os/`, `path/`, `sys/` |
| Concurrency, runtime & tooling | `cell/`, `cli/`, `hot/`, `meta/`, `perf/`, `rt/`, `sim/`, `sync/`, `test/`, `ws/` (compiler diagnostic and trace types) |

## Tests

```sh
stelc check std/
stelc test std/sort_tests.stelc
```
