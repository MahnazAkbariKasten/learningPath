/*
================================================================================
  learningPath | Verify: GitHub load
================================================================================
  Purpose : Check the GitHub load is complete and clean. Read-only.
  Run     : After each LOAD_GITHUB call (test and full load).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.6 (GitHub loader)

  Expected
    Check 1: total_rows = distinct_repo_ids (no duplicates).
    Check 2: no repository below the star threshold, no forks, no archived.
    Check 3: no unit 'running' or 'failed' once all calls have finished
             ('partial' is expected for the current year).
    Check 4: repositories per topic are close to the count-only totals.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- The star threshold used for the load (MIN_STARS in LOAD_GITHUB).
SET min_stars = 10;

-- -----------------------------------------------------------------------------
-- Check 1: duplicates and missing keys
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                            AS total_rows,
    COUNT(DISTINCT repo_id)             AS distinct_repo_ids,
    COUNT(*) - COUNT(DISTINCT repo_id)  AS duplicate_rows,       -- expected 0
    COUNT_IF(html_url IS NULL)          AS rows_without_url,     -- expected 0
    COUNT_IF(description IS NULL)       AS rows_without_description
FROM RAW_GITHUB;

-- -----------------------------------------------------------------------------
-- Check 2: the quality filter was applied
-- -----------------------------------------------------------------------------
SELECT
    MIN(stargazers_count)                        AS fewest_stars,   -- expected >= threshold
    COUNT_IF(stargazers_count < $min_stars)      AS below_threshold, -- expected 0
    COUNT_IF(is_fork)                            AS forks,           -- expected 0
    COUNT_IF(is_archived)                        AS archived         -- expected 0
FROM RAW_GITHUB;

-- -----------------------------------------------------------------------------
-- Check 3: load progress per status
-- -----------------------------------------------------------------------------
SELECT
    status,
    COUNT(*)            AS units,
    SUM(rows_merged)    AS repos_merged,
    SUM(files_written)  AS pages_saved
FROM RAW_LOAD_LOG
WHERE source = 'github'
GROUP BY status
ORDER BY status;

-- Units that need attention, and units with a note (e.g. a capped day)
SELECT load_unit, status, rows_merged, files_written, message
FROM RAW_LOAD_LOG
WHERE source = 'github'
  AND (status NOT IN ('done', 'partial') OR message IS NOT NULL)
ORDER BY load_unit;

-- -----------------------------------------------------------------------------
-- Check 4: repositories per loaded topic (a repo counts once per topic it has)
-- -----------------------------------------------------------------------------
SELECT
    topic.value::STRING  AS topic,
    COUNT(*)             AS repos
FROM RAW_GITHUB,
     LATERAL FLATTEN(input => topics) AS topic
WHERE topic.value::STRING IN (
    'dbt', 'data-engineering', 'machine-learning', 'mlops',
    'devops', 'kubernetes', 'terraform',
    'product-management',
    'ux', 'ux-design'
)
GROUP BY topic
ORDER BY topic;
