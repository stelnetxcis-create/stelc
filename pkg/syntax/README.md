# syntax

Zero-C, zero-allocation line-oriented syntax lexer (`namespace syntax`) for 13 languages: Stelc, Rust, Swift, Kotlin, TypeScript/JS, Python, Shell, JSON, C, SQL, YAML/TOML, Diff, and plain text.

## Key exports (`syntax.stelc`)

- `Lang`, `Tone`, `Run`, `Span` — language tags, highlight tones, and token spans
- `State`, `Lexer` — incremental line-oriented lexer state

## Tests

```sh
stelc check pkg/syntax/
stelc test pkg/syntax/
```

Use `start("generic")` for unlabeled code when a caller wants common keywords, quoted strings, numbers, and both `//` and `#` comments. Unknown names and empty hints still select plain text.
