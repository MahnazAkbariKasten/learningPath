/*
    setup_labeling.sql
    ------------------
    Creates the table that stores hand labels from the labeling app
    (labeling_app/streamlit_app.py; technical manual 5.6).

    One row per labeled resource. The app writes a row with MERGE each time a
    domain button is clicked, so progress is kept even if the app is closed.

    Safe to re-run: CREATE ... IF NOT EXISTS keeps existing answers.
    Undo: DROP TABLE BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS;

    Review pass (2026-12-25): the first pass was kept as a copy before the
    review with the refined rubric (v2), and reviewed_at was added. Run the
    copy once only; it must not be overwritten.
*/

create table if not exists BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS (
    resource_id string not null primary key
        comment 'Resource from the seed labeled_sample',
    my_domain string not null
        comment 'Hand label: data_ai, devops, pm, ux or none',
    note string
        comment 'Why the label was chosen, when unsure',
    labeled_at timestamp_ltz not null default current_timestamp()
        comment 'When the label was last saved',
    reviewed_at timestamp_ltz
        comment 'When the row was confirmed or changed in review mode (rubric v2)'
)
comment = 'learningPath: hand labels for the classification accuracy test';

-- First pass (rubric v1), kept unchanged for comparison. Created 2026-12-25
-- after all 112 rows were labeled; it is not recreated if it exists.
create table if not exists BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS_PASS1
comment = 'learningPath: first labeling pass (rubric v1), kept unchanged for comparison'
as
select resource_id, my_domain, note, labeled_at
from BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS;
