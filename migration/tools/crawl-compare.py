#!/usr/bin/env python3
"""Compare the pages downloaded by crawl.sh: old site against new site.

    migration/tools/crawl-compare.py <output folder of crawl.sh> [--details N]

For each page (uid, language): HTTP status, presence of an error message, title, text of the
main content and number of images and links in it. The main content is what lies between the
HTML comments named by CRAWL_CONTENT_BEGIN and CRAWL_CONTENT_END (default: the TYPO3SEARCH
markers); the whole body is used when a page has no such comment.
Writes <folder>/report.tsv (one line per page) and prints a summary by kind of difference.
Exit code 1 when a page of the new site shows an error that the old site does not show.

Settings are read from the environment or from migration/config.sh:
CRAWL_CONTENT_BEGIN, CRAWL_CONTENT_END, CRAWL_ERROR_MARKERS (strings separated by "|").
"""
import html
import os
import re
import sys
from collections import Counter, defaultdict

ERROR_MARKERS = [
    'Oops, an error occurred',
    'TYPO3 Exception',
    'Whoops, looks like something went wrong',
    'Fatal error',
    'Uncaught',
    'has no rendering definition',
]


def setting(name, default):
    """Environment first, then a plain NAME=value line of migration/config.sh."""
    if os.environ.get(name):
        return os.environ[name]
    config = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'config.sh')
    try:
        with open(config, encoding='utf-8') as handle:
            for line in handle:
                found = re.match(r'\s*' + re.escape(name) + r'=(.*)$', line)
                if found:
                    return found.group(1).strip().strip('\'"')
    except FileNotFoundError:
        pass
    return default


BEGIN = setting('CRAWL_CONTENT_BEGIN', 'TYPO3SEARCH_begin')
END = setting('CRAWL_CONTENT_END', 'TYPO3SEARCH_end')
ERROR_MARKERS += [marker for marker in setting('CRAWL_ERROR_MARKERS', '').split('|') if marker]
CONTENT = re.compile(r'<!--\s*' + re.escape(BEGIN) + r'\s*-->(.*?)<!--\s*' + re.escape(END) + r'\s*-->', re.S)


def read(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as handle:
            return handle.read()
    except FileNotFoundError:
        return None


def text_of(fragment):
    fragment = re.sub(r'<(script|style)\b.*?</\1>', ' ', fragment, flags=re.S | re.I)
    fragment = re.sub(r'<!--.*?-->', ' ', fragment, flags=re.S)
    fragment = re.sub(r'<[^>]+>', ' ', fragment)
    return re.sub(r'\s+', ' ', html.unescape(fragment)).strip()


def analyse(folder, key):
    status = (read(os.path.join(folder, key + '.status')) or '').split()
    body = read(os.path.join(folder, key + '.html')) or ''
    title = re.search(r'<title>(.*?)</title>', body, re.S)
    parts = CONTENT.findall(body)
    main = ' '.join(parts) if parts else (re.search(r'<body\b.*', body, re.S | re.I) or re.search(r'.*', body, re.S)).group(0)
    message = ''
    for marker in ERROR_MARKERS:
        position = body.find(marker)
        if position >= 0:
            message = text_of(re.split(r'<', body[position:position + 200], maxsplit=1)[0])[:160] or marker
            break
    return {
        'code': status[0] if status else 'missing',
        'redirect': status[1] if len(status) > 1 else '',
        'title': text_of(title.group(1)) if title else '',
        'text': text_of(main),
        'images': len(re.findall(r'<img\b', main, re.I)),
        'links': len(re.findall(r'<a\b', main, re.I)),
        'error': message,
    }


def similarity(a, b):
    wa, wb = Counter(re.findall(r'\w+', a.lower())), Counter(re.findall(r'\w+', b.lower()))
    total = sum((wa | wb).values())
    return 1.0 if total == 0 else sum((wa & wb).values()) / total


def classify(old, new, score):
    if new['error'] and new['error'] == old['error']:
        return 'same error on both sites', new['error']
    if new['error']:
        return 'NEW SITE: error', new['error']
    if old['error']:
        return 'old site: error (none on the new site)', old['error']
    if old['code'] != new['code']:
        return f"different HTTP status ({old['code']} -> {new['code']})", new['redirect'] or old['redirect']
    if old['code'] != '200':
        return f"same status {old['code']} on both sites", ''
    if old['title'] != new['title']:
        return 'different title', f"{old['title']} -> {new['title']}"
    if score < 0.9:
        return 'different text (similarity < 90 %)', ''
    if old['images'] != new['images']:
        return 'different number of images', f"{old['images']} -> {new['images']}"
    if old['links'] != new['links']:
        return 'different number of links', f"{old['links']} -> {new['links']}"
    if score < 1.0:
        return 'almost identical text (>= 90 %)', ''
    return 'identical', ''


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ('-h', '--help'):
        sys.exit(__doc__)
    out = sys.argv[1]
    details = int(sys.argv[sys.argv.index('--details') + 1]) if '--details' in sys.argv else 8
    categories = defaultdict(list)
    lines = ['uid\tlang\tpath\tcategory\told_code\tnew_code\tsimilarity\told_images\tnew_images\told_links\tnew_links\tnote']
    with open(os.path.join(out, 'urls.tsv'), encoding='utf-8') as handle:
        pages = [line.rstrip('\n').split('\t') for line in handle if line.strip()]
    for uid, lang, path in pages:
        key = f'{uid}-{lang}'
        old, new = analyse(os.path.join(out, 'old'), key), analyse(os.path.join(out, 'new'), key)
        score = similarity(old['text'], new['text'])
        category, note = classify(old, new, score)
        categories[category].append((uid, lang, path, note))
        lines.append('\t'.join([uid, lang, path, category, old['code'], new['code'], f'{score:.3f}',
                                str(old['images']), str(new['images']), str(old['links']), str(new['links']), note]))
    with open(os.path.join(out, 'report.tsv'), 'w', encoding='utf-8') as handle:
        handle.write('\n'.join(lines) + '\n')
    print(f'{len(pages)} pages compared, report: {os.path.join(out, "report.tsv")}\n')
    for category, items in sorted(categories.items(), key=lambda item: -len(item[1])):
        print(f'{len(items):5d}  {category}')
        if category != 'identical':
            for uid, lang, path, note in items[:details]:
                print(f'         {uid}-{lang} {path}  {note}'.rstrip())
    sys.exit(1 if categories.get('NEW SITE: error') else 0)


if __name__ == '__main__':
    main()
