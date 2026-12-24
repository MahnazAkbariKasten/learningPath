{{ config(cluster_by=['domain']) }}

/*
    resource_domains
    ----------------
    The domain tags: one row per item and each domain it is tagged with
    (grain: resource_id + domain). Clustered by domain, so filtering the
    catalog by one domain reads only that domain's rows
    (docs/technical_manual.md 3.3).

    Source : int_domain_scores
    Used by: int_domain_classified, the app's domain filter

    A domain is tagged when its score reaches var('domain_tag_threshold').
*/

with tagged as (

    select
        resource_id,
        domain,
        domain_score,
        classification_method
    from {{ ref('int_domain_scores') }}
    where domain_score >= {{ var('domain_tag_threshold') }}

)

select
    resource_id,
    domain,
    domain_score,
    classification_method,
    -- The highest-scoring domain; ties go to the domain name in order.
    row_number() over (
        partition by resource_id
        order by domain_score desc, domain asc
    ) = 1 as is_top_domain
from tagged
