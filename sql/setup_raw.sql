/*
================================================================================
  learningPath | Setup: raw layer (stages, raw tables, load log)
================================================================================
  Purpose : Create the landing area for source data. Each source has its own
            stage (files) and raw table (records). The load log records which
            parts of each load have finished, so loads can resume safely.
  Run     : Once, after sql/setup_schema.sql. Safe to re-run: every statement
            uses IF NOT EXISTS, so existing objects and data are left untouched.
  Role    : ALL_USERS_ROLE (owns schema BOOTCAMP.LEARNINGPATH).
  Docs    : docs/technical_manual.md, section 3.1 (Raw layer).

  Duplicate prevention
    Every raw table has a natural key from its source (arXiv id, GitHub repo
    id). Loaders write with MERGE on that key, so a re-run updates existing
    rows instead of adding new ones.

  Note on constraints
    Snowflake records PRIMARY KEY constraints but does not enforce them. They
    document the key here; uniqueness is guaranteed by the MERGE-based loaders
    and checked by dbt tests.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- =============================================================================
-- 1. Stages: one per source, holding the original files for lineage and reloads
--    SNOWFLAKE_SSE (server-side encryption) is required for directory tables
--    and for Cortex AI functions that read files from a stage.
-- =============================================================================
CREATE STAGE IF NOT EXISTS ARXIV_STAGE
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    COMMENT    = 'learningPath: arXiv OAI-PMH response pages (gzipped XML), as harvested';

CREATE STAGE IF NOT EXISTS GITHUB_STAGE
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    DIRECTORY  = (ENABLE = TRUE)   -- lists README files for AI extraction
    COMMENT    = 'learningPath: GitHub search API pages and sampled README files';

CREATE STAGE IF NOT EXISTS SYLLABUS_STAGE
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    DIRECTORY  = (ENABLE = TRUE)   -- lists PDF files for AI extraction
    COMMENT    = 'learningPath: sampled course syllabus PDFs';

-- =============================================================================
-- 2. Raw tables: one row per source record, with typed columns for what the
--    dbt models need and the full original record in RECORD (VARIANT).
--
--    Where values come from
--      Columns marked [source] are copied from the source as published.
--      Columns marked [loader] are set by learningPath when it loads the row:
--        source_file  stage path of the original file the row came from
--        load_id      id of the load run that last wrote the row
--        loaded_at    when that run wrote the row (Snowflake time)
-- =============================================================================

-- arXiv: one row per paper -----------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW_ARXIV (
    arxiv_id          STRING        NOT NULL,  -- [source] arXiv identifier, e.g. '2101.00001' or 'cs/0101001'
    oai_datestamp     DATE,                    -- [source] date arXiv last changed this metadata record;
                                               --          the loader harvests by this date (monthly windows)
    title             STRING,                  -- [source]
    abstract          STRING,                  -- [source]
    authors           STRING,                  -- [source] 'First Last, First Last, ...'
    categories        ARRAY,                   -- [source] arXiv subject categories, e.g. ['cs.LG', 'stat.ML']
    primary_category  STRING,                  -- [loader] first listed category
    license           STRING,                  -- [source] license URL chosen by the authors, when given
    doi               STRING,                  -- [source] Digital Object Identifier: the permanent id of the
                                               --          paper's published (journal) version, when the authors
                                               --          provide one; NULL for papers only on arXiv
    created_date      DATE,                    -- [source] date version 1 was submitted to arXiv
    updated_date      DATE,                    -- [source] date of the latest revision; NULL if never revised
    source_file       STRING,                  -- [loader]
    record            VARIANT,                 -- [source] all parsed fields, as harvested
    load_id           STRING        NOT NULL,  -- [loader]
    loaded_at         TIMESTAMP_LTZ NOT NULL,  -- [loader]
    CONSTRAINT pk_raw_arxiv PRIMARY KEY (arxiv_id)
)
COMMENT = 'learningPath: arXiv computer science paper metadata (OAI-PMH set cs)';

-- GitHub: one row per repository ------------------------------------------------
CREATE TABLE IF NOT EXISTS RAW_GITHUB (
    repo_id            NUMBER        NOT NULL,  -- [source] GitHub's numeric id; stays the same if the repo is renamed
    full_name          STRING,                  -- [source] 'owner/repo'
    owner_login        STRING,                  -- [source]
    repo_name          STRING,                  -- [source]
    description        STRING,                  -- [source]
    html_url           STRING,                  -- [source] link to the repo page
    topics             ARRAY,                   -- [source] topic tags set by the owner, e.g. ['dbt', 'sql']
    language           STRING,                  -- [source] main programming language, as detected by GitHub
    license_spdx       STRING,                  -- [source] license id, e.g. 'MIT', when declared
    stargazers_count   NUMBER,                  -- [source] stars: users who bookmarked the repo
    forks_count        NUMBER,                  -- [source] copies made by other users
    is_fork            BOOLEAN,                 -- [source] TRUE if the repo is itself a copy of another
    is_archived        BOOLEAN,                 -- [source] TRUE if the owner made it read-only
    created_at         TIMESTAMP_TZ,            -- [source] when the repo was created on GitHub
    updated_at         TIMESTAMP_TZ,            -- [source] last change to the repo's GitHub record
                                                --          (includes new stars, so not a code-change date)
    pushed_at          TIMESTAMP_TZ,            -- [source] last code push: the best "still maintained" signal
    source_file        STRING,                  -- [loader]
    record             VARIANT,                 -- [source] full API item, as returned
    load_id            STRING        NOT NULL,  -- [loader]
    loaded_at          TIMESTAMP_LTZ NOT NULL,  -- [loader]
    CONSTRAINT pk_raw_github PRIMARY KEY (repo_id)
)
COMMENT = 'learningPath: GitHub repository metadata from the search API';

-- =============================================================================
-- 3. Load log: one row per load unit (for example, one arXiv month).
--    Loaders skip units marked 'done', which makes every load resumable.
--    All columns are set by the loaders.
-- =============================================================================
CREATE TABLE IF NOT EXISTS RAW_LOAD_LOG (
    source        STRING        NOT NULL,  -- 'arxiv', 'github'
    load_unit     STRING        NOT NULL,  -- the slice loaded, per source:
                                           --   arxiv: month 'yyyy-mm', e.g. '2015-03'
                                           --   github: topic and creation year, e.g. 'dbt/2021'
                                           --   github READMEs: 'readme/<domain>', e.g. 'readme/pm'
    load_id       STRING        NOT NULL,  -- run that last processed this unit
    status        STRING        NOT NULL,  -- 'running', 'done', 'partial' (period not over yet;
                                           --   loaded so far, re-run later), 'failed'
    rows_merged   NUMBER,                  -- records written in this unit
    files_written NUMBER,                  -- files saved to the source stage
    started_at    TIMESTAMP_LTZ,           -- when the last run of this unit started
    finished_at   TIMESTAMP_LTZ,           -- when it ended ('done' or 'failed')
    message       STRING,                  -- error text when 'failed', or a note (e.g. 'partial')
    CONSTRAINT pk_raw_load_log PRIMARY KEY (source, load_unit)
)
COMMENT = 'learningPath: progress of each source load, used to resume safely';

-- =============================================================================
-- Verify
-- =============================================================================
SHOW STAGES IN SCHEMA BOOTCAMP.LEARNINGPATH;
SHOW TABLES LIKE 'RAW_%' IN SCHEMA BOOTCAMP.LEARNINGPATH;
