/*
    setup_agent_tables.sql
    ----------------------
    Creates the four tables the curator agent writes to (technical manual 3.4, 6).
    The agent is agent/curator_agent.sql (RUN_CURATOR_AGENT).

    A decision is an action plus a reason:
      PUBLISH        / SOURCE_RULE, AI_APPROVED            -> CATALOG_PUBLISHED
      SEND_TO_REVIEW / DOMAIN_UNCLEAR, EXTRACTION_UNCERTAIN,
                       AI_ANSWER_UNREADABLE                 -> REVIEW_QUEUE
      REJECT         / NOT_A_LEARNING_RESOURCE              -> CATALOG_REJECTED
    Every decision                                          -> AGENT_ACTION_LOG

    The published, rejected and review tables hold ids and the decision only;
    details are joined from DIM_RESOURCE_CATALOG, so descriptions aren't copied.

    Safe to re-run: CREATE ... IF NOT EXISTS keeps existing rows.
    Undo: drop the four tables.
*/

use schema BOOTCAMP.LEARNINGPATH;

create table if not exists AGENT_ACTION_LOG (
    run_id string not null
        comment 'One agent run; all decisions of a run share it',
    resource_id string not null
        comment 'Resource in DIM_RESOURCE_CATALOG',
    input_hash string not null
        comment 'Hash of the inputs that drive the decision; a resource is decided again only when it changes',
    action string not null
        comment 'PUBLISH, SEND_TO_REVIEW or REJECT',
    reason string not null
        comment 'Why: SOURCE_RULE, AI_APPROVED, DOMAIN_UNCLEAR, EXTRACTION_UNCERTAIN, AI_ANSWER_UNREADABLE, NOT_A_LEARNING_RESOURCE',
    decision_step string not null
        comment 'Which check decided: domain_score_check, extraction_confidence_check, field_source_check or learning_resource_check',
    decided_by string not null
        comment 'What made the decision: sql_rule (a fixed rule in the procedure) or ai_complete (Cortex AI_COMPLETE)',
    model string
        comment 'Model used when decided_by = ai_complete (e.g. claude-haiku-5-5); empty for sql_rule',
    agent_version string not null
        comment 'Version of the decision logic (e.g. curator_agent_v1); changes whenever steps, thresholds or the prompt change',
    ai_explanation string
        comment 'The model''s own explanation, when decided_by = ai_complete',
    evidence variant not null
        comment 'The fields the decision was based on (JSON)',
    created_at timestamp_ltz not null default current_timestamp()
        comment 'When the decision was made'
)
comment = 'learningPath: one row per curator agent decision, with its evidence';

create table if not exists CATALOG_PUBLISHED (
    resource_id string not null primary key
        comment 'Resource shown to learners',
    run_id string not null
        comment 'Agent run that published it',
    reason string not null
        comment 'SOURCE_RULE or AI_APPROVED',
    published_at timestamp_ltz not null default current_timestamp()
        comment 'When it was published'
)
comment = 'learningPath: resources the curator agent published';

create table if not exists CATALOG_REJECTED (
    resource_id string not null primary key
        comment 'Resource not shown to learners',
    run_id string not null
        comment 'Agent run that rejected it',
    reason string not null
        comment 'NOT_A_LEARNING_RESOURCE',
    ai_explanation string
        comment 'Why the AI judged it not a learning resource',
    rejected_at timestamp_ltz not null default current_timestamp()
        comment 'When it was rejected'
)
comment = 'learningPath: resources the curator agent rejected';

create table if not exists REVIEW_QUEUE (
    task_id string not null default uuid_string() primary key
        comment 'One review task',
    resource_id string not null
        comment 'Resource to review',
    run_id string not null
        comment 'Agent run that created the task',
    reason string not null
        comment 'What to check: DOMAIN_UNCLEAR (pick the domain), EXTRACTION_UNCERTAIN (check the fields), AI_ANSWER_UNREADABLE (publish or reject)',
    status string not null default 'open'
        comment 'open, approved or rejected',
    reviewer string
        comment 'Username of the reviewer (set by the app)',
    reviewer_note string
        comment 'What the reviewer decided or corrected (set by the app)',
    created_at timestamp_ltz not null default current_timestamp()
        comment 'When the task was created',
    reviewed_at timestamp_ltz
        comment 'When the reviewer decided (set by the app)'
)
comment = 'learningPath: resources the curator agent sent to a person';
