# Stelc for Sublime Text

Syntax highlighting (`source.stelc`) for `.stelc` files in Sublime Text (and TextMate), generated from [`editors/textmate/stelc.tmLanguage.json`](../textmate/stelc.tmLanguage.json) as a legacy `.tmLanguage` XML plist with `fileTypes: ["stelc"]`.

Language server support (`stelc lsp`) is planned for a follow-up release; this directory provides syntax highlighting only.

## Install

Copy or symlink `stelc.tmLanguage` into your Sublime Text `Packages/User/` folder:

- **macOS:** `~/Library/Application Support/Sublime Text/Packages/User/`
- **Linux:** `~/.config/sublime-text/Packages/User/`
- **Windows:** `%APPDATA%\Sublime Text\Packages\User\`

For example, from the repository root on macOS:

```sh
mkdir -p "$HOME/Library/Application Support/Sublime Text/Packages/User"
ln -sf "$(pwd)/editors/sublime/stelc.tmLanguage" \
  "$HOME/Library/Application Support/Sublime Text/Packages/User/Stelc.tmLanguage"
```

Open any `.stelc` file and Sublime Text selects **Stelc** automatically.

## Regenerating

`editors/textmate/stelc.tmLanguage.json` is the single authoring copy. Whenever you edit it, regenerate `editors/sublime/stelc.tmLanguage` (dropping `$schema` and inserting `fileTypes: ["stelc"]` after `scopeName`) and verify with `stelc test -k 'editor drift' compiler/syntax/editor_drift_tests.stelc` (and `plutil -lint editors/sublime/stelc.tmLanguage` on macOS):

```sh
python3 -c '
import json, plistlib
src = json.load(open("editors/textmate/stelc.tmLanguage.json", encoding="utf-8"))
out = {}
for k, v in src.items():
    if k == "$schema": continue
    out[k] = v
    if k == "scopeName": out["fileTypes"] = ["stelc"]
open("editors/sublime/stelc.tmLanguage", "wb").write(plistlib.dumps(out, fmt=plistlib.FMT_XML, sort_keys=False))
'
```
