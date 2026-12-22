/*
================================================================================
  learningPath | Setup: GitHub token as a Snowflake secret
================================================================================
  Purpose : Store the GitHub personal access token in a Snowflake SECRET, so the
            GitHub loader can authenticate without the token appearing in code,
            in Git, or in query text that others can read.
  Run     : Once, after sql/setup_external_access.sql. Re-run it after
            setup_external_access.sql, because recreating the integration
            removes the permission granted in step 2.
  Role    : ALL_USERS_ROLE
  Docs    : docs/setup_external_access.md

  !! Never commit the real token !!
    1. Copy the statements below into a NEW worksheet.
    2. Replace <paste token here> with the token, in that worksheet only.
    3. Run, then DELETE that worksheet file. Snowsight saves new worksheets as
       files in the workspace automatically, so closing it is not enough.
    4. Before the next commit, check the Changes list for any new worksheet
       file, and check that this file still shows the placeholder.

  Why a token: without one, GitHub allows 10 searches per minute and 60 other
  requests per hour; with one, 30 searches per minute and 5,000 requests per
  hour. The token is fine-grained, read-only, public repositories only.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- 1. The secret: holds the token. Code can use it; no one can read it back.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE SECRET BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN
    TYPE          = GENERIC_STRING
    SECRET_STRING = '<paste token here>'
    COMMENT       = 'learningPath: GitHub fine-grained token, read-only, public repos';

-- -----------------------------------------------------------------------------
-- 2. Allow procedures that use the external access integration to use this
--    secret. Without this, a procedure cannot read the secret.
-- -----------------------------------------------------------------------------
ALTER EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS
    SET ALLOWED_AUTHENTICATION_SECRETS = (BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN);

-- Verify: shows the secret's metadata, never its value
DESCRIBE SECRET BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN;

-- Teardown (when the token is no longer needed; also revoke it on github.com):
-- DROP SECRET BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN;
