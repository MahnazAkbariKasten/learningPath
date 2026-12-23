/*
================================================================================
  learningPath | Extraction: learning fields from READMEs and syllabus PDFs
================================================================================
  Purpose : Read each sampled file on a stage with Cortex AI_EXTRACT and store
            the answers, with a confidence score per field, in
            RAW_EXTRACTED_DOCS (one row per file).
  Run     : After the README sample (ingestion/load_github_readmes.sql) and,
            later, after syllabus PDFs are uploaded to SYLLABUS_STAGE.
            Test on a few files first (see the end of this file).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.8 (extraction)

  How it works
    1. The stage's directory is refreshed, so newly saved or uploaded files
       are listed.
    2. Files not yet in RAW_EXTRACTED_DOCS are picked (up to MAX_FILES), so a
       re-run only processes new files.
    3. AI_EXTRACT reads each file (Markdown or PDF) and answers the questions
       in the response format below. scores => TRUE adds a 0-1 confidence
       score per field; the thresholds in technical manual 5.3 use it.
    4. Level is a judgment rather than a fact in the file, so AI_COMPLETE
       reads the same file and returns the level, its own 0-1 confidence,
       and a short reason, in a fixed JSON shape.
    5. The raw answers are stored as-is. Cleaning (numbers, allowed values) is
       done in dbt (stg_extracted_docs), so the original answer is kept.

  Cost
    AI_EXTRACT and AI_COMPLETE use Cortex credits, billed by the tokens processed.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- 1. Table: one row per extracted file. All columns are set by EXTRACT_DOCS.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW_EXTRACTED_DOCS (
    file_path        STRING        NOT NULL,  -- '<STAGE>/<relative path>', e.g. 'GITHUB_STAGE/readme/pm/123.md'
    source           STRING        NOT NULL,  -- 'github' (README) or 'syllabus' (PDF)
    source_record_id STRING,                  -- github: repo_id from the file name; syllabus: the file
                                              --   name (a PDF has no id from its source)
    extracted        VARIANT,                 -- full AI_EXTRACT result: response, scoring, error
    level_result     VARIANT,                 -- AI_COMPLETE level answer: level, confidence, reason
    error            STRING,                  -- AI_EXTRACT error for this file, if any
    extracted_at     TIMESTAMP_LTZ NOT NULL,  -- when the file was extracted
    CONSTRAINT pk_raw_extracted_docs PRIMARY KEY (file_path)
)
COMMENT = 'learningPath: Cortex AI_EXTRACT answers per README / syllabus file, with scores';

-- -----------------------------------------------------------------------------
-- 2. Procedure
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS(
    SOURCE_NAME STRING,   -- 'github' (READMEs on GITHUB_STAGE) or 'syllabus' (PDFs on SYLLABUS_STAGE)
    MAX_FILES   NUMBER    -- most files to extract in this call
)
    RETURNS STRING
    LANGUAGE SQL
    COMMENT = 'learningPath: extract learning fields from staged files with AI_EXTRACT (resumable)'
    -- Caller's rights, like the loaders.
    EXECUTE AS CALLER
AS
$$
DECLARE
    rows_added NUMBER DEFAULT 0;
BEGIN
    IF (SOURCE_NAME NOT IN ('github', 'syllabus')) THEN
        RETURN 'Unknown SOURCE_NAME ' || SOURCE_NAME || '; expected github or syllabus';
    END IF;

    -- Refresh only the requested source's stage, so its directory lists every file.
    IF (SOURCE_NAME = 'github') THEN
        ALTER STAGE BOOTCAMP.LEARNINGPATH.GITHUB_STAGE REFRESH;
    ELSE
        ALTER STAGE BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE REFRESH;
    END IF;

    -- One statement for both sources keeps the questions in one place. Each
    -- branch of "files" is switched on by SOURCE_NAME; for the other source the
    -- condition is false before any file is read, so that stage is not listed.
    INSERT INTO BOOTCAMP.LEARNINGPATH.RAW_EXTRACTED_DOCS
        (file_path, source, source_record_id, extracted, level_result, error, extracted_at)
    WITH files AS (
        -- READMEs saved by LOAD_GITHUB_READMES; the id is the repo_id in the file name
        SELECT 'github' AS source,
               '@BOOTCAMP.LEARNINGPATH.GITHUB_STAGE' AS stage_name,
               'GITHUB_STAGE/' || relative_path AS file_path,
               relative_path,
               REGEXP_SUBSTR(relative_path, '([0-9]+)\\.md$', 1, 1, 'e') AS source_record_id
        FROM DIRECTORY(@BOOTCAMP.LEARNINGPATH.GITHUB_STAGE)
        WHERE :SOURCE_NAME = 'github'
          AND relative_path LIKE 'readme/%.md'
        UNION ALL
        -- Syllabus PDFs uploaded by hand. A PDF has no id from its source, so
        -- the file name is the id: one file per course, name kept unchanged
        -- (e.g. stanford_cs329z_syllabus.pdf). Renaming a file makes it a new resource.
        SELECT 'syllabus',
               '@BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE',
               'SYLLABUS_STAGE/' || relative_path,
               relative_path,
               relative_path
        FROM DIRECTORY(@BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE)
        WHERE :SOURCE_NAME = 'syllabus'
          AND relative_path ILIKE '%.pdf'
    ),
    todo AS (
        -- Files that have not been extracted yet
        SELECT f.*
        FROM files AS f
        WHERE NOT EXISTS (
              SELECT 1 FROM BOOTCAMP.LEARNINGPATH.RAW_EXTRACTED_DOCS AS d
              WHERE d.file_path = f.file_path
          )
        ORDER BY f.file_path
        LIMIT :MAX_FILES
    ),
    answers AS (
        SELECT
            t.file_path,
            t.source,
            t.source_record_id,
            AI_EXTRACT(
                file => TO_FILE(t.stage_name, t.relative_path),
                -- One question per field of the common schema (technical manual 3.2).
                -- Allowed values follow the definitions in technical manual 3.5.
                responseFormat => {
                    'cost_type':     'Is this learning resource free or paid? Answer with one word: free or paid.',
                    'price':         'If it is paid, what is the price in US dollars? Answer with a number only, or none if free or not stated.',
                    'est_hours':     'About how many hours in total does it take to complete? Answer with one number of hours. If weekly hours and a number of weeks are given, multiply them. If a range is given, use the middle. Answer none if not stated.',
                    'format':        'Which one word best describes this resource: text (article, paper or book), repo (code repository or tool), course (a single course or tutorial series), or program (several courses or a degree)?',
                    'prerequisites': 'What prior knowledge, skills or courses does it expect? Answer with a short comma-separated list, or none.'
                },
                scores => TRUE
            ) AS result,
            -- Level is a judgment, not a fact written in the file, so it is not
            -- asked of AI_EXTRACT (its scores for level were 0.27-0.57 in the
            -- first test). AI_COMPLETE reads the same file and returns a fixed
            -- JSON shape: the level, the model's own confidence, and a reason.
            AI_COMPLETE(
                'claude-haiku-5-5',
                'You classify learning resources by level. Read the file and pick one level, '
                    || 'using these definitions: beginner = covers how to start with the topic; '
                    || 'intermediate = covers some practical features; advanced = covers advanced '
                    || 'features; pro = covers what happens under the hood. If it overlaps several '
                    || 'levels, pick the lowest one. Give your confidence from 0 to 1 and a short reason.',
                TO_FILE(t.stage_name, t.relative_path),
                {
                    'temperature': 0,
                    'response_format': {
                        'type': 'json',
                        'schema': {
                            'type': 'object',
                            'properties': {
                                'level':      {'type': 'string', 'enum': ['beginner', 'intermediate', 'advanced', 'pro']},
                                'confidence': {'type': 'number'},
                                'reason':     {'type': 'string'}
                            },
                            'required': ['level', 'confidence', 'reason']
                        }
                    }
                }
            ) AS level_result
        FROM todo AS t
    )
    SELECT file_path, source, source_record_id, result, TRY_PARSE_JSON(level_result),
           result:error::STRING, CURRENT_TIMESTAMP()
    FROM answers;

    rows_added := SQLROWCOUNT;
    RETURN SOURCE_NAME || ': ' || rows_added || ' files extracted';
END;
$$;

-- =============================================================================
-- Run
--   1. Test on a few READMEs and look at the answers:
--        CALL BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS('github', 10);
--   2. All READMEs (only files not yet extracted are processed):
--        CALL BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS('github', 1000);
--   3. After syllabus PDFs are uploaded:
--        CALL BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS('syllabus', 100);
--   Check with extraction/verify_extracted_docs.sql.
-- =============================================================================
