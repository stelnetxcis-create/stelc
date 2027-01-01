# ui.doc

Pure, zero-FFI committed UTF-8 document shared by independent editor sessions (`namespace ui.doc`; `caps: []`). Marked text, fonts, hit testing, and OS editing policies live outside this package.

## Key files

- `package.stelc` — package manifest
- `contract.stelc` — public `Document`, `EditorSession`, `Selection`, `ByteSpan`, `Edge`, `Edit`, `EditDelta`, `HistoryLimit`, and `remap_span` API
- `doc.stelc` — committed splice storage and undo/redo replay internals
- `limit.stelc` - grapheme-safe `LengthLimit` and `LengthLimit.Unit` helpers
- `doc_tests.stelc`, `limit_tests.stelc` - unit and property tests

## Check & test

```sh
stelc check pkg/ui/doc/
stelc test pkg/ui/doc/
```
