-- Every extracted syllabus PDF must be listed in seeds/syllabus_sources.csv.
-- int_resources_unified keeps only listed PDFs (they need a title and a
-- content note), so an unlisted PDF would otherwise be dropped silently.
-- Returns the unlisted files; the test passes when none are returned.
-- Docs: docs/technical_manual.md 5.2

select e.file_path
from {{ ref('stg_extracted_docs') }} as e
left join {{ ref('syllabus_sources') }} as s
    on e.source_record_id = s.file_name
where
    e.data_source = 'syllabus'
    and s.file_name is null
