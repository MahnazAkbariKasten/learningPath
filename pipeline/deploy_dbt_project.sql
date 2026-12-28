/*
    deploy_dbt_project.sql
    ----------------------
    Deploys the dbt project in this workspace's dbt/ folder as a Snowflake dbt
    project object, so a task can run it (pipeline/run_pipeline.sql, technical
    manual 4.2).

    A deploy copies the current files. After changing anything in dbt/, deploy
    again (section 2) before the next pipeline run; otherwise the pipeline
    builds the previous version.

    Undo: DROP DBT PROJECT BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT;
*/

-- 1. First deploy: create the object from the workspace's dbt/ folder.
create dbt project if not exists BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT
    from
    'snow://workspace/USER$.PUBLIC."learningPath"/versions/live/dbt'
    default_target = 'dev'
    comment = 'learningPath dbt project: staging, classification, quality, catalog';

-- 2. After changing dbt/: replace the live version with the current files.
-- alter dbt project BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT
--     deploy from
--     'snow://workspace/USER$.PUBLIC."learningPath"/versions/live/dbt';

-- 3. Check: run the build on its own (expect all tests to pass).
-- execute dbt project BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT args = 'build';
