/*
    stg_github
    ----------
    One row per GitHub repository (grain: one source record, deduplicated).

    Source : raw.raw_github, loaded by ingestion/load_github.sql
    Used by: the million-row count (docs/technical_manual.md 4.3) and, later,
             int_resources_unified.

    What this model does
      - Renames raw columns to the common resource vocabulary
        (data_source, source_record_id, title, description, url, ...).
      - Builds resource_id, a stable key across all data sources.
      - Uses the repository's full name (owner/repo) as the title.
      - Keeps lineage columns (source_file, loaded_at) so every row can be
        traced back to the saved search page on GITHUB_STAGE.
      - Deduplicates on repo_id. The loader already writes with MERGE, so this
        is a safety net that guarantees the stated grain.
*/

with raw_repos as (

    -- The raw table, read through dbt's source() function.
    select * from {{ source('raw', 'raw_github') }}

),

deduplicated as (

    -- Keep the most recently loaded copy of each repository.
    select *
    from raw_repos
    qualify
        row_number() over (
            partition by repo_id
            order by loaded_at desc
        ) = 1

),

renamed as (

    select
        -- Keys
        md5('github|' || repo_id) as resource_id,
        'github' as data_source,
        to_varchar(repo_id) as source_record_id,

        -- Descriptive fields
        full_name as title,
        description,
        html_url as url,
        owner_login,
        topics,
        language,
        license_spdx as license,

        -- Popularity, at load time
        stargazers_count as stars,
        forks_count as forks,

        -- Dates, all from GitHub
        created_at as published_date,       -- repository created
        pushed_at as last_pushed_at,        -- last code push
        updated_at as source_changed_date,  -- last change to the record

        -- Lineage, set by the loader
        source_file,
        loaded_at

    from deduplicated

)

select * from renamed
