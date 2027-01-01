# core

Relocatable workspace member (`namespace stelc_core`) providing shared value types and content-addressed helpers for assets, snapshots, caching, identity, and queries. Consumers can mount this directory under any name.

## Files

- `assets.stelc` — relative UTF-8 asset paths and namespace path mapping
- `cache.stelc`, `store.stelc` — content-addressed digests and storage helpers
- `identity.stelc`, `query.stelc`, `snapshot.stelc` — identifiers, queries, and snapshot records

## Tests

```sh
stelc check pkg/core/
stelc test pkg/core/
```
