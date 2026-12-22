#!/usr/bin/env python3
"""Show what differs on one page between the old and the new site.

    migration/tools/page-diff.py <output folder of crawl.sh> <uid>-<language> [text|links|images]

text (default): word-level differences of the main content. links / images: differences of the
href / src lists. Same content delimiters as crawl-compare.py.
"""
import difflib
import html
import importlib.util
import os
import re
import sys

spec = importlib.util.spec_from_file_location(
    'crawl_compare', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'crawl-compare.py'))
compare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)


def main_content(path):
    body = compare.read(path) or ''
    parts = compare.CONTENT.findall(body)
    return ' '.join(parts) if parts else body


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    out, key = sys.argv[1], sys.argv[2]
    mode = sys.argv[3] if len(sys.argv) > 3 else 'text'
    old, new = (main_content(os.path.join(out, side, key + '.html')) for side in ('old', 'new'))
    if mode in ('links', 'images'):
        pattern = r'<a\b[^>]*href="([^"]*)"' if mode == 'links' else r'<img\b[^>]*src="([^"]*)"'
        a, b = (html.unescape(' '.join(re.findall(pattern, side))).split() for side in (old, new))
        print(f'old: {len(a)}  new: {len(b)}')
        for line in difflib.unified_diff(a, b, 'old', 'new', lineterm='', n=0):
            print(line[:220])
        return
    a, b = compare.text_of(old).split(), compare.text_of(new).split()
    print(f'old: {len(a)} words  new: {len(b)} words')
    matcher = difflib.SequenceMatcher(None, a, b, autojunk=False)
    for tag, i1, i2, j1, j2 in matcher.get_opcodes():
        if tag != 'equal':
            print(f'{tag:8} old: {" ".join(a[i1:i2])[:200]!r}  new: {" ".join(b[j1:j2])[:200]!r}')


if __name__ == '__main__':
    main()
