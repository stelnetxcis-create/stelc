# ui.handoff

Pure, zero-FFI versioned state-record codec (`BUI1` framing) and resident motion-sample handoff (`namespace ui.handoff`; `caps: []`). Only reloadable application data crosses the codec; the host keeps windows, documents, input sessions, and motion tracks alive across images.

## Key files

- `package.stelc` — package manifest
- `contract.stelc` — public `Writer`, `Reader`, `Buf`, `Value`, `DecodeError`, `MorphSnapshot`, and `resume` API
- `handoff.stelc` — framing offsets, kind widths, and field-walk codec internals
- `handoff_tests.stelc` — unit tests

## Check & test

```sh
stelc check pkg/ui/handoff/
stelc test pkg/ui/handoff/
```
