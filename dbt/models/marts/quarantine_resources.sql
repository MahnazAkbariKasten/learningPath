/*
    quarantine_resources
    --------------------
    Items that broke a quarantine rule, with the rule(s) they broke
    (grain: one paper, repo or syllabus; docs/technical_manual.md 3.4, 5.1).
    These are left out of dim_resource_catalog, so the agent never acts on
    them, and dbt build still succeeds.

    Sources: int_resources_unified, int_resource_quality
*/

select
    u.resource_id,
    u.data_source,
    u.source_record_id,
    u.title,
    u.url,
    u.cost_type,
    u.price,
    u.est_hours,
    u.format,
    q.extraction_confidence,
    q.broken_rules[0]::string as broken_rule,
    q.broken_rules,
    u.source_file_path,
    current_timestamp() as quarantined_at
from {{ ref('int_resources_unified') }} as u
inner join {{ ref('int_resource_quality') }} as q
    on u.resource_id = q.resource_id
where q.is_quarantined
