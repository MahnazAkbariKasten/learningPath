/*
    draw_labeled_sample.sql
    -----------------------
    Draws the resources for hand labeling (technical manual 5.6). Read-only.

    What is drawn (112 rows)
      - 25 per top domain the pipeline assigned, split by data source so both
        kinds of rule are checked:
          Data/AI, DevOps, UX : 15 arXiv papers + 10 GitHub repos
          PM                  : 25 GitHub repos (no arXiv paper maps to PM)
      - Every syllabus in the catalog (12), the only resources classified by AI,
        so accuracy can be reported separately for rules and AI.

    Only in-scope resources (tagged with at least one of the four domains) are
    drawn; an out-of-scope paper has no domain to check.

    The output becomes dbt/seeds/labeled_sample.csv with my_domain and note left
    empty for the labeler. The pipeline's answer is not in the output, so it
    can't influence the labeler (blind labeling).

    Repeatable: rows are picked by HASH(resource_id), so the same rows come out
    on every run while the catalog is unchanged. Description is cut to 300
    characters to keep the file readable; the url has the full text.
*/

with candidates as (

    select
        resource_id,
        data_source,
        top_domain,
        title,
        url,
        left(regexp_replace(coalesce(description, ''), '\\s+', ' '), 300)
            as description,
        row_number() over (
            partition by top_domain, data_source order by hash(resource_id)
        ) as pick_order
    from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG
    where in_domain_scope

),

picked as (

    select *
    from candidates
    where
        -- Every syllabus.
        data_source = 'syllabus'
        -- 15 papers per domain (PM has none).
        or (data_source = 'arxiv' and pick_order <= 15)
        -- 10 repos per domain; 25 for PM, which has no papers.
        or (
            data_source = 'github'
            and pick_order <= iff(top_domain = 'pm', 25, 10)
        )

)

select
    resource_id,
    data_source,
    title,
    url,
    description,
    null::string as my_domain,
    null::string as note
from picked
-- Shuffle so the row order doesn't reveal the domain or the data source.
order by hash(resource_id, 'shuffle');
