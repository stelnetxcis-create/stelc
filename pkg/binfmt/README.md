# binfmt

Pure-Stelc readers and writers for native toolchain binary formats (`caps: []`, zero `unsafe`, zero `.copy()`). Every read is bounds-checked and malformed input returns a typed refusal or `None`.

## Files

- `elf64.stelc` — ELF64 and `ar` archives
- `macho64.stelc`, `codesign.stelc` — Mach-O 64 and ad-hoc code signatures
- `pe.stelc` — PE32 / PE32+
- `dwarf_line.stelc` — DWARF line tables
- `symbols.stelc` — symbol tables, build IDs, offset-to-vaddr, and line lookup
- `x86_isa_scan.stelc` — x86-64 instruction scanning
- `endian.stelc`, `patch.stelc` — endian helpers and binary patching

## Tests

```sh
stelc check pkg/binfmt/
stelc test pkg/binfmt/
```
