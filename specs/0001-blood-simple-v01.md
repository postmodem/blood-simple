# Spec 0001: `blood-simple` v0.1

Zero-bloat, fast, dead-simple static publishing in Blood.

`blood-simple` is a standalone, single-binary static site generator for personal technical blogs written in pure Blood (`0.0.28`). It compiles TOML-configured Markdown sites into deterministic, zero-JS static HTML, CSS, Atom/RSS feeds, and sitemaps with zero external dependencies and zero C FFI.

---

## 1. Goals and Non-Goals

### Goals
- **Pure, verifiable core:** Isolate all parsing, rendering, routing, syntax highlighting, and feed generation in `pkg/core` with `caps: []` (zero host access, zero FFI, 100% VM-testable and verdict-cached).
- **Zero-JS reading pages:** `blood-simple build` and all built-in default templates and Markdown output (under default `allow_raw_html = false`) emit semantic HTML and CSS with zero client-side JavaScript and zero inline `style=` attributes.
- **Decoupled theming:** Keep HTML markup semantic, class-minimal, and free of inline styles; separate visual tokens (`static/tokens.css`), layout styles (`static/style.css`), partial hooks, and template overrides.
- **Fast, deterministic builds:** Byte-identical output across repeated runs on the same input snapshot regardless of filesystem traversal order.
- **Reproducible single binary:** Zero external Blood dependencies (`std`-only), zero C FFI, and a self-contained Nix flake (`packages`, `checks`, `devShells`) with offline verification.

### Non-Goals (v0.1)
- JavaScript bundlers, CSS preprocessors (Sass/Tailwind), or image transcoding pipelines.
- Arbitrary user-defined taxonomies, pagination, client-side search indexes, or JSON Feed.
- TLS termination or production HTTP serving in `blood-simple serve`.
- YAML frontmatter, third-party SSG importers, or MDX/interactive islands.

---

## 2. Foundational Choices vs. Deferrable Features

### Foundational (Locked in v0.1)
These shape the user-facing contract and on-disk formats and remain stable across minor releases:

1. **Pure-core / thin-shell architecture:** `pkg/core` takes an immutable in-memory `SiteInput` snapshot and `BuildOptions` and produces a deterministic `BuildOutput` (`path -> bytes`) with `caps: []`. `app/` owns all filesystem, network, clock, stdio, and environment I/O.
2. **TOML-only configuration and frontmatter:** `site.toml` at site root; `+++` delimited TOML frontmatter at the top of Markdown content files.
3. **Directory layout and clean URLs:** `content/posts/` (configurable via `posts_dir`), `content/*.md` standalone pages (configurable via `pages_dir`), `templates/`, `static/`, and clean directory-style output URLs (defaulting to `/posts/<slug>/`, `/<page>/`, `/tags/<slug>/`, `/series/<slug>/`).
4. **Decoupled styling & template surface:** Auto-escaping minimal template engine (`{{ }}`, `{{ | raw }}`, `{% if %}`, `{% for %}`, `{% include %}`) with built-in semantic default templates, CSS custom-property token separation (`tokens.css` / `style.css`), and semantic syntax classes (`tok-*`).
5. **Feed identity stability:** Stable, permanent entry `<id>`/`<guid>` derivation and AST-level URL absolutization in Atom 1.0 (`atom.xml`) and RSS 2.0 (`rss.xml`).
6. **Zero-JS build invariant:** `blood-simple build` never injects scripts; live-reload script injection exists exclusively in memory during `blood-simple serve`.

### Deferrable (Planned for v0.2+)
- Additional frontmatter formats or migration importers.
- Post list pagination and configurable permalink patterns.
- Arbitrary custom taxonomies beyond `tags` and `series`.
- JSON Feed (`feed.json`) and OpenGraph/social card image generation.
- Incremental/parallel rebuilds and asset content-hash fingerprinting.
- Watch-based OS file notifications as an optional backend behind `serve`.
- Additional syntax-highlighting language lexers and theme packs.

---

## 3. Workspace and Capability Architecture

### Workspace Layout

```text
blood-simple/
├── workspace.blood
├── blood-lint.json             # {"lexicon": true}
├── flake.nix
├── flake.lock
├── specs/
│   └── 0001-blood-simple-v01.md
├── pkg/
│   └── core/
│       ├── package.blood       # name: "blood_simple.core", caps: []
│       └── src/
│           ├── core.blood      # Public API: SiteInput, BuildOptions, BuildOutput, Error, build_site
│           ├── toml.blood      # Strict TOML parser (site.toml + frontmatter)
│           ├── markdown.blood  # CommonMark + GFM + footnotes + TOC + HTML emit
│           ├── syntax.blood    # Pure-Blood build-time syntax tokenizer
│           ├── template.blood  # Minimal auto-escaping HTML template engine
│           ├── defaults.blood  # Built-in semantic HTML templates & starter files
│           ├── feeds.blood     # Atom 1.0, RSS 2.0, sitemap.xml emitters
│           ├── route.blood     # Content discovery, filename parsing, routing, sorting
│           ├── escape.blood    # HTML, XML, attribute, URL, and TOML escaping helpers
│           └── *_tests.blood   # VM unit & seeded std.Tape property tests
└── app/
    ├── package.blood           # name: "blood-simple", entry: "blood_simple.main"
    └── src/
        ├── main.blood          # CLI entrypoint (@derive(cli.Command), cli.run_as)
        ├── io.blood            # SiteInput loading & clean BuildOutput writing
        ├── serve.blood         # Local HTTP/1.1 + SSE live-reload server
        ├── scaffold.blood      # `init` and `new` file generation
        └── *_tests.blood       # Native MemFs / Clock.Test / Stdio.Capture / Env.Test / serve tests
```

### Manifests and Capability Boundary

`workspace.blood`:
```blood
Workspace {
    members: ["pkg/core", "app"]
    toolchain: "0.0.28"
}
```

`pkg/core/package.blood`:
```blood
Package {
    name: "blood_simple.core"
    version: "0.1.0"
    caps: []
}
```

`app/package.blood`:
```blood
Package {
    name: "blood-simple"
    version: "0.1.0"
    entry: "blood_simple.main"
    caps: [.Fs, .Net, .Stdio, .Clock, .Env]
    deps: [
        Dep { name: "blood_simple.core", caps: [] }
    ]
}
```

### Core Data Model & Error Contract (`blood_simple.core`)
- **Inputs & options:**
  - `pub struct SourceFile { pub path: str, pub bytes: Vec<u8> }`
  - `pub struct SiteInput { pub config_toml: str, pub posts: Vec<SourceFile>, pub pages: Vec<SourceFile>, pub templates: Vec<SourceFile>, pub static_files: Vec<SourceFile> }`
  - `pub struct BuildOptions { pub include_drafts: bool = false, pub base_url_override: Option<str> = .None }`
  - `pub struct BuildOutput { pub files: std.OrderedMap<str, Vec<u8>>, pub post_count: u64, pub page_count: u64, pub tag_count: u64, pub series_count: u64 }`
- **Errors:** `pub struct Error { pub kind: Error.Kind, pub path: str, pub line: u64, pub message: str }` implementing `std.Show` (formats `path:line: message`, or `path: message` when `line == 0`), with `Error.Kind` variants `Toml`, `Config`, `Frontmatter`, `RouteCollision`, `InvalidSlug`, `Template`, `InvalidUtf8`, `PathEscape`, `NestingLimit`, and `BudgetExceeded`. Entrypoint: `pub fn build_site(input: SiteInput, options: BuildOptions) -> BuildOutput fails { Error }`.
- **Typed domain variants (no impossible states):**
  - `FeedId`: `enum FeedId { Permalink(str), Custom(str) }` so RSS 2.0 `isPermaLink="true|false"` is derived exhaustively from the variant.
  - `PostDate`: `enum PostDate { DateOnly(std.time.Date), Instant(std.time.DateTime) }` (UTC-normalized `DateTime` for RFC 3339 inputs) so date-only and timestamp formatting (`std.time.format_date` / `std.time.format_datetime_utc`) are exact across years `0000–9999`.
  - In `app/serve.blood`: connection lifecycle is an enum `ConnState { ReadingRequest, WritingResponse, SseClient }`.

### Invariants
- Neither package declares `ffi` or external dependencies (`std`-only).
- `pkg/core` sets `caps: []` explicitly; no function in `pkg/core` may `needs` or `provide` any host service.
- `blood_simple.main` (in `app/src/main.blood`) has signature `pub fn main() -> u8` (no `needs` row; returns exit status directly, never `std.os.exit`) and wraps dispatch in `provide { std.sys.Host } { ... }`, which charges capabilities lazily and is bounded statically by `app/package.blood`'s `caps`.
- Because `app/package.blood` omits `.Process`, CLI dispatch uses `cli.run_as<Cli>("blood-simple", "0.1.0") { ... }` (or `cli.parse<Cli>(std.os.args())` + `cli.report(move u)`), requiring only `std.sys.Env` and `std.sys.Stdio`—never `cli.run` or `cli.parse_self`.
- **Effect-level least privilege in `app/`:** Only `serve` functions declare `needs { std.sys.Net, std.sys.Poll, std.sys.Dns }`; `init`, `new`, and `build` declare only `needs { std.sys.Fs, std.sys.Clock, std.sys.Stdio, std.sys.Env }` so CLI commands are testable against `std.sys.MemFs`, `std.sys.Clock.Test`, `std.sys.Stdio.Capture`, and `std.sys.Env.Test` without touching real disk. Environment variables are never passed into `pkg/core` or embedded in `BuildOutput`.
- **Visibility & lint hygiene:** Every exported API item and field is explicitly `pub` and wired from `app/`; all internal helpers are `priv fn` free functions (never bare `fn`, and never `priv` associated methods when called from sibling `*_tests.blood` files) so `blood lint` (with `blood-lint.json` `{"lexicon": true}`) and `blood lint --dead` pass cleanly. Cross-file test helpers use `assert_`, `expect_`, `check_`, or `verify_` prefixes.

---

## 4. Site Layout, Configuration, and Routing

### Default Site Tree

```text
my-blog/
├── site.toml
├── content/
│   ├── about.md
│   └── posts/
│       └── 2026-01-15-hello-world.md
├── templates/                  # Optional; missing files fall back to built-in defaults
│   ├── base.html
│   ├── home.html
│   ├── post.html
│   ├── page.html
│   ├── tag.html
│   ├── tags.html
│   ├── series.html
│   ├── 404.html
│   └── partials/
│       ├── head.html
│       ├── header.html
│       └── footer.html
├── static/                     # Copied verbatim to output root
│   ├── tokens.css
│   └── style.css
└── dist/                       # Default build output directory
```

### `site.toml` Schema

```toml
title = "Site Title"                 # Required non-empty string
description = ""                     # Optional; default ""
base_url = "https://example.com"     # Required; validated via std.url, trailing / stripped
language = "en"                      # Optional; default "en"
author = ""                          # Optional; default ""
posts_dir = "content/posts"          # Optional; default "content/posts"
pages_dir = "content"                # Optional; default "content" (direct *.md children)
output_dir = "dist"                  # Optional; default "dist"
allow_raw_html = false               # Optional; default false (controls raw HTML in Markdown)
generate_atom = true                 # Optional; default true -> /atom.xml
generate_rss = true                  # Optional; default true -> /rss.xml
generate_sitemap = true              # Optional; default true -> /sitemap.xml
feed_limit = 20                      # Optional; default 20 (0 = include all published posts)

[[nav]]                              # Optional ordered navigation links (defaults to [])
label = "Posts"
href = "/"

[[nav]]
label = "About"
href = "/about/"

[extra]                              # Optional flat key-value site metadata
```

**Validation rules:**
- `title` and `base_url` are required non-empty strings.
- `base_url` is parsed and validated via `std.url`: scheme must be `http` or `https`, host must be non-empty, and userinfo (`user:pass@`), query (`?`), fragment (`#`), whitespace, and ASCII control characters (`0x00–0x1F`, `0x7F`) are rejected. Trailing `/` characters are stripped internally so URL joins are canonical. The normalized path component of `base_url` (`""` for origin-only URLs, or `"/subpath"` for subpath deployments) is exposed to templates as `site.base_path`. All generated internal route `url` values (`post.url`, `page.url`, `tag.url`, `series.url`) are prefixed with `site.base_path` (e.g. `<base_path>/posts/<slug>/`). During `blood-simple serve`, the server overrides `base_url` to `http://<host>:<port>` (with IPv6 literals bracketed as `http://[<host>]:<port>`, validating `--host` as IPv4, IPv6, or RFC 1123 hostname) unless `--base-url` is explicitly passed (validated by the same rule).
- `feed_limit` must be `>= 0` (`0` includes all published posts; positive `N` truncates both `atom.xml` and `rss.xml` to the first `N` published posts in descending post order, and does not affect `sitemap.xml` or HTML views).
- Each `[[nav]]` table requires non-empty string fields `label` and `href`, rejects unknown keys, and validates `href` against the safe-link URL allowlist (Section 6).
- `[extra]` accepts flat key-value pairs of strings, booleans, 64-bit integers, dates/timestamps, and arrays of those scalar values; nested subtables under `[extra]` fail validation with `site.toml:line: message`.
- Unknown top-level keys outside `[extra]` fail the build with `site.toml:line: message`.

### Content Discovery and Filename Parsing

1. **Directory validation:** `posts_dir`, `pages_dir`, and `output_dir` in `site.toml` must be normalized relative paths strictly inside `site_root` (no leading `/`, no `..`, no `\`, no NUL). `posts_dir` and `pages_dir` must not be identical, and `pages_dir` must not be a subdirectory of `posts_dir`.
2. **Posts (`posts_dir`, default `content/posts`):**
   - Discovers `*.md` files directly under `posts_dir` and nested subdirectories, excluding any file or subdirectory whose path component *relative to `posts_dir`* starts with `.` or `_`. Subdirectory names under `posts_dir` are organizational only and do not appear in generated URLs.
   - **Date-prefixed filenames:** If a post filename starts with a 10-byte `YYYY-MM-DD` prefix followed by `-<slug>.md` where `std.time.parse_date(prefix)` succeeds (failing `std.Malformed` cleanly without constructing refined `std.time.Month`/`Day` values directly), the parsed `std.time.Date` and `<slug>` act as defaults whenever frontmatter omits `date` or `slug`.
   - Otherwise, the filename stem (without `.md`) is the default `slug`, and `date` must be provided in frontmatter.
3. **Standalone Pages (`pages_dir`, default `content`):**
   - Discovers `*.md` files directly under `pages_dir` (non-recursive; excluding files whose name starts with `.` or `_`).
   - Default `slug` is the filename stem (e.g. `content/about.md` -> slug `"about"`).
   - Reserved slugs (`posts`, `tags`, `series`, `index`, `404`, `atom.xml`, `rss.xml`, `sitemap.xml`) fail validation with a clear diagnostic.
4. **Drafts:**
   - Posts or pages with `draft = true` are excluded from `blood-simple build` unless `--drafts` is passed.
   - `blood-simple serve` includes drafts by default (disable via `--no-drafts`).
   - Draft filtering runs before routing, `prev_post`/`next_post` linking, taxonomy indexing (`tags`, `series`), feed generation, and sitemap emission; tags or series referenced only by excluded drafts do not generate pages or appear in `tags/index.html` or `sitemap.xml`.
5. **Static Assets (`static/`):**
   - All files under `static/` whose relative path components do not start with `.` are copied verbatim to the output root preserving relative paths (skipping any file or directory starting with `.` so `.git/`, `.DS_Store`, or `.env` are never published, while `_`-prefixed host config files such as `_headers` or `_redirects` pass through verbatim).

### URL & Output Path Mapping

All routes use clean directory URLs with trailing slashes (except root files):

| Route | Output File | Notes |
|---|---|---|
| Home | `index.html` | Lists published posts (newest first) |
| Post | `posts/<slug>/index.html` | Canonical URL `<base_url>/posts/<slug>/` |
| Page | `<slug>/index.html` | Canonical URL `<base_url>/<slug>/` |
| Tags index | `tags/index.html` | Always emitted; all tags sorted ascending byte-lexicographically by `slug` with post counts |
| Tag page | `tags/<tag-slug>/index.html` | Posts with tag, newest first |
| Series overview | `series/<series-slug>/index.html` | Posts in series in reading order |
| Atom 1.0 feed | `atom.xml` | Emitted when `generate_atom = true` |
| RSS 2.0 feed | `rss.xml` | Emitted when `generate_rss = true` |
| Sitemap | `sitemap.xml` | Emitted when `generate_sitemap = true` |
| Not Found | `404.html` | Always emitted |

No `series/index.html` overview is emitted in v0.1, though the `series` page slug remains reserved.

**Collision detection:** `pkg/core` rejects both exact output path collisions and file-vs-directory prefix collisions (e.g. `static/about` colliding with `about/index.html`) with a deterministic diagnostic naming both sources in lexicographical path order.

**Slug normalization:**
- Explicit post/page slugs must match `[a-z0-9]+(?:-[a-z0-9]+)*` (invalid explicit slugs fail validation; filename-derived slugs are ASCII-lowercased and contiguous non-alphanumeric runs collapsed to `-`, failing if empty).
- Tag and series slugs are derived identically (`"Blood Lang"` -> `"blood-lang"`, failing if empty). Two tags or series with distinct display names that normalize to the same slug fail the build with a clear collision diagnostic. Duplicate tag entries within a single post with identical spelling are deduplicated; `post.tags` is sorted ascending byte-lexicographically by `slug`.

**Deterministic post ordering and date normalization:**
- Every post `date` (and optional `updated`) is normalized to a UTC instant: date-only `YYYY-MM-DD` values represent `YYYY-MM-DDT00:00:00Z`, and RFC 3339 timestamps with numeric offsets are converted to UTC. `post.date` formats the normalized UTC calendar date (`YYYY-MM-DD`), and `post.date_rfc3339` formats the normalized UTC instant (`YYYY-MM-DDTHH:MM:SSZ`).
- Published posts sort by normalized `date` UTC instant descending (newest first), breaking ties by `slug` byte-lexicographically ascending.
- Series posts sort ascending by `(series_order ?? std.u64.MAX, date_utc, slug)`. `series_order` must be `>= 1` (validated before `.to_u64()` conversion) and fails validation if specified without `series`.

---

## 5. TOML Frontmatter and Parser Subset

### Frontmatter Delimiting
Content files begin with `+++` on line 1 (allowing optional UTF-8 BOM and `\r\n` normalization), followed by TOML lines, closed by `+++` on its own line (allowing optional trailing spaces/tabs before the line ending). Delimiter detection scans line-by-line; a bare `+++` line terminates frontmatter. Missing closing delimiter or malformed TOML fails the build with `file:line: message`. Frontmatter is required for posts and pages in v0.1.

### Supported TOML Subset (Shared by `site.toml` and Frontmatter)
- Comments (`# ...`) and blank lines.
- Bare keys (`[A-Za-z0-9_-]+`) and quoted keys.
- Basic strings (`"..."` with escapes `\"`, `\\`, `\n`, `\r`, `\t`, `\b`, `\f`, `\uXXXX`), literal strings (`'...'`), and multiline basic/literal strings (`"""..."""`, `'''...'''`).
- Booleans (`true`, `false`), signed 64-bit decimal integers (`42`, `-1`, internal `_` separators validated and stripped before `std.num.parse_i64` with checked overflow), and unquoted ISO dates (`YYYY-MM-DD`) / RFC 3339 timestamps (`YYYY-MM-DDTHH:MM:SSZ` or numeric offset) parsed via `std.time.parse_date` and `std.time.parse_rfc3339` (failing `std.Malformed` cleanly without refinement traps).
- Arrays (`["a", "b"]`, multiline with trailing commas) of scalar values.
- Standard tables (`[extra]`) and array-of-tables (`[[nav]]`).
- **Strict subset rules:** Duplicate keys, redefined tables, unknown keys outside `[extra]` (in both `site.toml` and frontmatter), type mismatches (e.g. quoted strings for `date`/`updated`), unescaped ASCII control characters (`0x00–0x08`, `0x0B–0x1F`, `0x7F`, plus unescaped `\n`/`\r` in single-line strings), invalid escapes, UTF-16 surrogates (`0xD800–0xDFFF`) in `\uXXXX`, and unsupported TOML constructs (floats, inline tables, dotted keys, non-decimal integers, local times) fail parsing with `file:line: message`. Empty `title`, empty `feed_id`, empty `series`, or empty tag strings fail validation.

### Post Frontmatter Schema

```toml
+++
title = "Writing a Static Site Generator in Blood"   # Required non-empty string
date = 2026-01-15                                    # Required unless in YYYY-MM-DD-slug.md
updated = 2026-01-20                                 # Optional (YYYY-MM-DD or RFC 3339)
slug = "ssg-in-blood"                                # Optional; defaults from filename
summary = "Short plain-text summary."                # Optional; falls back to auto-excerpt
tags = ["blood", "compilers"]                        # Optional; default []
series = "Building blood-simple"                     # Optional non-empty string
series_order = 1                                     # Optional positive integer (>= 1; requires series)
draft = false                                        # Optional; default false
feed_id = "urn:uuid:..."                             # Optional non-empty stable override for Atom <id>/RSS <guid>
template = "post.html"                               # Optional template override

[extra]                                              # Optional flat key-value metadata exposed to templates
+++
```

### Page Frontmatter Schema

```toml
+++
title = "About"                                      # Required non-empty string
slug = "about"                                       # Optional; defaults from filename
summary = "About this site."                         # Optional; falls back to auto-excerpt
draft = false                                        # Optional; default false
template = "page.html"                               # Optional template override

[extra]
+++
```

**Frontmatter `template` validation:** When specified, `template` must be a normalized relative path with no leading `/`, `\`, `..`, or NUL byte that resolves strictly within `SiteInput.templates` or a built-in page view (`post.html`, `page.html`, `home.html`, `tag.html`, `tags.html`, `series.html`, `404.html`). Specifying `base.html`, any path under `partials/`, or a nonexistent template fails validation with `file:line: message`.

---

## 6. Markdown Engine and Build-Time Syntax Highlighting

### Markdown Feature Set (`pkg/core/src/markdown.blood`)
Pure-Blood two-phase parser (block structure -> linear-time inline spans -> AST -> HTML + metadata extraction) supporting:

- **Block elements:** ATX headings (`#`–`######`), paragraphs, thematic breaks (`---`, `***`, `___`), blockquotes (nested), unordered (`-`, `*`, `+`) and ordered (`1.`, `1)`) lists (nested, tight vs. loose), fenced code blocks (`` ``` `` and `~~~` with language info string), indented code blocks (4 spaces / tab). Exceeding the block nesting limit (64) fails the build with `file:line: message`.
- **GFM extensions:** Pipe tables with column alignment (`:---`, `:---:`, `---:`; rows with fewer cells than the header are padded with empty `<td></td>`, excess cells are discarded), task list items (`- [ ]`, `- [x]`), strikethrough (`~~text~~`), and bare `https://`/`http://` autolinks.
- **Technical blog extensions:**
  - **Footnotes:** Inline references `[^id]` and single- or multi-paragraph (4-space indented continuation) definitions `[^id]: ...` rendered into an ordered `<section class="footnotes">` at the end of the article in order of first reference, with bidirectional jump links (`#fn-<id>` / `#fnref-<id>`, suffixed `-2`, `-3`, ... for repeated references). Footnote IDs are restricted to ASCII `[A-Za-z0-9_-]+` (normalized to lowercase `[a-z0-9_-]+`; invalid labels render as literal text) and HTML-attribute-escaped on emission. Unused definitions are omitted; unresolved `[^id]` references render as literal text.
  - **Deterministic heading IDs and anchors:** Headings derive `<slug>` from stripped plain text using the ASCII slug normalizer (falling back to `"section"` when empty), appending `-2`, `-3`, ... while skipping any ID already assigned in the document (sharing the per-document ID set with `fn-*` and `fnref-*` footnote IDs so headings cannot collide with footnote anchors), and expose `Vec<TocEntry>` (`level`, `id`, `text`) to templates.
  - **Plain-text auto-excerpt:** When frontmatter omits `summary`, extracts plain text (excluding footnote markers) from the first top-level paragraph (or `""` if none exists), collapsing runs of whitespace to single spaces and truncating cleanly at `<= 200` Unicode scalar values via `.chars()` on the last space boundary (or hard-truncating at 200 scalar values if no space occurs earlier; never splitting a multi-byte UTF-8 sequence).
  - **Reading time:** Deterministic word count (`words`, whitespace-separated tokens over rendered plain text excluding footnote markers) and estimated minutes `reading_minutes = std.num.max(1u64, words.saturating_add(199u64) / 200u64)` exposed to templates.
- **Inline elements:** Emphasis (`*`, `_`), strong (`**`, `__`), inline code spans (multi-backtick aware), links `[text](url "title")`, reference links `[text][id]` + `[id]: url`, images `![alt](src "title")`, hard line breaks (trailing `\` or two spaces), backslash escapes, and HTML entities (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#...;`, replacing `0`, UTF-16 surrogates, and values `> 0x10FFFF` with `U+FFFD` per CommonMark).
- **Raw HTML policy:** Controlled by `site.toml`'s `allow_raw_html` (default `false`). When `false`, **all** CommonMark raw HTML constructs—HTML blocks (types 1–7, including `<script>`, `<style>`, `<pre>`, comments `<!-- ... -->`, processing instructions `<?...?>`, declarations `<!...>`, and `<![CDATA[...]]>`) and inline raw HTML (open/close tags, HTML comments, processing instructions, declarations, and CDATA)—are HTML-escaped verbatim as text (`&`, `<`, `>`, `"`, `'`). CommonMark angle-bracket autolinks (`<https://...>`, `<mailto:...>`) emit links only when their scheme passes the link URL allowlist; otherwise they are HTML-escaped as plain text. Enabling `allow_raw_html = true` opts out of Markdown raw-HTML escaping for trusted author content.
- **URL sanitization (strict allowlist):** Regardless of `allow_raw_html`, every Markdown link `href`, image `src`, reference-link destination, and angle-bracket autolink is validated **after** decoding Markdown backslash escapes and HTML entities. Leading/trailing ASCII whitespace is trimmed, and any URL containing ASCII control bytes (`0x00–0x1F`, `0x7F`, including `\t`, `\r`, `\n`) is rejected. Schemes are compared ASCII case-insensitively against a strict allowlist:
  - **Links (`href`):** `http:`, `https:`, `mailto:`, or relative URLs (starting with `/`, `./`, `../`, `#`, `?`, or a path segment containing no `:` before the first `/`, `?`, or `#`).
  - **Images (`src`):** `http:`, `https:`, relative URLs, or base64 raster data URIs (`data:image/png;base64,`, `data:image/jpeg;base64,`, `data:image/gif;base64,`, `data:image/webp;base64,`, `data:image/avif;base64,`). `data:image/svg+xml` and all other `data:` URIs are forbidden.
  - Disallowed URLs are neutralized deterministically to an empty attribute (`href=""` / `src=""`).

### Build-Time Syntax Highlighting (`pkg/core/src/syntax.blood`)
Fenced code blocks with a recognized language info string are tokenized at build time in pure Blood and rendered as:

```html
<pre class="code-block" data-lang="blood"><code class="lang-blood"><span class="tok-kw">pub</span> <span class="tok-kw">fn</span> <span class="tok-fn">main</span><span class="tok-punc">()</span> ...</code></pre>
```

- **Token classes (stable CSS contract):** `tok-kw` (keyword), `tok-ty` (type), `tok-fn` (function), `tok-str` (string), `tok-num` (number), `tok-cmt` (comment), `tok-op` (operator), `tok-punc` (punctuation), `tok-attr` (attribute/decorator), `tok-key` (property/key), `tok-add` (diff addition), `tok-del` (diff deletion). Plain text emits no `<span>`.
- **v0.1 languages:** Extract the first whitespace- or comma-delimited token of the fence info string and match ASCII case-insensitively against the fixed language alias table (`blood`, `rust`/`rs`, `c`/`h`, `python`/`py`, `js`/`javascript`, `ts`/`typescript`, `nix`, `sh`/`bash`/`shell`/`zsh`, `toml`, `json`, `html`/`xml`, `css`, `sql`, `diff`). Emit `data-lang="<canonical>"` and `class="lang-<canonical>"` strictly from the canonical allowlist identifier (e.g. `rs` -> `rust`, `py` -> `python`)—never from the raw info string. Unknown or omitted languages emit plain `<pre class="code-block"><code>...</code></pre>` with HTML-escaped text and no `data-lang` or `lang-*` attribute.
- **Zero inline styles, zero JS:** All token coloring lives exclusively in CSS via `--tok-*` custom properties.

---

## 7. Templating and Decoupled Theme/Styling Contract

### Minimal Template Engine (`pkg/core/src/template.blood`)
A small, deterministic, strictly auto-escaping template engine with five constructs:

1. **Escaped output:** `{{ path.to.value }}` — HTML-escapes `&`, `<`, `>`, `"`, `'` by default. Safe for HTML text nodes and double-quoted HTML attribute values (`attr="{{ val }}"`); it is not a CSS, JavaScript, or URL-scheme sanitizer. All built-in templates quote every attribute with `"..."`, never place `{{ ... }}` inside `<style>` or `<script>`, and emit only pre-validated URLs in `href`/`src`.
2. **Trusted raw output:** `{{ path.to.value | raw }}` — emits pre-sanitized HTML (such as `post.content_html` or `content` inside `base.html`).
3. **Conditionals:** `{% if expr %}...{% else %}...{% endif %}` where `expr` is a dotted path or `!path` (truthy: `bool == true`, non-empty `str`, non-empty `Vec`, `.Some(...)`).
4. **Loops:** `{% for item in list %}...{% endfor %}` iterating deterministically over lists, binding `item` and `loop` (`loop.index` 1-based integer, `loop.index0` 0-based integer, `loop.first`, `loop.last`). Nested loops shadow outer `item` and `loop` bindings and restore them after `{% endfor %}`.
5. **Partials:** `{% include "partials/header.html" %}` — static string literal path resolved strictly within `SiteInput.templates` or built-in defaults (normalized relative path; leading `/`, `\`, `..` segments, NUL bytes, and missing templates fail validation). Cycle detection and max include depth 16 are enforced.

**Syntax boundaries (v0.1):** Whitespace inside tags around expressions and `|` is flexible (`{{ content | raw }}` and `{{content|raw}}` are equivalent). Non-nesting template comments `{# ... #}` are stripped from output. Whitespace-trimming delimiters (`{%-`), `{% else if %}`/`{% elif %}`, comparison/boolean operators beyond unary `!`, and filter chains are not part of v0.1 and fail with a syntax error.

**Error handling, lookup semantics, and budgets:** Unknown top-level bindings, unknown fields on typed structs (`site`, `post`, `page`, `tag`, `series`, `loop`), syntax errors, missing partials, include cycles, and interpolating a non-scalar or absent (`.None`) value in `{{ ... }}` fail the build with `template_path:line: message`. Optional typed fields (`post.updated`, `post.series`, `post.prev_post`, `post.next_post`, `series.prev`, `series.next`) and missing keys inside dynamic `extra` maps evaluate to `.None` (falsy in `{% if %}`, and an error if interpolated directly via `{{ }}` without a guard). Each page render enforces a maximum evaluation budget of 1,000,000 AST/loop steps and 16 MiB rendered output bytes (`Error.Kind.BudgetExceeded`).

### Template Resolution and Built-In Defaults
For each logical view (`base.html`, `home.html`, `post.html`, `page.html`, `tags.html`, `tag.html`, `series.html`, `404.html`, and partials `partials/head.html`, `partials/header.html`, `partials/footer.html`):
1. If `templates/<name>` exists in `SiteInput.templates`, use it.
2. Otherwise, fall back to the built-in semantic default in `pkg/core/src/defaults.blood`.

Every page view renders its body first, then wraps it inside `base.html` with `{{ content | raw }}` and view metadata:
- `page_title`: `<post/page/tag/series title> — <site.title>` (`<site.title>` on `home.html`; `Tags — <site.title>` on `tags.html`; `Not Found — <site.title>` on `404.html`).
- `page_description`: `post.summary` / `page.summary` (falling back to `site.description` when empty; `site.description` on index, taxonomy, and `404.html` views).
- `canonical_url`: full `<base_url><route>` for all canonical routes, and empty string `""` (falsy in `{% if canonical_url %}`) on `404.html`.
- `og_type`: `"article"` on `post.html`, `"website"` on all other views.
- `body_class`: `"view-home"`, `"view-post"`, `"view-page"`, `"view-tags"`, `"view-tag"`, `"view-series"`, or `"view-404"`.

### Context Data Model
- **`site`** (all views): `title`, `description`, `base_url`, `base_path`, `language`, `author`, `nav` (`[{ label, href }]`, defaulting to `[]` when `[[nav]]` is omitted in `site.toml`), `has_atom`, `has_rss`, `has_sitemap`, `extra`.
- **`PostRef`** (lightweight link item used for `prev_post`, `next_post`, `series.prev`, `series.next`, and `series.posts` elements): `{ title, slug, url, date }`.
- **`PostSummary`** (items in `posts` on `home.html`, `tag.html`, `series.html`): `{ title, slug, url, canonical_url, date, date_rfc3339, updated, updated_rfc3339, summary, words, reading_minutes, draft, tags, extra }`.
- **`post`** (on `post.html`): all `PostSummary` fields plus `content_html`, `toc` (`[{ level, id, text }]`), `has_toc`, `series` (optional `{ name, slug, url, index, total, prev, next, posts }` where `index` is 1-based), `prev_post` (optional `PostRef` to the next-older published post in chronological order), `next_post` (optional `PostRef` to the next-newer published post in chronological order). `updated` and `updated_rfc3339` are optional (`.None` when frontmatter omits `updated`; formatted as UTC `YYYY-MM-DD` and RFC 3339 UTC when present).
- **`page`** (on `page.html`): `title`, `slug`, `url`, `canonical_url`, `summary` (plain-text frontmatter `summary` or auto-excerpt fallback), `content_html`, `toc`, `has_toc`, `extra`.
- **`posts`** (on `home.html`, `tag.html`, `series.html`): ordered list of `PostSummary` items.
- **`tags`** (on `tags.html`): `[{ name, slug, url, count }]` sorted ascending by `slug`.
- **`tag`** (on `tag.html`): `{ name, slug, url, count }`.
- **`series`** (top-level on `series.html`): `{ name, slug, url, count, posts }`.

### Decoupled Theme and CSS Token Contract
- Built-in templates emit clean, semantic HTML5 landmarks (`<header class="site-header">`, `<nav class="site-nav">`, `<main class="site-main">`, `<article class="post">`, `<footer class="site-footer">`) with **zero inline `style=` attributes** and **zero `<script>` tags**.
- Default `base.html` links two decoupled stylesheets in order:
  1. `<link rel="stylesheet" href="{{ site.base_path }}/tokens.css">` — design tokens only (`:root` custom properties: `--bg`, `--surface`, `--fg`, `--fg-muted`, `--border`, `--accent`, `--font-sans`, `--font-serif`, `--font-mono`, `--measure`, `--space-*`, `--radius-*`, and syntax tokens `--tok-kw`, `--tok-ty`, `--tok-fn`, `--tok-str`, `--tok-num`, `--tok-cmt`, `--tok-op`, `--tok-punc`, `--tok-attr`, `--tok-key`, `--tok-add`, `--tok-del`).
  2. `<link rel="stylesheet" href="{{ site.base_path }}/style.css">` — structural layout and typography rules consuming only `var(--...)` tokens.
- `partials/head.html` sits inside `<head>` after the default stylesheet links so any site can inject custom fonts, meta tags, favicons, or theme assets without replacing `base.html`.
- `static/` passes custom assets (fonts, dither textures, SVG filters, alternate stylesheets) through untouched. `blood-simple build` does not synthesize fallback CSS files if `static/tokens.css` or `static/style.css` is omitted; sites replacing the default stylesheet layout override `base.html` or provide their own `static/` files.
- Starter `tokens.css` and `style.css` generated by `blood-simple init` ship an intentionally minimal, neutral, readable baseline so custom visual themes drop in cleanly by replacing `tokens.css` and/or `style.css`.

---

## 8. Syndication Feeds and Metadata

### XML Well-Formedness, Escaping, and URL Absolutization (Shared by Atom, RSS, and Sitemap)
- **XML 1.0 character sanitization:** Before emitting any XML text node, attribute value, or CDATA section, strip characters forbidden by XML 1.0 (`0x00–0x08`, `0x0B`, `0x0C`, `0x0E–0x1F`, `U+FFFE`, `U+FFFF`).
- **XML escaping (`escape.blood`):** All XML element text and attribute values escape all five predefined XML entities (`&`, `<`, `>`, `"`, `'`), ensuring `]]>` cannot appear in PCDATA.
- **AST-level feed URL absolutization:** Full-text HTML for feeds is rendered directly from the Markdown AST with absolutization enabled: AST link `href` and image `src` values starting with a single `/` (starting with `/` and **not** `//`) are rewritten to `<origin><path>` when `site.base_path` is empty or `<path>` already begins with `<base_path>/`, and to `<base_url><path>` otherwise. Protocol-relative URLs (`//...`), absolute URLs, fragment-only links (`#...`), code blocks, and literal text are never rewritten.

### Atom 1.0 (`atom.xml`, RFC 4287)
- Emits `<?xml version="1.0" encoding="UTF-8"?>` and `<feed xmlns="http://www.w3.org/2005/Atom">` containing at most `feed_limit` (or all when `feed_limit == 0`) published posts in descending post order.
- Feed elements: `<title>`, `<subtitle>` (omitted when `site.description` is empty), `<id>` (`<base_url>/`), `<link rel="self" href="<base_url>/atom.xml" type="application/atom+xml"/>`, `<link rel="alternate" href="<base_url>/"/>`, `<updated>` (maximum `updated ?? date` in RFC 3339 UTC across included entries, or `1970-01-01T00:00:00Z` when empty), and `<author><name>...</name></author>` (using `site.author`, falling back to `site.title` when `site.author` is empty so RFC 4287 validity always holds).
- Each `<entry>` includes:
  - `<title>`, `<link rel="alternate" href="<canonical_url>"/>`,
  - **Stable `<id>`:** `FeedId.Custom(id)` if `feed_id` is set, else `FeedId.Permalink(<canonical_url>)`,
  - `<published>` (`post.date` in RFC 3339 UTC) and `<updated>` (`post.updated ?? post.date` in RFC 3339 UTC),
  - `<summary type="text">` (omitted when empty) and full-text `<content type="html">` (XML-escaped, AST-absolutized HTML),
  - `<category term="<tag-slug>" label="<tag-name>"/>` for each tag on the post.

### RSS 2.0 (`rss.xml`)
- Emits `<?xml version="1.0" encoding="UTF-8"?>` and `<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/">` containing the same `feed_limit`-bounded published post list as Atom.
- `<channel>` includes `<title>`, `<link>` (`<base_url>/`), `<description>` (`site.description`), `<language>`, `<atom:link href="<base_url>/rss.xml" rel="self" type="application/rss+xml"/>`, and `<lastBuildDate>` in RFC 822 UTC (e.g. `Thu, 15 Jan 2026 00:00:00 +0000`, formatted via `std.time.weekday` / `std.time.weekday_short` / `std.time.month_short`, using the same deterministic maximum `updated ?? date` timestamp as Atom `<updated>`, or `Thu, 01 Jan 1970 00:00:00 +0000` when empty).
- Each `<item>` includes `<title>`, `<link>`, `<guid isPermaLink="true">` for `FeedId.Permalink` or `<guid isPermaLink="false">` for `FeedId.Custom`, `<pubDate>` (`post.date` in RFC 822 UTC), `<description>` (plain summary), and `<content:encoded><![CDATA[...]]></content:encoded>` (AST-absolutized HTML after XML 1.0 invalid-character stripping, splitting any `]]>` sequence into `]]]]><![CDATA[>`).

### Sitemap (`sitemap.xml`)
- Standard XML sitemap (`<?xml version="1.0" encoding="UTF-8"?>`, `http://www.sitemaps.org/schemas/sitemap/0.9`) listing canonical `<loc>` for home, all published posts (with `<lastmod>` formatted as UTC `YYYY-MM-DD` from `updated ?? date`), standalone pages, `tags/index.html`, tag pages, and series pages (excluding `404.html`), sorted ascending byte-lexicographically by `<loc>`.

---

## 9. CLI Commands and Development Server

All commands use `cli` (`@derive(cli.Command)`), dispatched via `cli.run_as<Cli>("blood-simple", "0.1.0") { ... }` (or `cli.parse<Cli>(std.os.args())` + `cli.report(move u)`) so parsing requires only `std.sys.Env` and `std.sys.Stdio` (no `.Process` capability).

| Command | Behavior |
|---|---|
| `blood-simple init [DIR]` | Scaffolds a starter site in `DIR` (default `.`): `site.toml` (with `base_url = "https://example.com"` and default `[[nav]]` links), `content/posts/YYYY-MM-DD-hello-world.md` (with explicit TOML `date` stamped with today's UTC date from `std.time.utc(std.sys.Clock.wall()).date`), `content/about.md`, `static/tokens.css`, `static/style.css`, and `templates/partials/head.html`. Refuses to run if `DIR` already exists and is non-empty unless `--force` is passed; `--force` overwrites only the scaffolded files and never deletes unrelated files. |
| `blood-simple build [FLAGS]` | Loads site from `--root <DIR>` (default `.`), runs `pkg/core` completely in memory, and writes clean output to `--output <DIR>` (default `site.toml` `output_dir`). Flags: `--drafts`, `--base-url <URL>`, `--clean`/`--no-clean` (`@cli.Command(negatable: true, default: "true")`). Prints concise build summary (counts + elapsed ms). |
| `blood-simple serve [FLAGS]` | Builds strictly in memory (never modifies `output_dir`), serves on `--host` (default `127.0.0.1`) and `--port` (default `8080`), watches source files via `Fs.stat` polling (`--poll-ms`, default `250`), rebuilds on change, and pushes reload events over SSE. Flags: `--root <DIR>`, `--base-url <URL>`, `--no-drafts`, `--no-reload`. |
| `blood-simple new <TITLE> [FLAGS]` | Reads `site.toml` from `--root <DIR>` (default `.`) and creates `<posts_dir>/YYYY-MM-DD-<slug>.md` (or `--page` -> `<pages_dir>/<slug>.md`) with valid TOML `+++` frontmatter stamped with today's UTC date from `std.time.format_date(std.time.utc(std.sys.Clock.wall()).date)`. Derives `<slug>` from `<TITLE>` unless `--slug <SLUG>` is given, validating strictly against `[a-z0-9]+(?:-[a-z0-9]+)*` (failing with exit code `1` if empty/invalid) and verifying target containment inside `posts_dir`/`pages_dir`. Serializes all frontmatter string values (`title`, `series`, `tags`) with proper TOML basic-string escaping. Flags: `--root <DIR>`, `--page`, `--slug <SLUG>`, `--draft`, `--series <NAME>`, `--tags <CSV>`. Refuses to overwrite existing files or symlinks. |

- **Output writing (`app/io.blood`):** Generated files are written via `std.sys.Fs.open(path, std.sys.OpenHow.Truncate)` + `defer std.sys.Fs.close_quiet(move fd)` + `std.sys.Fs.write_all(fd, bytes)` (creating standard umask-masked readable files without per-file `fsync` overhead, working identically under `std.sys.MemFs`)—not `std.sys.Fs.write`, which creates `0600` files and calls `fsync` per file.

### Exit Codes and Diagnostics
- `0`: success.
- `1`: build, parse, validation, or I/O error (printed to `stderr` in `path:line: message` format).
- `2`: invalid CLI usage / unknown flag.

### `blood-simple serve` Architecture (Zero FFI)
- **Non-blocking HTTP/1.1 multiplexer:** Built directly on `std.sys.Net`, `std.sys.Poll`, and `std.sys.Dns` (resolving hostnames like `localhost` via `std.sys.Dns.resolve` when `std.sys.IpAddr.parse` fails `Malformed`). Listener and accepted sockets are set non-blocking (`std.sys.Net.set_nonblocking`) and multiplexed on a single `std.sys.Poller`. All non-blocking writes use per-connection `std.bytes.Bytes` outboxes flushed via `std.sys.Net.send_from(fd, tx, from) -> u64` (never `std.sys.Net.send` on non-blocking sockets), re-arming `std.sys.Interest.of(.Writable)` on `IoKind.WouldBlock`. Because `std.os.Fd` is `linear`, client sockets are tracked by raw `i32` descriptor (`std.os.into_raw`/`from_raw` + `std.sys.Net.close_quiet`) or in `Vec.new_linear<std.os.Fd>()`, with `defer` closing the listener, `std.sys.Poll.close(mut poller)`, and all open clients on exit.
- **HTTP/1.1 framing, methods, and headers:** Accepts only `GET` and `HEAD` (returns `405 Method Not Allowed` with `Allow: GET, HEAD` otherwise). Rejects requests with `Transfer-Encoding` or non-zero `Content-Length` (`400` / `413`). Non-SSE responses send explicit `Content-Length` and `Connection: close` (closing immediately after flushing); `HEAD` returns identical headers (including post-injection `Content-Length`) with an empty body. Never reflects untrusted request bytes into response headers.
- **Localhost isolation & security headers:**
  - **Strict `Host` validation (anti-DNS-rebinding):** Every request must contain exactly one `Host` header (`400` if missing/duplicate). When `--host` is a loopback address (`127.0.0.1`, `::1`, `localhost`), reject any `Host` whose hostname (ASCII case-insensitive, port stripped) is not in `{127.0.0.1, localhost, [::1]}` with `403 Forbidden`. When `--host` is non-loopback, accept only that configured host (or explicit `--base-url` host) and print a warning to `stderr` at startup that drafts and dev diagnostics are exposed beyond loopback.
  - **SSE `Origin` restriction:** On `GET /__livereload`, if `Origin` is present, require it to match `http://<allowed-host>:<port>` (else `403 Forbidden`). Never emit `Access-Control-Allow-Origin: *`.
  - **Response headers:** Emit `X-Content-Type-Options: nosniff`, `Referrer-Policy: same-origin`, and `Cache-Control: no-store` (`no-cache` on SSE) on all responses.
- **In-memory routing & request-target validation:** Serves strictly from the immutable in-memory `BuildOutput` map (never raw filesystem reads). Splits off `?query` before path resolution (rejecting `#` fragments, whitespace, and non-ASCII/control bytes in the raw request target). Rejects encoded slashes (`%2f`/`%2F`), encoded backslashes (`%5c`/`%5C`), raw `\`, malformed `%` escapes, and `%00` with `400 Bad Request`. Percent-decodes the path at most once via `std.url.decode_segment` per segment (never double-decoding), rejects decoded control bytes (`< 0x20`, `0x7F`) or `.` / `..` segments with `400`, resolves `/` -> `index.html`, exact path match first (e.g. `/tokens.css` -> `tokens.css`), then `<path>/index.html` (for both `/foo/` and `/foo`), and otherwise serves `404.html` with HTTP `404`. Sets `Content-Type` from `std.mime.from_path(path) ?? "application/octet-stream"`, appending `; charset=utf-8` for `text/*` and XML feeds (`application/atom+xml`, `application/rss+xml`, `application/xml`).
- **SSE live reload (`GET /__livereload`) & error handling:** Transitions the connection to `ConnState.SseClient`, responds with `Content-Type: text/event-stream`, `Cache-Control: no-cache`, `Connection: keep-alive`, and queues `event: reload\ndata: <generation>\n\n` into each SSE client's outbox on successful rebuild. If the initial build at startup fails, `serve` prints the diagnostic to `stderr` and exits `1`. On subsequent rebuild failures, `serve` logs the diagnostic to `stderr`, keeps serving the last good in-memory build, and broadcasts `event: error\ndata: <single-line JSON via std.json>\n\n` (guaranteeing no raw `\r`/`\n` breaks SSE framing). Disconnected or stalled SSE clients (outbox overflow / `BrokenPipe` / hangup) are deregistered and closed immediately without blocking the poll loop.
- **In-memory script injection & safe dev banner:** When serving `text/html` responses and `--no-reload` is not set, `serve` inserts a tiny inline `EventSource('/__livereload')` snippet immediately before the **last** ASCII case-insensitive `</body>` occurrence (or at EOF if absent) and updates `Content-Length`. The client snippet parses JSON `event: error` payloads and renders diagnostic text exclusively via DOM `textContent` (never `innerHTML`, `outerHTML`, or `insertAdjacentHTML`). Files written by `blood-simple build` never contain this snippet.
- **Non-blocking change detection:** Computes a deterministic tree fingerprint `(path, st.len, st.modified.ns)` over `site.toml`, configured `posts_dir` and `pages_dir`, and (when present) `templates/` and `static/` via `std.fs_ops.walk_dir` + `std.sys.Fs.stat` (`lstat`). Watch intervals are scheduled using monotonic `std.sys.Clock.now()` by passing `.Some(remaining_ns)` to `std.sys.Poll.wait` (never calling `std.sys.Clock.sleep`), debouncing rapid consecutive writes across one quiet poll tick before rebuilding.
- **Server resource bounds & HashDoS resistance:** Cap HTTP request headers at 16 KiB and 64 headers, header read timeout at 5 seconds, total concurrent sockets at 64, and active SSE clients at 32 (returning `503 Service Unavailable` when full). Parse only needed headers (`Host`, `Origin`, `Transfer-Encoding`, `Content-Length`) via a bounded `Vec` with ASCII case-insensitive linear scan—never store untrusted HTTP headers or query parameters in an unseeded `Map`/`OrderedMap`.

---

## 10. Determinism, Security, and Path Hygiene

- **Trust boundaries:** Under default settings (`allow_raw_html = false`), Markdown bodies and frontmatter text are treated as untrusted for HTML/XML injection (sanitized via strict escaping and URL allowlists), and all HTTP requests to `serve` are treated as untrusted. Site-author templates (`templates/`, `partials/head.html`, `| raw`), verbatim `static/` assets, and `allow_raw_html = true` are trusted author input—however, filesystem paths in `site.toml`, frontmatter, and `static/` remain strictly contained so cloning and building an untrusted repository cannot read or delete files outside `site_root`.
- **Byte-for-byte reproducibility & ownership hygiene:** `pkg/core` never reads wall clocks, random numbers, or environment variables. On entry, `pkg/core` sorts all `SiteInput` file records by normalized relative path and normalizes `\r\n` / `\r` line endings to `\n` for all text inputs (`site.toml`, Markdown content, templates) while preserving `static/` files as verbatim bytes. All generated text artifacts emit `\n` line endings, and all collections (`posts`, `pages`, `tags`, `series`, `extra` maps, `BuildOutput` files) are explicitly sorted before emission or insertion into `std.OrderedMap` (which preserves insertion order, not sorted order). Prefer borrowing/moving collection APIs (`get_view`, `key_view_at`, `value_view_at`, `for_each`, `into_entries`, `Vec.append_move`) over silent-clone methods (`get`, `keys`, `values`, `entries`, `Vec.slice`, `Vec.append_cloned`).
- **Path containment & symlink refusal:** All paths configured in `site.toml` (`posts_dir`, `pages_dir`, `output_dir`) resolve relative to `--root` (default `.`) and must stay strictly inside `site_root`. Explicit CLI `--output <DIR>` resolves relative to the process working directory, subject to safe-clean rules. `app/io.blood` and `app/serve.blood` inspect `std.sys.Fs.stat` (`lstat`, non-following) and `std.fs_ops.walk_dir` (non-following, name-sorted) and reject any symlink encountered under `posts_dir`, `pages_dir`, `templates/`, `static/`, or `output_dir` with a clear diagnostic naming the path.
- **Build-before-clean & safe `clean` behavior:** `blood-simple build` runs `pkg/core` completely in memory before touching the filesystem—if `pkg/core` fails, `output_dir` is neither cleaned nor modified. Before calling `std.sys.Fs.remove_tree(output_dir)`, `app/io.blood` resolves `site_root`, all input directories, and `output_dir` via `std.sys.Fs.resolve` (never `std.sys.cwd()`, which requires `FsSys` outside `Host`) + `std.path.normalize`, and refuses to clean if `output_dir`:
  1. Is `/`, `$HOME` (if set in `std.sys.Env.var("HOME")`), `site_root`, or any component-boundary ancestor of `site_root`;
  2. Equals, contains, or is inside `posts_dir`, `pages_dir`, `templates/`, `static/`, or `.git`;
  3. Directly contains `site.toml` or `.git`;
  4. Is itself a symlink (checked via `std.sys.Fs.stat` before resolution) or a non-directory file; or
  5. Is a non-empty directory outside `site_root` that does not contain a `.blood-simple-output` marker file written by `blood-simple build` (when `--clean` is active on an external `--output` directory, `build` writes `.blood-simple-output` inside `output_dir` on creation so subsequent clean rebuilds succeed safely while preventing accidental deletion of unrelated directories).
- **UTF-8, purity, and bounds safety:** All string slicing respects UTF-8 char boundaries (`std.bytes.Bytes` for assembly; validated offsets; `let s: view str = src[a..b]` for zero-alloc slices; `let b: [u8] = src` once before byte-scanning loops); indexing uses bounds-checked access (`get_view` / explicit bounds checks) and checked/saturating arithmetic so untrusted Markdown or malformed TOML yields typed diagnostics rather than runtime traps. Pure `pkg/core` code must never call `str.clear()` (which taints pure VM tests to uncacheable `HostEffectful`; reuse `std.bytes.Bytes.clear()` or rebind `""`). Scanners and parsers use stateful `loop (...) { ... continue(...) }` (no unbounded tail recursion), and Markdown/template ASTs store children in `Vec<Node>` or a `Vec` / `std.arena.Arena` index arena rather than implicitly recursive enum tails. `markdown.blood` uses linear-time ($O(n)$) delimiter-stack scanning with failure memoization for unmatched emphasis, backticks, brackets, and tables so pathological inputs do not exhibit quadratic backtracking.
- **Resource bounds:** Template include depth 16; template evaluation budget 1,000,000 steps and 16 MiB rendered output per page; TOML container nesting depth 32; Markdown block nesting depth 64; max text source file size (`site.toml`, `.md`, `.html`) 16 MiB; max `walk_dir` depth 32 and total file count 10,000; HTTP request headers 16 KiB / 64 headers / 5s timeout / 64 concurrent sockets / 32 SSE clients.

---

## 11. Reproducible Nix Packaging (`flake.nix`)

- Supports `x86_64-linux`, `aarch64-linux`, `x86_64-darwin`, and `aarch64-darwin` via `forAllSystems`.
- Pins `nixpkgs` in `flake.lock` and fetches Blood `0.0.28` prebuilt release archives from immutable versioned release URLs via `pkgs.fetchurl` with pinned SRI `sha256-...` hashes on the three platforms Blood publishes binaries for (`x86_64-linux`, `aarch64-linux`, `aarch64-darwin`), exposing `packages.blood`, `packages.blood-simple`, `packages.default`, and `checks` there, while evaluating `devShells.default` cleanly on all 4 systems (`x86_64-darwin` has no prebuilt Blood release archive).
- **Never sets `LD_LIBRARY_PATH`:** Uses `autoPatchelfHook` on Linux and `makeWrapper` setting `--set-default BLOOD_STD_STORE` on `packages.blood`.
- **Compiler & sandbox environment:** `packages.blood-simple`, `checks`, and `devShells.default` use `pkgs.clangStdenv` (Clang 16+ and its toolchain linker), setting `BLOOD_CC`, `BLOOD_OFFLINE=1`, `BLOOD_CPU=generic` (for portable Nix builds without AVX2/dotprod assumptions), and a writable `BLOOD_DB="$TMPDIR/blood-db"` inside sandbox derivations.
- **Package build command:** Builds from the workspace root with an explicit entry: `blood build blood_simple.main -o "$out/bin/blood-simple" --offline`.
- **`checks` (100% offline inside the Nix sandbox, with `BLOOD_DB="$TMPDIR/blood-db"` and `BLOOD_OFFLINE=1`):**
  1. `blood --version` matches `0.0.28`
  2. `blood check`
  3. `blood lint`
  4. `blood lint --dead`
  5. `blood test pkg/core --engine vm`
  6. `blood test` (native execution for `app/` host-layer tests + full workspace)
  7. CLI smoke check: `blood-simple init` -> `blood-simple new` -> `blood-simple build`, verifying expected HTML, `atom.xml`, `rss.xml`, `sitemap.xml`, zero `<script` tags and zero inline `style=` attributes in built HTML, and byte-identical rebuilds.
- **Isolated dev shell verification:** Verified via `nix develop -i -k HOME -k TERM -c bash --norc --noprofile` (confirming `blood`, `clang`, and `BLOOD_CC` resolve inside `/nix/store/...`).

---

## 12. Verification and Acceptance Criteria

### Unit, Security, and Property Testing (`pkg/core`, VM-Tested)
- **TOML parser & config:** Scalars, escapes, multiline strings, UTF-16 surrogate rejection, C0 control-char rejection, dates/timestamps (`std.time.parse_date`/`parse_rfc3339`), arrays, tables, `[[nav]]` URL validation, duplicate key/table rejection, unknown key rejection (in `site.toml` and frontmatter), `base_url` validation (including subpath `base_path`, rejecting userinfo/query/fragment), nesting cap (32), line-numbered errors, and seeded `std.Tape` property tests (`test "..." (seed: u64, mut t: std.Tape)` using `std.Tape.{bytes, utf8, ascii, pick}` with zero external `pkg/verify` dep; also fuzzable locally via `blood test pkg/core --fuzz 500`) ensuring arbitrary byte sequences never trap.
- **Markdown + syntax highlighter:** CommonMark/GFM blocks & inlines, tables (including mismatched column counts), task lists, footnotes (order, unused, missing, multi-ref, invalid ID literal fallback, heading/footnote ID deduplication), heading anchor deduplication & non-ASCII `"section"` fallback, TOC extraction, auto-excerpt UTF-8 scalar boundary safety, `allow_raw_html = false` on tags/comments/CDATA/PI/declarations, unsafe URL bypass vectors (`JaVaScRiPt:`, `java\tscript:`, `&#106;avascript:`, `data:image/svg+xml`, reference links, autolinks), code-fence info-string attribute breakout payloads, nesting-depth cap (64), pathological backtracking inputs (`*`, `_`, `` ` ``, `[`, `~~`, wide pipe tables), and language tokenizers/aliases across all supported languages.
- **Template engine:** Auto-escaping of `<>&"'`, explicit `| raw`, nested `if`/`for` with shadowing, `loop.index`/`loop.index0`/`loop.first`/`loop.last`, comments `{# ... #}`, partial includes, cycle detection, DAG include-bomb / step-budget & output-size caps, undefined-variable vs. optional/`extra` lookup rules, `../` template/include traversal rejection, `template = "base.html"`/`partials/*` rejection, and `templates/` fallback resolution.
- **Routing, taxonomies, feeds:** Date-prefixed `YYYY-MM-DD-slug.md` parsing, frontmatter overrides, custom `posts_dir`/`pages_dir` (including `_`-prefixed `posts_dir` and overlap rejection), reserved page slugs, empty-site builds, draft filtering (including draft-only tag/series exclusion), UTC date normalization, tag/series ordering & `prev_post`/`next_post` direction, exact and file-vs-directory collision rejection, `feed_limit` & feed toggles, custom `feed_id` (`isPermaLink`), XML 1.0 control-char stripping and `]]>` PCDATA/CDATA handling, AST-level feed absolutization (including `base_path`, `//evil.com` non-rewrite, and `<pre><code>` preservation), RFC 3339 / RFC 822 UTC date formatting, and sorted sitemap generation.
- **Determinism property:** Permuting input file order and varying `\r\n` vs. `\n` text line endings in `SiteInput` yields byte-identical `BuildOutput`.

### Host-Shell Testing (`app/`, Native-Executed)
- `std.sys.MemFs` + `std.sys.Clock.Test` + `std.sys.Stdio.Capture` + `std.sys.Env.Test` tests (native `blood test`; host-layer `provide` blocks require native execution rather than `--engine vm`) covering:
  - `init` (including `--force` non-destructive behavior and starter date),
  - `new` (respecting configured `posts_dir`/`pages_dir`, `--page`, TOML escaping, `--slug` traversal refusal, existing-file refusal),
  - `build` (including `--drafts`, `--base-url`, `--no-clean`, build-before-clean preservation on error, safe-clean refusal on `.git`/source dirs/`site.toml`/ancestors/symlinks/unmarked external dirs, `walk_dir` symlink refusal and depth/count caps, non-`0600` output writes),
  - CLI exit codes (`0`, `1`, `2`).
- Deterministic `serve` tests verifying clean URL resolution, `HEAD` body omission, `405` on `POST`, MIME types + `; charset=utf-8`, `404.html`, DNS-rebinding `Host` rejection (`403`), cross-origin `/__livereload` `Origin` rejection (`403`), percent-encoded traversal (`/%2e%2e/`, `/%252e%252e/`, `/%5c`, `/%00` -> `400`), oversized/many-header rejection, `--no-reload` / `--no-drafts` / `--base-url`, last-`</body>` in-memory SSE live-reload script injection, live rebuild notification, JSON-framed SSE error recovery without crashing, and absence of scripts in `build` output:
  - Protocol/state-machine tests in memory via `std.sim.NetEnv` (`SimClock`, `SimNet`, `SimPoll`) or pure request/response helpers, plus
  - Single-threaded non-blocking loopback integration test bound to ephemeral `127.0.0.1:0` (port read via `std.sys.Net.local_port(listener)`) interleaving the server `Poll` loop and a non-blocking client socket in one thread (requiring no `.Scheduler` capability and avoiding port collisions).

### Acceptance Criteria for v0.1 Completion
- All `nix flake check` checks pass offline.
- `blood-simple init`, `new`, `build`, and `serve` work end-to-end as a single native binary with zero external package or runtime dependencies beyond standard OS system libraries.
- Rebuilding an identical site twice produces identical SHA-256 hashes across every output file.
- Every HTML page output by `blood-simple build` (using built-in defaults and default `allow_raw_html = false`) contains zero `<script` tags and zero inline `style=` attributes.

---

## 13. What This Must Not Preclude

Design decisions in v0.1 preserve clean extension paths for:

1. **Additional frontmatter formats and importers:** Frontmatter detection dispatches on the opening delimiter line (`+++`), leaving other delimiters (e.g. `---`) cleanly dispatchable to future parsers or import subcommands without changing `SiteInput` or downstream routing.
2. **Custom permalink patterns and pagination:** Route computation lives in a single pure module (`route.blood`), so configurable post URL templates (e.g. `/:year/:month/:slug/`) and paginated index views can be added to `site.toml` without changing content schemas.
3. **Custom taxonomies:** `tags` and `series` are modeled via reusable taxonomy/grouping index structures so arbitrary user-defined taxonomies in `site.toml` generalize cleanly.
4. **Additional feed and discovery formats:** Feed generation consumes the normalized `SiteModel` after rendering, allowing JSON Feed (`feed.json`), per-tag feeds, or `robots.txt` templates without altering core content pipelines.
5. **Visual theme packs and rich design systems:** Because built-in templates emit semantic HTML consuming CSS custom properties from `{{ site.base_path }}/tokens.css` and `{{ site.base_path }}/style.css` (with partial hooks and verbatim `static/` assets), custom themes—including dithered/textured/editorial designs, dark/light token sets, or future `theme = "..."` resolution—require no changes to `pkg/core` rendering logic.
6. **Incremental/parallel builds and asset hashing:** Because `pkg/core` operates on pure `SiteInput -> BuildOutput` transforms with explicit per-file dependencies, caching per-post Markdown ASTs, parallelizing rendering via `std.tasks` (providing `std.tasks.PoolTasks` in `app/` under an added `.Scheduler` capability while keeping `pkg/core` at `caps: []`), or adding content-hashed asset URLs requires no architectural rewrite.
7. **OS-native file watching in `serve`:** File watching is isolated behind a small change-detection interface in `app/serve.blood` so platform-native watchers can replace or augment `Fs.stat` polling without touching the HTTP/SSE server or `pkg/core`.
8. **Optional client interactivity:** While default builds emit zero JS, `partials/head.html` and `static/` already permit opt-in progressive enhancement per site or template without imposing JS on default builds.
