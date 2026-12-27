/*
    demo_domain_unclear_record.sql
    ------------------------------
    Shows the curator agent's DOMAIN_UNCLEAR decision, which no real resource
    triggers today (technical manual 5.4, 6).

    The record: a fake resource tagged with two domains, pm and ux, each scoring
    0.55. A domain is tagged from 0.50, and a top score below 0.60 is unclear,
    so this resource is in scope but its domain is unclear. Expected decision:
    SEND_TO_REVIEW / DOMAIN_UNCLEAR, with a REVIEW_QUEUE task.

    It is inserted straight into DIM_RESOURCE_CATALOG after a dbt build, because
    a fake syllabus would need a real PDF for AI_COMPLETE. The next dbt build
    rebuilds the catalog and drops it anyway; section 3 removes it now.

    Steps
      1. Run section 1 (insert), then section 2 (run the agent, show the result).
      2. Run section 3 (remove the record, its decision and its task).
*/

use schema BOOTCAMP.LEARNINGPATH;

-- ---------------------------------------------------------------------------
-- 1. Insert the demo record
-- ---------------------------------------------------------------------------

insert into DIM_RESOURCE_CATALOG (
    resource_id, data_source, source_record_id, title, url, description,
    cost_type, format, field_method, domains, top_domain, domain_confidence,
    classification_method, in_domain_scope, is_domain_unclear,
    extraction_trust, source_file_path, loaded_at
)
select
    'demo-domain-unclear',
    'github',
    'demo-domain-unclear',
    'demo/product-design-handbook',
    'https://github.com/demo/product-design-handbook',
    'Demo record: half product management, half UX; domain unclear',
    'free',
    'repo',
    'source_rule',
    array_construct('pm', 'ux'),
    'pm',
    0.55,
    'rule',
    true,
    true,
    'not_ai',
    'demo_domain_unclear_record.sql',
    current_timestamp();

-- ---------------------------------------------------------------------------
-- 2. Run the agent; only the demo record is new, so only it is decided
-- ---------------------------------------------------------------------------

call RUN_CURATOR_AGENT();

select action, reason, decision_step, decided_by, evidence:domains as domains,
    evidence:domain_confidence as top_score, created_at
from AGENT_ACTION_LOG
where resource_id = 'demo-domain-unclear';

select task_id, reason, status, created_at
from REVIEW_QUEUE
where resource_id = 'demo-domain-unclear';

-- ---------------------------------------------------------------------------
-- 3. Remove the demo record, its decision and its task
-- ---------------------------------------------------------------------------

delete from REVIEW_QUEUE where resource_id = 'demo-domain-unclear';
delete from AGENT_ACTION_LOG where resource_id = 'demo-domain-unclear';
delete from DIM_RESOURCE_CATALOG where resource_id = 'demo-domain-unclear';
