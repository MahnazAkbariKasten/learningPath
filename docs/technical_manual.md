# learningPath — Technical Manual

> Status: planned design. Object names, thresholds, and commands below are the target
> implementation and will be updated as components are built. See
> [high_level_design.md](high_level_design.md) for the architecture and the reasons
> behind it.

## 1. Environment
| Item | Value |
| --- | --- |
| Snowflake account | Bootcamp account |
| Code repository | `https://github.com/MahnazAkbariKasten/learningPath` (Git-connected Snowsight workspace `learningPath`, API integration `MANA_GITHUB_INTEGRATION`) |
| Database / schema | `BOOTCAMP.LEARNINGPATH`, a dedicated project schema (created by `sql/setup_schema.sql`) |
| Warehouse | `COMPUTE_WH` |
| Role | `ALL_USERS_ROLE` |
| Transformation | dbt (Snowflake adapter) |
| AI | Snowflake Cortex AI functions (extraction, classification fallback, agent reasoning) |
| Frontend | Streamlit in Snowflake |
| Language | Python 3 for loaders, agent, and app |

Credentials are never committed to the repository. dbt on Snowflake uses the active
session; local runs use `~/.dbt/profiles.yml`.

## 2. Repository layout (planned)
```
.
├── README.md                  # product overview, setup, run instructions, attribution/license
├── .gitignore                 # excludes private notes and any credentials
├── docs/
│   ├── proposal.md                # as submitted; not edited afterwards
│   ├── decision_log.md            # decisions made after the proposal was submitted
│   ├── data_lineage.md            # plain-English data flow, raw → catalog
│   ├── high_level_design.md
│   ├── technical_manual.md
│   ├── user_manual.md
│   ├── setup_github_workspace.md  # one-time setup: GitHub repo + Git-connected workspace
│   └── setup_external_access.md   # one-time setup: outbound access for downloads
├── ingestion/                 # loaders, one per source; poc_source_sizes.sql (row-count POC)
├── extraction/                # Cortex extraction from READMEs and syllabus PDFs
├── sql/                       # setup DDL: setup_external_access.sql, stages, raw tables, agent tables
├── dbt/
│   ├── dbt_project.yml
│   ├── models/{staging,intermediate,marts}/
│   ├── seeds/labeled_sample.csv
│   └── tests/                 # custom (singular) tests
├── agent/                     # Curator agent stored procedure
└── python/                    # Streamlit app
```

## 3. Data model

### 3.1 Raw layer
Created by `sql/setup_raw.sql`. Each source has its own stage (original files)
and raw table (one row per source record).

| Object | Type | Contents | Key |
| --- | --- | --- | --- |
| `ARXIV_STAGE` | Stage | arXiv OAI-PMH response pages, gzipped XML, as harvested | — |
| `GITHUB_STAGE` | Stage (directory) | GitHub search API pages and sampled README files | — |
| `SYLLABUS_STAGE` | Stage (directory) | Sampled course syllabus PDFs | — |
| `RAW_ARXIV` | Table | arXiv cs papers: title, abstract, authors, categories, license, dates | `arxiv_id` |
| `RAW_GITHUB` | Table | Repo metadata: name, description, topics, license, stars, dates, URL | `repo_id` |
| `RAW_LOAD_LOG` | Table | Progress of each load unit (e.g., one arXiv month): status, rows, timings, error | `source`, `load_unit` |
| `RAW_EXTRACTED_DOCS` | Table | Cortex answers per README / syllabus file: `extracted` (AI_EXTRACT + scores), `level_result` (AI_COMPLETE), `source_record_id` (see 4.8) | `file_path` |

Every raw table also has:
- `record` (VARIANT): the full original record
- `source_file`: the stage path it came from
- `load_id` and `loaded_at`: the load run that last wrote the row

**No duplicates:** loaders write with `MERGE` on the key, so a re-run updates
existing rows and never adds a second copy.

**Resumable loads:** loaders skip load units marked `done` in `RAW_LOAD_LOG`.

### 3.2 Common resource schema (`int_resources_unified`)
| Column | Description |
| --- | --- |
| `resource_id` | Surrogate key (hash of source + source ID) |
| `data_source` | Data source of the resource: arxiv / github / syllabus (named `source` before 2026-12-24) |
| `source_record_id` | ID in the original source |
| `title`, `url`, `description` | Basic metadata |
| `cost_type`, `price` | free / paid, amount if paid |
| `length_type`, `est_hours` | bite / short / long / extended / path (see 3.5), estimated hours |
| `format` | text / repo / course / program |
| `level`, `prerequisites` | beginner / intermediate / advanced / pro (see 3.5); from extraction where available |
| `field_method` | `source_rule` or `ai`: where cost, format and level came from |
| `source_file_path` | For lineage back to the source PDF or README |
| `loaded_at` | Load timestamp (used for "last refreshed") |

**Source rules** (used when nothing was extracted):

| Source | cost_type | format | level | est_hours |
| --- | --- | --- | --- | --- |
| arxiv | free (open access) | text | pro (papers explain what happens under the hood) | empty |
| github, README not sampled | free (public repo) | repo | empty | empty (a repo has no completion time) |
| github, README sampled | extracted (default free) | extracted (default repo) | `AI_COMPLETE` | extracted, usually empty |
| syllabus | extracted (default paid) | extracted (default course) | `AI_COMPLETE` | extracted |

Syllabus title, provider link and `content_note` come from the seed
`dbt/seeds/syllabus_sources.csv` (one row per PDF).

### 3.3 Classification (`int_domain_classified`)
Scores each resource against every domain (Data/AI, DevOps, PM, UX) and adds:

| Column | Description |
| --- | --- |
| `domains` | All domains the resource is tagged with (see 3.5) |
| `top_domain` | The highest-scoring domain; used as the default label and for sorting. Accuracy counts a match on any tagged domain (5.6) |
| `domain_confidence` | Score of `top_domain` |
| `classification_method` | rule / ai |

For fast lookup by domain, the tags are also stored one row per resource and domain
in `resource_domains` (`resource_id`, `domain`, `domain_score`, `is_top_domain`),
clustered by `domain`. Filtering the catalog by a domain then reads only that
domain's rows and joins to the catalog on `resource_id`.

**How resources are scored (2026-12-24)**

| Data source | Method | Score per domain |
| --- | --- | --- |
| arxiv | rule: arXiv category → domain (seed `arxiv_category_domains`) | only papers whose **main** category maps to a domain: 0.90 for that domain; 0.60 for a domain only one of its other categories maps to. A paper whose main category maps to nothing gets no score, even if another category maps (changed 2026-12-25, see 5.6) |
| github | rule: GitHub topic → domain (seed `github_topic_domains`) | 0.90 for each matching topic |
| syllabus | AI: `AI_COMPLETE` reads the PDF | the model's 0–1 score per domain |

A resource that scores for no domain (e.g. an arXiv robotics paper) is **outside the
four domains**: it stays in the catalog under its arXiv category name (seed
`arxiv_category_names`) and is not sent to review. See `docs/data_lineage.md` for the
data flow.

**Rules first, then adjust.** Rule-based classification is a simple way to start:
it is free to run on over a million resources, easy to explain, and repeatable. It
is not the final approach. Its performance must be monitored in production (the
accuracy test on the labeled sample, review-queue outcomes, and user feedback), and
the approach adjusted based on that, for example by refining the mappings, changing
the thresholds, or moving more data sources to AI classification.

### 3.4 Marts and agent tables
| Object | Purpose |
| --- | --- |
| `dim_resource_catalog` | Records that passed the row-level rules; the agent reads from here |
| `quarantine_resources` | Records that broke a row-level rule + the rule they broke |
| `catalog_published` | Resources the agent published |
| `catalog_rejected` | Rejected resources + reason |
| `review_queue` | Tasks for people: `task_id`, `resource_id`, `reason`, `status` (open / approved / rejected), `reviewer`, `reviewed_at` |
| `agent_action_log` | `run_id`, `resource_id`, `evidence` (JSON), `decision`, `action`, `outcome`, `created_at` |

### 3.5 Definitions
These values are stored as dbt seeds, so models and `accepted_values` tests read
them from one place.

**Domains**
- A resource is tagged with **every** domain it belongs to. A resource in the
  overlap of two domains (e.g., MLOps: Data/AI and DevOps) gets both tags, and all
  tags count equally in search and filters.
- A domain is tagged when its score reaches the **tag threshold**.
- The highest-scoring domain is also recorded as `top_domain`.
- A near tie between two domains is not a problem: both are tagged.
- Only **low confidence** (`top_domain` score below the **low-confidence
  threshold**) sends a resource to review (`SEND_TO_REVIEW` / `DOMAIN_UNCLEAR`).
- Threshold values (decided 2026-12-24, set in `dbt/dbt_project.yml` `vars`): a domain
  is tagged from a score of **0.50** (`domain_tag_threshold`); low confidence is a top
  score below **0.60** (`low_confidence_threshold`, as the instructor suggested). To be
  adjusted after seeing results.

**Length (`length_type`)**, derived from `est_hours`. These are the default cutoffs;
a domain can override them with its own (seed `length_cutoffs`, keyed by domain, with
a `default` row).

| Length | Estimated hours |
| --- | --- |
| bite | ≤ 1 h |
| short | > 1 h and ≤ 5 h |
| long | > 5 h and ≤ 20 h |
| extended | > 20 h and ≤ 60 h |
| path | > 60 h |

**Level (`level`)**

| Level | Meaning |
| --- | --- |
| beginner | Covers how to start with the domain |
| intermediate | Covers some practical features of the domain |
| advanced | Covers advanced features of the domain |
| pro | Covers what happens under the hood |

### 3.6 Glossary
Each term has one meaning in all docs and code. **Failed** always means "ended
with an error"; only load units, dbt tests and pipeline runs can fail. A record
never fails: it breaks a rule or gets an agent action.

| Term | Meaning | Where it shows | Stops the pipeline run? |
| --- | --- | --- | --- |
| Quarantined record | A record that breaks a row-level rule (e.g. "free" with a price of 499) | `quarantine_resources` | No |
| Review task | The agent's `SEND_TO_REVIEW` action for one resource; open until a reviewer decides it | `REVIEW_QUEUE` | No |
| Reviewer decision | A person's Approve or Reject on one open review task, in the app; closes the task with status `approved` or `rejected`, the reviewer's username and note. Not an agent action, so not in `AGENT_ACTION_LOG` | `REVIEW_QUEUE` | No |
| Published resource | A resource the agent published (`SOURCE_RULE`, `AI_APPROVED`) or a reviewer approved (`REVIEWER_APPROVED`); only these appear in the app's Catalog | `CATALOG_PUBLISHED` | No |
| Rejected resource | A resource the agent rejected (`NOT_A_LEARNING_RESOURCE`) or a reviewer rejected (`REVIEWER_REJECTED`) | `CATALOG_REJECTED` | No |
| Load unit | One arXiv month or one GitHub topic-year, loaded as a single piece | `RAW_LOAD_LOG` | — |
| Partial load unit | A load unit that loaded without errors but is not complete yet (current period, or GitHub's 1,000-result limit); loaded again on the next run | `RAW_LOAD_LOG.status = 'partial'` | No |
| Failed load unit | A load unit that still ended with an error after all retries (e.g. arXiv answers 503 every time) | `RAW_LOAD_LOG.status = 'failed'` | Yes, after all loads finish |
| Failed dbt test | A catalog-level test that does not pass (e.g. accuracy below 0.85) | `dbt build` output | Yes |
| Pipeline run | One execution of the task graph `RUN_PIPELINE`, from load to agent | `TASK_HISTORY` | — |
| Failed pipeline run | A run where one step ended with an error, so the later steps did not run and nothing new was published | `TASK_HISTORY.state = 'FAILED'` | — |

## 4. Pipeline

### 4.1 One-time setup
Run these scripts once, in this order. Each is safe to re-run.

1. `sql/setup_schema.sql`: creates the project schema `BOOTCAMP.LEARNINGPATH`.
2. `sql/setup_external_access.sql`: allows downloads from the source websites
   (see `docs/setup_external_access.md`).
3. `sql/setup_raw.sql`: creates the per-source stages, the raw tables, and the
   load log (see 3.1).
4. `agent/setup_agent_tables.sql`: creates the agent tables (see 6).
5. Install dbt dependencies: `dbt deps`.
6. Load the seeds: `dbt seed`.

### 4.2 Run order
One command runs the whole pipeline (terms: 3.6, glossary):

```sql
EXECUTE TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE;
```

| Step (task) | Runs | Ends the pipeline run with an error when |
| --- | --- | --- |
| 1. `PIPELINE_LOAD` | `CALL LOAD_SOURCES()`: `LOAD_ARXIV`, `LOAD_GITHUB` per topic, `LOAD_GITHUB_READMES` | there is a failed load unit, or a loader ends with an error |
| 2. `PIPELINE_EXTRACT` | `EXTRACT_DOCS` for GitHub READMEs and syllabus PDFs | extraction ends with an error |
| 3. `PIPELINE_DBT_BUILD` | `EXECUTE DBT PROJECT LEARNINGPATH_DBT ARGS = 'build'` | there is a failed dbt test |
| 4. `PIPELINE_AGENT` | `CALL RUN_CURATOR_AGENT()` | the agent ends with an error |

Each step starts only after the one before it succeeds. Every step skips work already
done (`done` load units, extracted files, decided resources), so a normal run only
refreshes the current period. Check a run with `pipeline/verify_pipeline.sql`. The app
reads the results and isn't part of the run.

Setup, once: `pipeline/load_sources.sql`, `pipeline/deploy_dbt_project.sql`,
`pipeline/run_pipeline.sql`. Each step can also be run on its own with the command in
the table.

**dbt project object (2026-12-28).** A task can't run `dbt build` from the workspace, so
`pipeline/deploy_dbt_project.sql` deploys `dbt/` as the dbt project object
`BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT` (target `dev`). After any change in `dbt/`,
deploy again (section 2 of that script) before the next pipeline run.

Test run: `EXECUTE DBT PROJECT BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT ARGS = 'build'`
(query `01c960de-030e-6d3f-0000-33eb0a6bb21e`): **PASS=113, WARN=0, ERROR=0, SKIP=0**
(7 seeds, 8 table models, 3 view models, 95 tests, 29.2 s). Same result as `dbt build`
in the workspace (5.6).

**Task graph (2026-12-28).** `pipeline/load_sources.sql` created `LOAD_SOURCES`;
`pipeline/run_pipeline.sql` created the five tasks. The four child tasks are resumed and
the root `RUN_PIPELINE` stays suspended with no schedule: `EXECUTE TASK` runs a
suspended root but skips suspended child tasks. `SYSTEM$TASK_DEPENDENTS_ENABLE` can't be
used here, because it also resumes the root, and a root without a schedule can't be
resumed (error 091453). `SHOW TASKS`:

| Task | State | After |
| --- | --- | --- |
| RUN_PIPELINE | suspended | — |
| PIPELINE_LOAD | started | RUN_PIPELINE |
| PIPELINE_EXTRACT | started | PIPELINE_LOAD |
| PIPELINE_DBT_BUILD | started | PIPELINE_EXTRACT |
| PIPELINE_AGENT | started | PIPELINE_DBT_BUILD |

**First pipeline run (2026-12-28).** `EXECUTE TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE`:
every step `SUCCEEDED`, 19:31–19:44 UTC (12.5 min).

| Step | Time (UTC) | Result |
| --- | --- | --- |
| RUN_PIPELINE | 19:31 | started the chain |
| PIPELINE_LOAD | 19:31–19:42 (11.3 min) | 11 partial load units loaded again: arXiv `2026-12` (33,468 rows merged) and the 10 GitHub topic-years `*/2026` (4,643 rows merged); all 11 stay `partial` until 2026 is over (TODO, Jan 1). README sample: 4 units `done`, 2 new READMEs. 0 failed load units |
| PIPELINE_EXTRACT | 19:42–19:43 (15 s) | 2 new files extracted |
| PIPELINE_DBT_BUILD | 19:43–19:44 (44 s) | `dbt build` passed; catalog 1,121,641 → 1,126,648, quarantine 59 |
| PIPELINE_AGENT | 19:44 (18 s) | 6,612 new or changed resources decided: 6,598 `PUBLISH`/`SOURCE_RULE`, 6 `PUBLISH`/`AI_APPROVED`, 3 `REJECT`/`NOT_A_LEARNING_RESOURCE`, 5 `SEND_TO_REVIEW`/`EXTRACTION_UNCERTAIN` |

**Run that completed the 2026 loads (2027-01-01).** Started with **Start pipeline run** on
the app's Pipeline Runs page (its first use), which runs `EXECUTE TASK
BOOTCAMP.LEARNINGPATH.RUN_PIPELINE`. Every step `SUCCEEDED`, 18:07–18:21 UTC (13.4 min);
the page showed each step as it finished.

| Step | Time (UTC) | Result |
| --- | --- | --- |
| RUN_PIPELINE | 18:07 | started the chain |
| PIPELINE_LOAD | 18:07–18:19 (713 s) | the 11 partial load units of 2026 are now `done`: arXiv `2026-12` (38,646 rows merged) and the 10 GitHub topic-years `*/2026`. New `partial` units, as expected: arXiv `2027-01` to `2027-12` (future months, 0 rows) and `*/2027`. 0 failed load units; no 2026 unit left `partial` |
| PIPELINE_EXTRACT | 18:19–18:20 (26 s) | succeeded |
| PIPELINE_DBT_BUILD | 18:20–18:20 (47 s) | `dbt build` passed; catalog 1,126,648 → 1,130,254, quarantine 59 → 60 |
| PIPELINE_AGENT | 18:20–18:21 (17 s) | 4,882 new or changed resources decided: 4,868 `PUBLISH`/`SOURCE_RULE`, 4 `PUBLISH`/`AI_APPROVED`, 4 `REJECT`/`NOT_A_LEARNING_RESOURCE`, 6 `SEND_TO_REVIEW`/`EXTRACTION_UNCERTAIN`. Reviewed resources were left alone (e.g. "Analytics Engineering" has no new decision) |

Verify scripts after the run (`ingestion/verify_arxiv.sql`, `ingestion/verify_github.sql`,
`pipeline/verify_pipeline.sql`):

| Check | Result |
| --- | --- |
| `RAW_ARXIV` duplicates / rows without title | 1,088,785 rows, 0 / 0; datestamps 2005-10-03 to 2026-12-31 |
| arXiv months | 324 `done` (2000-01 to 2026-12), 12 `partial` (2027) |
| arXiv POC categories | cs.AI 222,170; cs.DB 12,934; cs.HC 35,112; cs.LG 308,503; cs.SE 32,252 (close to 4.4) |
| `RAW_GITHUB` duplicates / rows without url | 41,509 rows, 0 / 0 |
| GitHub filter | fewest stars 10; 0 below 10 stars, 0 forks, 0 archived |
| GitHub units | 194 `done`, 10 `partial` (2027), 0 `running` or `failed` |

### 4.3 Million-row proof
The records below are kept as run. On 2026-12-24 the column `source` was renamed
`data_source` in all dbt models (decision log); queries run after that use `data_source`.

```sql
-- Grain: one row per source resource record (deduplicated, before joins)
SELECT COUNT(*) AS resource_records
FROM (
    SELECT resource_id FROM stg_arxiv
    UNION ALL SELECT resource_id FROM stg_github
);
```
Record the query and its result in the README.

**Staging build (2026-12-21): `dbt build --select stg_arxiv`**

| Step | Result |
| --- | --- |
| View `BOOTCAMP.LEARNINGPATH.STG_ARXIV` | Created |
| `unique` and `not_null` on `resource_id` | PASS |
| `unique` and `not_null` on `source_record_id` | PASS |
| `not_null` on `title`, `url` | PASS |
| `accepted_values` on `source` (`arxiv`) | PASS |
| Total | PASS=8, WARN=0, ERROR=0 (1 model, 7 tests, 4.7 s; dbt 1.9.4) |

The two source tests on `RAW_ARXIV.arxiv_id` (`models/sources.yml`) run with a full
`dbt build`; `--select stg_arxiv` selects only the model and its own tests.

**Million-row count (2026-12-21), on the staging view**

```sql
-- Grain: one row per source resource record (deduplicated, before joins)
SELECT
    source,
    COUNT(*)                    AS resource_records,
    COUNT(DISTINCT resource_id) AS distinct_resource_ids
FROM BOOTCAMP.LEARNINGPATH.STG_ARXIV
GROUP BY source;
```

| source | resource_records | distinct_resource_ids |
| --- | --- | --- |
| arxiv | **1,080,381** | 1,080,381 |

arXiv alone meets the 1,000,000-record requirement at the stated grain.

**Staging build (2026-12-22): `dbt build --select stg_github`**

| Step | Result |
| --- | --- |
| View `BOOTCAMP.LEARNINGPATH.STG_GITHUB` | Created |
| `unique` and `not_null` on `resource_id` | PASS |
| `unique` and `not_null` on `source_record_id` | PASS |
| `not_null` on `title`, `url` | PASS |
| `accepted_values` on `source` (`github`) | PASS |
| Total | PASS=8, WARN=0, ERROR=0 (1 model, 7 tests, 3.0 s; dbt 1.9.4) |

**Million-row count, all sources (2026-12-22)**

```sql
-- Grain: one row per source resource record (deduplicated, before joins)
SELECT
    source,
    COUNT(*)                    AS resource_records,
    COUNT(DISTINCT resource_id) AS distinct_resource_ids
FROM (
    SELECT resource_id, source FROM BOOTCAMP.LEARNINGPATH.STG_ARXIV
    UNION ALL
    SELECT resource_id, source FROM BOOTCAMP.LEARNINGPATH.STG_GITHUB
)
GROUP BY ROLLUP (source)
ORDER BY source NULLS LAST;
```

| source | resource_records | distinct_resource_ids |
| --- | --- | --- |
| arxiv | 1,080,381 | 1,080,381 |
| github | 41,299 | 41,299 |
| **total** | **1,121,680** | 1,121,680 |

`resource_id` is unique across sources, as designed (the source name is part of the key).

**Unified model build (2026-12-23): `dbt build --select stg_extracted_docs int_resources_unified`**

| Step | Result |
| --- | --- |
| View `STG_EXTRACTED_DOCS` | Created |
| Table `INT_RESOURCES_UNIFIED` | Created (9.6 s) |
| `unique` / `not_null` on keys (`file_path`, `resource_id`) | PASS |
| `not_null` on `source`, `source_record_id`, `title`, `url`, `cost_type`, `format`, `source_file_path` | PASS |
| `accepted_values` on `source`, `cost_type`, `format`, `level`, `length_type`, `field_method` | PASS |
| `assert_price_and_hours_not_negative` (singular test) | PASS |
| Total | PASS=22, WARN=0, ERROR=0 (2 models, 20 tests, 15.2 s) |

**Million-row count on the unified model (2026-12-23)**

| source | field_method | resources | distinct ids | with level | with hours | lineage to README |
| --- | --- | --- | --- | --- | --- | --- |
| arxiv | source_rule | 1,080,381 | 1,080,381 | 1,080,381 (`pro`) | 0 | — |
| github | ai | 797 | 797 | 797 | 4 | 797 |
| github | source_rule | 40,502 | 40,502 | 0 | 0 | — |
| **total** | | **1,121,680** | 1,121,680 | 1,081,178 | 4 | 797 |

The unified model has exactly the staging total (1,080,381 + 41,299); the README join adds
no rows.

**Syllabi added (2026-12-23):** `dbt seed --select syllabus_sources` (20 rows), then
`dbt build --select syllabus_sources stg_extracted_docs int_resources_unified`.
PASS=29, WARN=0, ERROR=0 (1 seed, 2 models, 26 tests, 15.6 s). New tests: seed
`file_name` unique/not null, `title`/`institution`/`content_note` not null, and
`assert_every_syllabus_is_listed` (no extracted PDF missing from the seed).

| source | resources | distinct ids | content_note | with hours | `path` length | lineage to PDF |
| --- | --- | --- | --- | --- | --- | --- |
| arxiv | 1,080,381 | 1,080,381 | 0 | 0 | 0 | — |
| github | 41,299 | 41,299 | 0 | 4 | 1 | — |
| syllabus | 20 | 20 | 20 | 17 | 13 | 20 |
| **total** | **1,121,700** | 1,121,700 | 20 | 21 | 14 | 20 |

For the 5 syllabi without a known provider link, `url` is the PDF's stage path.

**Million-row count after the 2026 loads were completed (2027-01-01)**, same query as above
with `data_source`:

| data_source | resource_records | distinct_resource_ids |
| --- | --- | --- |
| arxiv | 1,088,785 | 1,088,785 |
| github | 41,509 | 41,509 |
| **total** | **1,130,294** | 1,130,294 |

Catalog 1,130,254 + quarantine 60 = 1,130,314 = this total + 20 syllabi, so no record is
lost between staging and the marts.

### 4.4 Source-size proof of concept (2026-12-20)
Before building the loaders, each source was asked how many records it has, to
confirm the 1M target is reachable and that Snowflake can reach each download route.

- **Code:** `ingestion/poc_source_sizes.sql`, procedure
  `BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES()`. It stores no data; it only returns a
  result table, so it is safe to re-run.
- **Requires:** `sql/setup_schema.sql`, `sql/setup_external_access.sql`.
- **Run:** `CALL BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES();` (about 2 minutes).

**Results** (totals reported by the sources, before dedup):

| Source | Item | Domain | Records |
| --- | --- | --- | --- |
| arXiv | cs.DB | Data/AI | 13,041 |
| arXiv | cs.LG | Data/AI | 306,246 |
| arXiv | cs.AI | Data/AI | 220,372 |
| arXiv | cs.SE | DevOps | 32,063 |
| arXiv | cs.HC | UX | 34,908 |
| Stack Exchange | datascience (questions + answers) | Data/AI | 79,435 |
| Stack Exchange | devops | DevOps | 13,355 |
| Stack Exchange | pm | PM | 26,031 |
| Stack Exchange | ux | UX | 119,251 |
| GitHub | dbt, data-engineering, machine-learning, mlops | Data/AI | 341,882 |
| GitHub | devops, kubernetes, terraform | DevOps | 171,634 |
| GitHub | product-management | PM | 4,886 |
| GitHub | ux, ux-design | UX | 9,067 |

| Source | Raw total | Note |
| --- | --- | --- |
| arXiv | 606,630 | Papers can be listed in several categories (cs.LG and cs.AI overlap often), so the deduplicated count is lower |
| Stack Exchange | 238,072 | Questions and answers are separate posts, each with its own post id |
| GitHub | 527,469 | Repos can carry several topics, so the deduplicated count is lower |
| **All** | **1,372,171** | Before dedup |

**Download routes:**
- **Stack Exchange:** all four dump files are reachable (16 MB to 127 MB each).
- **arXiv OAI-PMH feed:** reachable. It didn't report a total list size, so the
  category counts above are used for sizing.
- **GitHub:** reachable.

**Findings**
- The 1M target is reachable, but the margin after dedup is not large. arXiv and
  Stack Exchange are the base; GitHub supplies the rest.
- GitHub search returns at most 1,000 results per query, so the GitHub loader
  must split each topic into smaller queries (for example, by creation date).
- PM is the smallest domain (about 31K records), coming mostly from Stack Exchange.
- The network rule needed `oaipmh.arxiv.org` and regional archive.org servers


### 4.5 arXiv loader
Loads every paper in the arXiv computer science set (`cs`) into `RAW_ARXIV`. All
cs papers are kept, not only the five POC categories; dbt assigns domains later.

- **Code:** `ingestion/load_arxiv.sql`, procedure
  `BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(from_year, to_year)`.
- **Checks:** `ingestion/verify_arxiv.sql` (read-only).
- **Source:** arXiv OAI-PMH feed, `https://oaipmh.arxiv.org/oai`.

**How it works**
1. Harvests one **month** at a time, by record datestamp (the date arXiv last
   changed the record). Each record has one datestamp, so months never overlap.
2. Saves each response page, gzipped, to
   `@ARXIV_STAGE/oai/<yyyy-mm>/page_<nnnn>.xml.gz`. The same name is reused on
   re-runs, so files are replaced, not duplicated.
3. `MERGE`s records into `RAW_ARXIV` on `arxiv_id`. A paper is only updated by a
   record with the same or a newer datestamp.
4. Writes one row per month to `RAW_LOAD_LOG` (`running` → `done` or `failed`).
   Months marked `done` are skipped on later calls.
5. Pauses 3 seconds between requests and honors arXiv's HTTP 503 "Retry-After".

**Run**
```sql
CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2000, 2012);
CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2013, 2018);
CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2019, 2022);
CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2023, 2026);
```
**Resume:** if a call stops or a month shows `failed`, run the same call again.

**Caller's rights:** the procedure is defined with `EXECUTE AS CALLER`. It
stages each batch in a temporary table before the `MERGE`, and owner's-rights
procedures may not create temporary tables. The first test failed for this reason
(`Unsupported statement type 'temporary TABLE'`); no rows were written, and the
re-run after the fix loaded cleanly.

**Test run (2026-12-21): `LOAD_ARXIV(2010, 2010)`**

| Check | Result |
| --- | --- |
| Months | 12 of 12 `done`, 1 page each |
| Rows / distinct `arxiv_id` | 5,653 / 5,653 (0 duplicates) |
| Rows without a title | 0 |
| Datestamps | 2010-01-01 to 2010-12-30 |

A year by datestamp holds far fewer papers than were submitted that year. The
likely reason is that many older papers were changed later and carry a later
datestamp. The full harvest is consistent with this: most rows carry datestamps
from 2019 onward.

**Full harvest (2026-12-21)**

Run order: `LOAD_ARXIV(2000, 2012)`, `(2013, 2018)`, then one call per year for
2019–2026. Larger years take about 10 minutes each, so single-year calls keep
each call short; a call that outlasts the client connection still completes in
Snowflake, and its progress can be checked in `RAW_LOAD_LOG`.

| Check | Result |
| --- | --- |
| Rows in `RAW_ARXIV` | **1,080,381** |
| Distinct `arxiv_id` | 1,080,381 (0 duplicates) |
| Rows without a title | 0 |
| Datestamps | 2005-10-03 to 2026-12-21 |
| Months `done` | 323 (2000-01 to 2026-11; months before 2005-10 hold 0 rows) |
| Months `partial` | 1 (2026-12, loaded up to 2026-12-21) |
| Pages saved to `ARXIV_STAGE` | 969 (largest month: 2026-06, 35 pages) |

Log rows merged total 1,080,382, one more than the table: one paper in the
December run was already loaded and was updated with its newer datestamp.

**Compared with the source-size POC (4.4)**

| Category | Loaded | POC |
| --- | --- | --- |
| cs.LG | 306,332 | 306,246 |
| cs.AI | 220,009 | 220,372 |
| cs.HC | 34,847 | 34,908 |
| cs.SE | 31,943 | 32,063 |
| cs.DB | 12,852 | 13,041 |

Each category is within 1.5% of the POC count. arXiv alone exceeds 1,000,000 source
records, because the whole `cs` set is loaded, not only the five POC categories.

**Issues found during the harvest, and fixes**

| Issue | Cause | Fix |
| --- | --- | --- |
| Months before 2005-10 failed | The feed rejects dates before its first datestamp ("start date too early") | Treated as an empty month: `done`, 0 rows |
| 2026-12 failed | The feed rejects an `until` date in the future ("until date too late") | The current month is loaded up to today and logged as `partial`; it is not skipped, so a later run completes it |

**To complete December 2026:** after the month ends, run
`CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2026, 2026);`. Only December runs again;
rows already loaded are updated, not duplicated.

### 4.6 GitHub loader

**Code:** `ingestion/load_github.sql` creates `LOAD_GITHUB(TOPIC, MIN_STARS, COUNT_ONLY)`;
`ingestion/verify_github.sql` holds the read-only checks.

**How it works**
- Searches public repositories by topic, with a quality filter: at least `MIN_STARS`
  stars, not a fork, not archived.
- GitHub search returns at most 1,000 results per query, so each topic is split by
  creation year (one load unit, e.g. `dbt/2021`), and each year into UTC time windows
  that are halved until every window holds 1,000 or fewer. Windows can go below one day,
  so busy days are loaded in full.
- Each results page is saved, gzipped, to `@GITHUB_STAGE/search/<topic>/<year>/` for
  lineage, then written to `RAW_GITHUB` with `MERGE` on `repo_id` (one row per repo,
  even when it has several topics).
- `RAW_LOAD_LOG` tracks each unit; `done` units are skipped on re-runs. The current year
  is logged as `partial`, so a later run picks up new repositories.
- The token is read from the secret `GITHUB_TOKEN`; it never appears in code or logs.
- Runs with caller's rights, like `LOAD_ARXIV`, because it uses a temporary table.

**Test run 1: count-only check (2026-12-22)** — `CALL LOAD_GITHUB(NULL, 10, TRUE);`
Nothing written. Repositories matching the filter with stars >= 10:

| Topic | Domain | Repositories |
| --- | --- | --- |
| dbt | Data/AI | 391 |
| data-engineering | Data/AI | 1,011 |
| machine-learning | Data/AI | 23,839 |
| mlops | Data/AI | 974 |
| devops | DevOps | 4,545 |
| kubernetes | DevOps | 9,092 |
| terraform | DevOps | 3,416 |
| product-management | PM | 233 |
| ux | UX | 665 |
| ux-design | UX | 233 |
| **Total (before removing repos shared by topics)** | | **44,399** |

**Decision:** threshold kept at 10 stars; a higher one would leave PM and UX too thin.

**Test run 2: load one topic (2026-12-22)** — `CALL LOAD_GITHUB('product-management', 10, FALSE);`
Took about 2.5 minutes. Then the checks in `ingestion/verify_github.sql`:

| Check | Expected | Result |
| --- | --- | --- |
| Rows in `RAW_GITHUB` | 233 (count-only total) | 233 |
| Distinct `repo_id` | = rows | 233 |
| Rows without URL / creation date | 0 | 0 / 0 |
| Fewest stars | >= 10 | 10 |
| Forks / archived | 0 | 0 / 0 |
| Rows tagged `product-management` | 233 | 233 |
| Load units | 18 `done` (2008–2025), 1 `partial` (2026) | 18 `done`, 1 `partial` |
| Pages saved to the stage (`LIST`) | = pages logged | 15 = 15 |

Two rows have no description; that is allowed in raw data and handled later in dbt.

**Note:** the stage's directory table is not refreshed automatically, so
`DIRECTORY(@GITHUB_STAGE)` showed 0 files; `LIST @GITHUB_STAGE` shows them. For the
current year the file name ends at the run time, so a re-run of 2026 adds new files
next to the old ones instead of replacing them; `RAW_GITHUB` is unaffected (MERGE).

**Test run 3: full load, all topics (2026-12-22)** — one `CALL` per topic, as listed at
the end of `ingestion/load_github.sql`. Ran 09:57–11:26 (Pacific); `machine-learning`
alone took 32 minutes. Long calls outlast the tool connection, so progress was read from
`RAW_LOAD_LOG`, as for arXiv.

| Topic | Count-only | Loaded |
| --- | --- | --- |
| dbt | 391 | 391 |
| data-engineering | 1,011 | 1,011 |
| machine-learning | 23,839 | 23,839 |
| mlops | 974 | 974 |
| devops | 4,545 | 4,545 |
| kubernetes | 9,092 | 9,091 |
| terraform | 3,416 | 3,416 |
| product-management | 233 | 233 |
| ux | 665 | 665 |
| ux-design | 233 | 233 |

Kubernetes differs by one repository; a repo most likely changed (stars, archived)
between the count and the load. Windows over 1,000 were split as designed (e.g.
`devops/2026`, 1,046 repos).

| Check | Expected | Result |
| --- | --- | --- |
| Rows / distinct `repo_id` | equal | 41,299 / 41,299 |
| Rows without URL | 0 | 0 |
| Fewest stars | >= 10 | 10 |
| Forks / archived | 0 | 0 / 0 |
| Load units | 180 `done`, 10 `partial` (2026) | 180 `done`, 10 `partial` |
| Pages logged | — | 558 |

41,299 unique repositories from 44,398 topic matches: about 3,100 repos carry more than
one loaded topic and are stored once. 563 have no description (kept in raw, handled in dbt).

**To complete 2026:** after the year ends, re-run each topic's `CALL`; only the `partial`
2026 units run again.

### 4.7 GitHub README loader

**Code:** `ingestion/load_github_readmes.sql` creates `LOAD_GITHUB_READMES(PER_DOMAIN)`;
`ingestion/verify_github_readmes.sql` holds the read-only checks.

**How it works**
- Picks a fixed sample from `RAW_GITHUB`: each repo is assigned to one domain from its
  topics (a repo in several domains goes to the smallest: PM, then UX, DevOps, Data/AI),
  and within a domain the first `PER_DOMAIN` repos by `HASH(repo_id)` are taken. That is
  random-like, the same on every run, and not biased towards popular repos.
- Fetches each README as raw text from GitHub's README endpoint and saves it,
  uncompressed, to `@GITHUB_STAGE/readme/<domain>/<repo_id>.md`. The `repo_id` in the
  file name links the file to `RAW_GITHUB` (lineage).
- Files already on the stage are not fetched again, so a re-run, or a larger sample
  after a test, only fetches what is missing.
- `RAW_LOAD_LOG` gets one row per domain (`readme/pm`, `readme/ux`, `readme/devops`,
  `readme/data_ai`): READMEs fetched in the last run (`rows_merged`), files on the stage
  (`files_written`), and the number of repos without a README.

Repos available per domain (one domain per repo): data_ai 25,035; devops 15,210;
pm 233; ux 821.

**Test run 1 (2026-12-22)** — `CALL LOAD_GITHUB_READMES(5);`
All four domains `done`; 5 READMEs fetched per domain, 0 without README.

**Test run 2: full sample (2026-12-22)** — `CALL LOAD_GITHUB_READMES(200);` (about 6 minutes)

| Domain | Sampled | Fetched | Already saved (test) | No README | Files on stage | Files logged |
| --- | --- | --- | --- | --- | --- | --- |
| pm | 200 | 193 | 5 | 2 | 198 | 198 |
| ux | 200 | 195 | 5 | 0 | 200 | 200 |
| devops | 200 | 194 | 5 | 1 | 199 | 199 |
| data_ai | 200 | 195 | 5 | 0 | 200 | 200 |
| **Total** | 800 | 777 | 20 | 3 | **797** | 797 |

Every file name matches a `repo_id` in `RAW_GITHUB` (0 files without a repo). The test
files were reused, as designed.

**Notes for extraction:** README sizes range from 11 bytes to 512,000 bytes (average
8–17 KB per domain). Very short READMEs have little to extract and are expected to be
quarantined or sent to review by the confidence rules (5.3).

### 4.8 Extraction (Cortex AI)

**Code:** `extraction/extract_docs.sql` creates the table `RAW_EXTRACTED_DOCS` and the
procedure `EXTRACT_DOCS(SOURCE_NAME, MAX_FILES)`; `extraction/verify_extracted_docs.sql`
holds the read-only checks.

**How it works**
- `SOURCE_NAME` is `github` (READMEs on `GITHUB_STAGE`) or `syllabus` (PDFs on
  `SYLLABUS_STAGE`). Only that source's stage is refreshed and listed; files already in
  `RAW_EXTRACTED_DOCS` are skipped, so a re-run only processes new files.
- **`AI_EXTRACT`** reads each file and answers five questions, with a 0–1 score per
  field (`scores => TRUE`): `cost_type`, `price`, `est_hours`, `format`, `prerequisites`.
  The hours question multiplies weekly hours by weeks and uses the middle of a range.
- **`AI_COMPLETE`** (`claude-haiku-5-5`, temperature 0) reads the same file and returns
  the **level** in a fixed JSON shape (`level`, `confidence`, `reason`), using the level
  definitions in 3.5; if several levels apply, the lowest is chosen.
- Answers are stored as returned (`extracted`, `level_result`); cleaning into numbers and
  allowed values is done in dbt, so the original answer is kept as evidence.
- **Ids:** a README's id is the `repo_id` in its file name. A syllabus PDF has no id from
  its source, so its file name is the id: one file per course, name kept unchanged.

**Why level uses `AI_COMPLETE`:** `AI_EXTRACT` reads facts written in a file; level is a
judgment. In test run 1 its level scores were 0.27–0.57, so every answer would have been
quarantined or sent to review. `AI_CLASSIFY` was considered, but it returns no score and
its document input does not accept `.md` files.

**Test run 1 (2026-12-23)** — `CALL EXTRACT_DOCS('github', 10);` with level in
`AI_EXTRACT`. 10 files, 0 errors. `format` (9 repo, 1 text; scores 0.73–0.96) and
`prerequisites` were usable; `price` and `est_hours` were empty (READMEs don't state
them); level scores 0.27–0.57. The 10 rows were deleted and level moved to `AI_COMPLETE`.

**Test run 2 (2026-12-23)** — same 10 files with the `AI_COMPLETE` level step. 0 errors.
8 beginner, 2 intermediate; confidence 0.55–0.72 (mostly 0.60). Accepted: each source is
expected to lean towards one or two levels (GitHub READMEs start with setup steps;
arXiv papers, which explain what happens under the hood, lean towards pro).

**Full run (2026-12-23)** — `EXTRACT_DOCS('github', 200)` twice, then `('github', 400)`.

| Check | Expected | Result |
| --- | --- | --- |
| Files extracted / distinct | 797 / 797 | 797 / 797 |
| `AI_EXTRACT` errors | 0 | 0 |
| Level answers missing | 0 | 0 |
| Level | — | beginner 737, intermediate 59, advanced 1, pro 0 (avg confidence 0.66) |
| `format` | mostly repo | repo 760, text 24, course 9, program 3, none 1 |
| `cost_type` | mostly free | free 780, none 15, paid 2 |
| `est_hours` stated | few | 4 of 797 |

`AI_EXTRACT` scores per field, in the 5.3 bands:

| Field | < 0.55 | 0.55–0.80 | ≥ 0.80 | Average |
| --- | --- | --- | --- | --- |
| cost_type | 35 | 565 | 197 | 0.72 |
| est_hours | 10 | 75 | 712 | 0.87 |
| format | 52 | 113 | 632 | 0.85 |
| prerequisites | 399 | 364 | 34 | 0.53 |
| price | 1 | 151 | 645 | 0.85 |

**For the quarantine rules (Dec 24):** applying the 5.3 bands to every field would send
most repos to review or quarantine: `prerequisites` and `cost_type` score low mainly
because READMEs rarely state them, not because the answers are wrong. The level
confidence clusters around 0.6, so it is recorded but not used for routing.

**Syllabus run (2026-12-23)** — 20 PDFs uploaded by hand to the top level of
`SYLLABUS_STAGE` (names match `dbt/seeds/syllabus_sources.csv`, which holds title,
institution, source link and a content note per file). `CALL EXTRACT_DOCS('syllabus', 100);`

| Check | Result |
| --- | --- |
| Files on stage / extracted | 20 / 20, 0 errors |
| cost_type | paid 20 |
| price stated | 16 of 20 (e.g. CS329Z 4,866; DataCamp 13.88, likely a monthly fee) |
| est_hours stated | 17 of 20, 12–800 h (CS329Z 120 h = middle of 9–15 h/week × 10 weeks) |
| format | program 12, course 8 |
| level | beginner 9, intermediate 11 |

Many `est_hours` and `format` scores are 0.47–0.57, below or near the quarantine cutoff;
see the Dec 24 quarantine rules.

**Source of the PDFs:** compiled summaries of public course listings, not the providers'
own documents (`content_note` in the seed). Prices and hours may differ from the providers'
current pages; the note is shown in the app and README.

**Spot check against the PDFs (2026-12-30)** — three syllabi checked by hand: each
extracted value matches its PDF. The PDFs were not compared with the providers' websites.

| Syllabus | Extracted | PDF says | Result |
| --- | --- | --- | --- |
| dataexpert-analytics-engineering-bootcamp (published after a reviewer approved it) | $3,000, 123 h | $3,000, 123+ hours | matches |
| datacamp-python-for-data-engineering-track | $13.88, 40 h | $13.75–$14 per month (average $13.88), about 40 hours | matches; the catalog has no "per month" field, so the price reads as a one-off cost. Price score 0.32 is below the 0.55 quarantine cutoff, so the record is quarantined (`LOW_EXTRACTION_CONFIDENCE`) |
| stanford_cs329z_syllabus | $4,866, 120 h | $4,866; about 30 class hours plus demos, and 9–15 study hours a week for 10 weeks | price matches; 120 h fits within the stated range |

## 5. Data quality
Quality is checked at two levels so that one bad record doesn't stop the pipeline.

### 5.1 Row-level rules (inside the dbt models)
Each record is checked as the models are built. Records that break a rule are written to
`quarantine_resources` with the rule they broke and left out of
`dim_resource_catalog`. `dbt build` still succeeds.

| Rule | Implementation |
| --- | --- |
| (a) A free resource has no price | `cost_type = 'free' AND price > 0` → `FREE_WITH_PRICE` |
| (b) Hours are plausible | `est_hours` above `max_plausible_hours` (2,000) → `IMPLAUSIBLE_HOURS` |
| (c) Extraction confidence at or above the quarantine cutoff | lowest AI_EXTRACT score of format, price and hours (each counted only when the AI found a value) below 0.55 → `LOW_EXTRACTION_CONFIDENCE`. Cost and prerequisites are not counted: sources often leave them out. |

Implemented in `int_resource_quality`; values in `dbt/dbt_project.yml` `vars`.

### 5.2 dbt tests (on the clean output)
These check the catalog as a whole. A failure makes `dbt build` fail, and the agent
doesn't run.

| Test | Implementation |
| --- | --- |
| `resource_id`, `url` unique and not null | Generic dbt tests |
| `top_domain`, `resource_domains.domain`, `cost_type`, `length_type`, `format`, `level` in accepted values | `accepted_values` |
| No overlap between quarantine and catalog | Singular test: join returns 0 rows |
| One row per resource and domain; exactly one top domain per resource | `unique` on (`resource_id`, `domain`) in `resource_domains`; singular test on `is_top_domain` |
| Classification accuracy ≥ 85% | Singular test `assert_classification_accuracy`, joining `int_domain_classified` to the seed `labeled_sample_annotated` (5.6) |

### 5.3 Confidence thresholds
Applied to extraction confidence:

| Confidence | Result |
| --- | --- |
| < 0.55 (**quarantine cutoff**) | Quarantined |
| ≥ 0.55 and < 0.80 | Reaches the agent, which routes it to review |
| ≥ 0.80 (**trust level**) | Handled normally |

**Bad-record demo:** insert a syllabus record marked `free` with `price = 499`, run
`dbt build`, and show that the build still succeeds, the record is in
`quarantine_resources` with the broken rule, and no agent action exists for it.

### 5.4 Classification and quality build (2026-12-24)
`dbt seed` (4 seeds: 16 + 73 + 10 + 20 rows), then a full `dbt build`:
**PASS=105, WARN=0, ERROR=0** (4 seeds, 8 tables, 3 views, 90 tests, 28.8 s). The
build included the `source` → `data_source` rename.

**Catalog or quarantine** (every resource is in exactly one; singular test passed)

| Data source | Catalog | Quarantine | Rule broken |
| --- | --- | --- | --- |
| arxiv | 1,080,381 | 0 | — |
| github | 41,248 | 51 | all `LOW_EXTRACTION_CONFIDENCE` |
| syllabus | 12 | 8 | all `LOW_EXTRACTION_CONFIDENCE` |
| **total** | **1,121,641** | **59** | |

**Domains in the catalog**

| Data source | Outside the four domains | Unclear (to review) | 2+ domains | Top: Data/AI | DevOps | PM | UX |
| --- | --- | --- | --- | --- | --- | --- | --- |
| arxiv | 293,523 | 0 | 61,060 | 641,769 | 120,196 | 0 | 24,893 |
| github | 0 | 0 | 458 | 25,457 | 14,790 | 209 | 792 |
| syllabus | 0 | 0 | 2 | 6 | 1 | 4 | 1 |
| **total** | **293,523** | **0** | 61,520 | 667,232 | 134,987 | 213 | 25,686 |

- About 27% of arXiv papers are outside the four domains (fewer than the 40% estimated
  from main categories alone, because papers with a mapped *other* category score 0.60).
  *Superseded 2026-12-25:* papers tagged only through another category are now out of
  scope; see "Rule change" in 5.6 for the new counts.
- **Syllabus AI classification:** the top domain matches the group each PDF was
  collected under for all 20 (agentic/applied AI → Data/AI). Not a formal accuracy
  test; that is the labeled sample (Dec 25).
- 124 catalog resources have extraction confidence between 0.55 and 0.80
  (`extraction_trust = 'review'`): 113 GitHub READMEs and 11 of the 12 syllabi in the
  catalog. For 123 the weakest score is `format` (0.57–0.78); for 1 it is hours
  (0.78). The agent will send these to review (`SEND_TO_REVIEW` / `EXTRACTION_UNCERTAIN`).

**Observations to act on**
- **No resource is unclear.** Rule scores are 0.90 or 0.60, never below the 0.60
  threshold, and the syllabus AI scores are 0.90–1.00. `DOMAIN_UNCLEAR` therefore
  never fires with current data and thresholds.
- **8 of 20 syllabi are quarantined** by rule (c), for a low hours, format or price
  score (e.g. DataCamp price 0.32, AI Makerspace format 0.47).

### 5.5 Bad-record demo run (2026-12-24)
Script: `demo/demo_bad_record.sql`. The demo record is a fake GitHub repo
(`repo_id = -1`) rather than a syllabus: syllabi must be in the seed, which dbt
reloads from the CSV, and each syllabus PDF is scored by AI_COMPLETE.

1. Inserted the repo into `RAW_GITHUB` and its README extraction into
   `RAW_EXTRACTED_DOCS`: `cost_type = free`, `price = 499`, all scores 0.95.
2. `dbt build`: **PASS=105, WARN=0, ERROR=0**. The bad record didn't stop the build.
3. Result:

| resource_id | title | cost_type | price | broken_rule | source_file_path |
| --- | --- | --- | --- | --- | --- |
| e16cc6ec8fa84b750de8becd1a713504 | demo/free-course-with-price | free | 499.00 | `FREE_WITH_PRICE` | GITHUB_STAGE/readme/demo/-1.md |

   In `dim_resource_catalog`: 0 rows. Only rule (a) fired, as intended.
4. Cleanup: deleted both demo rows, then `dbt build`: **PASS=105, WARN=0, ERROR=0**.
   Counts back to the baseline: catalog 1,121,641, quarantine 59, `FREE_WITH_PRICE` 0,
   demo rows left 0.

**Column rename (2026-12-28).** `failed_rule` / `failed_rules` were renamed to
`broken_rule` / `broken_rules` (glossary, 3.6). `dbt build --select int_resource_quality+`:
**PASS=20, WARN=0, ERROR=0** (3 models, 17 tests, 12.7 s). Counts unchanged: catalog
1,121,641, quarantine 59, all 59 with a `broken_rule`.

### 5.6 Labeled sample and labeling rubric
Classification accuracy is checked against resources labeled by hand.

**Sample.** `sql/draw_labeled_sample.sql` draws 112 in-scope resources from
`dim_resource_catalog` (in scope = tagged with at least one of the four domains):

| Part | Rows | Why |
| --- | --- | --- |
| Data/AI, DevOps, UX: 15 arXiv + 10 GitHub each | 75 | a fixed split, so both the arXiv category rules and the GitHub topic rules are checked (a plain random pick would be almost all arXiv) |
| PM: 25 GitHub | 25 | no arXiv paper maps to PM |
| Every syllabus in the catalog | 12 | the only resources classified by AI |

Rows are picked by `HASH(resource_id)`, so the same rows come out every time, and are
shuffled so the row order doesn't reveal the domain or the data source. The file
(`dbt/seeds/labeled_sample.csv`) has `resource_id`, `data_source`, `title`, `url`,
`description` (first 300 characters) and two columns for the labeler: `my_domain` and
`note`. It does not show the pipeline's answer (blind labeling).

**How to label.** Use the labeling app (`labeling_app/labeling_app.py`, run as a
Streamlit preview in the workspace). It shows one resource at a time with the rubric
below in the sidebar; one click on a domain saves the label and moves on.
- Setup, once: `dbt seed --select labeled_sample` (112 rows loaded into
  `LABELED_SAMPLE`, 2026-12-25) and `sql/setup_labeling.sql` (creates
  `LABELED_SAMPLE_ANSWERS`).
- Each click is saved with MERGE into `LABELED_SAMPLE_ANSWERS`, so the work can be
  stopped and resumed; the app reopens at the first unlabeled row.
- When all rows are labeled, the app offers `labeled_sample_annotated.csv` for
  download; it is saved as `dbt/seeds/labeled_sample_annotated.csv` for the accuracy
  test.

**Rubric v2** (how to choose `my_domain`; refined 2026-12-25 after the first pass, see
"Rubric history" below)

**The question to answer:** *what would a learner browse for to find this resource?*
Choose the **one** domain whose learners would want it. Judge by the main topic, what a
reader learns, not by the tools it uses or the field it is applied to.

1. Read the title and description. Open the url only if they are not enough.
2. Find the main topic in the table. If it is not there, check the grey areas.
3. If two domains fit, choose the one a learner is **most likely to search**, and write
   the other in `note`.
4. Choose `none` only when no learner of the four domains would want it as learning
   material.

| Value | Main topic | Examples (not from the sample) |
| --- | --- | --- |
| `data_ai` | data engineering, analytics, machine learning, deep learning, NLP, computer vision, AI engineering | a SQL query-optimization tutorial; a paper on a new speech-recognition model; a repo of LLM agent examples |
| `devops` | software delivery, testing and release, infrastructure, cloud and network operations, reliability, security operations | a Kubernetes operator; a paper on TCP congestion control in data centers; a phishing-detection toolkit for security teams |
| `pm` | product management: discovery, requirements (PRDs), roadmaps, prioritization, metrics, go-to-market | a template pack for sales-led product launches; a guide to running customer interviews |
| `ux` | user experience, interface and interaction design, accessibility, user research and studies of how people use technology | a Figma accessibility plugin; an eye-tracking study of how people read menus |
| `none` | none of the four | a crop-yield field study; a proof about prime numbers; drone hardware design |

**Grey areas**

| Grey area | Choose | Examples (not from the sample) |
| --- | --- | --- |
| ML applied in another field (medicine, biology, finance, cities) | `data_ai` if a learner would read it to learn an ML or data method; `none` if it is mainly about the other field and ML is only a tool | a new model for tumor detection in MRI → `data_ai`; a clinical trial that used an off-the-shelf model to sort patients → `none` |
| Computer vision, NLP, robot learning | `data_ai` when the contribution is a learning method; `none` for robot hardware, mechanics or control without learning | a training method for drone navigation → `data_ai`; a gripper design → `none` |
| Networking, distributed systems, wireless | `devops` when it is about building, running or tuning systems (performance, reliability, deployment, monitoring); `none` for communication or information theory | load balancing for 5G core services → `devops`; a capacity bound for a channel code → `none` |
| Security | `devops` for securing and operating systems (attacks, defenses, detection, incident response); `none` for pure cryptography or maths | a phishing-detection pipeline → `devops`; a new proof about an encryption scheme → `none` |
| HCI and user studies | `ux` when the subject is how people use, perceive or trust an interface or product; `none` for social behavior with no interface or design question | a study of how older adults use a voice assistant → `ux`; a survey of political opinions on social media → `none` |
| Visualization | `ux` when it is about designing visuals for people (readability, interaction); `data_ai` when it is about analysis or the data methods behind it | a study of which chart types people misread → `ux`; a library to compute dashboard aggregates → `data_ai` |
| Theory (logic, algorithms, maths) | `none`, unless it is clearly aimed at one of the four practices | graph theory proof → `none`; an algorithm to speed up SQL joins → `data_ai` |
| Tools for a profession (AI agents, skills, templates) | the profession served; `data_ai` only when the tool is for building AI or data systems | an AI skill that drafts PRDs → `pm`; an AI skill that audits accessibility → `ux`; a framework for building agents → `data_ai` |
| Software engineering research (testing, refactoring, program repair, code review) | `devops`, unless the contribution is a new ML model (then `data_ai`) | a study of flaky tests in CI → `devops`; a new code-generation model → `data_ai` |

**Always**
- Text not in English: translate it in the browser, then label as usual.
- If still unsure, pick the best fit and write why in `note` (e.g. "MLOps, could be
  devops"). Don't leave `my_domain` empty.
- Don't look up the pipeline's answer until all rows are labeled.

**Rubric history**
- **v1 (2026-12-24):** domain table with five tie-breakers. The first labeling pass
  (112 rows) used it. Agreement with the pipeline was 83/112 (74.1%), uneven by
  position (62%, 90%, 83%, 60% in sections of 29, 29, 29, 25 rows), and 19 of the 29
  mismatches were `none` labels. This was treated as a test of the rubric: v1 left
  grey areas undefined, so the same kind of resource could get different labels.
- **v2 (2026-12-25):** adds the guiding question, the grey-area table and examples
  from outside the sample (so no sample row is decided in advance). The grey areas
  come from the domain definitions and the kinds of resources that were hard to
  label, not from the pipeline's answers, so the test doesn't measure the pipeline
  against itself.

**Review pass.** All 112 rows are reviewed with v2 in the app's review mode, which
shows the first-pass label and note but never the pipeline's answer. Confirming or
changing a row sets `reviewed_at`. The first pass is kept unchanged in
`LABELED_SAMPLE_ANSWERS_PASS1` and `dbt/seeds/labeled_sample_annotated_pass1.csv`.

**Results (2026-12-25).** Checks: 112 rows, all reviewed, all labels valid, and the
downloaded file matches `LABELED_SAMPLE_ANSWERS` row for row. Agreement with the
pipeline counts a match on any tagged domain.

| Section (rows) | Labels changed in review | Pass 1 agreement | Pass 2 agreement | Pass 2 `none` |
| --- | --- | --- | --- | --- |
| 1 (1–29) | 11 | 18 (62%) | 26 (90%) | 1 |
| 2 (30–58) | 3 | 26 (90%) | 25 (86%) | 4 |
| 3 (59–87) | 5 | 24 (83%) | 21 (72%) | 6 |
| 4 (88–112) | 6 | 15 (60%) | 18 (72%) | 6 |
| **Total (112)** | **25** | **83 (74.1%)** | **90 (80.4%)** | **17** |

- Most frequent changes: `data_ai` → `pm` (5, AI tools for product managers) and
  `none` → `data_ai` (4). Agreement on the top domain alone: 89.
- Pass 2 by data source: arXiv 30/45, GitHub 48/55, syllabus 12/12. By the pipeline's
  top domain: Data/AI 24/31, DevOps 17/26, PM 25/29, UX 24/26.
- Pass 2 is below the 85% mark. **17 of the 22 misses are `none` labels**; the other 5
  are a different domain.
- **Secondary-category papers:** 7 sample papers are tagged only through a secondary
  arXiv category (score 0.60), with a main category outside the four domains
  (`cs.AR`, `q-bio.QM`, `eess.IV`, `cs.IT`, `q-fin.TR`, `cs.DS`, `cs.CC`). All 7 were
  labeled `none`: 0 of 7 agree. The catalog has 129,157 such papers (16% of in-scope
  arXiv). Seven rows is a small sample, but it is consistent with the rule's logic: a
  secondary category shows a link, not the paper's main topic.
- Section 1 rose from 62% to 90% after review, so the rubric refinement mattered there.
  Sections 3 and 4 ended at 72%; with 25–29 rows per section, the differences between
  sections are within chance.

**Rule change and rebuild (2026-12-25).** Following the secondary-category finding
(decision log, 2026-12-25), `int_domain_scores` scores an arXiv paper only when its
main category maps to a domain; other categories still add a 0.60 tag to such papers.
`dbt build`: **PASS=107, WARN=0, ERROR=0** (105 as before plus 2 seeds:
`labeled_sample`, `labeled_sample_annotated_pass1`).

| Data source | Catalog | Outside the four domains | 2+ domains | Top: Data/AI | DevOps | PM | UX |
| --- | --- | --- | --- | --- | --- | --- | --- |
| arxiv | 1,080,381 | **422,680** (was 293,523) | 55,742 (was 61,060) | 531,252 | 104,742 | 0 | 21,707 |
| github | 41,248 | 0 | 458 | 25,457 | 14,790 | 209 | 792 |
| syllabus | 12 | 0 | 1 (was 2) | 6 | 1 | 4 | 1 |
| **total** | **1,121,641** | **422,680** | 56,201 | 556,715 | 119,533 | 213 | 22,500 |

- 129,157 papers moved out of scope; out-of-scope arXiv is now 39%, close to the 40%
  estimated from main categories. Quarantine unchanged (59).
- The syllabus with two domains dropped to one: AI domain scores are recomputed on
  every build (one `AI_COMPLETE` call per PDF), so they can shift slightly between
  builds. To watch; storing the scores once would make them fixed.
- **Agreement after the change (pass 2 labels): 97/112 (86.6%)**, above the 85% mark.
  The 7 secondary-category papers are now out of scope and were labeled `none`, so
  they agree. By data source: arXiv 37/45, GitHub 48/55, syllabus 12/12.
- **Caveat:** the rule was changed after seeing the labeled results, and the change is
  based on 7 rows. The sample therefore no longer gives an independent measure for
  this rule; a fresh sample of secondary-category papers would confirm it.

**Accuracy test (2026-12-25).** `dbt/tests/assert_classification_accuracy.sql` joins
the seed `labeled_sample_annotated` (pass-2 labels, rubric v2) to
`int_domain_classified` and fails when agreement is below `min_classification_accuracy`
(0.85, `dbt_project.yml`). The seed has its own checks in `_seeds.yml` (`resource_id`
unique and not null; `my_domain` not null and one of the five values).
`dbt build`: **PASS=113, WARN=0, ERROR=0** (7 seeds, 8 tables, 3 views, 95 tests).
Result, from the same query run directly: **97 of 112 agree (0.866)**; the test passes.

**How a match is counted.** A row is correct when `my_domain` is **any** of the
domains the pipeline tagged (`domains` array), not only the top domain (decision log,
2026-12-24). A learner browsing any tagged domain finds the resource. A `none` label
matches a resource the pipeline left outside the four domains (`domains` empty); since
the 2026-12-25 rule change, sampled resources can be out of scope. Pass mark: at least
85% of all 112 rows. Also reported: accuracy for rules (100 rows) and AI (12 rows)
separately, per domain, per data source, and agreement with the top domain alone.

**Limitations.** The sample doesn't include the 422,680 out-of-scope resources, so it
doesn't measure how many in-scope resources were wrongly left out. With 25 rows per
domain, each domain's accuracy has a wide margin of error (about ±15 points); with 12
syllabi, the AI figure is an indication only. Because of the fixed split, the overall
figure weights GitHub more than its share of the catalog.
- **One labeler.** Labeling practice is for two or more people to label the same rows
  independently and to measure how often they agree (inter-annotator agreement, e.g.
  Cohen's kappa); disagreements then show where the rubric is unclear. learningPath is
  a one-person team, so every row has a single label. The first pass was considered a
  test of the rubric. The first-pass/review comparison measures consistency within one
  labeler, not between labelers, and seeing the earlier answer in review can anchor it.
  A second labeler is the first improvement if the test is repeated.

## 6. Curator agent

**What it is for.** After `dbt build`, `dim_resource_catalog` holds the resources that
passed the row-level rules. Passing means nothing is obviously broken; it does not mean
a resource should be shown to learners. Three questions remain: is the domain clear, is
the AI extraction trustworthy enough, and is it a learning resource at all (a repo
tagged `machine-learning` can be an inventory app or homework). The curator agent
answers them for each resource with **exactly one decision**, records why, and writes
only to Snowflake tables.

**Decision = action + reason.** The action is what the agent does (a verb); the reason
is why (a situation). Each reason belongs to exactly one action.

| Action | Reason | When | Example from the data | Written to |
| --- | --- | --- | --- | --- |
| `PUBLISH` | `SOURCE_RULE` | fields come from source rules | an arXiv paper; a GitHub repo without a README | `catalog_published` |
| `PUBLISH` | `AI_APPROVED` | the AI judged it a learning resource | a README-sampled tutorial repo | `catalog_published` |
| `SEND_TO_REVIEW` | `DOMAIN_UNCLEAR` | top domain score from 0.50 to below 0.60 | demo record tagged PM and UX, each 0.55 | `review_queue` |
| `SEND_TO_REVIEW` | `EXTRACTION_UNCERTAIN` | extraction confidence 0.55–0.80, or none | a syllabus with format score 0.57 | `review_queue` |
| `SEND_TO_REVIEW` | `AI_ANSWER_UNREADABLE` | the AI's JSON answer couldn't be read | none expected; the safety net | `review_queue` |
| `REJECT` | `NOT_A_LEARNING_RESOURCE` | the AI judged it not learning material | `stemword/php-inventory-management-system` | `catalog_rejected` |

A log row reads as a sentence: "`SEND_TO_REVIEW` because `DOMAIN_UNCLEAR`". In
`review_queue` every task has the action `SEND_TO_REVIEW`; its `reason` tells the
reviewer what to do: `DOMAIN_UNCLEAR` → pick the domain; `EXTRACTION_UNCERTAIN` → check
price, hours, format and level against the source file. Keeping the two reasons apart
also shows which part of the pipeline needs work: the classifier or the extraction.

Every decision adds one row to `agent_action_log`. Besides the action, the reason and
the evidence, each row says exactly what decided it, so later phases can add checks or
models without mixing their decisions up:

| Column | Values | Example |
| --- | --- | --- |
| `decision_step` | `domain_score_check`, `extraction_confidence_check`, `field_source_check`, `learning_resource_check` | a syllabus with format score 0.57 → `extraction_confidence_check` |
| `decided_by` | `sql_rule` (a fixed rule in the procedure) or `ai_complete` (Cortex `AI_COMPLETE`) | an arXiv paper → `sql_rule` |
| `model` | the model when `decided_by = ai_complete`, else empty | `claude-haiku-5-5` |
| `agent_version` | version of the decision logic; raised whenever steps, thresholds, model or prompt change | `curator_agent_v1` |
| `ai_explanation` | the model's own words, when it decided | "a software library, not a resource whose purpose is to teach" |

The app's Agent Log tab and the demo read from this table.

**Approach: cheap checks first, AI last.** For each resource, in order; **the first
match wins**:
1. **Domain score check** (SQL rule): top domain score below 0.60 → `SEND_TO_REVIEW` /
   `DOMAIN_UNCLEAR`. Because a
   domain is tagged only from 0.50, this covers scores from 0.50 to below 0.60; below
   0.50 a resource has no domain and is out of scope, not unclear. No real resource
   triggers it today, so a demo record shows it (`demo/demo_domain_unclear_record.sql`).
2. **Extraction confidence check** (SQL rule): AI-extracted fields with confidence
   0.55–0.80, or with no confidence at all → `SEND_TO_REVIEW` / `EXTRACTION_UNCERTAIN`.
3. **Field source check** (SQL rule): fields from source rules → `PUBLISH` /
   `SOURCE_RULE`.
4. **Learning resource check** (Cortex `AI_COMPLETE`, model `claude-haiku-5-5`):
   otherwise (AI-extracted and trusted) the model reads the title, description and
   extracted fields and answers in a fixed JSON format: a learning resource →
   `PUBLISH` / `AI_APPROVED`; not one → `REJECT` / `NOT_A_LEARNING_RESOURCE`, with its
   explanation saved.
5. AI answer that can't be read → `SEND_TO_REVIEW` / `AI_ANSWER_UNREADABLE`; an unclear
   AI answer never publishes.

Example of "first match wins" (the scores are example values; the thresholds stay
0.50, 0.60 and 0.80): a syllabus with top domain score 0.55 *and* format score
0.57 gets only `DOMAIN_UNCLEAR`. The domain comes first because without one the resource
can't be listed anywhere; the reviewer still sees all the evidence, including the weak
format score, and can fix both at once.

The SQL rules come first because they are free and predictable; the AI handles only
the judgment rules can't make.

**Which resources the AI sees (decided 2026-12-26, option A).** Only resources whose
fields came from AI and are trusted: 633 of 1,121,641 on the first run (GitHub repos with
a sampled README, and syllabi), then only new or changed ones. Resources described by
source rules (arXiv papers, GitHub repos without a README) are published by rule, and
the log says so. Sending all 1.12M to the AI (option B) would mean over a million calls,
hours and high cost on every full run. Out-of-scope arXiv papers (422,680) are
published under their arXiv category name, as decided on 2026-12-24.

**Specification**
- **Input:** new or changed rows in `dim_resource_catalog`.
- **Evidence collected:** extracted fields and confidence, domain confidence and
  method, data source, quality status.
- **Runs only** after `dbt build` succeeds (catalog-level tests passed).
- **Decision rules:** steps 1–5 above.
- **Output:** insert into the matching table (see 3.4).
- **Logging:** one `agent_action_log` row per decision, including the evidence JSON.
- **Safety:** the agent only writes to tables inside Snowflake; it takes no external
  actions.

**Build and test runs (2026-12-26)**

| Step | What was run | Result |
| --- | --- | --- |
| 1 | `dbt build` (catalog column renamed `is_domain_unclear`) | **PASS=113, WARN=0, ERROR=0** |
| 2 | `agent/setup_agent_tables.sql`, then `agent/curator_agent.sql` | 4 tables created, all empty; procedure `RUN_CURATOR_AGENT` created. Re-running the table script changes nothing (`CREATE ... IF NOT EXISTS`). |
| 3 | `CALL RUN_CURATOR_AGENT(TRUE)` (dry run) | candidates by outcome: `SOURCE_RULE` 1,120,883; `EXTRACTION_UNCERTAIN` 125; learning resource check (AI) 633; `DOMAIN_UNCLEAR` 0. Total 1,121,641 = the catalog. Nothing written (all four tables still 0 rows), no AI calls. |
| 4 | `CALL RUN_CURATOR_AGENT()` (full run, `curator_agent_v1`) | `PUBLISH` / `SOURCE_RULE` 1,120,883; `SEND_TO_REVIEW` / `EXTRACTION_UNCERTAIN` 125; learning resource check: `PUBLISH` / `AI_APPROVED` 85, `REJECT` / `NOT_A_LEARNING_RESOURCE` 548. Check: every catalog resource has exactly one outcome (0 exceptions). |

**Finding from run 4: the AI rejected 548 of 633 (87%).** All 548 are GitHub repos
(the one syllabus checked was published). The explanations are consistent: the repos
are software tools, libraries or products (e.g. `seaweedfs/seaweedfs`, a Terraform
provider, `opf/openproject`), not material made to teach. The prompt asks for
"something a learner would use to learn", and the model reads that strictly. This
exposes an inconsistency: a GitHub repo is only checked by AI when its README was
sampled, so the same kind of tool repo is rejected when sampled and published by rule
(`SOURCE_RULE`) when not. **Decided:** learning to use a tool relevant to a domain is
learning, so such tools are published (decision log, 2026-12-26, "Curator agent v2").
The prompt was rewritten and the version raised to `curator_agent_v2`.

| Step | What was run | Result |
| --- | --- | --- |
| 5 | `CALL RUN_CURATOR_AGENT(TRUE)` after the v2 change | candidates: only the 633 resources the AI decided under v1. SQL-rule decisions are not repeated, because they don't depend on the prompt. |
| 6 | `CALL RUN_CURATOR_AGENT()` (v2) | learning resource check: `PUBLISH` / `AI_APPROVED` 332 (was 85), `REJECT` / `NOT_A_LEARNING_RESOURCE` 301 (was 548) |
| 7 | `CALL RUN_CURATOR_AGENT()` again, no changes | 0 decisions: unchanged resources are not decided twice |
| 8 | `demo/demo_domain_unclear_record.sql` | demo record (PM 0.55, UX 0.55) → `SEND_TO_REVIEW` / `DOMAIN_UNCLEAR`, `decision_step` = `domain_score_check`, `decided_by` = `sql_rule`, one open `REVIEW_QUEUE` task; then the record, its decision and its task were deleted (1 row each) |

v1 → v2 for the examples discussed: `seaweedfs/seaweedfs`,
`selectel/terraform-provider-selectel`, `kubernetes-sigs/bom`, `nuvo/orca` and
`opf/openproject` changed from `REJECT` to `PUBLISH`. `fussek/Pinterest_Clone` (portfolio
clone) and `4bh1nav/ProgressView` (mobile UI widget) stay `REJECT`. v2 rejections are
mostly personal projects and app clones (chat apps, a movie-ticket app), software unrelated
to the four domains (an Ethereum registry, a hobby programming language) and mobile UI
components. A few are borderline and fit a later review: research code for a paper, a
Helm chart for a recipe app, a connector for a PM tool. Both versions stay in
`agent_action_log`, so they can be compared.

**Current state (after run 8):** `PUBLISH` / `SOURCE_RULE` 1,120,883; `PUBLISH` /
`AI_APPROVED` 332; `REJECT` / `NOT_A_LEARNING_RESOURCE` 301; `SEND_TO_REVIEW` /
`EXTRACTION_UNCERTAIN` 125 (open tasks). Total 1,121,641; every catalog resource has
exactly one outcome. All three actions and both main review reasons have appeared in the
log (`DOMAIN_UNCLEAR` through the demo).

## 7. Streamlit app
App folder `learningpath_app/`: entry file `learningpath_app.py`, one file per page in
`app_pages/`, shared connection and query helpers in `learningpath_db.py`.

| Page | Reads | Writes |
| --- | --- | --- |
| Catalog | `dim_resource_catalog` joined to `catalog_published` (published resources only) | — |
| Review Queue + Agent Log | `review_queue` (open review tasks), `stg_extracted_docs` (per-field AI confidence), the README on its stage, `agent_action_log` | `review_queue`, `catalog_published` or `catalog_rejected` |
| Pipeline Runs | `TASK_HISTORY` (latest `RUN_PIPELINE` run), `raw_load_log` | — (Start pipeline run: `EXECUTE TASK`, viewer `MANA` only) |
| dbt Docs | `dbt_docs/learningpath_dbt_docs.html`, a file shipped with the app (no queries) | — |

- Search and filters run in SQL with bound parameters; 200 rows per page; sort by last
  loaded (default), domain confidence or title.
- **Reviewer decision:** Approve or Reject closes the review task (status, reviewer,
  note, `reviewed_at`) and writes the outcome in one transaction: `catalog_published`
  with reason `REVIEWER_APPROVED`, or `catalog_rejected` with `REVIEWER_REJECTED`. It is
  not written to `agent_action_log`; the Agent Log tab shows it from `review_queue`.
- The Review Queue highlights each extracted field with AI confidence below the trust
  level (0.80) and shows the README next to it.
- Runs as Streamlit in Snowflake with the owner's rights; queries only the catalog,
  review, log, and quality tables.
- **Sharing with test users:** `GRANT USAGE ON STREAMLIT <db>.<schema>.<app> TO ROLE <role>;`,
  then share the app-viewer URL (from `DESCRIBE STREAMLIT`). Requires permission to
  grant in the bootcamp account; test users must have users in the same account.

**App tests (2026-12-29)**

| Test | Result |
| --- | --- |
| Catalog header | 1,126,220 published resources, last refreshed 2026-12-28 19:42 UTC |
| Keyword search "kubernetes" + domain DevOps | 5,277 matches in 1.7 s (1.1M rows) |
| Review Queue field check | all 125 open review tasks show per-field AI confidence; e.g. syllabus "Analytics Engineering": format 0.57 and hours 0.57 highlighted |
| Pipeline Runs | latest run: 5 steps `SUCCEEDED`, 19:31–19:44 UTC; load units 1 arXiv partial, 4 GitHub done, 10 GitHub partial |
| **Reviewer approval** | MANA approved the review task for syllabus "Analytics Engineering" (hours 123 checked against the PDF) at 16:38 UTC. `review_queue`: status `approved`, reviewer `MANA`. `catalog_published`: reason `REVIEWER_APPROVED`. `agent_action_log`: 0 rows for the decision, as designed. The resource appeared in the Catalog search. Review queue: 124 open, 1 approved |
| **Reviewer rejection** | MANA rejected the review task for GitHub repo "Dannyzen/openresearch" at 17:43 UTC, note "It's out of scope, not a learning material in PM domain." `review_queue`: status `rejected`, reviewer `MANA`, note saved. `catalog_rejected`: reason `REVIEWER_REJECTED`. `catalog_published`: 0 rows, so it isn't in the Catalog. `agent_action_log`: 0 rows for the decision, as designed. Review queue: 123 open, 1 approved, 1 rejected |
| **Deployed app** | Deployed from the workspace (Snowsight Deploy) on 2026-12-29 20:10 UTC as `BOOTCAMP.LEARNINGPATH.T_LBAH6HW6E723YZ`, title "Learning Path", owner role `ALL_USERS_ROLE`, entry file `learningpath_app.py`, compute pool `SYSTEM_COMPUTE_POOL_CPU`, warehouse `COMPUTE_WH`. The deploy target is saved in `learningpath_app/snowflake.yml`. A test user opened the app and searched the Catalog successfully. Approve and Reject were tested by the owner (rows above) |
| **dbt Docs page (2026-12-30)** | Generated with `dbt docs generate --static` (11 models, 95 tests, 7 seeds, 3 sources; one 2.9 MB file, generated 2026-12-30 18:16 UTC). In the preview: the docs open inside the page; the lineage graph opens and shows what feeds `dim_resource_catalog`; `quarantine_resources` shows its columns with test badges (U unique, N not null, A accepted values); `assert_classification_accuracy` is listed under tests. Catalog, Review Queue + Agent Log and Pipeline Runs unchanged |
| **Sort by domain confidence (2026-12-30)** | Added for instructor feedback 2.8. Catalog query with no filters, highest first: the two published syllabi ("Analytics Engineering", "PM Membership", 0.95), then arXiv papers at 0.90. The Catalog also shows a Domain confidence column |
| **Redeploy (2026-12-30)** | Redeployed with the dbt Docs page at 18:43 UTC, same app (`T_LBAH6HW6E723YZ`, same URL id), so the shared link is unchanged. Only one deploy target is left in `snowflake.yml` ("Learning Path target"); it now records `USAGE` for `ALL_USERS_ROLE` under grants. dbt Docs confirmed in the deployed app |

## 8. Operations and troubleshooting
| Symptom | Check |
| --- | --- |
| `dbt build` fails a test | A catalog-level test failed; check the dbt test output (records that break a rule don't fail the build; they appear in `quarantine_resources`) |
| Failed pipeline run | Run `pipeline/verify_pipeline.sql`: the step with state `FAILED` and its error message. The steps after it didn't run, so nothing new was published. Fix the cause, then run `EXECUTE TASK RUN_PIPELINE` again; finished work is skipped |
| Failed load unit | `RAW_LOAD_LOG` rows with `status = 'failed'` and their `message` (e.g. a source not answering). The next pipeline run loads it again |
| dbt Docs page is out of date | It shows the dbt project as of its generation date (shown on the page). After a change in `dbt/`: run `dbt docs generate --static` (the workspace's dbt command writes outside the workspace files, so run it from a terminal with `--target-path` and a profile), copy `target/static_index.html` to `learningpath_app/dbt_docs/learningpath_dbt_docs.html`, then deploy the app again |
| Pipeline built old dbt code | The dbt project object holds the files from its last deploy; after any change in `dbt/`, deploy again (`pipeline/deploy_dbt_project.sql`, section 2) |
| Agent wrote nothing | Confirm `dim_resource_catalog` has new rows; check `agent_action_log` for the last `run_id` |
| App shows old data | Compare the "last refreshed" value to `MAX(loaded_at)`; rerun the pipeline |
| Test user can't open the app | Check the `USAGE` grant and that they use the app-viewer URL |
