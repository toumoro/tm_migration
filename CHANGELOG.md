# Changelog
All notable changes to this extension will be documented in this file.

## [Unreleased]
### Added
- `migration/tools/browser-check.sh` (with `browser-check.cjs`, `migration/browser-pages.txt`): loads a sample of pages of both sites in a headless Chromium and reports the script errors, failed requests and block differences that only the new site has, with a screenshot of each page. Required by `checklist.sh`. `migration/CLAUDE.md` tells an agent to install the browser and run it.
- `MIGRATION.md`: the whole migration process, step by step.
- `migration/`: `rehearse.sh`, `import-db.sh`, `verify.sh`, `checklist.sh`, `lib.sh`, `config.sh`, `CLAUDE.md`, the `after-wizards/` and `verify/` folders, `examples/`, and `tools/` (`crawl.sh`, `crawl-compare.py`, `page-diff.py`, `anonymize-dump.sh`).

### Changed
- `MIGRATION.md`: what an "identical" page of the crawl does not prove (attributes, rendering, JavaScript, what is outside the main content), the browser pass to do before a review, not to judge a site while a rehearsal or a crawl runs on it, and what placeholder files cannot tell.
- `tools/crawl-compare.py` compares the attributes of links (`target`, `rel`, `class`, `title`) and of images (`class`, `loading`, `alt`, size) on the whole page: two new categories, and a list of the attributes that differ with the number of URLs.
- `migration/crawl-forms.txt` lists forms that `tools/crawl.sh` submits on both sites, with the hidden fields and tokens of each page, to compare the answers (a search, a filter, a calendar). Only listed forms are submitted, once each; the others are reported as not submitted.
- `migration/tools/crawl.sh` has a second pass: a bounded sample of the links to plugin views found in the pages (a news item, an archive, a category), with parameters or as a routed path (`/news/detail/a-title`), and the URLs of `migration/crawl-urls.txt` are downloaded on both sites and compared. One hop only, list fixed before the download, search and login parameters excluded (`tools/crawl-harvest.py`, `CRAWL_FOLLOW*` in `config.sh`). It also flushes the caches of the new site first, requests each script, stylesheet and image once, and keeps what the crawl added to the TYPO3 log.
- `migration/tools/crawl-compare.py` compares the forms of each page (never submitted) and reports plugin coverage (`coverage.tsv`), forms to test by hand (`forms.tsv`), assets that do not answer 200 and the log of the new site. Exit code 1 also for a missing script or stylesheet and for a logged exception.
- `migration/checklist.sh` requires the second pass, no missing script or stylesheet and no exception logged during the crawl, and prints the plugins and forms left to test by hand.
- `migration/tools/crawl.sh` fetches an old site that runs under Docker Compose as well as under DDEV (`CRAWL_OLD_SERVICE`, `CRAWL_OLD_BASE`, `CRAWL_OLD_HOST`).
- `migration/config.sh`: `CRAWL_ROOT_PAGE` and `CRAWL_LANGUAGES` keep a value given on the command line, to crawl a project with several sites.
- `MIGRATION.md`: filefill configuration, several sites, old site under Docker Compose, and the traps met on a 12.4 to 14.3 migration.
- `migration/run.sh` runs the commands in the project's container (Docker Compose or DDEV), stops at the first failing step, can resume with `MIGRATION_FROM_STEP`, and no longer installs and removes the package unless `MIGRATION_MANAGE_PACKAGE=1`.

### Fixed
- `services/configure.sh` copied the template to `migration/migration/`.
- `tmupgrade:run` stopped on TYPO3 14 with "Configuration updated, reload needed": the retry loop caught the exception of EXT:install, while TYPO3 14 throws the one of the core namespace. Both are caught.
- `a9f/typo3-fractor` 0.5 fails with `sebastian/diff` 9 (`UnifiedDiffOutputBuilder` not found): that version is declared as a conflict.

## [13.4.10] - 2025-10-21
### Added
- Add functional and unit tests.
- Add GitHub Actions workflow for CI.

## [13.4.9] - 2025-09-25
### Added
- Rename `ClearSysLogCommand` to `SeperateSyshistoryFromSyslogCommand`.

## [13.4.8] - 2025-09-19
### Added
- Add a `README.md` file to the `migrations` folder to detail the list of steps to follow when deploying a migrated site.
- Exclude certain classes from the Rector rule `GeneralUtilityMakeInstanceToConstructorPropertyRector`.

## [13.4.7] - 2025-09-15
### Fixed
- Exclude the `source_path` field that begins with 'https://' and 'http://' in the `FixRedirectsUpgradeWizard` file.

## [13.4.6] - 2025-09-01
### Fixed
- Fixed regex redirection logic in `FixRedirectsUpgradeWizard`.

## [13.4.5] - 2025-07-30
### Added
- Update `run.sh` file to include the installation of the `tm_migration` package.

## [13.4.4] - 2025-07-23
### Added
- Upgrade wizard `FixRedirectsUpgradeWizard` to repair invalid redirects caused by migrations from TYPO3 versions 9.5 or earlier.

## [13.4.3] - 2025-07-19
### Added
- XCLASS override for `MigratePagesLanguageOverlayUpdate` to fix file references in translated (overlay) page records.
- XCLASS override for `WorkspacesNotificationSettingsUpdate`

## [13.4.2] - 2025-06-27
### Fixed
- composer.json dependencies updated for compatibility with TYPO3 v12.
### Added
- Added a -d option to the SQL script runner to allow execution of scripts from a specified directory.

## [13.4.1] - 2025-06-20
### Added
- Added a CLI command (tmupgrade:run) that allows executing upgrade wizards from a specific version, with an option to exclude selected wizards.
