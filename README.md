<div align="center">

<a href="https://typer.plosca.ru">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.webp">
    <img alt="typer: a 30-second test in progress, one mistyped word underlined, the caret mid-word" src="docs/screenshots/hero-light.webp" width="880">
  </picture>
</a>

### A typing test with Monkeytype's rules, rebuilt in Odin.

One native server binary and one wasm typing surface.<br>
No npm, no framework, no accounts.

[![Live](https://img.shields.io/badge/live-typer.plosca.ru-b53a2b?style=flat-square)](https://typer.plosca.ru)
[![Built with Odin](https://img.shields.io/badge/built%20with-Odin-3882d2?style=flat-square)](https://odin-lang.org)
[![WebAssembly](https://img.shields.io/badge/WebAssembly-654ff0?style=flat-square&logo=webassembly&logoColor=white)](src/island)
[![SQLite](https://img.shields.io/badge/SQLite-003b57?style=flat-square&logo=sqlite&logoColor=white)](src/server/db.odin)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-555?style=flat-square)](LICENSE)

**[Try it](https://typer.plosca.ru)** · [Features](#features) · [How it works](#how-it-works) · [Build and run](#build-and-run) · [Deploy](#deploy)

</div>

<br>

## Features

**Monkeytype's numbers.** Wpm, raw, accuracy, consistency and the per-second chart, computed by Monkeytype's rules, which also decide whether a result counts. Hover the chart for any second.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/result-dark.webp">
  <img alt="A result: 80 wpm at 97% accuracy, a per-second chart of wpm, raw, burst and errors with the readout for second 18, and the test type, characters, consistency and time" src="docs/screenshots/result-light.webp">
</picture>

**Leaderboards.** Each typist's best valid result per mode, length and language, every one replayed by the server before it counts.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/leaderboard-dark.webp">
  <img alt="The time 30 English leaderboard: ten typists ranked by their best valid result, the visitor's own row highlighted" src="docs/screenshots/leaderboard-light.webp">
</picture>

**History.** A finding first, then speed over time within one setup, with each new personal best marked.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-dark.webp">
  <img alt="History: 'Your latest 10 tests are 28.7 wpm faster than your first 10', above six weeks of speed with personal bests marked, then averages" src="docs/screenshots/history-light.webp">
</picture>

**Where to improve.** Accuracy and speed per key, missed words, recurring substitutions, slow letter pairs, and pace through a test.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/keys-dark.webp">
  <img alt="A keyboard shaded by error rate, accuracy through the three thirds of a test, missed words, recurring substitutions and slow letter pairs" src="docs/screenshots/keys-light.webp">
</picture>

**On a phone** as on a desktop, in light or dark.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/phones-dark.webp">
    <img alt="On a phone: a test in progress next to its result" src="docs/screenshots/phones-light.webp" width="560">
  </picture>
</p>

- **Modes.** Time (15, 30, 60, 120 s), words (10, 25, 50, 100) and quotes (short, medium, long, thicc or all), with punctuation and numbers.
- **Content.** 454 word lists and 22,147 quotes across 97 quote collections. The browser remembers 12 recent shuffles by collection and length selection. Each shuffle goes through its pool before repeating; overlapping selections can share passages.
- **[Books](https://typer.plosca.ru/books).** 6,319 of those quotes are original-language excerpts from [27 public-domain works](library/). Find an author, start short and choose **next excerpt** after a result to follow the book (with gaps). **Next test** shuffles instead. Share a **quote link** without advancing anyone’s shuffle, or practice 1,000 historical words per shelf in time and words modes. The ten `*_books` setups have their own scores under the usual rules, separate from the original lists.
- **Typists without accounts.** Your first finished test gives your browser a typist with a generated name. Rename it on `/me`, where a key link takes the same typist to another device.
- **Offline results.** A finished test waits in the browser outbox and retries when the connection returns. If browser storage is unavailable, keep the tab open until the result saves.
- **Themes and motion.** Light, dark or the system's. Smooth motion is optional: the caret glides along a line and finished lines slide out of view.

| Key | Does |
|---|---|
| <kbd>Tab</kbd> | While typing, restarts with the same text¹. Before the first key, deals new text. In code quotes with tabs, indents. |
| <kbd>Esc</kbd> | On the result, repeats the test just done¹. |
| <kbd>Enter</kbd> | Types a line break (↵) in a quote. After a result, activates the focused “next test” button. |
| <kbd>Shift+Tab</kbd> | Moves keyboard focus out of the typing field. Code quotes and touchscreens also have a restart button. |

¹ As on Monkeytype, a test whose words you have already seen doesn't count. A quote may be retried and still count.

## How it works

```mermaid
flowchart LR
  subgraph browser["Browser"]
    app["app.js<br/>swaps pages in place"]
    island["island.js + core.wasm<br/>typing surface"]
    outbox[("localStorage<br/>outbox")]
  end
  subgraph server["typer, one native binary"]
    loop["nbio event loop<br/>io_uring · kqueue"]
    engine["engine<br/>replays every record"]
    db[("SQLite")]
  end
  app -- "pages, packs" --> loop
  island -- "finished test" --> outbox
  outbox -- "POST /results" --> loop
  loop --> engine --> db
  island -. "same engine code" .- engine
```

- **Engine** (`src/engine`) compiles into both the server and the island: the test state machine, word generation, quote packs, the stats, the result renderer (HTML and SVG) and the record format.
- **Island** (`src/island`, `wasm32-freestanding`) lays the text out and draws it on a canvas, so a keystroke repaints only the words it changed. The caret is a DOM element moved with a CSS transform, so its glide runs on the compositor. `web/island.js` forwards input events, runs the draw commands and keeps the outbox.
- **Pages** are server-rendered HTML that work without script. With it, `web/app.js` fetches the next page on pointer-down and swaps it in place, so nothing reloads and the wasm instance stays alive.
- **Server** (`src/server`) is one `core:nbio` event loop over SQLite. It serves the pages, content-hashed assets precompressed with brotli and gzip, language packs brotli-compressed at build time, quote queue windows, and the result API.

**Results are re-derived, never trusted.** A result is stored as its record: the setup, the target text and every keystroke the engine applied. The server replays each upload through the same engine and ignores any number the client sends. It also checks that a record has the shape the island gives it: a time test ends exactly its length after it began, a words test has exactly its count of words, and a quote result's words are that quote's.

**Identity** is a random 256-bit token in an `HttpOnly`, `SameSite=Lax` cookie, of which the server keeps only the SHA-256. Every POST must come from the site's own origin, and writes are rate-limited per client address.

The Books texts are served a deal at a time (20 quotes); word lists load on demand. They aren't embedded in WASM. To measure a build use `wc -c build/web/*.br` (scripts, styles and WASM, excluding fonts).

## Build and run

You need Odin at the version in [`.odinversion`](.odinversion), `clang` and `wasm-ld` on your PATH, `brotli`, `gzip` and the SQLite library.

```sh
./build.sh upstream   # fetch Monkeytype's word lists and quotes, pinned in upstream.commit
./build.sh            # build the packs, the web assets, core.wasm and build/typer
build/typer serve /tmp/typer --packs build/packs
```

Run `./scripts/test.sh` with Python 3.9+ and Node.js installed for pack and native checks. Browser tests also need Playwright (see CI).

Then open <http://127.0.0.1:9334>. `./build.sh pack` and `./build.sh web` build single stages.

| Command | What it does |
|---|---|
| `typer serve <data dir>` | Runs the site. `--listen` (default `127.0.0.1:9334`), `--packs` and `--origin` (the public URL, for key links and the origin check) are optional. |
| `typer doctor <data dir>` | Checks the database. |
| `typer claim <data dir> <name>` | Creates the typist `<name>` and gives it every result saved before typists existed, which stay off the leaderboard until claimed. Prints the typist's key link (pass `--origin` for a full URL). Safe while the server runs. |

## Deploy

Run `scripts/deploy.sh` on the server, from a clean, committed tree. It:

1. builds an `x86-64-v3` binary from scratch;
2. installs it as an immutable release under `~/.local/opt/typer/releases/<rev>`;
3. backs up SQLite before a schema upgrade, then switches the `current` link and restarts the `typer.service` user unit;
4. checks `/healthz` and the running executable, and rolls back if either fails;
5. keeps the ten newest releases.

<details>
<summary>First deploy</summary>

<br>

1. Copy `deploy/typer.service` to `~/.config/systemd/user/` and enable it.
2. Copy `deploy/typer.caddy` to `/etc/caddy/conf.d/` and reload Caddy.

</details>

<details>
<summary>Migrations and history data</summary>

<br>

Migrations and the replay backfill run before the server listens. The backfill walks result ids in order and commits in batches of 100. A new result saves its analytics and its typist's per-setup totals in the same transaction. Missing or damaged totals are rebuilt from the per-result summaries and never reject a valid upload. The history page reads those totals through a cache bounded by typists and memory, cleared for a typist when they save a result. Its "How these numbers work" section defines every metric and threshold.

Schema upgrades use the `sqlite3` CLI to save a consistent copy in a private `pre-upgrade.*` directory beside the database. If startup fails, deployment restores that copy before restarting the previous release. If results or typist accounts changed after cutover, deployment stops and preserves both databases for recovery.

</details>

## Credits and license

The [Books shelves](library/) use public-domain prose. The test rules, stats, 444 other word lists and 15,828 other quotes come from [Monkeytype](https://github.com/monkeytypegame/monkeytype) (GPL-3.0), so typer is GPL-3.0 as well; see [`LICENSE`](LICENSE). The fonts are [DM Mono](https://fonts.google.com/specimen/DM+Mono) and [Quando](https://fonts.google.com/specimen/Quando), both under the SIL Open Font License; see [`web/fonts`](web/fonts).

<sub>Screenshots show a local demo with made-up typists.</sub>
