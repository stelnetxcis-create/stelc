# ui.tokens

Zero-C, zero-FFI shared UI tokens, key vocabulary, cell-lane layout constants, whole-cell `Area`, and grapheme-aware text wrapping/truncation (`namespace ui.tokens`; `caps: []`). Shared across `pkg/ui`, `pkg/terminal`, and `pkg/tui`.

## Key files

- `package.stelc` — package manifest
- `keys.stelc` - shared `KEY_*` and `MOD_*` tables
- `cell_bits.stelc`, `area.stelc` — packed 16-byte terminal cell-lane constants, SGR/color bits, and whole-cell `Area`
- `kitty.stelc` - shared Kitty Unicode placeholder (`KITTY_PLACEHOLDER`), `KITTY_DIACRITIC_COUNT`, and 297-entry diacritic lookup (`kitty_diacritic_index`)
- `pt64.stelc` — signed fixed-point `1/64` pt `Pt64` coordinates and dimensions
- `theme.stelc`, `spec.stelc` - surface/ink roles, `TokColor` and `FontSlot`, flat design-scale
  constants, and WCAG 2.1 contrast helpers
- `bidi.stelc`, `measure.stelc`, `text.stelc`, `rich_text.stelc` — UAX #9 bidi classes, cluster-boundary truncation, grapheme/width-aware wrapping, and `Pt64` rich-text layout
- `*_tests.stelc` — unit tests (`pt64_tests.stelc`, `rich_text_tests.stelc`, `spec_tests.stelc`, `text_tests.stelc`, `theme_tests.stelc`, `tokens_tests.stelc`)

## Check & test

```sh
stelc check pkg/ui/tokens/
stelc test pkg/ui/tokens/
```
