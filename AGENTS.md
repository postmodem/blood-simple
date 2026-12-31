# blood-simple — Technical Working Rules

## Workspace Architecture

`blood-simple` is a zero-dependency (`std`-only), zero-FFI Blood `0.0.28` workspace split strictly at the capability boundary:

- `pkg/core` (`Package { name: "blood_simple.core", caps: [] }`): zero host capabilities and zero FFI. Owns all pure site-generation transforms (`SiteInput` -> `BuildOutput`): TOML parsing, Markdown + GFM + footnotes + TOC, build-time syntax highlighting, auto-escaping HTML templates, routing, taxonomies, and Atom/RSS/sitemap generation. Keeping `pkg/core` pure (`caps: []`) enforces isolation at compile time and keeps VM tests verdict-cached.
- `app` (`Package { name: "blood-simple", entry: "blood_simple.main", caps: [.Fs, .Net, .Stdio, .Clock, .Env] }`): thin host shell owning CLI dispatch (`cli.run_as`, no `.Process`), filesystem I/O, and the local HTTP/1.1 + SSE live-reload server (`serve`). Only `serve` functions may declare `needs { std.sys.Net, std.sys.Poll, std.sys.Dns }`.

## Blood Workflow

- Consult the compiler's built-in guides when checking syntax, ownership, effects, stdlib APIs, or idioms (`blood guide overview`, `std`, `style`, `naming`, `ownership`, `effects`, `testing`, `traps`, `packages`).
- Inspect symbols with `blood map [--sig] <path>` and `blood show [--sig] <symbol>`.
- Inner loop: `blood test pkg/core --engine vm` (verdict-cached), `blood test -k <substr>`, `blood check`.
- Finish gate:
  1. `blood check`
  2. `blood lint` (zero warnings, with `blood-lint.json` `{"lexicon": true}`)
  3. `blood lint --dead`
  4. `blood test pkg/core --engine vm`
  5. `blood test`
  6. `blood build blood_simple.main -o build/blood-simple --offline`
  7. `nix flake check -L`

## Code & Safety Invariants

- Never widen `pkg/core` `caps` beyond `[]`, never add external dependencies or C FFI, and never call `str.clear()` in `pkg/core` (which taints pure VM tests to `HostEffectful`).
- Mark exported symbols and fields `pub` and internal helpers `priv fn` (never bare `fn`); keep cross-file test helpers prefixed with `assert_`, `expect_`, `check_`, or `verify_`.
- Use `std.time.parse_date` / `std.time.parse_rfc3339` (not direct refined `Month`/`Day` constructors), checked/saturating arithmetic, validated UTF-8 slice boundaries, and borrowing collection APIs (`get_view`, `for_each`, `into_entries`, `Vec.append_move`).
- Write generated output files via `std.sys.Fs.open(..., std.sys.OpenHow.Truncate)` + `defer std.sys.Fs.close_quiet(move fd)` + `std.sys.Fs.write_all` (not `std.sys.Fs.write`, which creates `0600` files with per-file `fsync`).
- Never set `LD_LIBRARY_PATH` in Nix flakes or wrappers.
