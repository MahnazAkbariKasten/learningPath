/*
    int_domain_classified
    ---------------------
    One row per item with its domains (grain: one paper, repo or syllabus;
    docs/technical_manual.md 3.3).

    Sources: int_resources_unified, int_domain_scores, resource_domains,
             stg_arxiv and the seed arxiv_category_names
    Used by: dim_resource_catalog

    Columns added
      - domains              all tagged domains, best first
      - top_domain           the best-scoring domain, even below the threshold
      - domain_confidence    score of top_domain
      - classification_method rule or ai
      - in_domain_scope      false when the item scores for no domain at all
                             (e.g. an arXiv robotics paper); such items stay in
                             the catalog under their arXiv category and are not
                             sent to review
      - is_domain_unclear    in scope, but top score below
                             var('low_confidence_threshold'): the curator agent
                             sends it to a person
                             (SEND_TO_REVIEW / DOMAIN_UNCLEAR)
      - arxiv_category_name  arXiv's name for the paper's main category
*/

with best as (

    -- Best domain per item, whether or not it reached the tag threshold.
    select
        resource_id,
        domain as top_domain,
        domain_score as domain_confidence,
        classification_method
    from {{ ref('int_domain_scores') }}
    qualify
        row_number() over (
            partition by resource_id
            order by domain_score desc, domain asc
        ) = 1

),

tags as (

    select
        resource_id,
        array_agg(domain) within group (order by domain_score desc, domain asc)
            as domains
    from {{ ref('resource_domains') }}
    group by resource_id

),

arxiv_names as (

    -- Exact category name, else the archive name (e.g. math), else the code.
    select
        a.resource_id,
        coalesce(exact.name, archive.name, a.primary_category)
            as arxiv_category_name
    from {{ ref('stg_arxiv') }} as a
    left join {{ ref('arxiv_category_names') }} as exact
        on a.primary_category = exact.code
    left join {{ ref('arxiv_category_names') }} as archive
        on split_part(a.primary_category, '.', 1) = archive.code

)

select
    u.resource_id,
    coalesce(t.domains, array_construct()) as domains,
    b.top_domain,
    b.domain_confidence,
    b.classification_method,
    b.resource_id is not null as in_domain_scope,
    coalesce(
        b.domain_confidence < {{ var('low_confidence_threshold') }},
        false
    ) as is_domain_unclear,
    n.arxiv_category_name
from {{ ref('int_resources_unified') }} as u
left join best as b on u.resource_id = b.resource_id
left join tags as t on u.resource_id = t.resource_id
left join arxiv_names as n on u.resource_id = n.resource_id
