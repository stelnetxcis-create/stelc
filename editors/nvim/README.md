# Stelc for Neovim

Filetype detection (`.stelc` -> `stelc`), indentation and comment settings for Neovim 0.10+, and setup
instructions for Tree-sitter highlighting and folds and for the `stelc lsp` language server (both need
Neovim 0.11+).

## 1. Install: filetype detection and indentation

If you followed an earlier version of this page, first delete the `highlights.scm` and `indents.scm` it put into `~/.config/nvim/queries/stelc/`: they were made for Zed.

### With `lazy.nvim` (local checkout)

```lua
{
  dir = "/path/to/stelc/editors/nvim",
  name = "stelc.nvim",
}
```

### With `lazy.nvim` (from GitHub)

```lua
{
  "stelnetxcis-create/stelc",
  lazy = false,
  config = function(plugin)
    vim.opt.rtp:append(plugin.dir .. "/editors/nvim")
    vim.cmd("runtime! ftdetect/stelc.lua")
  end,
}
```

### Manual (without a plugin manager)

From a checkout of this repository:

```sh
mkdir -p ~/.config/nvim
cd editors/nvim && cp -r ftdetect ftplugin indent lua queries ~/.config/nvim/
```

### What you get

A new line, `=` and `gg=G` put a line four spaces in from the line that opened the bracket around it,
and four more if it goes on with the statement above it. That works in a function you haven't finished,
and needs no parser. Text in a string keeps its spaces and tabs, but Neovim's `=` empties lines that
hold nothing else, in a string too.

`gc` toggles `//` comments, and `gq` wraps `//` and `///` comments.

## 2. Tree-sitter: highlighting and folds

Neovim 0.10 can't load this parser: it uses Tree-sitter ABI 15, and 0.10 reads only 13 and 14.

The queries for both come with the files above, in `queries/stelc/`. If your setup has `queries = "queries"` from an earlier version of this page, run `:TSUninstall stelc` first: that line installed the ones for Zed.

### Install the parser

Register `https://github.com/stelnetxcis-create/tree-sitter-stelc` with `nvim-treesitter`: that mirror repository holds the pre-generated `src/parser.c` alongside `src/scanner.c`. (If you point at a local `editors/tree-sitter/` checkout instead, `src/parser.c` is gitignored and can be regenerated locally with `npx tree-sitter generate`.)

`nvim-treesitter` (`main` branch, Neovim 0.12+):

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").stelc = {
      install_info = { url = "https://github.com/stelnetxcis-create/tree-sitter-stelc" },
    }
  end,
})
```

`nvim-treesitter` (`master` branch, Neovim 0.11):

```lua
local parser_config = require("nvim-treesitter.parsers").get_parser_configs()
parser_config.stelc = {
  install_info = {
    url = "https://github.com/stelnetxcis-create/tree-sitter-stelc",
    branch = "main",
    files = { "src/parser.c", "src/scanner.c" },
    generate_requires_npm = false,
    requires_generate_from_grammar = false,
  },
  filetype = "stelc",
}
```

To build from a local `editors/tree-sitter/` checkout, first run `npx tree-sitter generate` there and replace `url` with `path = "/path/to/stelc/editors/tree-sitter"` (`main`) or `url = "/path/to/stelc/editors/tree-sitter"` (`master`).

Then run `:TSInstall stelc` inside Neovim.

### Turn them on

Neovim starts neither by itself. In `init.lua`:

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "stelc",
  callback = function()
    vim.treesitter.start()
    vim.wo[0][0].foldmethod = "expr"
    vim.wo[0][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
    vim.wo[0][0].foldlevel = 99 -- open until you close them
  end,
})
```

## 3. Language server (`stelc lsp`)

`stelc lsp` runs over stdio. With Neovim 0.11+ and `stelc` on `PATH`, add this to `init.lua`:

```lua
vim.lsp.config("stelc", {
  cmd = { "stelc", "lsp" },
  filetypes = { "stelc" },
  root_dir = function(bufnr, on_dir)
    local name = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.fs.root(name, "workspace.stelc")
      or vim.fs.root(name, "package.stelc")
      or vim.fs.root(name, ".git")
    if root then
      on_dir(root)
    end
  end,
})
vim.lsp.enable("stelc")
```

Checking `workspace.stelc` before `package.stelc` attaches workspace members at the workspace root.

The server publishes diagnostics and advertises document sync (open, close, save, full-text change),
hover, go-to-definition, document symbols, workspace symbols, and folding ranges. It is read-only
today: completion, formatting (`vim.lsp.buf.format()`), rename, and references are not supported
yet.
