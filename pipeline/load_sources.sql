/*
    load_sources.sql
    ----------------
    Procedure LOAD_SOURCES: the load step of the pipeline (run_pipeline.sql).
    Calls the three loaders in order:
      1. LOAD_ARXIV, from 2000 to the current year
      2. LOAD_GITHUB, once per topic, with the GitHub filter (at least 10 stars)
      3. LOAD_GITHUB_READMES, with the fixed sample of 200 per domain

    Every loader is resumable through RAW_LOAD_LOG (terms: technical manual
    3.6, glossary). Load units marked 'done' are skipped; partial load units
    (the current period, or GitHub's 1,000-result limit), failed load units
    and new ones are loaded. A normal run therefore only refreshes these.

    When this step ends the pipeline run with an error (a failed pipeline run):
      1. A failed load unit: a unit still ends with an error after all retries
         (e.g. arXiv answers 503 every time). The loader logs it as 'failed'
         and goes on with the other units; after all three loaders finish,
         this procedure raises -20001 'A load unit failed; see RAW_LOAD_LOG'.
      2. A loader ends with an error before logging its units (e.g. a missing
         table, a missing privilege, or an unknown topic). The procedure
         stops at once with that error.
    In both cases extract, dbt build and the agent don't run, so nothing new
    is published. The next run loads only the units that are not 'done'.

    Partial load units don't end the run: they are loaded again next time.

    Returns the count of load units finished in this run, by status.

    The topic list is the same as GITHUB_TOPICS in ingestion/load_github.sql;
    keep the two in step (moving it to one seed is in the backlog).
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
