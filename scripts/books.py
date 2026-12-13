#!/usr/bin/env python3
"""Check the frozen Books shelves; --sources DIR regenerates from pinned editions."""
import argparse
import collections
import hashlib
import itertools
import json
import os
from pathlib import Path
import re
import string
import unicodedata

LIB = Path('library')
STATIC = Path(os.getenv('UPSTREAM', 'upstream')) / 'frontend/static'
GROUPS = [[0, 100], [101, 300], [301, 600], [601, 9999]]
LETTERS = dict(catalan='àçèéíïòóúü', english='', finnish='åäö', french='àâçèéêëîïôùûüÿ',
               german='äöüß', italian='àèéìòù', portuguese='áàâãçéêíóôõúü',
               romanian='ăâîșț', spanish='áéíóúüñ', swedish='åäö')
# Historical Romanian editions mark stress, not just letter distinctions.
STRESS = str.maketrans('àèìòùÀÈÌÒÙşţŞŢ', 'aeiouAEIOUșțȘȚ')
PUNCT = str.maketrans({'‘': "'", '’': "'", '«': '"', '»': '"', '„': '"', '“': '"', '”': '"',
                       '–': ' - ', '—': ' - ', '…': '...'})
# Skip entire selections with editorial debris, awkward forms or terms we
# don't want as prompts. Never substitute different words into a quotation.
BAD = re.compile(r'\.\.|\b(?:[a-z]|mr|mrs|dr|st|mme|etc|snr|vol|fig)\.$|\s[.,;]|'
                 r'--|[.!?] *-|\b(?:muie|gutenberg|footnote|illustration|nota|capitolo|chapter|chapitre|'
                 r'(?:jidan|jidov|țigan|gipsy|gyps|gitan|zigeun|neger|nigg|negro|savage|sauvage|sălbatic)\w*)\b', re.I)
ABBREV = re.compile(r'(?:^| )(?:[A-Z]|Mr|Mrs|Dr|St|Mme|Ms|snr|fr|Mlle|Prof|Sr|Sra|Srta|Señ|Don)\.$')


def key(s):
    return ''.join(c for c in s.casefold() if c.isalnum())


class Seen:
    """Reject visible repeats as well as extracts of existing quotes."""
    def __init__(self, originals):
        self.exact = set()
        self.grams = set()
        for original in originals:
            self.add(original['text'], baseline=True)

    def add(self, s, baseline=False):
        words = re.findall(r'\w+', s.casefold())
        grams = {tuple(words[i:i+8]) for i in range(len(words)-7)}
        fresh = key(s) not in self.exact and (not grams or 5 * len(grams & self.grams) <= 2 * len(grams))
        if baseline or fresh:
            self.exact.add(key(s))
            self.grams.update(grams)
        return fresh


def valid(s, alphabet):
    return (55 <= len(s) <= 850 and s.lstrip('"¡¿')[:1].isupper() and s.rstrip('"')[-1:] in '.?!'
            and set(s) <= alphabet and ' '.join(s.split()) == s and not BAD.search(s)
            and not ABBREV.search(s) and not any(w.isupper() and len(w) > 2 for w in re.findall(r'\w+', s))
            and max(map(len, s.split())) <= 28 and dialogue(s))


def dialogue(s):
    # Direction matters: a closing quote followed by an opening one isn't a pair.
    inside = False
    for i, c in enumerate(s):
        if c != '"':
            continue
        if inside and (i == 0 or s[i-1] == ' '):
            return False
        if not inside and i and s[i-1] != ' ':
            return False
        inside = not inside
    return not inside and s.count('¿') <= s.count('?') and s.count('¡') <= s.count('!')


def body(folder, lang, book):
    number, first, last, checksum, _ = book
    text = (folder / f'{number}.txt').read_text(encoding='utf8')
    assert hashlib.sha256(text.encode()).hexdigest() == checksum, number
    text = '\n'.join(text.splitlines()[int(first)-1:int(last)])
    text = unicodedata.normalize('NFC', text).translate(PUNCT)
    if lang == 'romanian':
        text = text.translate(STRESS)
        # Keep adjoining paragraphs together for the longest excerpts.
        text = re.sub(r'(?<=[.!?])\n\n(?=[A-ZĂÂÎȘȚ])', ' ', text)
    return text.replace('--', ' - ').replace('_', '')


def passages(text, alphabet, seen):
    # Greedy longest-first, then fill smaller gaps. Never reuse a sentence.
    candidates = [[] for _ in GROUPS]
    for match in re.finditer(r'(?:[^\n]+\n?)+', text):
        lines = match[0].splitlines()
        if len(lines) >= 3 and all(line.lstrip()[:1].isupper() for line in lines):
            continue
        p = ' '.join(match[0].split())
        if '[' in p or ']' in p or not p:
            continue
        sentences = []
        for part in re.split(r'(?<=[.!?]) ', p):
            if sentences and ABBREV.search(sentences[-1]):
                sentences[-1] += ' ' + part
            else:
                sentences.append(part)
        for i, first in enumerate(sentences):
            if not first.lstrip('"¡¿')[:1].isupper():
                continue
            for j in range(i+1, len(sentences)+1):
                s = ' '.join(sentences[i:j])
                if len(s) > 850:
                    break
                if valid(s, alphabet):
                    group = next(g for g, (_, hi) in enumerate(GROUPS) if len(s) <= hi)
                    span = (match.start(), i, j)
                    # Prefer whole paragraphs; hash breaks ties without PRNG drift.
                    rank = (i != 0 or j != len(sentences), hashlib.sha256(s.encode()).digest())
                    candidates[group].append((rank, span, s))
    # Give a new reader a quick first test, then proceed in source order.
    start, opening = next((span, s) for _, span, s in sorted(candidates[0], key=lambda item: item[1])
                          if seen.add(s))
    used, chosen = set(), [(start[0], start[1], opening)]
    for group, limit in [(3, 35), (0, 54), (2, 60), (1, 90)]:
        for _, (p, i, j), s in sorted(candidates[group]):
            slots = {(p, k) for k in range(i, j)}
            if (p, i) < (start[0], start[2]):
                continue
            if used & slots or not seen.add(s):
                continue
            used.update(slots)
            chosen.append((p, i, s))
            limit -= 1
            if not limit:
                break
    return [s for _, _, s in sorted(chosen)]


def generate(folder, lang, books, alphabet, seen, base):
    counts = collections.Counter()
    quotes = []
    for book in books:
        text = body(folder, lang, book)
        # Frequent nouns with an article or possessive, not arbitrary title case.
        if lang == 'german':
            pattern = (r'\b(?:der|die|dem|den|das|eine?|seine?|ihre?|am|im|zum|zur|vom|beim|eines|einem|'
                       r'einer|des|dieser|diese)\s+([A-ZÄÖÜ][a-zäöüß]{3,12})\b')
            names = {'Heidi', 'Peter', 'Dete', 'Sebastian', 'Trippelli', 'Kessiner', 'Geißenpeter', 'Dörfli',
                     'Kruse', 'Barbel', 'Brigitte', 'Kessine', 'Innstetten', 'Effi', 'Schloon'}
            for noun in re.findall(pattern, text):
                if noun.lower() not in base and noun not in names and not BAD.search(noun):
                    counts[noun] += 1
        for word in re.findall(r"(?<!['-])\b[^\W\d_]+\b(?!['-])", text):
            if (word.islower() and 4 <= len(word) <= 13 and set(word) <= alphabet
                    and word not in base and not BAD.search(word)):
                counts[word] += 1
        for i, s in enumerate(passages(text, alphabet, seen), 1):
            quotes.append(dict(id=int(book[0])*1000+i, source=book[-1], length=len(s), text=s))
    words = {}
    for w, n in counts.most_common():
        if n < 2 or len(words) == 1000:
            break
        words.setdefault(w.casefold(), w)
    words = list(words.values())
    dump = lambda x: json.dumps(x, ensure_ascii=False)
    return {'quotes': '{"groups": ' + dump(GROUPS) + ', "quotes": [\n' +
            ',\n'.join(map(dump, quotes)) + '\n]}\n',
            'languages': '{"words": [\n' + ',\n'.join(map(dump, words)) + '\n]}\n'}


def check(lang, books, args):
    letters = set(string.ascii_lowercase + LETTERS[lang])
    alphabet = letters | {c.upper() for c in letters} | set(' .,;:!?\'"-' + ('¿¡' if lang == 'spanish' else ''))
    upstream = STATIC / 'quotes' / f'{lang}.json'
    originals = json.loads(upstream.read_bytes())['quotes'] if upstream.exists() else []
    base = {w.lower() for w in json.loads((STATIC / 'languages' / f'{lang}.json').read_bytes())['words']}
    paths = {kind: LIB / kind / f'{lang}_books.json' for kind in ('quotes', 'languages')}
    if args.sources:
        for kind, data in generate(args.sources, lang, books, alphabet, Seen(originals), base).items():
            if args.write:
                paths[kind].write_text(data, encoding='utf8')
            else:
                assert paths[kind].read_bytes() == data.encode(), paths[kind]
    seen = Seen(originals)
    words = json.loads(paths['languages'].read_bytes())['words']
    assert len({w.casefold() for w in words}) == len(words) == 1000 and not {w.lower() for w in words} & base, (lang, len(words))
    if lang == 'german':
        assert sum(w.istitle() for w in words) >= 50
        letters |= {c.upper() for c in letters}
    assert all(4 <= len(w) <= 13 and set(w) <= letters and not BAD.search(w) for w in words)
    pack = json.loads(paths['quotes'].read_bytes())
    assert pack['groups'] == GROUPS
    counts = [0]*4
    ids = set()
    sources = {int(b[0]): b[-1] for b in books}
    for q in pack['quotes']:
        s, n = q['text'], q['id']
        assert n not in ids and 0 < n < 2**31 and q['source'] == sources[n//1000]
        assert q['length'] == len(s) and valid(s, alphabet) and seen.add(s), s
        ids.add(n)
        counts[next(g for g, (_, hi) in enumerate(GROUPS) if len(s) <= hi)] += 1
    assert {n//1000 for n in ids} == sources.keys()
    for number in sources:
        assert next(q["length"] for q in pack["quotes"] if q["id"] == number*1000+1) <= 100
        group_ids = sorted(n % 1000 for n in ids if n//1000 == number)
        assert group_ids == list(range(1, len(group_ids)+1)), number
    assert min(counts) >= 30, (lang, counts)
    print(lang, len(ids), counts)
    return len(ids)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sources', type=Path)
    parser.add_argument('--write', action='store_true', help='replace shelves (do not change released IDs or word order)')
    args = parser.parse_args()
    editions = [line.split('\t') for line in (LIB / 'editions.tsv').read_text(encoding='utf8').splitlines()]
    assert sorted(set(e[0] for e in editions)) == list(LETTERS)
    assert len({e[1] for e in editions}) == len(editions)
    for kind in ('quotes', 'languages'):
        assert {f.stem for f in (LIB / kind).glob('*.json')} == {lang + '_books' for lang in LETTERS}
    print('total', sum(check(lang, [row[1:] for row in rows], args)
                       for lang, rows in itertools.groupby(editions, lambda row: row[0])))
