select file_path, price, price_score, est_hours, est_hours_score, extracted_at
from BOOTCAMP.LEARNINGPATH.STG_EXTRACTED_DOCS
where file_path = 'SYLLABUS_STAGE/dataexpert-analytics-engineering-bootcamp.pdf';


select get_presigned_url(
    @BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE,
    'dataexpert-analytics-engineering-bootcamp.pdf',
    3600
) as url;

select load_unit from RAW_LOAD_LOG where status = 'partial' and load_unit like '%2026%';

select name, state, scheduled_time, completed_time, error_message
from table(BOOTCAMP.information_schema.task_history(
    scheduled_time_range_start => dateadd('hour', -1, current_timestamp())))
where database_name = 'BOOTCAMP' and schema_name = 'LEARNINGPATH'
order by scheduled_time desc;