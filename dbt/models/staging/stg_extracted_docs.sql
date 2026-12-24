/*
    stg_extracted_docs
    ------------------
    One row per extracted file (grain: one README or syllabus PDF).

    Reads  : the raw table RAW_EXTRACTED_DOCS (declared as a dbt "source" in
             models/sources.yml), written by extraction/extract_docs.sql
    Used by: int_resources_unified, int_resource_quality,
             int_syllabus_domain_scores

    What this model does
      - Turns the raw Cortex answers into typed columns: numbers for price and
        hours, and only allowed values for cost_type, format and level
        (anything else becomes null, so a bad answer can't pass as valid).
      - Keeps each AI_EXTRACT score next to its field, for the confidence
        rules (docs/technical_manual.md 5.3).
      - Keeps file_path, the lineage back to the file on the stage.

    Wording: "source" has two senses; the column is renamed to keep them apart.
      - dbt's source() function names a raw input table (RAW_EXTRACTED_DOCS).
      - The raw column `source` is renamed `data_source` here: the data source
        of the resource ('github' for a README, 'syllabus' for a PDF).
*/

with raw_docs as (

    -- The raw table, read through dbt's source() function.
    select * from {{ source('raw', 'raw_extracted_docs') }}

),

answers as (

    -- Pull each answer out of the JSON once; "none" means not stated.
    select
        file_path,
        source as data_source,  -- 'github' or 'syllabus'
        source_record_id,
        lower(trim(extracted:response:cost_type::string)) as cost_type_answer,
        extracted:response:price::string as price_answer,
        extracted:response:est_hours::string as est_hours_answer,
        lower(trim(extracted:response:format::string)) as format_answer,
        nullif(trim(extracted:response:prerequisites::string), 'none')
            as prerequisites_answer,
        lower(level_result:level::string) as level_answer,
        extracted:scoring:scores as scores,
        level_result,
        error,
        extracted_at
    from raw_docs

),

cleaned as (

    select
        -- Keys and lineage
        file_path,
        data_source,
        source_record_id,  -- id of the resource in its data source

        -- Fields, limited to allowed values (technical manual 3.2, 3.5)
        iff(cost_type_answer in ('free', 'paid'), cost_type_answer, null)
            as cost_type,
        try_to_decimal(regexp_replace(price_answer, '[^0-9.]', ''), 12, 2)
            as price,
        try_to_decimal(regexp_replace(est_hours_answer, '[^0-9.]', ''), 10, 1)
            as est_hours,
        iff(
            format_answer in ('text', 'repo', 'course', 'program'),
            format_answer,
            null
        ) as format,
        iff(
            level_answer in ('beginner', 'intermediate', 'advanced', 'pro'),
            level_answer,
            null
        ) as level,
        prerequisites_answer as prerequisites,

        -- AI_EXTRACT confidence per field (0-1)
        scores:cost_type:score::float as cost_type_score,
        scores:price:score::float as price_score,
        scores:est_hours:score::float as est_hours_score,
        scores:format:score::float as format_score,
        scores:prerequisites:score::float as prerequisites_score,

        -- AI_COMPLETE level answer: the model's own confidence and reason
        level_result:confidence::float as level_confidence,
        level_result:reason::string as level_reason,

        error as extraction_error,
        extracted_at

    from answers

)

select * from cleaned
