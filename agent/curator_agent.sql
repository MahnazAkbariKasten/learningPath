/*
    curator_agent.sql
    -----------------
    Procedure RUN_CURATOR_AGENT: gives every resource in DIM_RESOURCE_CATALOG
    exactly one decision (an action plus a reason), logs it with its evidence,
    and writes the resource to the matching table (technical manual 6).

    Run after a successful dbt build:
        CALL BOOTCAMP.LEARNINGPATH.RUN_CURATOR_AGENT();        -- decide and write
        CALL BOOTCAMP.LEARNINGPATH.RUN_CURATOR_AGENT(TRUE);    -- dry run: counts only

    Steps, in order; the first match wins:
      1. top domain score < LOW_CONFIDENCE (0.60)    -> SEND_TO_REVIEW / DOMAIN_UNCLEAR
      2. AI-extracted, confidence < TRUST_LEVEL (0.80)
         or no confidence at all                     -> SEND_TO_REVIEW / EXTRACTION_UNCERTAIN
      3. fields from source rules                    -> PUBLISH / SOURCE_RULE
      4. AI-extracted and trusted: AI_COMPLETE asks "is this a learning resource?"
           yes                                       -> PUBLISH / AI_APPROVED
           no                                        -> REJECT / NOT_A_LEARNING_RESOURCE
      5. AI answer missing or unreadable             -> SEND_TO_REVIEW / AI_ANSWER_UNREADABLE
    Below the quarantine cutoff (0.55) a resource never reaches the catalog, so
    step 2 covers 0.55 to 0.80. The thresholds default to the dbt vars of the
    same names (dbt/dbt_project.yml); keep them in step.

    Each log row records which check decided (decision_step), what decided it
    (decided_by: sql_rule or ai_complete), the model when AI decided, and
    agent_version. Raise agent_version whenever the steps, thresholds, model
    or prompt change, so decisions made by different logic can be told apart.

    Only new or changed resources are decided: a hash of the inputs that drive
    the decision is compared with the resource's last logged hash. A run with
    no changes logs nothing.

    Writes only to AGENT_ACTION_LOG, CATALOG_PUBLISHED, CATALOG_REJECTED and
    REVIEW_QUEUE (agent/setup_agent_tables.sql); no external actions. All
    writes of a run are in one transaction.
*/

create or replace procedure BOOTCAMP.LEARNINGPATH.RUN_CURATOR_AGENT(
    DRY_RUN boolean default false,
    LOW_CONFIDENCE float default 0.60,
    TRUST_LEVEL float default 0.80
)
returns variant
language sql
comment = 'learningPath curator agent: one decision (action + reason) per new or changed catalog resource'
execute as caller
as
$$
declare
    run_id string default uuid_string();
    -- v2 (2026-12-26): learning to use a relevant tool counts as learning.
    agent_version string default 'curator_agent_v2';
    ai_model string default 'claude-haiku-5-5';
    summary variant;
begin
    -- Candidates: new or changed resources, with the outcome of the code rules.
    create or replace temporary table agent_candidates as
    with catalog as (
        select
            c.*,
            md5(to_json(object_construct_keep_null(
                'top_domain', c.top_domain,
                'domains', c.domains,
                'domain_confidence', c.domain_confidence,
                'field_method', c.field_method,
                'extraction_confidence', c.extraction_confidence,
                'title', c.title,
                'description', c.description
            ))) as input_hash
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG as c
    ),

    last_decision as (
        select resource_id, input_hash, decided_by, agent_version
        from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
        qualify row_number() over (
            partition by resource_id order by created_at desc
        ) = 1
    )

    select
        c.resource_id,
        c.input_hash,
        case
            when c.in_domain_scope and c.domain_confidence < :LOW_CONFIDENCE
                then 'DOMAIN_UNCLEAR'
            when c.field_method = 'ai'
                and (c.extraction_confidence is null
                    or c.extraction_confidence < :TRUST_LEVEL)
                then 'EXTRACTION_UNCERTAIN'
            when c.field_method = 'source_rule'
                then 'SOURCE_RULE'
            else 'AI_CHECK'
        end as rule_outcome,
        c.title,
        c.description,
        c.data_source,
        c.format,
        c.level,
        object_construct(
            'data_source', c.data_source,
            'top_domain', c.top_domain,
            'domains', c.domains,
            'domain_confidence', c.domain_confidence,
            'classification_method', c.classification_method,
            'in_domain_scope', c.in_domain_scope,
            'arxiv_category_name', c.arxiv_category_name,
            'field_method', c.field_method,
            'extraction_confidence', c.extraction_confidence,
            'extraction_trust', c.extraction_trust,
            'cost_type', c.cost_type,
            'price', c.price,
            'est_hours', c.est_hours,
            'format', c.format,
            'level', c.level,
            'source_file_path', c.source_file_path
        ) as evidence
    from catalog as c
    left join last_decision as l
        on c.resource_id = l.resource_id
    -- Decide again when the inputs changed, or when the AI decided last
    -- time under another agent version (e.g. a new prompt). SQL-rule
    -- decisions don't depend on the prompt, so a new version alone doesn't
    -- repeat them.
    where l.input_hash is null
        or l.input_hash != c.input_hash
        or (l.decided_by = 'ai_complete'
            and l.agent_version != :agent_version);

    -- Dry run: what would happen, without AI calls or writes.
    if (DRY_RUN) then
        select object_agg(rule_outcome, n::variant) into :summary
        from (
            select rule_outcome, count(*) as n
            from agent_candidates
            group by rule_outcome
        );
        return object_construct(
            'dry_run', true,
            'candidates_by_rule_outcome', coalesce(:summary, {})
        );
    end if;

    -- Step 4: ask the AI, only for AI-extracted, trusted resources.
    create or replace temporary table agent_ai_answers as
    select
        resource_id,
        try_parse_json(ai_complete(
            :ai_model,
            'You review entries for learningPath, a catalog of learning '
            || 'resources in four domains: data/AI (data engineering, '
            || 'analytics, machine learning, AI engineering), DevOps (software '
            || 'delivery, infrastructure, cloud operations, security '
            || 'operations), product management, and UX design. Decide '
            || 'whether a learner in one of these domains would use this '
            || 'entry to learn. Learning to use a relevant tool counts as '
            || 'learning. is_learning_resource is true for: material made to '
            || 'teach (courses, tutorials, papers, guides, example code, '
            || 'curated lists); and established tools, frameworks, libraries '
            || 'or platforms that practitioners in these domains learn to use '
            || '(e.g. a Terraform provider, a distributed storage system, an '
            || 'ML library, a product management or design tool). It is false '
            || 'for: personal or portfolio projects and clones of existing '
            || 'apps, dotfiles or personal configs, empty or placeholder repos, '
            || 'and software unrelated to the four domains (e.g. a game). '
            || 'Answer in JSON.'
            || '\nTitle: ' || title
            || '\nDescription: ' || coalesce(description, '(none)')
            || '\nData source: ' || data_source
            || '\nFormat: ' || coalesce(format, '(unknown)')
            || '\nLevel: ' || coalesce(level, '(unknown)'),
            {'temperature': 0},
            {
                'type': 'json',
                'schema': {
                    'type': 'object',
                    'properties': {
                        'is_learning_resource': {'type': 'boolean'},
                        'explanation': {'type': 'string'}
                    },
                    'required': ['is_learning_resource', 'explanation']
                }
            }
        )) as answer
    from agent_candidates
    where rule_outcome = 'AI_CHECK';

    -- Decisions: one action and one reason per candidate (steps 1-5).
    create or replace temporary table agent_decisions as
    select
        c.resource_id,
        c.input_hash,
        c.evidence,
        case
            when c.rule_outcome in ('DOMAIN_UNCLEAR', 'EXTRACTION_UNCERTAIN')
                then 'SEND_TO_REVIEW'
            when c.rule_outcome = 'SOURCE_RULE' then 'PUBLISH'
            when a.answer:is_learning_resource::boolean = true then 'PUBLISH'
            when a.answer:is_learning_resource::boolean = false then 'REJECT'
            else 'SEND_TO_REVIEW'
        end as action,
        case
            when c.rule_outcome != 'AI_CHECK' then c.rule_outcome
            when a.answer:is_learning_resource::boolean = true then 'AI_APPROVED'
            when a.answer:is_learning_resource::boolean = false
                then 'NOT_A_LEARNING_RESOURCE'
            else 'AI_ANSWER_UNREADABLE'
        end as reason,
        case c.rule_outcome
            when 'DOMAIN_UNCLEAR' then 'domain_score_check'
            when 'EXTRACTION_UNCERTAIN' then 'extraction_confidence_check'
            when 'SOURCE_RULE' then 'field_source_check'
            else 'learning_resource_check'
        end as decision_step,
        iff(c.rule_outcome = 'AI_CHECK', 'ai_complete', 'sql_rule')
            as decided_by,
        iff(c.rule_outcome = 'AI_CHECK', :ai_model, null) as model,
        a.answer:explanation::string as ai_explanation
    from agent_candidates as c
    left join agent_ai_answers as a
        on c.resource_id = a.resource_id;

    begin transaction;

    insert into BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
        (run_id, resource_id, input_hash, action, reason, decision_step,
         decided_by, model, agent_version, ai_explanation, evidence)
    select
        :run_id, resource_id, input_hash, action, reason, decision_step,
        decided_by, model, :agent_version, ai_explanation, evidence
    from agent_decisions;

    -- A decided resource keeps only its new outcome: drop earlier outcomes
    -- (reviewed tasks stay as history).
    delete from BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED
    where resource_id in (select resource_id from agent_decisions);
    delete from BOOTCAMP.LEARNINGPATH.CATALOG_REJECTED
    where resource_id in (select resource_id from agent_decisions);
    delete from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
    where status = 'open'
        and resource_id in (select resource_id from agent_decisions);

    insert into BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED
        (resource_id, run_id, reason)
    select resource_id, :run_id, reason
    from agent_decisions
    where action = 'PUBLISH';

    insert into BOOTCAMP.LEARNINGPATH.CATALOG_REJECTED
        (resource_id, run_id, reason, ai_explanation)
    select resource_id, :run_id, reason, ai_explanation
    from agent_decisions
    where action = 'REJECT';

    insert into BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
        (resource_id, run_id, reason)
    select resource_id, :run_id, reason
    from agent_decisions
    where action = 'SEND_TO_REVIEW';

    commit;

    select object_agg(action || ' / ' || reason, n::variant) into :summary
    from (
        select action, reason, count(*) as n
        from agent_decisions
        group by action, reason
    );
    return object_construct(
        'run_id', :run_id,
        'agent_version', :agent_version,
        'decisions', coalesce(:summary, {})
    );
end;
$$;
