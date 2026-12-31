# blood-simple

Zero-bloat, fast, dead-simple static publishing in Blood.

`blood-simple` is a standalone, single-binary static site generator for personal technical blogs written in pure Blood (`0.0.28`). It compiles TOML-configured Markdown sites into deterministic, zero-JS static HTML, CSS, Atom 1.0 & RSS 2.0 feeds, and sitemaps with zero external dependencies and zero C FFI.

## Architecture

- **`pkg/core` (`blood_simple.core`, `caps: []`)**: Pure transformations—TOML parsing, Markdown + GFM + footnotes + TOC, build-time syntax highlighting, minimal auto-escaping HTML templates, routing, tags/series, and feed/sitemap generation. Zero host capabilities, zero FFI, 100% VM-testable and verdict-cached.
- **`app/` (`blood-simple`, `caps: [.Fs, .Net, .Stdio, .Clock, .Env]`)**: Thin CLI (`init`, `build`, `serve`, `new`), safe filesystem I/O, and a zero-FFI local HTTP/1.1 + SSE live-reload server.

See [specs/0001-blood-simple-v01.md](specs/0001-blood-simple-v01.md) for the v0.1 specification.

## Development

```sh
nix develop
blood check
blood lint
blood lint --dead
blood test pkg/core --engine vm
blood test
blood build blood_simple.main -o build/blood-simple --offline
```

Full offline verification via Nix:

```sh
nix flake check -L
nix build -L
```

## License

MIT — see [LICENSE](LICENSE).
