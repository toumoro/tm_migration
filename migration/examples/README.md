# Examples

Scripts that are generic but not wanted on every project. Copy the ones you need into
`before-updateschema/`, `after-updateschema/`, `after-wizards/` or `verify/` and adapt them.

`tmupgrade:importsql` splits a file at every `;`, including inside comments: never put a
semicolon in an SQL comment.

| File | Copy to | Purpose |
|---|---|---|
| `001-purge-deleted-records.sql` | `before-updateschema/` | removes soft-deleted records and the orphans they leave |
| `verify-no-orphan-content.sql` | `verify/` | model of a check: lists content on pages that do not exist |
