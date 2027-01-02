/*
    demo_review_tasks.sql
    ---------------------
    Two demo review tasks for testing Approve and Reject in the learningPath app
    (Review Queue tab), without touching real review tasks.

    1. Run section 1: adds two demo resources and one open review task each.
    2. In the app: Approve "demo/review-approve", Reject "demo/review-reject".
    3. Run section 2: shows the outcomes.
    4. Run section 3: removes every demo row.

    The demo resources are added to DIM_RESOURCE_CATALOG directly; the next dbt
    build would also remove them.
*/

-- ---------------------------------------------------------------------------
-- 1. Add the demo resources and their review tasks
-- ---------------------------------------------------------------------------

insert into BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG
    (resource_id, data_source, source_record_id, title, url, cost_type,
     format, field_method, domains, top_domain, in_domain_scope,
     is_domain_unclear, extraction_confidence, extraction_trust,
     source_file_path, loaded_at)
select
    column1, 'github', column2, column3, 'https://github.com/' || column3,
    'free', 'repo', 'ai', array_construct('devops'), 'devops', true,
    false, 0.70, 'review', 'GITHUB_STAGE/readme/demo/' || column2 || '.md',
    current_timestamp()
from values
    ('demo-review-approve', '-2', 'demo/review-approve'),
    ('demo-review-reject', '-3', 'demo/review-reject');

insert into BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE (resource_id, run_id, reason)
select column1, 'demo', 'EXTRACTION_UNCERTAIN'
from values ('demo-review-approve'), ('demo-review-reject');

-- ---------------------------------------------------------------------------
-- 2. After deciding in the app: the outcomes
-- ---------------------------------------------------------------------------

select resource_id, status, reviewer, reviewer_note, reviewed_at
from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
where resource_id like 'demo-review-%';

select 'published' as outcome, resource_id, reason
from BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED
where resource_id like 'demo-review-%'
union all
select 'rejected', resource_id, reason
from BOOTCAMP.LEARNINGPATH.CATALOG_REJECTED
where resource_id like 'demo-review-%';

-- Reviewer decisions are not written to the agent log: expect 0.
select count(*) as agent_log_rows
from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
where resource_id like 'demo-review-%';

-- ---------------------------------------------------------------------------
-- 3. Remove every demo row
-- ---------------------------------------------------------------------------

delete from BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED
where resource_id like 'demo-review-%';
delete from BOOTCAMP.LEARNINGPATH.CATALOG_REJECTED
where resource_id like 'demo-review-%';
delete from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
where resource_id like 'demo-review-%';
delete from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG
where resource_id like 'demo-review-%';
