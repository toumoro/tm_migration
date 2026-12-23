#!/usr/bin/env python3
"""Second pass of crawl.sh: what the pages link to and load. Called by crawl.sh.

    migration/tools/crawl-harvest.py links <output folder of crawl.sh>
    migration/tools/crawl-harvest.py assets <output folder of crawl.sh>

links: the list of pages of crawl.sh comes from the "pages" table, so a plugin is only seen in
its default view. This reads the main content of every downloaded page, on both sites, and keeps
the internal links that lead to another view of a plugin (a news item, an archive period, a
category, a page of a list):
- links that carry parameters (/news/detail?tx_news_pi1[news]=12)
- links without any whose path continues the path of a page and is not itself a page
  (/news/detail/a-title under the page /news/detail): the URL a route enhancer gives a plugin.
  They are grouped as "(path) <page>".
A link of the old site and one of the new site are the same link when they are on the same page
and carry the same parameters, cHash aside, or have the same path. Failing that, when they have
the same link text on that page, as many times on each side: an old site without route enhancers links a
news item by parameters where the new one has a path.
Writes <folder>/follow.tsv, the fixed list that crawl.sh then downloads, and
<folder>/follow-summary.tsv.

The crawler cannot get lost:
- one hop only: links are read from the pages of the first pass, never from a followed URL
- links are sampled by shape (plugin + parameter names, or page + number of path segments
  added), whatever their values: at most
  CRAWL_FOLLOW_PER_SHAPE (5) per shape, CRAWL_FOLLOW_PER_PLUGIN (30) per plugin and
  CRAWL_FOLLOW_MAX (300) in all. The sample is stable from one run to the next
- parameters matching CRAWL_FOLLOW_DENY (search, filters, login, eID) are never followed
- only <a href> of the main content, on the same host, are read: no form, no menu

migration/crawl-urls.txt lists what no link leads to (a feed, a search with a query, a path that
must answer 404): one path per line, optionally followed by its path on the old site. These are
always fetched.

forms: migration/crawl-forms.txt lists the forms to submit: the page, a text that designates the
form, the values to fill in. For each line and each site, this reads the form in the downloaded
page and prepares the request a browser would send: hidden fields and tokens of that site,
default values, then the values of the line. Writes <folder>/forms-requests.tsv, which crawl.sh
sends, and <folder>/forms-submitted.tsv. A form is submitted once, and nothing is read from its
answer but the comparison. Only the forms listed are submitted.

assets: the scripts, stylesheets and images that the pages of the new site load, each one once,
in <folder>/assets.tsv, with whether the page of the old site holds the same reference (an image
address written in the content then fails on both sites, and the migration did not break it).
crawl.sh requests them and crawl-compare.py reports those that fail.

Settings are read from the environment or from migration/config.sh.
"""
import hashlib
import html
import importlib.util
import os
import re
import sys
from collections import Counter, defaultdict
from urllib.parse import parse_qsl, quote, unquote_plus, urlencode, urljoin, urlsplit

TOOLS = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('crawl_compare', os.path.join(TOOLS, 'crawl-compare.py'))
compare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)

PER_SHAPE = int(compare.setting('CRAWL_FOLLOW_PER_SHAPE', '5'))
PER_PLUGIN = int(compare.setting('CRAWL_FOLLOW_PER_PLUGIN', '30'))
MAXIMUM = int(compare.setting('CRAWL_FOLLOW_MAX', '300'))
ASSETS_MAX = int(compare.setting('CRAWL_ASSETS_MAX', '1500'))
DENY = re.compile(compare.setting(
    'CRAWL_FOLLOW_DENY',
    r'^(tx_solr|tx_indexedsearch|tx_kesearch|q$|eID$|logintype$|no_cache$|tx_felogin|token$|__)'))
# Hosts whose absolute links count as internal, separated by spaces. Relative links always do.
HOSTS = set(compare.setting('CRAWL_FOLLOW_HOSTS', '').lower().split())
# Parameters that do not make a link a different one.
IGNORED = {'cHash', 'id', 'L'}
NOT_A_PAGE = re.compile(
    r'^/(fileadmin|uploads|typo3temp|typo3conf|typo3|_assets)/'
    r'|\.(pdf|docx?|xlsx?|pptx?|zip|jpe?g|png|gif|svg|webp|mp[34]|css|js|ics|txt|csv)$', re.I)
OTHER = '(no plugin prefix)'
ROUTED = '(path) '
LISTED = '(crawl-urls.txt)'


def main_content(path):
    body = compare.read(path) or ''
    parts = compare.CONTENT.findall(body)
    return ' '.join(parts) if parts else body


def internal_path(reference):
    """Path and query of an internal reference, None for anything else."""
    reference = html.unescape(reference).strip()
    parts = urlsplit(reference)
    if parts.scheme or parts.netloc:
        if parts.scheme not in ('', 'http', 'https') or parts.netloc.lower() not in HOSTS:
            return None
    if not parts.path and not parts.query:
        return None
    path = parts.path if parts.path.startswith('/') else '/' + parts.path
    return path, parts.query


def safe(url):
    """A URL that xargs, sh and curl take as it is: no quote, space, backslash or bracket."""
    return quote(url, safe="/?&=%:+,;@~-._!*()$")


def links(fragment, page_paths, roots):
    """Yields (plugin, shape, signature, url, denied, text) for each internal link to a view of a plugin.

    Two kinds: a link with parameters, and a link without any whose path continues the path of a
    page (/news/detail/a-title under the page /news/detail): the routed URL of a plugin.
    """
    for match in re.finditer(r'<a\b[^>]*?\bhref\s*=\s*(["\'])(.*?)\1[^>]*>(.*?)</a>', fragment, re.I | re.S):
        target = internal_path(match.group(2))
        if not target or NOT_A_PAGE.search(target[0]):
            continue
        path, query = target
        text = compare.text_of(match.group(3))
        kept = sorted((name, value) for name, value in parse_qsl(query, keep_blank_values=True)
                      if name not in IGNORED)
        if kept:
            names = sorted({name for name, _ in kept})
            prefixed = [re.match(r'([A-Za-z0-9_]+)\[', name) for name in names]
            plugin = next((found.group(1) for found in prefixed if found), OTHER)
            yield (plugin, plugin + ' ' + ','.join(names), '&'.join(f'{n}={v}' for n, v in kept),
                   safe(path + '?' + query), any(DENY.search(name) for name in names), text)
            continue
        plain = path.rstrip('/')
        if plain in page_paths:
            continue
        # The longest page path that this path continues, the roots aside (every path continues them).
        host = plain
        while '/' in host:
            host = host.rsplit('/', 1)[0]
            if host in page_paths and host not in roots:
                rest = plain[len(host):]
                plugin = ROUTED + host
                yield (plugin, f'{plugin} +{rest.count("/")} segment(s)', plain, safe(path), False, text)
                break


def harvest_links(out):
    with open(os.path.join(out, 'urls.tsv'), encoding='utf-8') as handle:
        pages = [line.split('\t') for line in handle.read().splitlines() if line.strip()]
    page_paths = {path.rstrip('/') for _, _, path in pages}
    # The shortest path of each language is its root.
    roots = {min((path.rstrip('/') for _, page_lang, path in pages if page_lang == lang), key=len)
             for lang in {page_lang for _, page_lang, _ in pages}}
    found = {}
    stats = defaultdict(Counter)
    for uid, lang, _ in pages:
        key = f'{uid}-{lang}'
        for side in ('new', 'old'):
            content = main_content(os.path.join(out, side, key + '.html'))
            for plugin, shape, signature, url, denied, text in links(content, page_paths, roots):
                if denied:
                    stats[plugin]['excluded'] += 1
                    continue
                # Same page, same parameters or same path: the same link on both sites.
                entry = found.setdefault((key, plugin, signature), {'shape': shape, 'source': key, 'plugin': plugin})
                entry.setdefault(side, url)
                entry.setdefault(side + ' text', text)
    # What is left on one side only: the two sites may write the same link differently (parameters
    # on the old one, a routed path on the new one). On the same page, the same link text, as many
    # times on each side, is the same link.
    alone = defaultdict(lambda: {'new': defaultdict(list), 'old': defaultdict(list)})
    for identity, entry in found.items():
        side = 'new' if 'old' not in entry else 'old' if 'new' not in entry else None
        if side and entry[side + ' text']:
            alone[identity[0]][side][entry[side + ' text']].append(identity)
    for key, sides in alone.items():
        for text, new_ones in sides['new'].items():
            old_ones = sides['old'].get(text, [])
            # As many on each side ("Read more" on every item of a list): paired in page order.
            if len(new_ones) == len(old_ones):
                for new_one, old_one in zip(new_ones, old_ones):
                    found[new_one]['old'] = found.pop(old_one)['old']
    # The same target linked from several pages is fetched once.
    # A link that is on both sites on one page at least counts as present on both.
    unique = {}
    for (key, plugin, signature), entry in sorted(found.items()):
        entry['signature'] = signature
        kept = unique.get((plugin, signature))
        if kept is None or ('new' in entry and 'old' in entry and not ('new' in kept and 'old' in kept)):
            unique[(plugin, signature)] = entry
    entries = list(unique.values())
    shapes = defaultdict(set)
    for entry in entries:
        entry['id'] = 'f' + hashlib.sha1((entry['plugin'] + '\n' + entry['signature']).encode()).hexdigest()[:10]
        both = 'new' in entry and 'old' in entry
        stats[entry['plugin']]['links'] += 1
        stats[entry['plugin']]['both sites' if both else 'only old' if 'old' in entry else 'only new'] += 1
        shapes[entry['plugin']].add(entry['shape'])
    # Links present on both sites first, then a stable pseudo-random order.
    entries.sort(key=lambda e: (not ('new' in e and 'old' in e), e['id']))
    per_shape, per_plugin, chosen = Counter(), Counter(), []
    for entry in entries:
        if (len(chosen) >= MAXIMUM or per_shape[entry['shape']] >= PER_SHAPE
                or per_plugin[entry['plugin']] >= PER_PLUGIN):
            continue
        per_shape[entry['shape']] += 1
        per_plugin[entry['plugin']] += 1
        stats[entry['plugin']]['followed'] += 1
        chosen.append(entry)
    listed = os.path.join(TOOLS, '..', 'crawl-urls.txt')
    for number, line in enumerate((compare.read(listed) or '').splitlines()):
        fields = line.split()
        if not fields or fields[0].startswith('#'):
            continue
        new, old = fields[0], fields[1] if len(fields) > 1 else fields[0]
        chosen.append({'id': 'l' + hashlib.sha1(new.encode()).hexdigest()[:10], 'new': safe(new), 'old': safe(old),
                       'plugin': LISTED, 'source': f'line {number + 1}', 'shape': LISTED})
        stats[LISTED]['links'] += 1
        stats[LISTED]['both sites'] += 1
        stats[LISTED]['followed'] += 1
        shapes[LISTED].add(new)
    with open(os.path.join(out, 'follow.tsv'), 'w', encoding='utf-8') as handle:
        for entry in chosen:
            handle.write('\t'.join([entry['id'], '0', entry.get('new', ''), entry.get('old', ''),
                                    entry['plugin'], entry['source'], entry['shape']]) + '\n')
    columns = ['links', 'both sites', 'only old', 'only new', 'followed', 'excluded']
    with open(os.path.join(out, 'follow-summary.tsv'), 'w', encoding='utf-8') as handle:
        handle.write('plugin\tshapes\t' + '\t'.join(columns) + '\n')
        for plugin in sorted(stats):
            handle.write('\t'.join([plugin, str(len(shapes[plugin]))] + [str(stats[plugin][c]) for c in columns]) + '\n')
    print(f'{len(chosen)} URL(s) to follow, from {len(entries)} distinct link(s) to a plugin view')
    print(f'{"plugin":32} {"shapes":>6} ' + ' '.join(f'{c:>10}' for c in columns))
    for plugin in sorted(stats):
        print(f'{plugin[:32]:32} {len(shapes[plugin]):6d} ' + ' '.join(f'{stats[plugin][c]:10d}' for c in columns))


FIELD = re.compile(r'<input\b[^>]*>|<select\b[^>]*>.*?</select>|<textarea\b[^>]*>.*?</textarea>|<button\b[^>]*>',
                   re.I | re.S)


def form_request(page_path, body, wanted, overrides):
    """(signature, method, url, data) of the first form of the page that matches, or None.

    The fields are those a browser sends when nothing is filled in: hidden fields and tokens,
    default values, checked boxes, selected options, the first submit button. The values of the
    line then replace them.
    """
    for found in re.finditer(r'<form\b([^>]*)>(.*?)</form>', body, re.S | re.I):
        tag, inner = found.group(1), found.group(2)
        signature = compare.forms_of(found.group(0))[0]['signature']
        action = compare.attribute(tag, 'action')
        if wanted != '*' and wanted not in signature and wanted not in action:
            continue
        pairs, submit = [], None
        for field in FIELD.finditer(inner):
            element = field.group(0)
            opening = element[:element.index('>') + 1]
            name = compare.attribute(opening, 'name')
            if not name or re.search(r'\sdisabled\b', opening, re.I):
                continue
            value = compare.attribute(opening, 'value')
            kind = element[1:9].lower()
            if kind.startswith('select'):
                options = re.findall(r'<option\b([^>]*)>(.*?)(?=<option\b|</option>|</select>|</optgroup>)', element, re.I | re.S)
                chosen = [option for option in options if re.search(r'\sselected\b', option[0], re.I)]
                if not chosen and options and not re.search(r'\smultiple\b', opening, re.I):
                    chosen = options[:1]
                for attributes, label in chosen:
                    with_value = re.search(r'\bvalue\s*=', attributes, re.I)
                    pairs.append((name, compare.attribute(attributes, 'value') if with_value else compare.text_of(label)))
            elif kind.startswith('textarea'):
                pairs.append((name, html.unescape(re.sub(r'^<textarea\b[^>]*>|</textarea>$', '', element, flags=re.I | re.S))))
            else:
                type_ = (compare.attribute(opening, 'type') or ('submit' if kind.startswith('button') else 'text')).lower()
                if type_ in ('submit', 'image'):
                    submit = submit or (name, value)
                elif type_ in ('checkbox', 'radio'):
                    if re.search(r'\schecked\b', opening, re.I):
                        pairs.append((name, value or 'on'))
                elif type_ not in ('button', 'reset', 'file'):
                    pairs.append((name, value))
        if submit and submit[0] not in {name for name, _ in overrides}:
            pairs.append(submit)
        replaced = {name for name, _ in overrides}
        pairs = [(name, value) for name, value in pairs if name not in replaced] + list(overrides)
        # A relative action is resolved as a browser does: from <base href> when the page has one.
        base = re.search(r'<base\b[^>]*>', body, re.I)
        origin = urljoin(page_path or '/', compare.attribute(base.group(0), 'href')) if base else (page_path or '/')
        target = internal_path(urljoin(origin, action)) if action else (page_path or '/', '')
        if not target:
            return None
        method = (compare.attribute(tag, 'method') or 'get').lower()
        if method == 'post':
            return signature, 'post', safe(target[0] + ('?' + target[1] if target[1] else '')), urlencode(pairs) or '-'
        # A browser replaces the query of the action by the fields.
        return signature, 'get', safe(target[0] + ('?' + urlencode(pairs) if pairs else '')), '-'
    return None


def harvest_forms(out):
    with open(os.path.join(out, 'urls.tsv'), encoding='utf-8') as handle:
        pages = [line.split('\t') for line in handle.read().splitlines() if line.strip()]
    keys = {path.rstrip('/') or '/': f'{uid}-{lang}' for uid, lang, path in pages}
    requests, submitted = [], []
    listed = os.path.join(TOOLS, '..', 'crawl-forms.txt')
    for number, line in enumerate((compare.read(listed) or '').splitlines(), 1):
        fields = line.split()
        if not fields or fields[0].startswith('#'):
            continue
        if len(fields) < 2:
            sys.exit(f'crawl-forms.txt, line {number}: expected <page path> <text of the form> [field=value ...]')
        path, wanted = fields[0], unquote_plus(fields[1])
        overrides = [(unquote_plus(name), unquote_plus(value))
                     for name, _, value in (field.partition('=') for field in fields[2:])]
        key = keys.get(path.rstrip('/') or '/')
        if key is None:
            sys.exit(f'crawl-forms.txt, line {number}: {path} is not a page of this crawl (see urls.tsv)')
        identifier = 's' + hashlib.sha1(line.strip().encode()).hexdigest()[:10]
        status = {}
        for side in ('new', 'old'):
            request = form_request(path, compare.read(os.path.join(out, side, key + '.html')) or '', wanted, overrides)
            status[side] = request
            if request:
                requests.append([identifier, side, request[1], request[2], request[3]])
        method = (status['new'] or status['old'] or ('', '?'))[1]
        submitted.append([identifier, '0', path, wanted, f'line {number}', '1' if status['new'] else '0',
                          '1' if status['old'] else '0', (status['new'] or ('',))[0],
                          method + ' ' + ' '.join(f'{name}={value}' for name, value in overrides)])
    for name, rows in (('forms-requests.tsv', requests), ('forms-submitted.tsv', submitted)):
        with open(os.path.join(out, name), 'w', encoding='utf-8') as handle:
            for row in rows:
                handle.write('\t'.join(row) + '\n')
    missing = [row for row in submitted if '0' in row[5:7]]
    print(f'{len(submitted)} form(s) to submit' + (f', {len(missing)} not found on one site at least' if missing else ''))


def harvest_assets(out):
    with open(os.path.join(out, 'urls.tsv'), encoding='utf-8') as handle:
        pages = [line.split('\t') for line in handle.read().splitlines() if line.strip()]
    patterns = [
        ('script', r'<script\b[^>]*?\bsrc\s*=\s*(["\'])(.*?)\1'),
        ('style', r'<link\b(?=[^>]*\brel\s*=\s*["\']?[^"\'>]*stylesheet)[^>]*?\bhref\s*=\s*(["\'])(.*?)\1'),
        ('image', r'<img\b[^>]*?\bsrc\s*=\s*(["\'])(.*?)\1'),
    ]
    def references(side, key):
        body = compare.read(os.path.join(out, side, key + '.html')) or ''
        for kind, pattern in patterns:
            for match in re.finditer(pattern, body, re.I | re.S):
                target = internal_path(match.group(2))
                if target and not match.group(2).startswith('data:'):
                    yield kind, safe(target[0] + ('?' + target[1] if target[1] else ''))

    used, on_old = {}, set()
    for uid, lang, _ in pages:
        key = f'{uid}-{lang}'
        for kind, url in references('new', key):
            used.setdefault(url, [kind, 0, key])[1] += 1
        # The same reference in the old page: it comes from the content, not from the migration.
        on_old.update(url for _, url in references('old', key))
    order = {'script': 0, 'style': 1, 'image': 2}
    assets = sorted(used.items(), key=lambda item: (order[item[1][0]], item[0]))
    with open(os.path.join(out, 'assets.tsv'), 'w', encoding='utf-8') as handle:
        for number, (url, (kind, count, first)) in enumerate(assets[:ASSETS_MAX]):
            handle.write(f'a{number}\t{kind}\t{url}\t{count}\t{first}\t{"same reference on the old site" if url in on_old else "new site only"}\n')
    left = max(0, len(assets) - ASSETS_MAX)
    print(f'{min(len(assets), ASSETS_MAX)} asset(s) to request' + (f', {left} image(s) left out (CRAWL_ASSETS_MAX)' if left else ''))


if __name__ == '__main__':
    commands = {'links': harvest_links, 'assets': harvest_assets, 'forms': harvest_forms}
    if len(sys.argv) != 3 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    commands[sys.argv[1]](sys.argv[2])
