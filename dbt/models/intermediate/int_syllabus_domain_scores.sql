/*
    int_syllabus_domain_scores
    --------------------------
    One row per syllabus PDF with a 0-1 score for each of the four domains,
    given by Cortex AI_COMPLETE (grain: one syllabus).

    Source : stg_extracted_docs (syllabus rows) and the PDFs on SYLLABUS_STAGE
    Used by: int_domain_scores

    Why AI here: syllabi have no categories or topics to map with a rule, unlike
    arXiv papers and GitHub repos. This is the "AI" half of "rules, then AI".
    Cost: one AI_COMPLETE call per PDF on every build (20 calls).
*/

with syllabi as (

    select
        file_path,
        source_record_id
    from {{ ref('stg_extracted_docs') }}
    where data_source = 'syllabus'

),

scored as (

    -- The object literals below follow Snowflake's AI_COMPLETE syntax;
    -- sqlfluff's spacing rule (LT01) misreads them, so it is off here.
    -- noqa: disable=LT01
    select
        file_path,
        source_record_id,
        try_parse_json(
            ai_complete(
                'claude-haiku-5-5',
                'Score how much this learning resource belongs to each domain, '
                || 'from 0 (not at all) to 1 (fully). A resource can belong to '
                || 'several domains. data_ai = data engineering, analytics, '
                || 'machine learning and AI engineering; devops = software '
                || 'delivery, infrastructure, cloud operations and security '
                || 'operations; pm = product management; ux = user experience '
                || 'and interface design.',
                to_file(
                    '@BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE', source_record_id
                ),
                {
                    'temperature': 0,
                    'response_format': {
                        'type': 'json',
                        'schema': {
                            'type': 'object',
                            'properties': {
                                'data_ai': {'type': 'number'},
                                'devops': {'type': 'number'},
                                'pm': {'type': 'number'},
                                'ux': {'type': 'number'}
                            },
                            'required': ['data_ai', 'devops', 'pm', 'ux']
                        }
                    }
                }
            )
        ) as domain_scores
    from syllabi
    -- noqa: enable=LT01

)

select * from scored
