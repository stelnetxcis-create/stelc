# abi

`@derive(abi.C, abi.Metal, abi.Wgsl, abi.Hlsl)` layout calculation and prototype/header generation for C11, Metal, WGSL, and HLSL. Pure Stelc (`caps: []`, no C sources).

## Files

- `bridge_derive.stelc`, `crossing.stelc` — derive expansion and ABI crossing checks
- `c_header.stelc`, `c_layout.stelc`, `c_names.stelc`, `c_proto.stelc` — C11 layout, naming, prototypes, and header emission
- `shader_decl.stelc`, `type_spell.stelc` — shader buffer/struct declarations and type spelling

## Tests

```sh
stelc check pkg/abi/
stelc test pkg/abi/
```
