select get_presigned_url(
    @BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE,
    'dataexpert-analytics-engineering-bootcamp.pdf',
    3600
) as url;