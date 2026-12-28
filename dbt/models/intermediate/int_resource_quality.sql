/*
    int_resource_quality
    --------------------
    One row per item with the quarantine rules it breaks, if any
    (grain: one paper, repo or syllabus; docs/technical_manual.md 5.1, 5.3).

    Sources: int_resources_unified, stg_extracted_docs
    Used by: dim_resource_catalog, quarantine_resources

    Rules
      (a) FREE_WITH_PRICE            free, but a price above 0
      (b) IMPLAUSIBLE_HOURS          more than var('max_plausible_hours') hours
      (c) LOW_EXTRACTION_CONFIDENCE  AI-extraction confidence below
                                     var('quarantine_cutoff')

    extraction_confidence (rule c) is the lowest AI_EXTRACT score among format,
    price and hours, counting a field only when the AI found a value for it.
    Cost and prerequisites are not counted: sources often leave them out (a
    missing price can be dynamic pricing), so a low score there is not an error.
    Items with no AI extraction (rule-based fields) have no confidence and
    cannot break rule (c).
*/

with extraction as (

    select
        file_path,
        least_ignore_nulls(
            iff(format is not null, format_score, null),
            iff(price is not null, price_score, null),
            iff(est_hours is not null, est_hours_score, null)
        ) as extraction_confidence
    from {{ ref('stg_extracted_docs') }}

),

checked as (

    select
        u.resource_id,
        e.extraction_confidence,
        array_construct_compact(
            iff(u.cost_type = 'free' and u.price > 0, 'FREE_WITH_PRICE', null),
            iff(
                u.est_hours > {{ var('max_plausible_hours') }},
                'IMPLAUSIBLE_HOURS',
                null
            ),
            iff(
                e.extraction_confidence < {{ var('quarantine_cutoff') }},
                'LOW_EXTRACTION_CONFIDENCE',
                null
            )
        ) as broken_rules
    from {{ ref('int_resources_unified') }} as u
    left join extraction as e
        on u.field_method = 'ai' and u.source_file_path = e.file_path

)

select
    resource_id,
    extraction_confidence,
    broken_rules,
    array_size(broken_rules) > 0 as is_quarantined
from checked
