-- Model of a check for verify/. One SELECT that lists the faulty rows. No row means success.
SELECT c.uid, c.pid
FROM tt_content AS c
LEFT JOIN pages AS p ON p.uid = c.pid
WHERE c.pid > 0 AND c.deleted = 0 AND p.uid IS NULL
