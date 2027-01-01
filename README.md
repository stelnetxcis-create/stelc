<p align="center">
  <img src="assets/brand/banner.svg" alt="Stelc, a StelNet project by Cyna" width="100%">
</p>

**Stelc** is a compiled language and toolchain from StelNet, created and maintained as a project by Cyna.
It checks ownership at compile time, makes effects and failures part of a function's signature,
and has tests built into the language. The compiler is written in Stelc and builds itself.

<img src="assets/brand/start.svg" alt="Quick start" width="100%">

Requirements: Linux x86-64, Clang 16 or newer, `git`, and the [GitHub CLI](https://cli.github.com).

```sh
git clone https://github.com/stelnetxcis-create/stelc
cd stelc

# fetch the bootstrap compiler and build the standard library
gh release download seed-1 -p 'stelc-*.tar.xz' -D /tmp
mkdir -p ~/.stelc/seed
tar -C ~/.stelc/seed -xJf /tmp/stelc-final-seed.tar.xz
~/.stelc/seed/stelc build --std-store ~/.stelc/seed/std-store
export PATH="$HOME/.stelc/seed:$PATH"
```

Then make your first project:

```sh
stelc new hello && cd hello
stelc run
```

<img src="assets/brand/language.svg" alt="A taste of Stelc" width="100%">

```
namespace ex

@derive(Copy)
pub struct Star { x: i64, y: i64 }

pub fn distance(a: Star, b: Star) -> i64 {
    let dx = b.x - a.x
    let dy = b.y - a.y
    dx * dx + dy * dy
}

pub fn checked(n: i64) -> i64 fails { std.Malformed } {
    if n < 0 { fail std.Malformed { at: 0 } }
    n
}

test "distance between stars" {
    let home = Star { x: 0, y: 0 }
    assert distance(home, Star { x: 3, y: 4 }) == 25
    assert checked(2)? == 2
}
```

Source files end in `.stelc`, with `package.stelc` and `workspace.stelc` manifests.

<img src="assets/brand/tools.svg" alt="Toolchain" width="100%">

| Command | What it does |
|---|---|
| `stelc check` | Type and ownership checks |
| `stelc test` | Run tests |
| `stelc build` / `stelc run` | Compile, or compile and run |
| `stelc lint` | Soundness, style and dead-code lints |
| `stelc show` / `stelc map` | Explore symbols and the workspace |
| `stelc bench` / `stelc profile` | Benchmarks and performance diagnosis |
| `stelc guide` | Language and command-line guide |

Environment variables start with `STELC_`. Projects keep their store in `.stelc/`, the cache is in
`~/.cache/stelc`, and toolchains install under `~/.stelc`.

The brand typeface, [Stelc Mono](assets/fonts/README.md), lives in `assets/fonts/`.

<img src="assets/brand/license.svg" alt="License" width="100%">

MIT. See [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
