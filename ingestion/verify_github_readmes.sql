/*
================================================================================
  learningPath | Verify: GitHub README sample
================================================================================
  Purpose : Check the README files on the stage match the load log. Read-only.
  Run     : After each LOAD_GITHUB_READMES call.
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.7 (GitHub README loader)

  Expected
    Check 1: one 'done' row per domain (pm, ux, devops, data_ai).
    Check 2: files on the stage per domain = files_written in the log.
    Check 3: every file name is a repo_id found in RAW_GITHUB.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- Check 1: load log per domain
-- -----------------------------------------------------------------------------
SELECT load_unit, status, rows_merged AS fetched_last_run, files_written, message
FROM RAW_LOAD_LOG
WHERE source = 'github' AND load_unit LIKE 'readme/%'
ORDER BY load_unit;

-- -----------------------------------------------------------------------------
-- Checks 2 and 3: files on the stage. LIST must run first; the next query
-- reads its result.
-- -----------------------------------------------------------------------------
LIST @GITHUB_STAGE/readme/;

WITH files AS (
    SELECT
        SPLIT_PART("name", '/', 3)                                    AS domain,
        TRY_TO_NUMBER(REPLACE(SPLIT_PART("name", '/', 4), '.md', '')) AS repo_id,
        "size"                                                        AS bytes
    FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
)
SELECT
    f.domain,
    COUNT(*)                         AS files_on_stage,      -- = files_written
    COUNT_IF(g.repo_id IS NULL)      AS files_without_repo,  -- expected 0
    ROUND(AVG(f.bytes))              AS avg_bytes,
    MIN(f.bytes)                     AS min_bytes
FROM files AS f
LEFT JOIN RAW_GITHUB AS g ON g.repo_id = f.repo_id
GROUP BY f.domain
ORDER BY f.domain;
