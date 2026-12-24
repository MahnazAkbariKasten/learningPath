/*
    int_resources_unified
    ---------------------
    One row per learning resource from every source, in the common resource
    schema (grain: one source record; docs/technical_manual.md 3.2).

    Sources: stg_arxiv, stg_github, stg_extracted_docs (sampled READMEs and
             syllabus PDFs), seed syllabus_sources (syllabus title and link)
    Used by: the million-row count (technical manual 4.3) and, later,
             domain classification and the catalog.

    Where each field comes from
      - arxiv    : source rules. Papers are open access (cost_type = 'free'),
                   written text (format = 'text'), and explain what happens
                   under the hood (level = 'pro'). No hours.
      - github   : extracted from the README where one was sampled; otherwise
                   the source rules for a public repo (cost_type = 'free',
                   format = 'repo'). No level unless extracted. A repo has no
                   completion time, so hours stay empty.
      - syllabus : every field extracted from the PDF; title, link and
                   content_note from the seed. A syllabus is a paid course
                   unless the PDF says otherwise, and a course unless it is
                   extracted as a program.

    field_method records 'source_rule' or 'ai' for the extracted fields, so the
    app and the agent can tell a rule from an AI answer. content_note says where
    the content came from when that needs explaining (syllabus PDFs).
*/

with arxiv as (

    select
        resource_id,
        data_source,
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
        null::string as content_note,
        source_file as source_file_path,
        loaded_at
    from {{ ref('stg_arxiv') }}

),

readmes as (

    select * from {{ ref('stg_extracted_docs') }}
    where data_source = 'github'

),

github as (

    select
        g.resource_id,
        g.data_source,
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
        null::string as content_note,
        -- Lineage: the README when one was extracted, else the search page.
        coalesce(r.file_path, g.source_file) as source_file_path,
        g.loaded_at
    from {{ ref('stg_github') }} as g
    left join readmes as r
        on g.source_record_id = r.source_record_id

),

syllabi as (

    -- One row per uploaded PDF. The inner join keeps only PDFs listed in the
    -- seed, so every syllabus has a title and a content note.
    select
        md5('syllabus|' || e.source_record_id) as resource_id,
        e.data_source,
        e.source_record_id,
        s.title,
        -- The provider's website when known, else the PDF on the stage.
        coalesce(s.source_url, e.file_path) as url,
        s.institution as description,
        coalesce(e.cost_type, 'paid') as cost_type,
        e.price,
        e.est_hours,
        coalesce(e.format, 'course') as format,
        e.level,
        e.prerequisites,
        'ai' as field_method,
        s.content_note,
        e.file_path as source_file_path,
        e.extracted_at as loaded_at
    from {{ ref('stg_extracted_docs') }} as e
    inner join {{ ref('syllabus_sources') }} as s
        on e.source_record_id = s.file_name
    where e.data_source = 'syllabus'

),

unioned as (

    select * from arxiv
    union all
    select * from github
    union all
    select * from syllabi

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
