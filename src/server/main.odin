package server

import "base:runtime"
import "core:crypto"
import "core:fmt"
import "core:net"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:time"

import engine "../engine"

VERSION :: #config(TYPER_VERSION, "dev")

USAGE :: `usage:
  typer serve <data dir> [--listen 127.0.0.1:9334] [--packs <dir>] [--origin https://host]
  typer doctor <data dir>
  typer claim <data dir> <name> [--origin https://host]   give results saved before typists existed to a new typist
  typer version
  typer schema-version`

g_db: Db
g_packs: string
g_origin: string
g_languages: []string
g_language_flags: map[string]engine.Pack_Flags

main :: proc() {
	args := os.args[1:]
	if len(args) == 0 {
		usage()
	}
	switch args[0] {
	case "serve":
		cmd_serve(args[1:])
	case "doctor":
		cmd_doctor(args[1:])
	case "claim":
		cmd_claim(args[1:])
	case "version":
		fmt.println(VERSION)
	case "schema-version":
		fmt.println(len(MIGRATIONS))
	case:
		usage()
	}
}

usage :: proc() -> ! {
	fmt.eprintln(USAGE)
	os.exit(2)
}

@(private)
db_path :: proc(dir: string) -> string {
	return strings.concatenate({dir, "/typer.sqlite"})
}

@(private)
open_db :: proc(dir: string) {
	if err, ok := db_open(&g_db, db_path(dir)); !ok {
		fmt.eprintfln("typer: open database: %s", err)
		os.exit(1)
	}
}

cmd_doctor :: proc(args: []string) {
	if len(args) != 1 {
		usage()
	}
	path := db_path(args[0])
	if _, err := os.stat(path, context.temp_allocator); err == .Not_Exist {
		fmt.println("ok (new database)")
		return
	}
	if open_v2(strings.clone_to_cstring(path), &g_db.conn, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
		fmt.eprintln("doctor: cannot open database read-only")
		os.exit(1)
	}
	defer db_close(&g_db)
	if r := db_check(&g_db); r != "ok" {
		fmt.eprintfln("doctor: quick_check: %s", r)
		os.exit(1)
	}
	fmt.println("ok")
}

cmd_claim :: proc(args: []string) {
	if len(args) != 2 && len(args) != 4 {
		usage()
	}
	if len(args) == 4 {
		if args[2] != "--origin" {
			usage()
		}
		g_origin = strings.trim_right(args[3], "/")
	}
	name, ok := clean_name(args[1])
	if !ok {
		fmt.eprintfln("claim: names are %d-%d letters, digits, spaces, . - _", NAME_MIN, NAME_MAX)
		os.exit(2)
	}
	open_db(args[0])
	token, claimed, cok := db_claim(&g_db, name, time.to_unix_nanoseconds(time.now()) / 1_000_000)
	if !cok {
		fmt.eprintfln("claim: %s (is the name taken?)", sql_error(g_db.conn))
		os.exit(1)
	}
	fmt.printfln("%s now owns %d result(s). Open this once in your browser:\n%s", name, claimed, key_link(token))
}

cmd_serve :: proc(args: []string) {
	if len(args) < 1 {
		usage()
	}
	data_dir := args[0]
	listen := "127.0.0.1:9334"
	g_packs = "packs"
	for i := 1; i < len(args); i += 2 {
		if i + 1 >= len(args) {
			usage()
		}
		switch args[i] {
		case "--listen":
			listen = args[i + 1]
		case "--packs":
			g_packs = args[i + 1]
		case "--origin":
			g_origin = strings.trim_right(args[i + 1], "/")
		case:
			usage()
		}
	}
	ep, ok := net.parse_endpoint(listen)
	if !ok {
		fmt.eprintfln("serve: bad --listen %s", listen)
		os.exit(2)
	}
	if err := os.make_directory_all(data_dir); err != nil && err != .Exist {
		fmt.eprintfln("serve: data dir %s: %v", data_dir, err)
		os.exit(1)
	}
	open_db(data_dir)
	defer db_close(&g_db)
	if !load_languages() || !load_quotes() {
		os.exit(1)
	}
	if !history_backfill(g_db.conn) {
		fmt.eprintfln("serve: history backfill: %s", sql_error(g_db.conn))
		os.exit(1)
	}
	assets_init()
	if !serve(ep, route) {
		os.exit(1)
	}
}

@(private)
load_languages :: proc() -> bool {
	path := strings.concatenate({g_packs, "/languages.tsv"})
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("serve: %s: %v (run ./build.sh pack)", path, err)
		return false
	}
	names := make([dynamic]string)
	g_language_flags = make(map[string]engine.Pack_Flags)
	for line in strings.split_lines(string(data)) {
		fields := strings.split(line, "\t")
		if len(fields) == 3 {
			flags, valid := strconv.parse_u64(fields[2], 10)
			if !valid do return false
			g_language_flags[fields[0]] = transmute(engine.Pack_Flags)u32(flags)
			append(&names, fields[0])
		}
	}
	g_languages = names[:]
	return true
}

@(private)
known_language :: proc(name: string) -> bool {
	for l in g_languages {
		if l == name {
			return true
		}
	}
	return false
}

route :: proc(req: ^Request, res: ^Response) {
	get := req.method == "GET" || req.method == "HEAD"
	post := req.method == "POST"
	if post && !same_origin(req) {
		respond_text(res, 403, "cross-origin")
		return
	}
	p := req.path
	switch {
	case p == "/" && get:
		test_page(req, res)
	case strings.has_prefix(p, "/assets/") && get:
		if !serve_asset(req, res) {
			respond_text(res, 404, "not found")
		}
	case strings.has_prefix(p, "/packs/") && get:
		serve_pack(req, res)
	case p == "/books" && get:
		b := strings.builder_make()
		render_books_page(&b, page_for(req))
		html_response(res, &b)
	case p == "/quotes" && get:
		quotes_window(req, res)
	case p == "/results" && post:
		post_result(req, res)
	case strings.has_prefix(p, "/results/") && get:
		result_page(req, res)
	case p == "/history" && get:
		history_page(req, res)
	case p == "/leaderboard" && get:
		leaderboard_page(req, res)
	case p == "/me" && get:
		me_page(req, res)
	case p == "/me/session" && post:
		if !valid_token(cookie(req, ID_COOKIE)) do set_header(res, "set-cookie", id_cookie(new_token()))
		respond_text(res, 200, "ok")
	case p == "/me/name" && post:
		rename(req, res)
	case p == "/me/forget" && post:
		set_header(res, "set-cookie", clear_id_cookie())
		redirect(res, "/")
	case p == "/key" && post, strings.has_prefix(p, "/key/") && get:
		use_key(req, res)
	case p == "/settings" && get:
		settings_page(req, res)
	case p == "/settings" && post:
		save_settings(req, res)
	case p == "/theme" && post:
		toggle_theme(req, res)
	case p == "/languages" && get:
		languages_page(req, res)
	case p == "/healthz" && get:
		respond_text(res, 200, "ok")
	case p == "/readyz" && get:
		if r := db_check(&g_db); r == "ok" {
			respond_text(res, 200, "ok")
		} else {
			respond_text(res, 500, r)
		}
	case:
		allow := ""
		switch {
		case p == "/results", p == "/me/session", p == "/me/forget", p == "/me/name", p == "/key", p == "/theme":
			allow = "POST"
		case p == "/settings":
			allow = "GET, HEAD, POST"
		case p == "/", p == "/books", p == "/healthz", p == "/readyz", p == "/history", p == "/leaderboard", p == "/me", p == "/quotes", p == "/languages", strings.has_prefix(p, "/results/"), strings.has_prefix(p, "/key/"), strings.has_prefix(p, "/assets/"), strings.has_prefix(p, "/packs/"):
			allow = "GET, HEAD"
		}
		if allow == "" {
			respond_text(res, 404, "not found")
		} else {
			set_header(res, "allow", allow)
			respond_text(res, 405, "method not allowed")
		}
	}
}

// Writes must come from our own pages (SameSite=Lax cookies already keep the
// identity out of cross-site posts; this keeps the rest out too).
@(private)
same_origin :: proc(req: ^Request) -> bool {
	o := header(req, "origin")
	return header(req, "sec-fetch-site") != "cross-site" && (g_origin == "" || o == g_origin)
}

@(private)
html_response :: proc(res: ^Response, b: ^strings.Builder) {
	res.type = "text/html; charset=utf-8"
	res.body = transmute([]u8)strings.to_string(b^)
}

THEME_COOKIE :: "typer_theme"
PREFS_COOKIE :: "typer_prefs"
SETUP_COOKIE :: "typer_setup"
LONG_COOKIE :: "; Path=/; Max-Age=31536000; SameSite=Lax"

@(private)
page_for :: proc(req: ^Request) -> Page {
	p: Page
	switch cookie(req, THEME_COOKIE) {
	case "light":
		p.theme = "light"
	case "dark":
		p.theme = "dark"
	}
	p.caret = .Medium
	caret := query_value(cookie(req, PREFS_COOKIE), "caret")
	for c in Caret {
		if CARET_NAMES[c] == caret {
			p.caret = c
		}
	}
	p.user, _, p.known = current_user(req)
	return p
}

MODE2_MAX :: 1000 // the most seconds or words a test can ask for

@(private)
setup_from_query :: proc(q: string) -> (s: Test_Setup, ok: bool) {
	s = DEFAULT_SETUP
	switch query_value(q, "mode") {
	case "time":
		s.mode = .Time
	case "words":
		s.mode = .Words
	case "quote":
		s.mode = .Quote
	case:
		return s, false
	}
	if s.mode == .Quote {
		raw := query_value(q, "q")
		g, gok := strconv.parse_int(raw, 10)
		if raw != "" && !gok do return s, false
		if gok {
			if g < 1 || g > int(QUOTE_ALL) {
				return s, false
			}
			s.quotes = u32(g)
		}
	} else {
		n, nok := strconv.parse_int(query_value(q, "n"), 10)
		if !nok || n < 1 || n > MODE2_MAX {
			return s, false
		}
		s.mode2 = i32(n)
		s.punctuation = query_value(q, "p") == "1"
		s.numbers = query_value(q, "num") == "1"
	}
	if lang := query_value(q, "lang"); lang != "" {
		if !known_language(lang) && (s.mode != .Quote || quote_collection(lang) == nil) {
			return s, false
		}
		s.language = lang
	}
	return s, true
}

@(private)
test_page :: proc(req: ^Request, res: ^Response) {
	s := DEFAULT_SETUP
	if req.query != "" {
		qs, ok := setup_from_query(req.query)
		if !ok {
			respond_text(res, 400, "bad test setup")
			return
		}
		s = qs
	} else if c := cookie(req, SETUP_COOKIE); c != "" {
		if cs, ok := setup_from_query(c); ok {
			s = cs
		}
	}
	page := Test_Page{setup = s}
	recent := migrate_queue(req, res)
	if s.mode == .Quote {
		collection := quote_collection(s.language)
		if id := query_value(req.query, "id"); id != "" {
			n, ok := strconv.parse_u64(id, 10)
			if !ok || n > 0x7fff_ffff || collection == nil {
				respond_text(res, 404, "unknown quote")
				return
			}
			q, found := engine.quote_by_id(&collection.pack, u32(n))
			if !found {
				respond_text(res, 404, "unknown quote")
				return
			}
			page.selected = {q}
			s.quotes = 1 << q.group
			page.setup = s
		}
		if collection == nil {
			redirect(res, fmt.tprintf("/languages?mode=quote&q=%d&lang=%s", s.quotes, url_encode(s.language)))
			return
		}
		seed, pos, ok := queue_cursor(req, recent, collection.pack.language, s.quotes)
		if !ok {
			raw: [8]u8
			crypto.rand_bytes(raw[:])
			seed = transmute(u64)raw
		}
		page.seed = seed
		page.from = pos
		page.quotes = deal_quotes(collection, s.quotes, seed, pos, DEAL)
		if len(page.quotes) == 0 && s.quotes != QUOTE_ALL {
			s.quotes = QUOTE_ALL
			q := strings.builder_make()
			setup_query(&q, s)
			redirect(res, strings.concatenate({"/?", strings.to_string(q)}))
			return
		}
	}
	if req.query != "" && len(page.selected) == 0 {
		q := strings.builder_make()
		setup_query(&q, s)
		set_header(res, "set-cookie", strings.concatenate({SETUP_COOKIE, "=", url_encode(strings.to_string(q)), LONG_COOKIE, "; HttpOnly"}))
	}
	b := strings.builder_make()
	render_test_page(&b, page_for(req), page)
	html_response(res, &b)
}

// The next quotes of a browser's queue, for the island to refill itself.
@(private)
quotes_window :: proc(req: ^Request, res: ^Response) {
	q := req.query
	collection := quote_collection(query_value(q, "lang"))
	groups, gok := strconv.parse_int(query_value(q, "q"), 10)
	seed, sok := strconv.parse_u64(query_value(q, "seed"), 16)
	from, fok := strconv.parse_int(query_value(q, "from"), 10)
	if collection == nil || !gok || !sok || !fok || groups < 1 || groups > int(QUOTE_ALL) || from < 0 || from > QUEUE_MAX {
		respond_text(res, 400, "bad quote window")
		return
	}
	b := strings.builder_make()
	write_quotes_json(&b, collection, deal_quotes(collection, u32(groups), seed, from, DEAL))
	res.type = "application/json"
	res.body = transmute([]u8)strings.to_string(b)
}

@(private)
serve_pack :: proc(req: ^Request, res: ^Response) {
	name := strings.trim_suffix(strings.trim_prefix(req.path, "/packs/"), ".bin")
	if !known_language(name) || !strings.has_suffix(req.path, ".bin") {
		respond_text(res, 404, "not found")
		return
	}
	// build.sh compresses every pack: the large lists shrink about five times.
	br := encoding_quality(header(req, "accept-encoding"), "br") > 0
	data, ok := pack_mapping(strings.concatenate({name, ".bin.br" if br else ".bin"}))
	if !ok {
		respond_text(res, 404, "not found")
		return
	}
	res.type = "application/octet-stream"
	res.cache = "public, max-age=86400"
	res.body = data
	res.shared_body = true
	set_header(res, "vary", "accept-encoding")
	if br do res.encoding = "br"
}

// Packs are up to 10 MB and stay on the wire as long as the client takes to
// read them. Mapped once and kept, they are shared, reclaimable file pages;
// read per request, a few slow downloads held more than the service may use.
@(private)
g_pack_maps: map[string][]u8

@(private)
pack_mapping :: proc(file: string) -> ([]u8, bool) {
	if data, ok := g_pack_maps[file]; ok {
		return data, true
	}
	path := strings.clone_to_cstring(strings.concatenate({g_packs, "/lang/", file}, context.temp_allocator), context.temp_allocator)
	fd := posix.open(path, {})
	if fd < 0 {
		return nil, false
	}
	defer posix.close(fd)
	st: posix.stat_t
	if posix.fstat(fd, &st) != .OK || st.st_size <= 0 {
		return nil, false
	}
	p := posix.mmap(nil, uint(st.st_size), {.READ}, {.PRIVATE}, fd)
	if p == posix.MAP_FAILED {
		return nil, false
	}
	if g_pack_maps == nil {
		g_pack_maps = make(map[string][]u8, 16, runtime.heap_allocator())
	}
	data := ([^]u8)(p)[:st.st_size]
	g_pack_maps[strings.clone(file, runtime.heap_allocator())] = data
	return data, true
}

// Cache validated read-only pack views; verifying a result only visits its words.
g_word_lists: map[string]engine.Word_List

generated_targets :: proc(t: ^engine.Test, setup: engine.Setup, events: int) -> bool {
	n := int(engine.word_count(t))
	bound := int(setup.mode2) if setup.mode == .Words else int(max(i32))
	if n < min(bound, engine.WORDS_AHEAD) || n > min(bound, events + engine.WORDS_AHEAD) do return false
	list, found := g_word_lists[setup.language]
	if !found {
		data, mapped := pack_mapping(strings.concatenate({setup.language, ".bin"}))
		if !mapped do return false
		pack, valid := engine.pack_view(data)
		if !valid || pack.list.name != setup.language do return false
		if g_word_lists == nil do g_word_lists = make(map[string]engine.Word_List, runtime.heap_allocator())
		list = pack.list
		g_word_lists[list.name] = list
	}
	variant: engine.Generator
	engine.generator_init(&variant, list, setup.seed, .Punctuation in setup.flags, .Numbers in setup.flags)
	variant.legacy = setup.version == 1
	scratch: virtual.Arena
	_ = virtual.arena_init_growing(&scratch)
	defer virtual.arena_destroy(&scratch)
	context.temp_allocator = virtual.arena_allocator(&scratch)
	for i in 0 ..< n {
		virtual.arena_free_all(&scratch)
		expected := engine.generator_next(&variant, i, bound)
		target := engine.target_word(t, i32(i))
		if i != bound - 1 {
			if len(target) == 0 || target[len(target)-1] != ' ' do return false
			target = target[:len(target)-1]
		}
		index := 0
		for ch in expected {
			if index == len(target) || target[index] != ch do return false
			index += 1
		}
		if index != len(target) do return false
	}
	return true
}

Replayed :: struct {
	view:  engine.Result_View,
	test:  engine.Test,
	quote: engine.Quote,
}

// Re-derives everything about a test from its record, and for quotes checks
// that the words typed are that quote's.
replay :: proc(record: []u8, verify_targets := false, upload := false) -> (r: Replayed, ok: bool) {
	setup, events, dok := engine.record_decode(record, &r.test, upload = upload)
	if !dok {
		return {}, false
	}
	switch setup.mode {
	case .Quote:
		if .Numbers in setup.flags || .Punctuation in setup.flags do return {}, false
		c := g_quotes[setup.language]
		if c == nil {
			return {}, false
		}
		q, found := engine.quote_by_id(&c.pack, u32(setup.mode2))
		if !found || !engine.test_matches_quote(&r.test, q.text) {
			return {}, false
		}
		r.quote = q
	case .Time, .Words:
		if !known_language(setup.language) || setup.mode2 < 1 || setup.mode2 > MODE2_MAX {
			return {}, false
		}
		if verify_targets && !generated_targets(&r.test, setup, len(events)) do return {}, false
		// The island deals a words test exactly its count of words.
		if setup.mode == .Words && engine.word_count(&r.test) != setup.mode2 {
			return {}, false
		}
	case .Zen, .Custom:
		return {}, false
	}
	if !engine.record_replay(&r.test, events) {
		return {}, false
	}
	if verify_targets && setup.mode == .Time {
		// Every advance deals one more target, even if the typist later backspaces.
		furthest := 0
		for e in r.test.inputs {
			position := int(e.word_index)
			if .Commits_Word in e.flags && .Input_Stopped not_in e.flags do position += 1
			furthest = max(furthest, position)
		}
		if int(engine.word_count(&r.test)) != furthest + engine.WORDS_AHEAD do return {}, false
	}
	// The island ends a time test exactly mode2 seconds after it began, so a
	// result filed under a length is one of that length.
	if setup.mode == .Time && r.test.end_ms != r.test.start_ms + f64(setup.mode2) * 1000 {
		return {}, false
	}
	res := engine.build_result(&r.test)
	r.view = engine.Result_View {
		result      = res,
		setup       = setup,
		invalid     = engine.invalid_reason(&r.test, setup, res),
		quote_group = -1,
	}
	if setup.mode == .Quote {
		r.view.quote_group = i32(r.quote.group)
		r.view.quote_source = r.quote.source
		r.view.next_excerpt = next_excerpt(g_quotes[setup.language], r.quote)
	}
	return r, true
}

@(private)
now_ms :: proc() -> i64 {
	return time.to_unix_nanoseconds(time.now()) / 1_000_000
}

@(private)
post_result :: proc(req: ^Request, res: ^Response) {
	if header(req, "content-type") != "application/octet-stream" {
		respond_text(res, 415, "expected application/octet-stream")
		return
	}
	if !allow_write(req) {
		respond_text(res, 429, "slow down")
		return
	}
	r, ok := replay(req.body, verify_targets = true, upload = true)
	if !ok {
		respond_text(res, 400, "not a complete typer record")
		return
	}
	user, token, known := current_user(req)
	if !known && !valid_token(token) do token = new_token()
	v := r.view
	stored := Stored {
		created_at = now_ms(),
		setup      = v.setup,
		qgroup     = v.quote_group,
		wpm        = v.result.wpm,
		raw        = v.result.raw_wpm,
		acc        = v.result.acc,
		cons       = v.result.consistency,
		duration   = v.result.test_duration,
		valid      = v.invalid == "",
		user_id    = user.id,
	}
	id, created, iok := db_insert_result(&g_db, stored, req.body, analysis_encode(analyse_test(&r.test)), token)
	if iok && id == 0 {
		respond_text(res, 409, "result belongs to another typist")
		return
	}
	if iok && !known {
		set_header(res, "set-cookie", id_cookie(token))
		user, _ = db_user_by_token(&g_db, token_sha(token))
	}
	if iok do set_header(res, "x-typist", url_encode(user.name))
	if !iok {
		fmt.eprintfln("event=insert_failed error=%q", sql_error(g_db.conn))
		respond_text(res, 500, "could not store result")
		return
	}
	loc := strings.builder_make()
	strings.write_string(&loc, "/results/")
	strings.write_i64(&loc, id)
	set_header(res, "location", strings.to_string(loc))
	respond_text(res, 201 if created else 200, strings.to_string(loc))
}

@(private)
result_page :: proc(req: ^Request, res: ^Response) {
	id, ok := strconv.parse_i64(strings.trim_prefix(req.path, "/results/"), 10)
	if !ok || id <= 0 {
		respond_text(res, 404, "not found")
		return
	}
	record, stored, found := db_get_record(&g_db, id)
	if !found {
		respond_text(res, 404, "not found")
		return
	}
	r, rok := replay(record)
	if !rok {
		respond_text(res, 500, "stored record does not replay")
		return
	}
	v := r.view
	if !stored.valid && v.invalid == "" do v.invalid = "This saved test could not be verified for the leaderboard."
	v.id = id
	v.typist = stored.user_name
	when_b := strings.builder_make()
	write_date(&when_b, stored.created_at)
	strings.write_string(&when_b, " UTC")
	v.finished_at = strings.to_string(when_b)
	attempts: []Stored
	if v.setup.mode == .Quote && stored.user_id != 0 {
		attempts = db_quote_attempts(&g_db, stored.user_id, v.setup.language, v.setup.mode2)
	}
	b := strings.builder_make()
	render_result_page(&b, page_for(req), v, attempts)
	html_response(res, &b)
}

@(private)
history_page :: proc(req: ^Request, res: ^Response) {
	p := page_for(req)
	h: ^History
	selected := 0
	if p.known {
		h = db_history(&g_db, p.user.id)
		selected = history_selected(h, req.query)
	}
	b := strings.builder_make()
	render_history_page(&b, p, h, selected, req.query)
	html_response(res, &b)
}

// The board a leaderboard URL asks for, or the default one.
@(private)
board_from_query :: proc(q: string) -> Board {
	board := Board{mode = .Time, mode2 = 30, language = "english"}
	switch query_value(q, "mode") {
	case "words":
		board.mode = .Words
		board.mode2 = 25
	case "quote":
		board.mode = .Quote
		board.qgroup = 1
	}
	if n, ok := strconv.parse_int(query_value(q, "n"), 10); ok && n > 0 && n <= MODE2_MAX {
		board.mode2 = i32(n)
	}
	// q is a group mask, as on the test page; a board shows one group.
	if m, ok := strconv.parse_int(query_value(q, "q"), 10); ok {
		for g in 0 ..< engine.QUOTE_GROUPS {
			if m == 1 << uint(g) {
				board.qgroup = i32(g)
			}
		}
	}
	if lang := query_value(q, "lang"); lang != "" && (known_language(lang) || g_quotes[lang] != nil) {
		board.language = lang
	}
	if board.mode == .Quote {
		board.language = engine.quote_language(board.language)
		if c := g_quotes[board.language]; c != nil && c.counts[board.qgroup] == 0 {
			for count, i in c.counts {
				if count > 0 {
					board.qgroup = i32(i)
					break
				}
			}
		}
	}
	return board
}

@(private)
leaderboard_page :: proc(req: ^Request, res: ^Response) {
	board := board_from_query(req.query)
	if board.mode == .Quote && g_quotes[board.language] == nil {
		redirect(res, "/languages?board=1&mode=quote")
		return
	}
	b := strings.builder_make()
	render_leaderboard_page(&b, page_for(req), board, db_board(&g_db, board))
	html_response(res, &b)
}

@(private)
me_page :: proc(req: ^Request, res: ^Response) {
	p := page_for(req)
	_, token, _ := current_user(req)
	message := ""
	problem := false
	switch query_value(req.query, "m") {
	case "saved":
		message = "Saved."
	case "taken":
		message, problem = "That name is taken.", true
	case "invalid":
		message, problem = "Names are 2–24 letters, digits, spaces, dots, dashes or underscores.", true
	case "welcome":
		message = "This browser now types as you."
	}
	b := strings.builder_make()
	render_me_page(&b, p, token, message, problem)
	html_response(res, &b)
}

@(private)
rename :: proc(req: ^Request, res: ^Response) {
	user, _, known := current_user(req)
	if !known {
		redirect(res, "/me")
		return
	}
	if !allow_write(req) {
		respond_text(res, 429, "slow down")
		return
	}
	name, ok := clean_name(query_value(string(req.body), "name"))
	if !ok {
		redirect(res, "/me?m=invalid")
		return
	}
	switch db_rename_user(&g_db, user.id, name) {
	case .Renamed:
		redirect(res, "/me?m=saved")
	case .Taken:
		redirect(res, "/me?m=taken")
	case .Failed:
		respond_text(res, 500, "could not rename")
	}
}

@(private)
use_key :: proc(req: ^Request, res: ^Response) {
	token := strings.trim_prefix(req.path, "/key/")
	if req.method == "POST" do token = query_value(string(req.body), "token")
	if !valid_token(token) {
		respond_text(res, 404, "not found")
		return
	}
	if _, ok := db_user_by_token(&g_db, token_sha(token)); !ok {
		respond_text(res, 404, "not found")
		return
	}
	if req.method != "POST" {
		b := strings.builder_make()
		page := page_for(req)
		page_start(&b, page, "Use a typist key", "key")
		strings.write_string(&b, `<h1>Use this typist key?</h1>`)
		if page.known do strings.write_string(&b, `<p>This changes the typist on this browser. Save your <a href="/me">current key link</a> first.</p>`)
		fmt.sbprintf(&b, `<form action="/key" method="post"><input type="hidden" name="token" value="%s"><button>Use this key</button></form>`, token)
		page_end(&b)
		html_response(res, &b)
		return
	}
	set_header(res, "set-cookie", id_cookie(token))
	redirect(res, "/me?m=welcome")
}

@(private)
settings_page :: proc(req: ^Request, res: ^Response) {
	b := strings.builder_make()
	render_settings_page(&b, page_for(req))
	html_response(res, &b)
}

@(private)
theme_cookie :: proc(theme: string) -> string {
	if theme == "" {
		return strings.concatenate({THEME_COOKIE, "=; Path=/; Max-Age=0; SameSite=Lax"})
	}
	return strings.concatenate({THEME_COOKIE, "=", theme, LONG_COOKIE})
}

@(private)
save_settings :: proc(req: ^Request, res: ^Response) {
	form := string(req.body)
	caret := query_value(form, "caret")
	for c in Caret {
		if CARET_NAMES[c] == caret {
			set_header(res, "set-cookie", strings.concatenate({PREFS_COOKIE, "=", url_encode(strings.concatenate({"caret=", caret})), LONG_COOKIE}))
		}
	}
	switch query_value(form, "theme") {
	case "light":
		set_header(res, "set-cookie", theme_cookie("light"))
	case "dark":
		set_header(res, "set-cookie", theme_cookie("dark"))
	case "system":
		set_header(res, "set-cookie", theme_cookie(""))
	}
	redirect(res, "/settings")
}

// The no-script theme switch; app.js flips it in place instead.
@(private)
toggle_theme :: proc(req: ^Request, res: ^Response) {
	next := "dark"
	if cookie(req, THEME_COOKIE) == "dark" {
		next = "light"
	}
	set_header(res, "set-cookie", theme_cookie(next))
	back := "/"
	ref := header(req, "referer")
	if g_origin != "" && strings.has_prefix(ref, g_origin) {
		back = ref[len(g_origin):]
	}
	if !strings.has_prefix(back, "/") || strings.has_prefix(back, "//") || strings.contains(back, "\\") {
		back = "/"
	}
	redirect(res, back)
}

@(private)
languages_page :: proc(req: ^Request, res: ^Response) {
	s := DEFAULT_SETUP
	if qs, ok := setup_from_query(req.query); ok {
		s = qs
	} else if query_value(req.query, "mode") == "quote" {
		s.mode = .Quote
	}
	// From a leaderboard: the same board in each language.
	board: Maybe(Board)
	if query_value(req.query, "board") == "1" {
		bd := board_from_query(req.query)
		board = bd
		s.mode, s.language = bd.mode, bd.language
	}
	b := strings.builder_make()
	render_languages_page(&b, page_for(req), s, board, g_quote_languages if s.mode == .Quote else g_languages)
	html_response(res, &b)
}
