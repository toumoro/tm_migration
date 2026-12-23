# Migration folder: instructions for an AI agent

Before running or changing anything here, read `vendor/toumoro/tm-migration/MIGRATION.md` and
follow it in order.

**Stop and ask the user first** when `CRAWL_OLD_DIR` in `config.sh` is empty:

1. Where is the old site's folder on this machine, and how is it started (DDEV, Docker Compose)?
2. Which dump is the reference, and is it complete?

Then put the rest of "Questions to ask before starting" of `MIGRATION.md`. Do not guess a
folder from what happens to be next to this project, and do not fill `config.sh` with a value
the user has not given. Write the answers in `config.sh`.

**The work is not finished until `./migration/checklist.sh` passes.** It checks, among
others, two steps that are easy to skip:

- the anonymised dump (`tools/anonymize-dump.sh`) exists and a rehearsal passed from it;
- the files question is settled: ask the user whether development uses placeholder files
  (filefill) or the real files, set `MIGRATION_FILES` in `config.sh`, and install filefill
  when that is the answer.

- the browser pass (`tools/browser-check.sh <crawl folder>`): a text comparison does not see a
  script that fails, a stylesheet that is not loaded or a block that moved. If the script says
  the headless browser is missing, install it yourself with the two commands it prints (they
  write outside the project) and run it again. Do not skip it and do not ask the user to
  look at the pages instead. Before the first run, list in `browser-pages.txt` the pages with
  behaviour (home page, sliders, accordions, calendars, search). Open the screenshots of each
  page reported as different (`<crawl folder>/browser/<n>-old.png` and `-new.png`) before
  deciding what it is.

Run it before reporting that the migration is ready, and report its output as it is.

While a rehearsal, a crawl or the browser pass runs, the site is down or slow: tell the user
before starting one and again when the site is stable, and never start two at once.

Other rules that hold throughout:

- Never change the migrated database by hand: every fix goes in a file of this folder.
- Never modify the old site.
- Ask before excluding an upgrade wizard that converts data, deleting records, dropping an
  extension that has data, or accepting a difference with the old site.
- An extension without a release for the target version: ask whether to use a fork or branch
  (which one) or to vendor it. Do not search for a fork.
