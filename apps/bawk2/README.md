# bawk2

POSIX `awk` interpreter written in pure Stelc with typed register bytecode, explicit string-pool ownership, and `pkg/regex`-backed POSIX ERE matching.

## Build and run

```sh
stelc build bawk2.main -o target/bawk
./target/bawk [-F fs] [-v var=value] [-f progfile | -e prog | 'prog'] [--posix] [-safe] [--version] [file ...]
```

## Tests

```sh
stelc check apps/bawk2/
stelc test apps/bawk2/
```