package server

import "core:slice"
import "core:strings"

import engine "../engine"

available :: proc(c: ^Quote_Collection, mask: u32) -> int {
	n := 0
	for count, i in c.counts {
		if mask & (1 << u32(i)) != 0 do n += count
	}
	return n
}

// A shelf is a pair of existing pack types. Use the actual packs for counts,
// credits and entry points, not a second catalogue that can drift.
render_books_page :: proc(b: ^strings.Builder, p: Page) {
	page_start(b, p, "Books · typer", "books")
	w(b, `<section class="books"><h2>Books</h2>`)
	w(b, `<p>Shuffle by length or start a book. After each test, <strong>next excerpt</strong> follows the book in order, skipping between selections. <strong>Next test</strong> shuffles.</p>`)
	w(b, `<p>Original languages and historical spellings, with simplified punctuation. <a href="https://github.com/tzekid/typer/tree/main/library">Editions and credits</a></p>`)
	w(b, `<div class="find"><input type="search" placeholder="language, title or author" aria-label="Find books" autofocus data-filter=".shelf li"></div>`)
	w(b, `<p data-none hidden role="status">No books found. Try a language or surname.</p>`)
	for name in g_quote_languages {
		if !strings.has_suffix(name, "_books") do continue
		lang := strings.trim_suffix(name, "_books")
		c := g_quotes[name]
		w(b, `<section class="shelf" data-lang="`)
		engine.html_attr(b, lang)
		w(b, `"><div><h3>`)
		engine.html_text(b, lang)
		w(b, `</h3><div class="mix">`)
		s := Test_Setup{mode = .Quote, language = name, quotes = QUOTE_ALL}
		mode_link(b, "all", s, false)
		for group, i in engine.QUOTE_GROUP_NAMES {
			s.quotes = 1 << u32(i)
			mode_link(b, strings.concatenate({group, " ", int_label(i32(c.counts[i]))}), s, false)
		}
		w(b, `</div>`)
		mode_link(b, "historical 1k vocabulary", {mode = .Words, mode2 = 25, language = name}, false)
		w(b, `</div><ul>`)
		works := make([dynamic]engine.Quote, context.temp_allocator)
		for _, i in c.pack.records {
			q := engine.quote_at(&c.pack, i)
			if len(works) == 0 || q.source != works[len(works)-1].source do append(&works, q)
		}
		slice.sort_by(works[:], proc(a, b: engine.Quote) -> bool {return a.source < b.source})
		for q in works {
			w(b, `<li>`)
			engine.quote_link(b, name, q.id, q.source)
			w(b, `</li>`)
		}
		w(b, `</ul></section>`)
	}
	w(b, `</section>`)
	page_end(b)
}
