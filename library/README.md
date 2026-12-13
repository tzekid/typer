# Books · editions and credits

These are **excerpts**, not complete books, modernized retellings or lines invented for practice. A credit names the work and author, not necessarily the speaker. Some are collections of stories; “next excerpt” can jump scenes or stories. Historical spelling, dialect, attitudes and difficult subject matter survive. Expect occasional transcription errors. The vocabulary packs are **practice lists** mined from the same editions, not quotations or modern frequency dictionaries.

## Sources

Original-language texts from the following public-domain editions, transcribed by volunteers. Follow each catalogue link for the edition, production team and US copyright status. We use only the underlying public-domain prose, not modern introductions, packaging, marks or license boilerplate. Authors died by 1941. Copyright terms vary; check local law before redistributing. See [Project Gutenberg's permissions guidance](https://www.gutenberg.org/policy/permission.html). Project Gutenberg is not affiliated with this project. The underlying public-domain material remains public domain; typer’s scripts and any copyright in this selection and arrangement are available under the [project license](../LICENSE).

### Catalan

- [Josafat · Prudenci Bertrana](https://www.gutenberg.org/ebooks/73408)
- [El meu amic Pellini i altres contes · Prudenci Bertrana](https://www.gutenberg.org/ebooks/74649)
### English

- [Alice's Adventures in Wonderland · Lewis Carroll](https://www.gutenberg.org/ebooks/11)
- [The Time Machine · H. G. Wells](https://www.gutenberg.org/ebooks/35)
- [Anne of Green Gables · L. M. Montgomery](https://www.gutenberg.org/ebooks/45)
- [Pride and Prejudice · Jane Austen](https://www.gutenberg.org/ebooks/1342)
- [The Adventures of Sherlock Holmes · Arthur Conan Doyle](https://www.gutenberg.org/ebooks/1661)
### Finnish

- [Rautatie · Juhani Aho](https://www.gutenberg.org/ebooks/10481)
- [Seitsemän veljestä · Aleksis Kivi](https://www.gutenberg.org/ebooks/11940)
- [Papin rouva · Juhani Aho](https://www.gutenberg.org/ebooks/13663)
### French

- [Le tour du monde en quatre-vingts jours · Jules Verne](https://www.gutenberg.org/ebooks/800)
- [Les misérables I: Fantine · Victor Hugo](https://www.gutenberg.org/ebooks/17489)
### German

- [Effi Briest · Theodor Fontane](https://www.gutenberg.org/ebooks/5323)
- [Heidis Lehr- und Wanderjahre · Johanna Spyri](https://www.gutenberg.org/ebooks/7511)
- [Die Verwandlung · Franz Kafka](https://www.gutenberg.org/ebooks/22367)
### Italian

- [I promessi sposi · Alessandro Manzoni](https://www.gutenberg.org/ebooks/45334)
- [Le avventure di Pinocchio · Carlo Collodi](https://www.gutenberg.org/ebooks/52484)
### Portuguese

- [A Cidade e as Serras · Eça de Queirós](https://www.gutenberg.org/ebooks/18220)
- [Memorias Posthumas de Braz Cubas · Machado de Assis](https://www.gutenberg.org/ebooks/54829)
- [Dom Casmurro · Machado de Assis](https://www.gutenberg.org/ebooks/55752)
### Romanian

- [Povești · Ioan Slavici](https://www.gutenberg.org/ebooks/62916)
- [Nuvele · I. L. Caragiale](https://www.gutenberg.org/ebooks/64597)
### Spanish

- [La Barraca · Vicente Blasco Ibáñez](https://www.gutenberg.org/ebooks/14944)
- [Misericordia · Benito Pérez Galdós](https://www.gutenberg.org/ebooks/21831)
- [Cañas y barro · Vicente Blasco Ibáñez](https://www.gutenberg.org/ebooks/57781)
### Swedish

- [Hemsöborna · August Strindberg](https://www.gutenberg.org/ebooks/30078)
- [Röda rummet · August Strindberg](https://www.gutenberg.org/ebooks/57052)

## Reproduction and compatibility

[editions.tsv](editions.tsv) records language, ebook number, first and last body lines (one-based, inclusive), SHA-256 of the entire UTF-8 download after normalizing CRLF/CR line endings to LF, and in-game credit. We used `https://www.gutenberg.org/cache/epub/NUMBER/pgNUMBER.txt`. Online files can change; a hash mismatch requires reviewing the edition again, not updating a hash blindly. No downloads from this site during builds or CI.

From the repo root, after `./build.sh upstream`:

```sh
python3 scripts/books.py                       # check every checked-in entry
python3 scripts/books.py --sources DIR         # reproduce and compare, DIR/NUMBER.txt (raw bytes)
# --sources DIR --write regenerates files; use only for unpublished shelves
```

The generator normalizes Unicode, folds typography to keyboard punctuation, joins wrapped lines and removes emphasis markup. Romanian stress accents are simplified and comma-below letters standardized. It filters on alphabet, spelling artifacts, punctuation, sentence boundaries and markup, ranks whole paragraphs first with a stable digest tie-break, reserves a short opening, then packs non-overlapping spans and restores reading order. These are heuristics, not an assurance of perfect sentences. Groups are 55–100, 101–300, 301–600 and 601–850 characters. Against the language’s base quotes and accepted selections we reject exact matches ignoring punctuation, spaces and case, and passages with more than 40% repeated eight-word windows.

For words we count repeated lowercase forms of 4–13 letters outside the base vocabulary, plus German nouns suggested by article/possessive context, excluding some known names. We keep 1,000 distinct forms per language, sampled uniformly in-game like other lists. There can be overlap with extended dictionaries, inflected forms and names. Review new alphabets on real keyboards, source spans and samples across all lengths, and check for OCR, verse, slurs and boilerplate before accepting new editions.

`*_books` is a distinct setup. Ordered links use `edition × 1000 + ordinal` (1–999); in-pack sorting follows that ID. **Freeze released packs**, including punctuation, groups, shuffle membership, word order and IDs: old scores, saved records, offline uploads and browser cursors depend on them. Add a new pack name for another edition or selection rather than repacking these in place. The Odin packer combines these JSON inputs with the pinned upstream tree and rejects filename collisions.
