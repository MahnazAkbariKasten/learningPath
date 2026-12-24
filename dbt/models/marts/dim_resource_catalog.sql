/*
    dim_resource_catalog
    --------------------
    The clean catalog: every item that passed the quarantine rules, with its
    domains (grain: one paper, repo or syllabus; docs/technical_manual.md 3.4).
    The Curator agent reads from here; the app shows it.

    Sources: int_resources_unified, int_domain_classified, int_resource_quality

    extraction_trust (technical manual 5.3)
      - trusted   AI-extraction confidence at or above var('trust_level')
      - review    between var('quarantine_cutoff') and var('trust_level'):
                  the agent routes the item to a person
      - not_ai    fields came from source rules, not AI extraction
*/

select
    u.resource_id,
    u.data_source,
    u.source_record_id,
    u.title,
    u.url,
    u.description,
    u.cost_type,
    u.price,
    u.est_hours,
    u.length_type,
    u.format,
    u.level,
    u.prerequisites,
    u.field_method,
    u.content_note,
    c.domains,
    c.top_domain,
    c.domain_confidence,
    c.classification_method,
    c.in_domain_scope,
    c.is_domain_ambiguous,
    c.arxiv_category_name,
    q.extraction_confidence,
    case
        when q.extraction_confidence is null then 'not_ai'
        when q.extraction_confidence >= {{ var('trust_level') }} then 'trusted'
        else 'review'
    end as extraction_trust,
    u.source_file_path,
    u.loaded_at
from {{ ref('int_resources_unified') }} as u
inner join {{ ref('int_resource_quality') }} as q
    on u.resource_id = q.resource_id
inner join {{ ref('int_domain_classified') }} as c
    on u.resource_id = c.resource_id
where not q.is_quarantined
