#!/usr/bin/env python3
"""Compare the pages downloaded by crawl.sh: old site against new site.

    migration/tools/crawl-compare.py <output folder of crawl.sh> [--details N]

For each page (uid, language): HTTP status, presence of an error message, title, text of the
main content, number of images and links in it, and its forms (method, parameters of the
action, names of the fields). The main content is what lies between the HTML comments named by
CRAWL_CONTENT_BEGIN and CRAWL_CONTENT_END (default: the TYPO3SEARCH markers); the whole body is
used when a page has no such comment.
The URLs of the second pass (follow.tsv: links with parameters found in the pages, and the lines
of migration/crawl-urls.txt) are compared the same way, under the key f<hash>-0 or l<hash>-0.

Writes <folder>/report.tsv (one line per page or followed URL) and prints a summary by kind of
difference, then what the crawl could not test or found beside the pages:
- plugin coverage (coverage.tsv): for each content type in use that is not a plain content
  element, how many pages hold it, and how many links with parameters and forms were found there.
  A plugin with neither was only seen in its default view
- forms (forms.tsv): never submitted by the crawl, they are to be tested by hand
- scripts, stylesheets and images of the new site that do not answer 200
- what the crawl added to the TYPO3 log of the new site (log-new.txt)
Exit code 1 when a page of the new site shows an error that the old site does not show, when a
script or a stylesheet is missing, or when the log holds an exception.

Settings are read from the environment or from migration/config.sh:
CRAWL_CONTENT_BEGIN, CRAWL_CONTENT_END, CRAWL_ERROR_MARKERS (strings separated by "|").
"""
import html
import os
import re
import sys
from collections import Counter, defaultdict
from urllib.parse import parse_qsl, urlsplit

ERROR_MARKERS = [
    'Oops, an error occurred',
    'TYPO3 Exception',
    'Whoops, looks like something went wrong',
    'Fatal error',
    'Uncaught',
    'has no rendering definition',
]
# Content types that have one view only: no need to look for links or forms on their pages.
PLAIN_CONTENT = re.compile(r'^(text|textpic|textmedia|image|header|bullets|table|uploads|html|div|shortcut|menu_.*)$')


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


def attribute(tag, name):
    found = re.search(r'\b' + name + r'\s*=\s*(["\'])(.*?)\1', tag, re.I | re.S)
    return html.unescape(found.group(2)) if found else ''


def forms_of(fragment):
    """One line per form: method, parameter names of the action, names of the fields."""
    forms = []
    for found in re.finditer(r'<form\b([^>]*)>(.*?)</form>', fragment, re.S | re.I):
        action = attribute(found.group(1), 'action')
        parameters = sorted({name for name, _ in parse_qsl(urlsplit(action).query, keep_blank_values=True)
                             if name not in ('cHash', 'id', 'L')})
        fields = sorted({html.unescape(name) for name in re.findall(
            r'<(?:input|select|textarea|button)\b[^>]*?\bname\s*=\s*["\']([^"\']+)', found.group(2), re.I)})
        forms.append({
            'method': (attribute(found.group(1), 'method') or 'get').lower(),
            'action': action,
            'signature': (attribute(found.group(1), 'method') or 'get').lower() + ' ' + ','.join(parameters)
                         + ' | ' + ','.join(fields),
        })
    return forms


def attributes_of(fragment):
    """What the text does not show: per attribute of the links and images, how many carry it."""
    marks, sizes = Counter(), Counter()
    for tag in re.findall(r'<a\b[^>]*>', fragment, re.I | re.S):
        for name in ('target', 'rel', 'class'):
            # A generated value (a window name made of a hash) differs at each rendering.
            value = re.sub(r'\b[0-9a-f]{32,}\b', '<hash>', ' '.join(sorted(attribute(tag, name).split())))
            if value:
                marks[f'link {name}="{value}"'] += 1
        if attribute(tag, 'title'):
            marks['link with a title'] += 1
    for tag in re.findall(r'<img\b[^>]*>', fragment, re.I | re.S):
        for name in ('class', 'loading'):
            value = ' '.join(sorted(attribute(tag, name).split()))
            if value:
                marks[f'image {name}="{value}"'] += 1
        if attribute(tag, 'alt'):
            marks['image with an alt text'] += 1
        sizes[f'{attribute(tag, "width") or "?"}x{attribute(tag, "height") or "?"}'] += 1
    return marks, sizes


def changes(old, new):
    """The entries of two counters that differ, the largest difference first."""
    names = sorted(set(old) | set(new), key=lambda name: (-abs(old[name] - new[name]), name))
    return [f'{name}: {old[name]} -> {new[name]}' for name in names if old[name] != new[name]]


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
        'forms': forms_of(main),
        # On the whole page: a menu, a slider or a footer is outside the main content.
        'attributes': attributes_of(body),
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
    old_forms, new_forms = (sorted(form['signature'] for form in side['forms']) for side in (old, new))
    if old_forms != new_forms:
        changed = sorted(set(old_forms) ^ set(new_forms)) or ['number of forms']
        return 'different forms', f"{len(old_forms)} -> {len(new_forms)}: {changed[0][:120]}"
    if score < 1.0:
        return 'almost identical text (>= 90 %)', ''
    marks = changes(old['attributes'][0], new['attributes'][0])
    if marks:
        return 'same text, different attributes of links or images', ' | '.join(marks[:3])
    sizes = changes(old['attributes'][1], new['attributes'][1])
    if sizes:
        return 'same text, different image sizes', ' | '.join(sizes[:3])
    return 'identical', ''


def tsv(path):
    return [line.split('\t') for line in (read(path) or '').splitlines() if line.strip()]


def summary(title, categories, details):
    print(title)
    for category, items in sorted(categories.items(), key=lambda item: -len(item[1])):
        print(f'{len(items):5d}  {category}')
        if category != 'identical':
            for uid, lang, path, note in items[:details]:
                print(f'         {uid}-{lang} {path}  {note}'.rstrip())
    print()


def coverage(out, pages, followed, with_form):
    """Plugins in use, and what the crawl saw of them beside their default view."""
    rows = tsv(os.path.join(out, 'content-types.tsv'))
    if not rows:
        return
    compared = {uid for uid, _, _ in pages}
    links_from = Counter(source.rsplit('-', 1)[0] for source in followed)
    types = defaultdict(lambda: {'elements': 0, 'pages': set()})
    for pid, ctype, count in rows:
        if not PLAIN_CONTENT.match(ctype):
            types[ctype]['elements'] += int(count)
            types[ctype]['pages'].add(pid)
    lines = ['content_type\telements\tpages\tpages_compared\tlinks_followed\tpages_with_form\tverdict']
    default_only = []
    for ctype, data in sorted(types.items()):
        seen = data['pages'] & compared
        links = sum(links_from[pid] for pid in seen)
        forms = len(seen & with_form)
        verdict = 'not compared' if not seen else 'default view only' if not links and not forms else 'ok'
        if verdict != 'ok':
            default_only.append(f'{ctype} ({data["elements"]} element(s) on {len(data["pages"])} page(s)): {verdict}')
        lines.append('\t'.join([ctype, str(data['elements']), str(len(data['pages'])), str(len(seen)),
                                str(links), str(forms), verdict]))
    with open(os.path.join(out, 'coverage.tsv'), 'w', encoding='utf-8') as handle:
        handle.write('\n'.join(lines) + '\n')
    print(f'Plugin coverage: {len(types)} content type(s) beside plain content, {os.path.join(out, "coverage.tsv")}')
    if default_only:
        print('  Seen in their default view only (no link with parameters, no form on their pages).')
        print('  If one of them has other views, list a URL of each in migration/crawl-urls.txt:')
        for line in default_only:
            print(f'    {line}')
    print()


def visible(signature):
    """Field names of a form signature, without the technical ones of Extbase."""
    fields = [name for name in signature.split(' | ', 1)[1].split(',') if '[__' not in name and not name.startswith('__')]
    return ','.join(fields) or '(no field of its own) action: ' + signature.split(' | ', 1)[0].split(' ', 1)[1]


def forms_report(out, pages, analysed):
    """Forms of the new site that crawl-forms.txt does not list: nothing submitted them."""
    done = {row[7] for row in tsv(os.path.join(out, 'forms-submitted.tsv')) if len(row) >= 9 and row[5] == '1'}
    distinct = {}
    for uid, lang, path in pages:
        for form in analysed[f'{uid}-{lang}']['forms']:
            if form['signature'] in done:
                continue
            entry = distinct.setdefault(form['signature'], [form, f'{uid}-{lang}', path, 0])
            entry[3] += 1
    with open(os.path.join(out, 'forms.tsv'), 'w', encoding='utf-8') as handle:
        handle.write('pages\tfirst_page\tpath\tmethod\taction\tfields\n')
        for signature, (form, key, path, count) in sorted(distinct.items(), key=lambda item: -item[1][3]):
            handle.write('\t'.join([str(count), key, path, form['method'], form['action'], visible(signature)]) + '\n')
    if distinct:
        print(f'Forms: {len(distinct)} distinct form(s) of the new site were not submitted ({len(done)} were).')
        print(f'  List them in crawl-forms.txt, or test them by hand on both sites: {os.path.join(out, "forms.tsv")}')
        for signature, (form, key, path, count) in sorted(distinct.items(), key=lambda item: -item[1][3])[:10]:
            print(f'    {count:4d} page(s), e.g. {key} {path}  [{form["method"]}] {visible(signature)[:90]}')
        print()


def assets_report(out):
    """Scripts, stylesheets and images of the new site that do not answer 200. Returns the blocking ones."""
    assets = {row[0]: row for row in tsv(os.path.join(out, 'assets.tsv')) if len(row) >= 5}
    if not assets:
        return 0
    status = dict(line.split()[:2] for line in (read(os.path.join(out, 'assets.status')) or '').splitlines()
                  if len(line.split()) >= 2)
    failed = [(row[1], status.get(key, 'missing'), row[2], int(row[3]), row[4], row[5] if len(row) > 5 else '')
              for key, row in assets.items() if status.get(key) != '200']
    blocking = [item for item in failed if item[0] != 'image']
    shared = [item for item in failed if item[0] == 'image' and item[5].startswith('same')]
    own = [item for item in failed if item[0] == 'image' and not item[5].startswith('same')]
    print(f'Assets of the new site: {len(assets)} requested, {len(failed)} not answering 200:'
          f' {len(blocking)} script(s) or stylesheet(s), {len(own)} image(s) that only the new site refers to,'
          f' {len(shared)} image(s) that the old page refers to as well (address written in the content)')
    for kind, code, url, count, first, _ in sorted(blocking + own, key=lambda item: (item[0] == 'image', -item[3]))[:25]:
        print(f'    {kind:6} {code}  {url[:110]}  ({count} page(s), e.g. {first})')
    print()
    return len(blocking)


def log_report(out):
    """What the crawl added to the TYPO3 log of the new site. Returns the number of exceptions."""
    log = read(os.path.join(out, 'log-new.txt'))
    if log is None:
        return 0
    messages = defaultdict(Counter)
    for line in log.splitlines():
        found = re.search(r'\[(EMERGENCY|ALERT|CRITICAL|ERROR|WARNING)\]\s*(.*)', line)
        if not found:
            continue
        text = re.sub(r'request="[^"]*"\s*', '', found.group(2))
        text = re.sub(r'\d{3,}', 'N', text.split(' - {')[0])[:230]
        messages[found.group(1)][text] += 1
    exceptions = sum(sum(messages[level].values()) for level in ('EMERGENCY', 'ALERT', 'CRITICAL'))
    total = {level: sum(counter.values()) for level, counter in messages.items()}
    print('TYPO3 log of the new site during the crawl: '
          + (', '.join(f'{count} {level}' for level, count in total.items()) or 'nothing logged'))
    for level in ('EMERGENCY', 'ALERT', 'CRITICAL', 'ERROR', 'WARNING'):
        for text, count in messages[level].most_common(6 if level in ('ERROR', 'WARNING') else 20):
            print(f'    {count:5d} [{level}] {text}')
    print()
    return exceptions


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ('-h', '--help'):
        sys.exit(__doc__)
    out = sys.argv[1]
    details = int(sys.argv[sys.argv.index('--details') + 1]) if '--details' in sys.argv else 8
    lines = ['uid\tlang\tpath\tcategory\told_code\tnew_code\tsimilarity\told_images\tnew_images\told_links\tnew_links\tnote']
    pages = [row for row in tsv(os.path.join(out, 'urls.tsv')) if len(row) >= 3]
    follow = [row for row in tsv(os.path.join(out, 'follow.tsv')) if len(row) >= 7]
    analysed = {}
    page_categories, follow_categories = defaultdict(list), defaultdict(list)
    attribute_changes = defaultdict(list)

    def compare_one(uid, lang, path, categories, context=''):
        key = f'{uid}-{lang}'
        old, new = analyse(os.path.join(out, 'old'), key), analyse(os.path.join(out, 'new'), key)
        analysed[key] = new
        score = similarity(old['text'], new['text'])
        category, note = classify(old, new, score)
        if not (old['error'] or new['error']) and old['code'] == new['code'] == '200':
            for change in changes(old['attributes'][0], new['attributes'][0]):
                attribute_changes[change.rsplit(':', 1)[0]].append(key)
        note = ' '.join(part for part in (note, context) if part)
        categories[category].append((uid, lang, path, note))
        lines.append('\t'.join([uid, lang, path, category, old['code'], new['code'], f'{score:.3f}',
                                str(old['images']), str(new['images']), str(old['links']), str(new['links']), note]))

    for uid, lang, path in pages:
        compare_one(uid, lang, path, page_categories)
    for uid, lang, new_url, old_url, plugin, source, _ in follow:
        context = f'[{plugin}, from {source}]'
        if new_url and old_url:
            compare_one(uid, lang, new_url, follow_categories, context)
            continue
        # A link that one site only has: nothing to compare it with.
        category = 'link only on the old site' if old_url else 'link only on the new site'
        follow_categories[category].append((uid, lang, new_url or old_url, context))
        lines.append('\t'.join([uid, lang, new_url or old_url, category, '', '', '', '', '', '', '', context]))
    form_categories = defaultdict(list)
    submitted = [row for row in tsv(os.path.join(out, 'forms-submitted.tsv')) if len(row) >= 9]
    for uid, lang, path, wanted, source, on_new, on_old, _, sent in submitted:
        context = f'[form "{wanted}" of {path}, {sent.strip()}, crawl-forms.txt {source}]'
        if on_new == '1' and on_old == '1':
            compare_one(uid, lang, path, form_categories, context)
            continue
        category = ('form not found on either site' if on_new == on_old else
                    'form not found on the new site' if on_old == '1' else 'form not found on the old site')
        form_categories[category].append((uid, lang, path, context))
        lines.append('\t'.join([uid, lang, path, category, '', '', '', '', '', '', '', context]))
    with open(os.path.join(out, 'report.tsv'), 'w', encoding='utf-8') as handle:
        handle.write('\n'.join(lines) + '\n')

    print(f'Report: {os.path.join(out, "report.tsv")}\n')
    summary(f'{len(pages)} pages compared', page_categories, details)
    if follow:
        summary(f'{len(follow)} followed URLs compared (links with parameters, crawl-urls.txt)', follow_categories, details)
        print((read(os.path.join(out, 'follow-summary.tsv')) or '').replace('\t', '  '))
    else:
        print('No second pass: only the default view of each plugin was compared (CRAWL_FOLLOW=1).\n')
    if submitted:
        summary(f'{len(submitted)} form submissions compared (crawl-forms.txt)', form_categories, details)
    if attribute_changes:
        print('Attributes of links and images that differ, whatever the category of the page:')
        for name, keys in sorted(attribute_changes.items(), key=lambda item: -len(item[1]))[:15]:
            print(f'  {len(keys):5d} URL(s), e.g. {keys[0]}  {name}')
        print()
    with_form = {uid for uid, lang, _ in pages if analysed[f'{uid}-{lang}']['forms']}
    coverage(out, pages, [source for _, _, new_url, old_url, _, source, _ in follow if new_url and old_url], with_form)
    forms_report(out, pages, analysed)
    missing_assets = assets_report(out)
    exceptions = log_report(out)
    with open(os.path.join(out, 'findings.txt'), 'w', encoding='utf-8') as handle:
        handle.write(f'new_site_errors={len(page_categories.get("NEW SITE: error", [])) + len(follow_categories.get("NEW SITE: error", [])) + len(form_categories.get("NEW SITE: error", []))}\n'
                     f'missing_assets={missing_assets}\nlog_exceptions={exceptions}\n'
                     f'second_pass={1 if follow else 0}\n')
    failed = (page_categories.get('NEW SITE: error') or follow_categories.get('NEW SITE: error')
              or form_categories.get('NEW SITE: error') or missing_assets or exceptions)
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
