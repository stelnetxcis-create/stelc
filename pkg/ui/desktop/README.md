# ui.desktop

Optional desktop integration sibling package (`namespace ui.desktop`; `caps: []`) providing native file dialogs, dock badge updates, scheme-validated external URL opening, file-manager reveal, bundle-guarded user notifications (with dismissal), clipboard file-URL/PNG access, and the pure-Stelc `CredentialHost` credential-storage service. Kept separate from `pkg/ui` so web, mobile, headless, and overlay callers do not pull in desktop frameworks.

## Key files

- `package.stelc` — package manifest and per-OS FFI link rules
- `desktop.stelc` — public desktop integration API
- `system.stelc` — native `Host.Live` layer over `desktop_abi.h` (short-circuits to `Unsupported` on WebAssembly)
- `memory.stelc` — deterministic in-memory `Host.Memory` test double and `MemoryDesktopCtrl`
- `cred.stelc` — pure-Stelc `CredentialHost` service and deterministic in-memory `CredentialHost.Memory` / `MemoryCredentialCtrl` test double
- `cred_darwin.stelc` — native Darwin Keychain `CredentialHost.Live` layer over `KeychainSys` (fails `CredentialError.Unsupported` on non-Darwin targets)
- `darwin/` — Darwin Keychain shim (`keychain_darwin.h`, `keychain_darwin.m`; linked on macOS with `Foundation` and `Security`)
- `desktop_abi.h`, `desktop_stub.c` — C ABI header and `Unsupported` stub linked on Linux
- `mac/` — macOS implementation (`desktop_mac.m`) and native test files (`desktop_mac_test_hooks.h`, `desktop_mac_tests.m`)
- `win/` — Windows C23 Win32/COM implementation (`desktop_win.c`; dock badges and notifications return `Unsupported`)
- `desktop_tests.stelc`, `cred_tests.stelc`, `cred_darwin_tests.stelc` — unit tests

## Check & test

```sh
stelc check pkg/ui/desktop/
stelc test pkg/ui/desktop/
```
