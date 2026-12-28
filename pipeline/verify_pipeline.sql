/*
    verify_pipeline.sql
    -------------------
    Read-only checks for pipeline runs (pipeline/run_pipeline.sql).
    Run the queries one at a time.
*/

use schema BOOTCAMP.LEARNINGPATH;

-- 1. Steps of the latest run: state, start, end, duration and any error.
--    While a run is in progress, waiting steps show SCHEDULED.
with latest_run as (
    select graph_run_group_id
    from table(BOOTCAMP.INFORMATION_SCHEMA.TASK_HISTORY(
        task_name => 'RUN_PIPELINE',
        scheduled_time_range_start => dateadd('day', -7, current_timestamp())
    ))
    order by scheduled_time desc
    limit 1
)

select
    h.name as step,
    h.state,
    h.query_start_time as started,
    h.completed_time as finished,
    datediff('second', h.query_start_time, h.completed_time) as seconds,
    h.error_message
from table(BOOTCAMP.INFORMATION_SCHEMA.TASK_HISTORY(
    scheduled_time_range_start => dateadd('day', -7, current_timestamp())
)) as h
inner join latest_run as r on h.graph_run_group_id = r.graph_run_group_id
order by h.scheduled_time, h.query_start_time;

-- 2. Load units finished in the last day, by data source and status.
select source, status, count(*) as units, max(finished_at) as last_finished
from RAW_LOAD_LOG
where finished_at >= dateadd('day', -1, current_timestamp())
group by source, status
order by source, status;

-- 3. Decisions of the latest agent run.
select action, reason, count(*) as decisions
from AGENT_ACTION_LOG
where run_id = (
    select run_id from AGENT_ACTION_LOG order by created_at desc limit 1
)
group by action, reason
order by action, reason;
