/*
    setup_labeling.sql
    ------------------
    Creates the table that stores hand labels from the labeling app
    (labeling_app/streamlit_app.py; technical manual 5.6).

    One row per labeled resource. The app writes a row with MERGE each time a
    domain button is clicked, so progress is kept even if the app is closed.

    Safe to re-run: CREATE ... IF NOT EXISTS keeps existing answers.
    Undo: DROP TABLE BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS;
*/

create table if not exists BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS (
    resource_id string not null primary key
        comment 'Resource from the seed labeled_sample',
    my_domain string not null
        comment 'Hand label: data_ai, devops, pm, ux or none',
    note string
        comment 'Why the label was chosen, when unsure',
    labeled_at timestamp_ltz not null default current_timestamp()
        comment 'When the label was last saved'
)
comment = 'learningPath: hand labels for the classification accuracy test';
