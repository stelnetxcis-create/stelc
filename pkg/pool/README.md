# pool

Generic, bounded, linear-safe resource pools (`Pool` and `KeyedPool`) with LIFO idle reuse, idle TTL and max-lifetime expiration, linear checkout tickets, and empty-bucket pruning. Pure Stelc with no FFI and no capabilities (`caps: []`).

## Files

- `pool.stelc` — single-key `Pool`
- `keyed.stelc` — multi-key `KeyedPool`
- `types.stelc` — shared configuration and ticket types

## Tests

```sh
stelc check pkg/pool/
stelc test pkg/pool/
```
