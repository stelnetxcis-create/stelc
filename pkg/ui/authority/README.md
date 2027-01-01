# ui.authority

Pure, zero-FFI kernel for synchronous control lifetimes, displayed input routes, and request admission (`namespace ui.authority`; `caps: []`). Keeps resident input addresses independent of declaration order and code images across windows and frames.

## Key files

- `package.stelc` — package manifest
- `contract.stelc` — public contract types (`ControlRegistry`, `DisplayedLatch`, `Owner`, `Target`, `Right`, `Ticket`, `RouteTable`)
- `authority.stelc` — `Registry` and `Pipeline` state backing owner lifetimes and request tickets
- `picking.stelc` — region picking (`pick_region`, `pick_region_below`), control/field lookup, and `check_right`
- `authority_tests.stelc` — unit tests

## Check & test

```sh
stelc check pkg/ui/authority/
stelc test pkg/ui/authority/
```
