# Stelc docs

For people working on Stelc itself. To learn or use the language, start with [`stelc guide`](guide/README.md) or the [Stelc skill](../skills/stelc/SKILL.md). To set up your editor, see [`editors/`](../editors/README.md).

| Page | Covers |
| --- | --- |
| [`compiler-workflow.md`](compiler-workflow.md) | Changing `compiler/`, `std/` or `pkg/`: edit, test, lint and build |
| [`style.md`](style.md) | House style, naming, folders, visibility, APIs, build DSLs and lint |
| [`invariants.md`](invariants.md) | Architecture invariants, canonical owners and the PR review checklist |
| [`pkg/ui`](../pkg/ui/README.md) and [`pkg/tui`](../pkg/tui/README.md) | Building native windows and terminal UIs |
| [`stelc-defaults.md`](stelc-defaults.md) | Runtime and `std` defaults, what each one trades away and how to override it |
| [`features/ownership-spec.md`](features/ownership-spec.md) | The sixteen ownership rules, with programs the checker accepts and refuses |
| [`releasing.md`](releasing.md) | Releasing the compiler and the command-line tools |
| [`targets.md`](targets.md) | Supported `--target` values, outputs and status |
| [`windows-bootstrap.md`](windows-bootstrap.md) | Building Stelc on Windows |
| [TLS audit onboarding](../pkg/tls/tls-audit-onboarding.md) | Reviewing `pkg/tls` and `std.crypto` |
