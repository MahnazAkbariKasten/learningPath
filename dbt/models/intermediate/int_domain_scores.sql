/*
    int_domain_scores
    -----------------
    One row per item and domain it scored for (grain: resource_id + domain).
    Items that match no domain have no rows here.

    Sources: stg_arxiv, stg_github, int_syllabus_domain_scores, and the rule
             seeds arxiv_category_domains and github_topic_domains
    Used by: resource_domains, int_domain_classified

    Scores (docs/technical_manual.md 3.3)
      - arxiv    : rule, only for papers whose main category maps to a domain.
                   0.90 for the main category's domain, 0.60 for a domain that
                   only one of its other categories maps to. A paper whose main
                   category maps to no domain gets no score, even if another
                   category does: the labeled sample showed that such papers
                   are about another field (decision log, 2026-12-25).
      - github   : rule. 0.90 for each domain one of its topics maps to.
      - syllabus : AI. The score AI_COMPLETE gave for each domain.
*/

with arxiv_scores as (

    select
        a.resource_id,
        m.domain,
        max(iff(c.value::string = a.primary_category, 0.90, 0.60))
            as domain_score,
        'rule' as classification_method
    from {{ ref('stg_arxiv') }} as a,
        lateral flatten(input => a.categories) as c
    inner join {{ ref('arxiv_category_domains') }} as m
        on c.value::string = m.category
    -- Main category must map to a domain (see header).
    where
        a.primary_category in (
            select mapped.category
            from {{ ref('arxiv_category_domains') }} as mapped
        )
    group by a.resource_id, m.domain

),

github_scores as (

    select
        g.resource_id,
        m.domain,
        0.90 as domain_score,
        'rule' as classification_method
    from {{ ref('stg_github') }} as g,
        lateral flatten(input => g.topics) as t
    inner join {{ ref('github_topic_domains') }} as m
        on t.value::string = m.topic
    group by g.resource_id, m.domain

),

syllabus_scores as (

    select
        md5('syllabus|' || s.source_record_id) as resource_id,
        -- FLATTEN names its output column "key"; it holds the domain name.
        d.key as domain,  -- noqa: RF04
        d.value::float as domain_score,
        'ai' as classification_method
    from {{ ref('int_syllabus_domain_scores') }} as s,
        lateral flatten(input => s.domain_scores) as d

)

select * from arxiv_scores
union all
select * from github_scores
union all
select * from syllabus_scores
