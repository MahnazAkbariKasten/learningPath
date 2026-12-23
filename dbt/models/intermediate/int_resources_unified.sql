/*
    int_resources_unified
    ---------------------
    One row per learning resource from every source, in the common resource
    schema (grain: one source record; docs/technical_manual.md 3.2).

    Sources: stg_arxiv, stg_github (+ stg_extracted_docs for sampled READMEs)
    Used by: the million-row count (technical manual 4.3) and, later,
             domain classification and the catalog.

    Where each field comes from
      - arxiv  : source rules. Papers are open access (cost_type = 'free'),
                 written text (format = 'text'), and explain what happens under
                 the hood (level = 'pro'). No hours.
      - github : extracted from the README where one was sampled; otherwise the
                 source rules for a public repo (cost_type = 'free',
                 format = 'repo'). No level unless extracted. A repo has no
                 completion time, so hours stay empty.
      - syllabus PDFs are added once they are uploaded and extracted (Dec 27);
        they need a title, which is not extracted yet.

    field_method records 'source_rule' or 'ai' for the extracted fields, so the
    app and the agent can tell a rule from an AI answer.
*/

with arxiv as (

    select
        resource_id,
        source,
        source_record_id,
        title,
        url,
        description,
        'free' as cost_type,
        null::number(12, 2) as price,
        null::number(10, 1) as est_hours,
        'text' as format,
        'pro' as level,
        null::string as prerequisites,
        'source_rule' as field_method,
        source_file as source_file_path,
        loaded_at
    from {{ ref('stg_arxiv') }}

),

readmes as (

    select * from {{ ref('stg_extracted_docs') }}
    where source = 'github'

),

github as (

    select
        g.resource_id,
        g.source,
        g.source_record_id,
        g.title,
        g.url,
        g.description,
        coalesce(r.cost_type, 'free') as cost_type,
        r.price,
        r.est_hours,
        coalesce(r.format, 'repo') as format,
        r.level,
        r.prerequisites,
        iff(r.file_path is null, 'source_rule', 'ai') as field_method,
        -- Lineage: the README when one was extracted, else the search page.
        coalesce(r.file_path, g.source_file) as source_file_path,
        g.loaded_at
    from {{ ref('stg_github') }} as g
    left join readmes as r
        on g.source_record_id = r.source_record_id

),

unioned as (

    select * from arxiv
    union all
    select * from github

),

with_length as (

    -- Length from estimated hours, default cutoffs (technical manual 3.5).
    select
        *,
        case
            when est_hours is null then null
            when est_hours <= 1 then 'bite'
            when est_hours <= 5 then 'short'
            when est_hours <= 20 then 'long'
            when est_hours <= 60 then 'extended'
            else 'path'
        end as length_type
    from unioned

)

select * from with_length
