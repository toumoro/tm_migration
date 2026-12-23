# Migrating a TYPO3 site: the whole process

A step-by-step guide to migrate an old TYPO3 site (classic mode or Composer, TYPO3 8.7 and
later) to a current Composer-based project, with the tooling this package ships in
`migration/`. It is self-sufficient: nothing else needs to be read to follow it.

The idea behind every step: **the migration is a set of files, not a set of actions.** Code
changes live in the new repository. Database changes live in `migration/` and are replayed by
one command from a dump of the old site, as often as needed, until the production day.

```sh
./migration/rehearse.sh ../old-site/dump.sql      # import, migrate, verify
./migration/tools/crawl.sh var/crawl/run1         # fetch every page of both sites
./migration/tools/crawl-compare.py var/crawl/run1 # what differs
```

## Contents

1. [Rules](#1-rules)
2. [What the package provides](#2-what-the-package-provides)
3. [Set up the new project](#3-set-up-the-new-project)
4. [Inventory of the old site](#4-inventory-of-the-old-site)
5. [Move the site into a site package](#5-move-the-site-into-a-site-package)
6. [Configure the migration](#6-configure-the-migration)
7. [Rehearse](#7-rehearse)
8. [Compare with the old site](#8-compare-with-the-old-site)
9. [Fix and loop](#9-fix-and-loop)
10. [Anonymised dump](#10-anonymised-dump)
11. [Production day](#11-production-day)
12. [Traps](#12-traps)
13. [Checklist](#13-checklist)

## 1. Rules

1. **Never change the migrated database by hand.** A fix goes into a file of `migration/` and
   is proven by a full rehearsal from a fresh import.
2. **Never modify the old site.** It is the reference the new one is compared with.
3. **A failure is reported and fixed at its cause**, in a file. Excluding an upgrade wizard or
   deleting data is a decision to write down with its consequence, not a workaround.
4. **Keep a log** of each failure met: step, message, cause, fix. The same failures come back
   on the next site.
5. **Say what was not checked.** The crawl covers public pages and a sample of the views of
   their plugins; it submits no form. The backend, forms and everything behind a login need a
   person. `crawl-compare.py` and `checklist.sh` list what the crawl could not test.

### Questions to ask before starting

Ask the person responsible for the project, and do not start on guesses. Look first for what
can be read from the repositories and the dump; ask only what cannot.

**Old site**

1. Where is its folder on this machine, and how is it started locally (DDEV project, Docker
   Compose, URL)? **Always asked, never guessed**: the answer goes in `CRAWL_OLD_DIR` of
   `migration/config.sh`, and `rehearse.sh` and `tools/crawl.sh` refuse to run while it is
   empty.
2. Which dump is the reference, how recent is it, and is it complete? (Backend users and
   logs are often left out of routine exports.)
3. Where are the files (`fileadmin`, `uploads`)? Will development use the real files, copied
   locally, or placeholder files (filefill)? The answer goes in `MIGRATION_FILES`.
4. Which root page or pages are in scope, and which languages?
5. Are there parts behind a frontend login, forms, scheduled tasks, or integrations with
   other systems (search server, single sign-on, mail, external APIs)?
6. Is anything known to be broken or unused there, which need not be reproduced?

**New site**

7. Which TYPO3 and PHP versions are targeted, and which existing project is the model for
   the layout, the containers and the environment variables?
8. Must the site look and behave exactly as before, or is a redesign or cleanup part of the
   work?
9. For each extension without a release for the target version: a fork or branch to use, or
   vendor it? (section 3)
10. May soft-deleted records, old log entries and search statistics be purged?
11. Is there a ticket number for the plan, and where should decisions be recorded?

**During the work**, ask again before: excluding an upgrade wizard that converts data,
deleting records, dropping an extension that has data, and accepting a difference with the
old site.

## 2. What the package provides

`services/configure.sh` copies this package's `migration/` folder to the project root. The
project then owns it and commits it.

| File | Role |
|---|---|
| `config.sh` | the per-project settings; the only script file to edit |
| `rehearse.sh <dump>` | full rehearsal: import, migrate, verify; log in `var/log/migration-<date>.log` |
| `import-db.sh <dump> [more.sql …]` | drops and recreates the database, imports the dump (`.sql` or `.sql.gz`); refuses to run outside a `Development` context |
| `import-skip-tables.txt` | tables whose rows are not imported |
| `run.sh` | the migration, step by step; stops at the first failure |
| `before-updateschema/*.sql` | SQL run before the schema update |
| `after-updateschema/*.sql` | SQL run after the schema update |
| `after-wizards/*.sql` | SQL run after the upgrade wizards |
| `verify.sh`, `verify/*.sql` | checks: each query lists faulty rows and must return nothing |
| `tools/crawl.sh` | downloads every page of the new and the old site, then a sample of the links with parameters found in them |
| `tools/crawl-harvest.py` | called by `crawl.sh`: picks those links, and the scripts, stylesheets and images to request |
| `crawl-urls.txt` | URLs to compare that no link leads to: a feed, a search with a query, a 404 |
| `crawl-forms.txt` | Forms to submit on both sites and compare: a search, a filter, a calendar month |
| `tools/crawl-compare.py` | compares them, groups the differences, and lists what was not tested |
| `tools/page-diff.py` | shows what differs on one page |
| `tools/anonymize-dump.sh` | anonymises a dump with the rules of the database export workflow |
| `examples/` | optional scripts to copy and adapt |
| `checklist.sh` | definition of done: lists what is still missing |
| `lib.sh` | shared functions |
| `CLAUDE.md` | instructions an AI agent loads when it works in this folder: read this guide, ask the questions first |
| `README.md` | template of the production-day procedure |

The scripts run on the host and execute PHP and MySQL inside the containers of the running
environment: Docker Compose (services `php-fpm` and `db`, credentials from `.env`) or DDEV.
They pick the one that is running, Docker Compose first; `MIGRATION_ENV=docker` or
`MIGRATION_ENV=ddev` forces one.

The package also provides the console commands the scripts call: `tmupgrade:run` (runs the
upgrade wizards, including those of earlier TYPO3 versions through
`wapplersystems/core-upgrader`) and `tmupgrade:importsql` (runs SQL files).

## 3. Set up the new project

1. **Project skeleton**: Composer-based TYPO3, Docker Compose and/or DDEV, settings read from
   environment variables. Start from an existing project of the target version.
2. **`composer.json`**: list the `typo3/cms-*` packages from the old site's active extensions
   (`typo3conf/PackageStates.php` in classic mode) that still exist in the target version.
3. **Third-party extensions**: for each one, look on Packagist for a release that supports the
   target version. Without one, **stop and ask the person responsible for the project**; do
   not go looking for a fork and do not choose alone. A working branch may exist in a fork
   published by anyone, and that person is the one who knows which fork is trusted.

   The question to ask, per extension: *"`<extension>` has no release for `<target version>`
   on Packagist. Is there a fork or branch to use (repository URL and branch), or should it
   be vendored in `packages/`?"*

   | Answer | Means | Cost |
   |---|---|---|
   | use a fork or branch | a `vcs` repository in `composer.json` and a `dev-<branch>` requirement, pinned to a commit | depends on someone else's repository staying there |
   | vendor it | copy the extension (or the fork) into `packages/` and port it with Rector and Fractor | the project maintains it from now on |
   | replace it | another extension or core feature, with a data migration | SQL or a wizard to write |
   | drop it | nothing installed | only when the inventory of step 4 shows it is unused |

   Record the answer in the inventory.
4. **Install this package**:
   ```sh
   composer require toumoro/tm-migration
   chmod +x vendor/toumoro/tm-migration/services/configure.sh
   vendor/toumoro/tm-migration/services/configure.sh
   ```
   On a development branch of the package, Composer may also need
   `wapplersystems/core-upgrader` required at root with the matching dev branch, and
   `a9f/fractor-extension-installer` allowed in `config.allow-plugins`.
5. **Check the console**: `vendor/bin/typo3 list` must print the list of commands. See the
   first trap of section 12.

## 4. Inventory of the old site

Establish what the old site really uses before porting anything. This step decides the scope.

1. **Extensions**: for each one, is it active, do its tables hold rows, do its plugins appear
   in content?
   ```sql
   SELECT CType, list_type, COUNT(*), SUM(hidden = 0) AS visible
   FROM tt_content WHERE deleted = 0 GROUP BY 1, 2 ORDER BY 3 DESC;

   SELECT table_name, table_rows, ROUND((data_length + index_length) / 1048576) AS mb
   FROM information_schema.tables WHERE table_schema = DATABASE() ORDER BY 3 DESC;
   ```
   An inactive extension with empty tables and no plugin in content is out of scope. A
   `list_type` whose extension is gone renders nothing on the old site: keep it that way.
2. **TypoScript**: which `sys_template` records are on the root page, are they active, what do
   they include (static templates, files, `@import`)?
   ```sql
   SELECT uid, pid, title, root, hidden, deleted, include_static_file, LENGTH(config), LENGTH(constants)
   FROM sys_template ORDER BY pid;
   ```
3. **Templates and assets**: where the page templates, partials, CSS, JavaScript and the
   overridden extension templates are stored (often `fileadmin/`).
4. **Backend layouts**: database records or page TSconfig, and which pages use which.
   ```sql
   SELECT backend_layout, backend_layout_next_level, COUNT(*) FROM pages WHERE deleted = 0 GROUP BY 1, 2;
   ```
5. **Grid or container extensions**: how many grids, which layouts, how many children.
6. **The dump itself**: which tables are in it and which are missing (backend users are often
   excluded from routine exports), its size per table, the share of soft-deleted records.
   ```sh
   grep -o '^CREATE TABLE `[^`]*`' dump.sql | cut -d'`' -f2
   ```
7. **Local changes inside third-party extensions**, when the old site commits them: diff each
   one against its released version. Changed labels and templates hide there.
8. **Old content syntax**: sites that started before TYPO3 8 may still hold `<link …>` tags in
   rich text, which the old site still renders.
   ```sql
   SELECT COUNT(*) FROM tt_content WHERE bodytext LIKE '%<link %';
   ```

Write the result as a table: extension, active, data, decision.

## 5. Move the site into a site package

Everything the old site keeps outside extensions moves into one local package of the new
project, so that nothing about the site's rendering is left in `fileadmin` or in the database.

| From | To |
|---|---|
| CSS, JavaScript, images, fonts of the theme | `Resources/Public/` |
| page templates, layouts, partials | `Resources/Private/`, one page template per backend layout |
| backend layout records | page TSconfig of the package |
| TypoScript of `sys_template` records and of included files | `Configuration/TypoScript/` or a site set |
| overridden templates of content elements and extensions | `Resources/Private/`, re-applied on the current core templates |
| grid layouts | container definitions (`b13/container`) with their templates |
| RTE configuration | an RTE preset of the package |

Port only what differs from the core: diff each overridden template against the old core
version, and re-apply the difference on the new core template.

Each of these has a data side handled in section 7 (pages still pointing at a backend layout
record, `sys_template` rows, plugin records pointing at a template file in `fileadmin`).

Changes that every old TypoScript needs when it reaches a current TYPO3:

| Old | Now |
|---|---|
| `page.10 = FLUIDTEMPLATE` with a `CASE` on the backend layout | `PAGEVIEW`, template named after the backend layout |
| `styles.content.get` | a `CONTENT` object on `tt_content` |
| `config.sys_language_uid`, `config.language`, `config.locale_all`, `linkVars = L` | site configuration |
| `typolink` with `&L=1` | `typolink.language`, condition `siteLanguage("languageId")` |
| Extbase plugin as `USER` with `switchableControllerActions` | `EXTBASEPLUGIN` |
| a variable named `content` passed to the page template | another name: `content` is reserved by `PAGEVIEW` |
| a ViewHelper call left inside an HTML comment | remove it: Fluid evaluates it |
| static TypoScript templates of extensions | site sets, listed in the site's `dependencies` |

## 6. Configure the migration

1. **Extension settings**, in `config/system/settings.php`:
   ```php
   'EXTENSIONS' => [
       'tm_migration' => [
           'cTypeToListTypeMappingArray' => 'old_plugin:new_ctype',
           'disableTrucateLogUpgradeWizard' => '1',
           'numberOfDays' => '180',
           'upgradeWizards' => [
               'exlcuded' => '',
               'fromVersion' => '9.5',
           ],
       ],
   ],
   ```
   - `fromVersion`: the old site's version. Wizards of earlier versions are not run.
   - `exlcuded` (the spelling the extension reads): identifiers of wizards to skip.
   - `cTypeToListTypeMappingArray`: must not be empty, even when no plugin is to be mapped.
     Put a pair that matches nothing (`none:none`).
2. **`migration/config.sh`**: wizards to run in addition, console commands to run after the
   SQL scripts, and the crawl settings (root page, languages, old site). Every setting is
   described in the file.
3. **`migration/import-skip-tables.txt`**: check the list against the dump.
4. **`migration/examples/`**: copy what applies, for instance the purge of soft-deleted
   records.

## 7. Rehearse

```sh
docker-compose up -d db redis php-fpm apache      # or: ddev start
./migration/rehearse.sh ../old-site/dump.sql
```

What it does:

| | Step | Detail |
|---|---|---|
| import | recreate the database, import the dump | rows of the tables in `import-skip-tables.txt` are skipped; `MIGRATION_IMPORT_ALL=1` imports everything |
| 1 | `tmupgrade:importsql -d migration/before-updateschema` | what must be true before the schema changes |
| 2 | `database:updateschema "*.add,*.change"` | additions and changes only; nothing is dropped |
| 3 | `tmupgrade:importsql -d migration/after-updateschema` | |
| 4 | `tmupgrade:run -n`, then each wizard of `MIGRATION_EXTRA_WIZARDS` | all upgrade wizards |
| 5 | `tmupgrade:importsql -d migration/after-wizards` | what the wizards leave to fix |
| 6 | each command of `MIGRATION_POST_COMMANDS` | for instance `container:integrity` |
| 7 | `referenceindex:update` | |
| 8 | `cache:flush` | |
| verify | every `verify/*.sql` | must return no row |

It will fail the first time. For each failure:

1. Read the message in the output and in `var/log/typo3_*.log`.
2. Find the cause: the data the wizard chokes on, the missing column, the incompatible wizard.
3. Fix it in a file: an SQL script in the right folder, a setting, an excluded wizard.
4. Resume at the failed step without importing again: `MIGRATION_FROM_STEP=4 ./migration/run.sh`.
5. Add the failure to the log.

When `run.sh` passes, run `rehearse.sh` once more from the dump: only a full rehearsal from a
fresh import proves the files are complete.

Writing SQL scripts:

- Name them with a numeric prefix; they run in name order.
- Make each one replayable: running it twice changes nothing more.
- **Never put a `;` in a comment**: the file is split at every semicolon.
- Start each file with a comment that says why it exists.
- For each data fix, add a `verify/` check that would have caught the problem.

Typical scripts:

| When | Script |
|---|---|
| before the schema update | purge of soft-deleted records and orphans; a primary key the schema migrator cannot add in one statement; an identifier a wizard will copy |
| after the wizards | rows a wizard skips (hidden or translated ones); `pages.backend_layout` values converted from record uid to `pagets__<name>`; `DELETE FROM sys_template` once the TypoScript is in the site package; plugin records that still point at a template file of `fileadmin` |

## 8. Compare with the old site

Both sites must serve the same data: the old site running on the dump, the new one freshly
migrated from it, and neither with files the other lacks.

Set in `migration/config.sh`:

```sh
CRAWL_ROOT_PAGE=1
CRAWL_LANGUAGES="0: 1:/en"
CRAWL_OLD_DIR=../old-site
```

The old site is fetched from inside its own web container: through DDEV when its folder has a
`.ddev/config.yaml`, otherwise through Docker Compose (`CRAWL_OLD_SERVICE`, `CRAWL_OLD_BASE`,
`CRAWL_OLD_HOST` in `config.sh`). It must be running.

A project with several sites runs the crawl once per site, with the root page and the URL
prefix of each one given on the command line:

```sh
CRAWL_ROOT_PAGE=25 CRAWL_LANGUAGES="0:/intranet" ./migration/tools/crawl.sh var/crawl/run1-intranet
```

Then:

```sh
./migration/tools/crawl.sh var/crawl/run1              # or "new" / "old" for one site
./migration/tools/crawl-compare.py var/crawl/run1 --details 20
./migration/tools/page-diff.py var/crawl/run1 123-0    # one page: text, or "links", "images"
```

- The list of pages is every visible standard page under the root page, per language, taken
  from the migrated database.
- The new site is fetched by slug, the old one by `index.php?id=<uid>&L=<language>`, so the
  two are matched by page uid and URL changes do not matter.
- `CRAWL_OLD_BY=slug` fetches the old site by the same slug as the new one instead. Use it
  when the old site has slugs (TYPO3 9.5 or later) to check that the old URLs still answer;
  a page whose URL changed then shows as a status difference.
- The comparison covers: HTTP status, error messages, title, text of the main content, number
  of images and links. Main content is what lies between the `TYPO3SEARCH_begin` and
  `TYPO3SEARCH_end` comments; set other delimiters in `config.sh` for a site without them.
- `report.tsv` holds one line per page or followed URL. The exit code is 1 when a page of the
  new site shows an error the old site does not, when a script or a stylesheet of the new site
  is missing, or when the new site logged an exception during the crawl.

### Plugins: the second pass

The list of pages comes from the `pages` table, so a plugin is only seen in its default view:
the news list, not a news item; the first page of a list, not the second. A site can compare
as identical while every detail view throws an exception. The second pass closes that gap:

- `crawl-harvest.py` reads the main content of the downloaded pages, on both sites, and keeps
  the internal links that lead to another view of a plugin. Two kinds: links that carry
  parameters (`?tx_news_pi1[news]=12`), and links without any whose path continues the path
  of a page and is not itself a page (`/news/detail/a-title` under the page `/news/detail`),
  which is what a route enhancer produces. The second kind is grouped as `(path) <page>`.
- A link of the old site and one of the new site are the same when they are on the same page
  with the same parameters, `cHash` aside, or the same path. Failing that, when they have the
  same link text on that page: an old site without route enhancers links a news item by
  parameters where the new one has a path, and the two are still compared with each other.
- It keeps a sample: 5 links per shape (plugin and parameter names, or page and number of path
  segments added, whatever the values), 30 per
  plugin, 300 in all, the same ones at each run. 1,500 news items cost 5 requests.
- **It cannot loop or wander**: the links are read from the pages of the first pass only, never
  from a followed URL, and the list (`follow.tsv`) is written before anything is downloaded.
  Search, facets, login and `eID` parameters are never followed (`CRAWL_FOLLOW_DENY`).
- What no link leads to goes in `migration/crawl-urls.txt`, one path per line: a feed
  (`/?type=100`), the search page with a query, a path that must answer 404. Give the full
  URL, `cHash` included when the plugin needs one. Never list a URL that writes.

`crawl-compare.py` then prints, after the differences:

- **Plugin coverage** (`coverage.tsv`): each content type in use that is not a plain content
  element, and how many links and forms were found on its pages. "default view only" means the
  crawl saw nothing else of it: when the plugin has other views, list one URL of each in
  `crawl-urls.txt`.
- **Forms** (`forms.tsv`): method, parameters and fields of every form are compared between
  the sites. A form is submitted only when `migration/crawl-forms.txt` lists it: the page, a
  text that designates the form, the values to fill in. The request is built from the page of
  each site, with its own hidden fields and tokens, sent once, redirects followed, and the two
  answers are compared like pages. List every form that only reads: a search with a query, a
  filter, a month of a calendar. A form that writes really writes on both sites: list it only
  on rehearsal data with a mail catcher, otherwise test it by hand. The forms left unlisted
  stay in `forms.tsv` and the checklist names them.
- **Assets**: scripts, stylesheets and images of the new site that do not answer 200. A page
  compares as identical with a script missing.
- **The TYPO3 log** of the new site during the crawl (`log-new.txt`). `crawl.sh` flushes the
  caches first, so that every page is really rendered. Read the errors too: "Could not add
  resource hash" is a file that TypoScript loads and that no longer exists.

### What "identical" means, and what it does not

The crawl compares, for each URL, the status, the text of the main content, the number of
images and the number of links. "Identical" says nothing else. It does not see:

- **most attributes**: only those of links (`target`, `rel`, `class`, a `title`) and of images
  (`class`, `loading`, an `alt`, the size) are compared, on the whole page. They give the
  categories "same text, different attributes" and "different image sizes", and a list of the
  attributes that differ with the number of URLs: one line there is often one cause, for
  example a default of TypoScript that the new version no longer sets
- **the text outside the main content**: the header, the menus, the footer
- **the rendering**: a stylesheet that loads but no longer applies, a slider that does not
  start, a block that sits somewhere else. The asset check only says that each script and
  stylesheet answers 200
- **what JavaScript does**: a carousel, an accordion, an autocomplete, a call to an AJAX
  endpoint that no link or form of the page leads to

So a clean report is not the end. Before the site goes to anyone for review:

1. **Open the pages with behaviour in a browser, on both sites, side by side**: the home page,
1. **Run the browser pass**: `migration/tools/browser-check.sh var/crawl/<name>`, after the crawl
   and while nothing else runs on the sites. It loads a sample of pages on both sites in a
   headless Chromium (the pages of `migration/browser-pages.txt`, one page per content type,
   then a regular sample, 40 by default) and reports, page by page, what only the new site
   has: script errors, requests that fail, blocks whose position, width, visibility,
   background or font size differ. It keeps a screenshot of each page on each site in
   `var/crawl/<name>/browser/`, and `checklist.sh` requires it.
   - List in `browser-pages.txt` the pages with behaviour: the home page, every page with a
     slider, tabs, an accordion, a calendar or a map, the search page.
   - It needs Node and a Chromium on the machine, not in the project. When they are missing
     the script prints the two commands that install them under `~/.cache`. An agent runs
     them itself.
   - The browser runs on the machine and reaches each site at the address of its web
     container, with the site's host name. Where containers have no reachable address (Docker
     Desktop), give the URLs with `BROWSER_NEW_URL` and `BROWSER_OLD_URL` (see `config.sh`).
   - Limits: it does not click, so a slider that renders but does not move, or a tab that
     does not open, is not seen. It compares the structure of the page down to six levels,
     not every element of the text. Look at the screenshots of the pages with behaviour.
   the addresses that always differ are neutralised (`cHash`, processed image names,
   timestamps of assets). This is where lost attributes show.
3. **Write down what was looked at and how**, page by page. "Not looked at" is an answer;
   "identical" for something the crawl cannot see is not.

Do not judge the site, and ask nobody to, while a rehearsal, a crawl or a cache flush runs on
it: a page loaded at that moment can come without its styles or half rendered, and looks like
a bug that is gone at the next reload. Say when the site is being worked on and when it is
stable again.

Also not covered, to check by hand: the backend (login, page module, containers, RTE,
permissions of groups, file mounts), forms that write, redirects, scheduler tasks, pages
behind a frontend login.

## 9. Fix and loop

For each category of difference, starting with errors:

1. Open one page of the category with `page-diff.py`; look at the record in the database and
   at the old TypoScript or template.
2. Fix it where it belongs: the site package for rendering, `migration/` SQL for data, the
   settings or the site configuration otherwise.
3. Re-test that page. For a data fix: `MIGRATION_FROM_STEP=5 ./migration/run.sh`.
4. When the list is empty: full `rehearse.sh`, then a full crawl.

Decide explicitly, and write down, each difference that stays: something the old site did
wrong (an error page, labels in the wrong language) need not be reproduced.

Differences that tend to come back:

| Symptom | Cause | Fix |
|---|---|---|
| `<link …>` printed as text | pre-8.7 rich-text syntax the old site still rendered | run `databaseRowsUpdateWizard87` (`MIGRATION_EXTRA_WIZARDS`); render the leftovers with `lib.parseFunc.tags.link` |
| images of rich text output as raw `<img>` with a relative path | the site set of the RTE image extension is not in the site's dependencies | add it |
| "has no rendering definition" | plugin of an extension that no longer exists | define `tt_content.list` to render nothing, or remove the records |
| a plugin reports a missing template | its record points at a file in `fileadmin` | SQL replacing the path with an `EXT:` path |
| a translated menu is empty | its `pages` field lists translated page uids | SQL mapping them to `l10n_parent` |
| a translated shortcut page renders instead of redirecting | the translation kept the type "standard" | SQL copying `doktype` and `shortcut` from the original |
| labels of a third-party plugin are empty | the extension reads labels in a format the core no longer returns | override in the site package until it is fixed upstream |
| labels in English on translated pages | language packs not installed | `LANG.availableLocales` in the settings, then `vendor/bin/typo3 language:update` at each deployment |

## 10. Anonymised dump

```sh
./migration/tools/anonymize-dump.sh ../old-site/dump.sql latest_anonymized.sql
```

Runs locally the anonymiser of the database export workflow (`toumoro/tm-workflows`) with the
same rules: its common rules, then the project's `.github/anonymize.yml`. A table without a
rule stops the run and is listed; classify each one as `keep`, `truncate` or `update` in
`.github/anonymize.yml`. Check that the rehearsal passes from the anonymised dump: it is
smaller, and it is the one a team can share.

Needs `docker`, `python3` with PyYAML, and a `gh` login that can read `toumoro/tm-workflows`.

This step is not optional: `checklist.sh` requires the anonymised dump and a rehearsal that
passed from it.

### Files in development: real or placeholders

The new site needs the old site's files to render images and to convert old file links. Ask
which way the project goes and set `MIGRATION_FILES` in `migration/config.sh`:

- **`real`**: copy the old `fileadmin` (and `uploads`) to `public/fileadmin`. Needed at least
  once before production, since file links are only converted when the file exists.
- **`filefill`**: the filefill extension creates a placeholder for each file of `sys_file`
  the first time it is requested, so pages render with images of the right size without any
  copy. Install it as a development requirement (`composer require --dev`), from Packagist
  when a release supports the target version, otherwise as decided with the fork-or-vendor
  question of section 3, and enable it only in the `Development` context. Turn it off for a
  comparison crawl when the old site has no files, or the image counts differ.

  Configuration, in `config/system/additional.php`, for the storage with uid 1. Each resource
  needs its `configuration` key, even empty: without it filefill throws a `TypeError`.
  `imagebuilder` generates the images locally. `placehold` asks an external service for them.
  ```php
  if (\TYPO3\CMS\Core\Core\Environment::getContext()->isDevelopment()) {
      $GLOBALS['TYPO3_CONF_VARS']['EXTCONF']['filefill']['storages'][1] = [
          ['identifier' => 'imagebuilder', 'configuration' => []],
          ['identifier' => 'static', 'configuration' => ['*' => 'Placeholder file (filefill).']],
      ];
  }
  ```
  When the old site has no files either, ask whether filefill may be installed there too: it
  is a change to the old site, so it is the project owner's decision. With the same
  configuration on both sites the image counts compare equal.

  What placeholders cannot tell, and what to conclude from it:
  - A file that code refers to by its path, without a `sys_file` reference (an icon chosen in
    PHP, an image address written in the content), gets a placeholder on one site and not on
    the other, depending on what was requested first. An image present on one side only is
    then no finding either way.
  - `imagebuilder` limits the width of a placeholder to 2000 px and keeps the height: an
    original of 4026 x 1717 becomes 2000 x 1717, and every image derived from it has the wrong
    proportions. A slide at half its width is the placeholder, not the migration.
  - So a difference in the presence, the size or the proportions of an image is **undecided**
    with placeholders, not accepted and not a bug. List these pages and look at them again on
    the rehearsal with the real files, which is needed before production anyway.

### Definition of done

```sh
./migration/checklist.sh
```

Reads files only and lists what is missing: the old site folder, a passing rehearsal, the
anonymised dump and a rehearsal passed from it, the files decision, a comparison without
error on the new site. The preparation is not finished until it passes.

## 11. Production day

`migration/README.md` is the template of the procedure to fill in with the hosting team:
freeze the old site, export the database, synchronise the files, import, `run.sh`,
`verify.sh`, language packs, manual checks, switch traffic.

Prerequisites to settle beforehand:

- **A complete dump**, including the tables routine exports leave out (backend users).
- **The files in place before `run.sh`**, when old file links are to be converted: a wizard
  converts a link to a file only if the file exists.
- **`import-db.sh` is for development only.** In production the import is done by whoever
  operates the database; `run.sh` and `verify.sh` are the same.

## 12. Traps

- **The console that does nothing.** An installed extension that still contains old code
  (`defined('TYPO3_MODE') or die('Access denied.')`) ends every console command with exit
  code 0. `run.sh` checks for it; do the same before trusting any command by hand.
- **`tmupgrade:importsql` does not fail** on a rejected statement: it logs it. `run.sh` counts
  the log entries and stops; running the command by hand, read the log.
- **`ConfigurationChangedException: Configuration updated, reload needed`** at every run is
  not about the configuration: a wizard threw in its constructor. An empty
  `cTypeToListTypeMappingArray` does this.
- **The first run rewrites `config/system/settings.php`.** The core removes the options that no
  longer exist and writes the file back with every value resolved: a `getenv()` call written
  in that file becomes the literal value of the machine the command ran on. Read the diff of
  the file after the first `tmupgrade:run`, restore such calls (or move them to
  `additional.php`) and commit the result.
- **A schema update that fails half-way leaves the tables half changed** (a primary key
  dropped, its replacement not added). A script of `before-updateschema/` must test what is
  really there, not assume the state of a fresh import.
- **A class removed from a package stays in the dependency-injection cache.** After deleting
  or renaming a class: `rm -rf var/cache/*`. The same goes the other way: a console that
  starts from a warm cache may not start from an empty one, so test it after clearing.
- **Rector's constructor injection breaks classes created with `makeInstance()`** (user
  functions, hooks, eID scripts) when the package declares its services `public: false`.
  Declare them public, or skip `GeneralUtilityMakeInstanceToConstructorPropertyRector`.
- **Fractor rewrites whole files for whitespace**, and converts old TypoScript conditions
  (`[PIDinRootline = …]`, `[globalVar = …]`) that have matched nothing since TYPO3 10 into
  ones that match. When the site must render as before, keep only the changes a rule made
  and leave such conditions alone.
- **A column that becomes unsigned loses its negative values.** The schema update of TYPO3 13
  and 14 makes `tt_content.colPos` and `pages.pid` unsigned, and MySQL outside strict mode turns
  `-1` into `0` without an error: content of a removed grid extension (colPos -1, -2) appears in
  the main column, old workspace versions (pid -1) become root pages. Before the first
  rehearsal, list the columns that are signed on the old site and unsigned on the new one and
  look for negative values in the old database. Move them in `before-updateschema/`.
- **A class called from TypoScript that becomes a public service is shared.** TYPO3 12 created
  one instance per `userFunc` call. Once the class is a service, `makeInstance()` returns the
  same instance for the whole request, and what one call left in its properties changes the
  next one. Declare such a class `shared: false`, or reset its state at the start of the method.
- **TYPO3 13: `lib.parseFunc` and `lib.parseFunc_RTE` have no default `allowTags`.** A site that
  only adds tags (`allowTags := addToList(iframe)`) ends up with that addition as the whole
  list, and every other tag is shown as text. The reverse also changed: a parseFunc with
  `allowTags` and no `denyTags` let every tag through before, and now lets only the list
  through. Set the old default list (constant `styles.content.allowTags` of the old version)
  before the additions.
- **An extension's public files can disappear between versions** (a jQuery copy, an icon) while
  TypoScript in the database still loads them: the page renders, the script is just missing.
  Look for "Could not add resource hash" in `var/log/typo3_*.log` after the crawl.
- **TYPO3 14: a method called from TypoScript** (`userFunc`, `preUserFunc`, `postUserFunc`)
  must carry `#[\TYPO3\CMS\Core\Attribute\AsAllowedCallable]`, and `$GLOBALS['TSFE']` and the
  core `AbstractPlugin` are gone. Rector does not port these.
- **Wizards of older versions that break on the newest core.** Exclude them, and write down
  what is then not converted. Met on TYPO3 14: `argon2iPasswordHashes` (interactive reminder
  only), `shortcutRecordsMigration` (backend bookmarks), `sysLogChannel` (channel of old log
  entries).
- **The slug wizard fails on orphaned pages.** Purge soft-deleted records and unreachable
  pages before the wizards.
- **`colPos -1` does not survive the schema update** where the column becomes unsigned: a
  script that runs after it must not test for `-1`.
- **A wizard that skips hidden or translated rows.** Wizards use the default query
  restrictions. Check hidden and translated records after each conversion.
- **Detecting the environment with `ddev exec`** starts a stopped DDEV project. The scripts
  read `docker ps` instead.
- **Default CPU limits of the containers** can make an uncached page take seconds, mostly
  because the search extension indexes each page it renders. Raise them before a crawl.
- **Binary logs**: each rehearsal writes the whole dump to the MySQL binary log.
  `PURGE BINARY LOGS BEFORE NOW() + INTERVAL 1 DAY` frees the space.
- **Placeholder files** (filefill and the like) make the new site differ from an old site
  that has no files. Turn them off for a comparison crawl.
- **External links of the content lose `target="_blank"`** (TYPO3 14, same removal as the
  default `allowTags`). Up to TYPO3 13, fluid_styled_content gave the `<a>` tags of
  `lib.parseFunc` the target of external links (constant `styles.content.links.extTarget`,
  `_blank` by default). TYPO3 14 no longer sets it: every external link written in a rich text
  opens in the same tab and loses `rel="noreferrer"`. The text is the same, so only the
  attribute comparison shows it. To keep the old behaviour:
  ```typoscript
  lib.parseFunc.tags.a.typolink {
      extTarget.ifEmpty = _blank
      extTarget.override.data = parameters:target
  }
  lib.parseFunc_RTE.tags.a.typolink {
      extTarget.ifEmpty = _blank
      extTarget.override.data = parameters:target
  }
  ```

## 13. Checklist

1. New project with `toumoro/tm-migration`; `services/configure.sh` run; `migration/` committed.
2. `vendor/bin/typo3 list` prints commands.
3. Inventory written: extensions, TypoScript, templates, backend layouts, dump.
4. Site package built; nothing of the rendering left in `fileadmin` or `sys_template`.
5. `tm_migration` settings and `migration/config.sh` filled in.
6. `./migration/rehearse.sh <dump>` passes from a fresh import.
7. Crawl compared, followed URLs included; every remaining difference explained. Each plugin
   seen in its default view only, and each form, tested by hand or listed as not checked.
8. No exception in the TYPO3 log during the crawl, no script or stylesheet missing.
9. Anonymised dump produced; rehearsal passes from it. Files decision set (`MIGRATION_FILES`).
10. What was not checked is written down.
11. `migration/README.md` completed for the production day.
12. `./migration/checklist.sh` passes.
