/*
    run_pipeline.sql
    ----------------
    Creates the pipeline as a Snowflake task graph (technical manual 4.2).
    One command runs every step in order:

        EXECUTE TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE;

    RUN_PIPELINE            root: starts the chain
      -> PIPELINE_LOAD      CALL LOAD_SOURCES()   (arXiv, GitHub, READMEs)
      -> PIPELINE_EXTRACT   EXTRACT_DOCS for GitHub READMEs and syllabus PDFs
      -> PIPELINE_DBT_BUILD dbt build (models and all tests)
      -> PIPELINE_AGENT     CALL RUN_CURATOR_AGENT()

    Each task starts only after the one before it succeeds. A failed dbt test
    ends PIPELINE_DBT_BUILD with an error, so the agent never runs on a catalog
    that didn't pass its checks (terms: technical manual 3.6, glossary).

    Every step skips work already done: loaders skip 'done' units, extraction
    skips extracted files, and the agent decides only new or changed
    resources. Re-running after a failed pipeline run repeats only unfinished
    work.

    No schedule: the graph runs only when started. To schedule it later:
        ALTER TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE SUSPEND;
        ALTER TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE
            SET SCHEDULE = 'USING CRON 0 6 * * * UTC';
        ALTER TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE RESUME;

    Requires: pipeline/load_sources.sql, pipeline/deploy_dbt_project.sql,
    agent/curator_agent.sql. Progress and errors: pipeline/verify_pipeline.sql.
    Undo: drop the five tasks.
*/

use schema BOOTCAMP.LEARNINGPATH;

create or replace task RUN_PIPELINE
    warehouse = COMPUTE_WH
    comment = 'learningPath pipeline: root task; EXECUTE TASK starts the chain'
as
    select 'learningPath pipeline started' as status;

-- Loading can take long when many units are new (the first full GitHub load
-- took about 80 minutes), so this task may run up to 4 hours.
create or replace task PIPELINE_LOAD
    warehouse = COMPUTE_WH
    user_task_timeout_ms = 14400000
    comment =
        'learningPath pipeline step 1: load arXiv, GitHub and READMEs'
    after RUN_PIPELINE
as
    call BOOTCAMP.LEARNINGPATH.LOAD_SOURCES();

create or replace task PIPELINE_EXTRACT
    warehouse = COMPUTE_WH
    comment =
        'learningPath pipeline step 2: AI extraction of new READMEs and PDFs'
    after PIPELINE_LOAD
as
    execute immediate $$
    begin
        call BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS('github', 1000);
        call BOOTCAMP.LEARNINGPATH.EXTRACT_DOCS('syllabus', 1000);
    end;
    $$;

create or replace task PIPELINE_DBT_BUILD
    warehouse = COMPUTE_WH
    comment =
        'learningPath pipeline step 3: dbt build; a failed test stops the chain'
    after PIPELINE_EXTRACT
as
    execute dbt project BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT args = 'build';

create or replace task PIPELINE_AGENT
    warehouse = COMPUTE_WH
    comment =
        'learningPath pipeline step 4: curator agent, new or changed resources'
    after PIPELINE_DBT_BUILD
as
    call BOOTCAMP.LEARNINGPATH.RUN_CURATOR_AGENT();

-- Child tasks must be resumed for the chain to run; EXECUTE TASK skips
-- suspended ones. The root stays suspended: without a schedule it can't be
-- resumed, and EXECUTE TASK runs it anyway.
alter task BOOTCAMP.LEARNINGPATH.PIPELINE_AGENT resume;
alter task BOOTCAMP.LEARNINGPATH.PIPELINE_DBT_BUILD resume;
alter task BOOTCAMP.LEARNINGPATH.PIPELINE_EXTRACT resume;
alter task BOOTCAMP.LEARNINGPATH.PIPELINE_LOAD resume;
