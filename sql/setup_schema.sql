/*
================================================================================
  learningPath | Setup: project schema
================================================================================
  Purpose : Create the dedicated schema that holds every learningPath object
            (network rule, stages, raw tables, dbt models, agent tables, app).
  Run     : Once, before any other setup script.
  Role    : ALL_USERS_ROLE (has CREATE SCHEMA on database BOOTCAMP).
  Docs    : docs/technical_manual.md, section 1 (Environment).

  Why a dedicated schema: it keeps learningPath apart from lab objects in
  STUDENT_MANA, makes grants for test users simple (one schema), and lets the
  whole project be inspected or removed as one unit.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;

CREATE SCHEMA IF NOT EXISTS BOOTCAMP.LEARNINGPATH
    COMMENT = 'learningPath: curated, multi-domain learning catalog';

-- Verify
SHOW SCHEMAS LIKE 'LEARNINGPATH' IN DATABASE BOOTCAMP;
