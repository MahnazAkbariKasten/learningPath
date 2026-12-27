/*
    verify_agent.sql
    ----------------
    Read-only checks after a curator agent run (technical manual 6).
    Run the queries one at a time and compare with the expected results.
*/

use schema BOOTCAMP.LEARNINGPATH;

-- 1. Decisions of the latest run, by action and reason.
select action, reason, decision_step, decided_by, model, count(*) as decisions
from AGENT_ACTION_LOG
where run_id = (
    select run_id from AGENT_ACTION_LOG
    order by created_at desc limit 1
)
group by action, reason, decision_step, decided_by, model
order by action, reason;

-- 2. Every catalog resource has exactly one current outcome.
--    Expect 0 rows: none missing, none in two tables.
with outcomes as (
    select resource_id, 'published' as outcome from CATALOG_PUBLISHED
    union all
    select resource_id, 'rejected' from CATALOG_REJECTED
    union all
    select resource_id, 'review' from REVIEW_QUEUE where status = 'open'
)
select c.resource_id, count(o.outcome) as outcomes
from DIM_RESOURCE_CATALOG as c
left join outcomes as o on c.resource_id = o.resource_id
group by c.resource_id
having count(o.outcome) != 1;

-- 3. Open review tasks by reason, and the data source they come from.
select q.reason, c.data_source, count(*) as tasks
from REVIEW_QUEUE as q
inner join DIM_RESOURCE_CATALOG as c on q.resource_id = c.resource_id
where q.status = 'open'
group by q.reason, c.data_source
order by q.reason, c.data_source;

-- 4. Examples of the AI's decisions with its explanation.
select l.action, c.title, l.ai_explanation
from AGENT_ACTION_LOG as l
inner join DIM_RESOURCE_CATALOG as c on l.resource_id = c.resource_id
where l.decided_by = 'ai_complete'
order by l.action, hash(l.resource_id)
limit 10;
