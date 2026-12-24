/*
    stg_arxiv
    ---------
    One row per arXiv paper (grain: one source record, deduplicated).

    Source : raw.raw_arxiv, loaded by ingestion/load_arxiv.sql
    Used by: the million-row count (docs/technical_manual.md 4.3) and, later,
             int_resources_unified.

    What this model does
      - Renames raw columns to the common resource vocabulary
        (data_source, source_record_id, title, description, url, ...).
      - Builds resource_id, a stable key across all sources.
      - Builds the public abstract URL for each paper.
      - Keeps lineage columns (source_file, loaded_at) so every row can be
        traced back to the harvested file on ARXIV_STAGE.
      - Deduplicates on arxiv_id. The loader already writes with MERGE, so this
        is a safety net that guarantees the stated grain.
*/

with raw_papers as (

    -- The raw table, read through dbt's source() function.
    select * from {{ source('raw', 'raw_arxiv') }}

),

deduplicated as (

    -- Keep the most recently changed copy of each paper.
    select *
    from raw_papers
    qualify
        row_number() over (
            partition by arxiv_id
            order by oai_datestamp desc, loaded_at desc
        ) = 1

),

renamed as (

    select
        -- Keys
        md5('arxiv|' || arxiv_id) as resource_id,
        'arxiv' as data_source,
        arxiv_id as source_record_id,

        -- Descriptive fields
        title,
        abstract as description,
        'https://arxiv.org/abs/' || arxiv_id as url,
        authors,
        categories,
        primary_category,
        license,
        doi,

        -- Dates, all from arXiv
        created_date as published_date,     -- version 1 submitted
        updated_date as revised_date,       -- latest revision, if any
        oai_datestamp as source_changed_date,  -- last change to the record

        -- Lineage, set by the loader
        source_file,
        loaded_at

    from deduplicated

)

select * from renamed
