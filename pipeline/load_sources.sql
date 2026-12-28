/*
    load_sources.sql
    ----------------
    Procedure LOAD_SOURCES: the load step of the pipeline (run_pipeline.sql).
    Calls the three loaders in order:
      1. LOAD_ARXIV, from 2000 to the current year
      2. LOAD_GITHUB, once per topic, with the GitHub filter (at least 10 stars)
      3. LOAD_GITHUB_READMES, with the fixed sample of 200 per domain

    Every loader is resumable through RAW_LOAD_LOG: units marked 'done' are
    skipped, and only 'partial' units (the current month or year) and new ones
    are fetched. A normal run therefore only refreshes the current period.

    Returns the load units finished in this run by status. Fails (so the
    pipeline stops before dbt) when a loader raises an error or logs a unit as
    'failed'.

    The topic list is the same as GITHUB_TOPICS in ingestion/load_github.sql;
    keep the two in step.
*/

create or replace procedure BOOTCAMP.LEARNINGPATH.LOAD_SOURCES()
returns variant
language sql
comment = 'learningPath pipeline load step: arXiv, GitHub repos and READMEs'
execute as caller
as
$$
declare
    started_at timestamp_ltz default current_timestamp();
    summary variant;
    failed_units integer;
    load_failed exception (-20001, 'A load unit failed; see RAW_LOAD_LOG');
    topics cursor for
        select column1 as topic
        from values
            ('dbt'), ('data-engineering'), ('machine-learning'), ('mlops'),
            ('devops'), ('kubernetes'), ('terraform'),
            ('product-management'),
            ('ux'), ('ux-design');
begin
    call BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2000, year(current_date()));

    for t in topics do
        let topic string := t.topic;
        call BOOTCAMP.LEARNINGPATH.LOAD_GITHUB(:topic, 10, false);
    end for;

    call BOOTCAMP.LEARNINGPATH.LOAD_GITHUB_READMES(200);

    select
        object_construct(
            'done', count_if(status = 'done'),
            'partial', count_if(status = 'partial'),
            'failed', count_if(status = 'failed')
        ),
        count_if(status = 'failed')
    into :summary, :failed_units
    from BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG
    where finished_at >= :started_at;

    if (failed_units > 0) then
        raise load_failed;
    end if;
    return object_construct('status', 'ok', 'units', :summary);
end;
$$;
