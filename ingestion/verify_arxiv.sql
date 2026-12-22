/*
================================================================================
  learningPath | Verify: arXiv load
================================================================================
  Purpose : Check the arXiv load is complete and clean. Read-only.
  Run     : After each LOAD_ARXIV call (test and full harvest).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4 (Pipeline)

  Expected
    Check 1: total_rows = distinct_ids (no duplicates).
    Check 2: no month is 'running' or 'failed' once all calls have finished.
    Check 3: counts for the five POC categories are close to the POC totals
             in docs/technical_manual.md 4.4 (cs.DB 13,041; cs.LG 306,246;
             cs.AI 220,372; cs.SE 32,063; cs.HC 34,908).
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- Check 1: duplicates and missing keys
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                                 AS total_rows,
    COUNT(DISTINCT arxiv_id)                 AS distinct_ids,
    COUNT(*) - COUNT(DISTINCT arxiv_id)      AS duplicate_rows,   -- expected 0
    COUNT_IF(title IS NULL)                  AS rows_without_title,
    MIN(oai_datestamp)                       AS earliest_datestamp,
    MAX(oai_datestamp)                       AS latest_datestamp
FROM RAW_ARXIV;

-- -----------------------------------------------------------------------------
-- Check 2: load progress per month
-- -----------------------------------------------------------------------------
SELECT
    status,
    COUNT(*)            AS months,
    SUM(rows_merged)    AS rows_merged,
    SUM(files_written)  AS pages_saved,
    MIN(load_unit)      AS first_month,
    MAX(load_unit)      AS last_month
FROM RAW_LOAD_LOG
WHERE source = 'arxiv'
GROUP BY status
ORDER BY status;

-- Months that need attention (re-run their year to retry them)
SELECT load_unit, status, message, started_at, finished_at
FROM RAW_LOAD_LOG
WHERE source = 'arxiv'
  AND status <> 'done'
ORDER BY load_unit;

-- -----------------------------------------------------------------------------
-- Check 3: papers in the five POC categories (a paper counts once per category
-- it is listed in, the same way the arXiv search API counts)
-- -----------------------------------------------------------------------------
SELECT
    category.value::STRING  AS category,
    COUNT(*)                AS papers
FROM RAW_ARXIV,
     LATERAL FLATTEN(input => categories) AS category
WHERE category.value::STRING IN ('cs.DB', 'cs.LG', 'cs.AI', 'cs.SE', 'cs.HC')
GROUP BY category
ORDER BY category;
