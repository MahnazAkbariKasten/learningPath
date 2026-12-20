/*
================================================================================
  learningPath | Setup: external access for source downloads
================================================================================
  Purpose : Allow learningPath procedures to call the source websites
            (arXiv, Stack Exchange, GitHub). Snowflake code cannot reach the
            internet unless a network rule and an integration allow it.
  Run     : Once, after sql/setup_schema.sql. Re-run after changing the host list.
  Role    : ALL_USERS_ROLE (CREATE INTEGRATION on the account; owns the schema).
  Docs    : docs/setup_external_access.md

  Objects created
    1. BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE   network rule (schema level)
    2. LEARNINGPATH_EXTERNAL_ACCESS                  integration (account level)
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- 1. Network rule: the allow-list of hosts. Requests to any other host fail.
--    Port 443 = HTTPS only.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE
    MODE       = EGRESS        -- outbound: from Snowflake to the internet
    TYPE       = HOST_PORT
    VALUE_LIST = (
        'export.arxiv.org:443',       -- arXiv search API
        'oaipmh.arxiv.org:443',       -- arXiv OAI-PMH metadata feed (full load)
        'api.stackexchange.com:443',  -- Stack Exchange API: per-site totals
        'archive.org:443',            -- Stack Exchange data dumps: download page
        '*.us.archive.org:443',       -- archive.org redirects file downloads to
        '*.eu.archive.org:443',       --   regional servers; a wildcard matches one
        '*.ca.archive.org:443',       --   subdomain level, so each region is listed
        'api.github.com:443'          -- GitHub search API: repositories by topic
    )
    COMMENT    = 'learningPath: hosts allowed for source data downloads';

-- -----------------------------------------------------------------------------
-- 2. External access integration: turns the rule on. A procedure gets access
--    only if it names this integration in EXTERNAL_ACCESS_INTEGRATIONS.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS
    ALLOWED_NETWORK_RULES = (BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE)
    ENABLED               = TRUE
    COMMENT               = 'learningPath: outbound access for source data downloads';

-- Verify
SHOW EXTERNAL ACCESS INTEGRATIONS LIKE 'LEARNINGPATH%';

-- Teardown (only when the project no longer needs downloads):
-- DROP EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS;
-- DROP NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE;
