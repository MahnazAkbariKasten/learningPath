/*
    demo_bad_record.sql
    -------------------
    Shows that one bad record is quarantined without stopping the pipeline
    (technical manual 5.1, bad-record demo).

    The record: a fake GitHub repo whose README extraction says the repo is
    free but costs 499. It breaks rule (a), FREE_WITH_PRICE. Its extraction
    scores are high, so no other rule fires.

    Why a GitHub repo and not a syllabus: syllabi must be listed in the seed
    syllabus_sources, which dbt reloads from the CSV on every build, and each
    syllabus PDF is sent to AI_COMPLETE for domain scores. A GitHub README
    goes through the same quarantine rules with neither dependency.

    The fake repo uses repo_id -1 (real GitHub ids are positive) so it can't
    collide with a real repo and is easy to find and remove.

    Steps
      1. Run section 1 (insert the record).
      2. Run: dbt build --project-dir /dbt   (the build must still pass)
      3. Run section 2 (the record is in quarantine, not in the catalog).
      4. Run section 3 (remove the record), then dbt build again.
*/

use schema BOOTCAMP.LEARNINGPATH;

-- ---------------------------------------------------------------------------
-- 1. Insert the bad record
-- ---------------------------------------------------------------------------

-- The repo, as the GitHub loader would store it.
insert into RAW_GITHUB (
    repo_id, full_name, owner_login, repo_name, description, html_url,
    topics, language, license_spdx, stargazers_count, forks_count,
    is_fork, is_archived, created_at, updated_at, pushed_at,
    source_file, record, load_id, loaded_at
)
select
    -1,
    'demo/free-course-with-price',
    'demo',
    'free-course-with-price',
    'Demo record: marked free but priced at 499',
    'https://github.com/demo/free-course-with-price',
    array_construct('machine-learning'),
    'Python',
    null,
    10,
    0,
    false,
    false,
    current_timestamp(),
    current_timestamp(),
    current_timestamp(),
    'demo_bad_record.sql',
    object_construct('id', -1, 'demo', true),
    'demo_bad_record',
    current_timestamp();

-- Its README extraction, in the format EXTRACT_DOCS writes.
insert into RAW_EXTRACTED_DOCS (
    file_path, source, source_record_id, extracted, level_result, error,
    extracted_at
)
select
    'GITHUB_STAGE/readme/demo/-1.md',
    'github',
    '-1',
    parse_json('{
        "error": null,
        "response": {"cost_type": "free", "price": "499", "est_hours": "10",
                     "format": "course", "prerequisites": "None"},
        "scoring": {"scores": {"cost_type": {"score": 0.95},
                               "price": {"score": 0.95},
                               "est_hours": {"score": 0.95},
                               "format": {"score": 0.95},
                               "prerequisites": {"score": 0.95}}}
    }'),
    parse_json('{"level": "beginner", "confidence": 0.9, "reason": "demo"}'),
    null,
    current_timestamp();

-- ---------------------------------------------------------------------------
-- 2. After dbt build: quarantined, and not in the catalog
-- ---------------------------------------------------------------------------

select
    resource_id,
    data_source,
    source_record_id,
    title,
    cost_type,
    price,
    broken_rule,
    broken_rules,
    source_file_path,
    quarantined_at
from QUARANTINE_RESOURCES
where data_source = 'github' and source_record_id = '-1';

-- Expect 0.
select count(*) as in_catalog
from DIM_RESOURCE_CATALOG
where data_source = 'github' and source_record_id = '-1';

-- ---------------------------------------------------------------------------
-- 3. Remove the record (then run dbt build again)
-- ---------------------------------------------------------------------------

delete from RAW_EXTRACTED_DOCS where file_path = 'GITHUB_STAGE/readme/demo/-1.md';
delete from RAW_GITHUB where repo_id = -1;
