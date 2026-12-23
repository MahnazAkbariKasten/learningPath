/*
================================================================================
  learningPath | Verify: extracted fields
================================================================================
  Purpose : Check AI_EXTRACT results in RAW_EXTRACTED_DOCS. Read-only.
  Run     : After each EXTRACT_DOCS call.
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.8 (extraction)

  Expected
    Check 1: one row per file on the stage; 0 errors.
    Check 2: answers per field, with how many fall in each confidence band
             (technical manual 5.3: < 0.55 quarantine, 0.55-0.80 review,
             >= 0.80 trusted).
    Check 3: a few answers to compare with the files by hand.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- Check 1: rows and errors per source
-- -----------------------------------------------------------------------------
SELECT
    source,
    COUNT(*)                         AS files_extracted,
    COUNT(DISTINCT file_path)        AS distinct_files,      -- = files_extracted
    COUNT_IF(error IS NOT NULL)      AS files_with_error,    -- expected 0
    MIN(extracted_at)                AS first_extracted,
    MAX(extracted_at)                AS last_extracted
FROM RAW_EXTRACTED_DOCS
GROUP BY source
ORDER BY source;

-- -----------------------------------------------------------------------------
-- Check 2: confidence bands per field
-- -----------------------------------------------------------------------------
SELECT
    d.source,
    s.key                                              AS field,
    COUNT(*)                                           AS answers,
    COUNT_IF(s.value:score::FLOAT < 0.55)              AS below_055_quarantine,
    COUNT_IF(s.value:score::FLOAT BETWEEN 0.55 AND 0.7999)  AS between_055_080_review,
    COUNT_IF(s.value:score::FLOAT >= 0.80)             AS from_080_trusted,
    ROUND(AVG(s.value:score::FLOAT), 2)                AS avg_score
FROM RAW_EXTRACTED_DOCS AS d,
     LATERAL FLATTEN(input => d.extracted:scoring:scores) AS s
GROUP BY d.source, s.key
ORDER BY d.source, s.key;

-- -----------------------------------------------------------------------------
-- Check 3: sample answers, to compare with the files by hand
-- -----------------------------------------------------------------------------
SELECT
    d.file_path,
    g.full_name,
    d.extracted:response:cost_type::STRING      AS cost_type,
    d.extracted:response:price::STRING          AS price,
    d.extracted:response:est_hours::STRING      AS est_hours,
    d.extracted:response:format::STRING         AS format,
    d.level_result:level::STRING                AS level,
    d.level_result:confidence::FLOAT            AS level_confidence,
    d.level_result:reason::STRING               AS level_reason,
    d.extracted:response:prerequisites::STRING  AS prerequisites
FROM RAW_EXTRACTED_DOCS AS d
LEFT JOIN RAW_GITHUB AS g
    ON d.source = 'github' AND g.repo_id = TRY_TO_NUMBER(d.source_record_id)
ORDER BY d.file_path
LIMIT 20;
