-- Optional. Copy to before-updateschema/ to permanently remove the records already deleted in
-- the backend (recycle bin) and the orphans they leave, before the upgrade wizards run.
-- Why: the wizards then only process live content, and the wizard that generates page slugs
-- fails on a page whose parent page no longer exists.
-- Add one DELETE per extension table that has a "deleted" column and is worth purging.
-- Do not use it if the recycle bin must survive the migration.
DELETE FROM tt_content WHERE deleted = 1;
DELETE FROM pages WHERE deleted = 1;
DELETE FROM sys_template WHERE deleted = 1;
DELETE FROM sys_file_reference WHERE deleted = 1;

-- Pages that cannot be reached from the root of the tree any more. Workspace versions
-- (pid = -1 in TYPO3 9 and older) are left alone.
DELETE FROM pages
WHERE pid > 0
  AND uid NOT IN (
    SELECT uid FROM (
        WITH RECURSIVE tree AS (
            SELECT uid FROM pages WHERE pid <= 0
            UNION ALL
            SELECT child.uid FROM pages AS child INNER JOIN tree ON child.pid = tree.uid
        )
        SELECT uid FROM tree
    ) AS reachable
  );

-- Content of pages that no longer exist.
DELETE c FROM tt_content AS c
LEFT JOIN pages AS p ON p.uid = c.pid
WHERE c.pid > 0 AND p.uid IS NULL;
