# learningPath

A searchable, quality-checked catalog of learning resources for **Data/AI Engineering,
DevOps, Product Management and UX Design**. Papers, repositories and course syllabi
from several sources are loaded into Snowflake, cleaned and classified with dbt and
Cortex AI, checked by a curator agent, and published in a Streamlit app.

**App:** Streamlit in Snowflake, `BOOTCAMP.LEARNINGPATH.T_LBAH6HW6E723YZ` (title
"Learning Path"). The link was shared with the instructor team on 2026-12-29; it needs
a sign-in to the bootcamp Snowflake account. Screenshots are below.

## Contents

1. [Requirements at a glance](#1-requirements-at-a-glance)
2. [Architecture](#2-architecture)
3. [Data sources and licenses](#3-data-sources-and-licenses)
4. [Setup and run](#4-setup-and-run)
5. [Million-row proof](#5-million-row-proof)
6. [Data quality](#6-data-quality)
7. [Curator agent](#7-curator-agent)
8. [App](#8-app)
9. [Tables](#9-tables)
10. [Repository layout](#10-repository-layout)
11. [Limitations](#11-limitations)
12. [Documentation](#12-documentation)

## 1. Requirements at a glance

| Requirement             | How learningPath meets it                                                                                                                                                                         | Evidence                                                                                     |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| Snowflake + dbt         | Raw data in Snowflake; dbt builds staging, intermediate and mart models; one command runs the whole pipeline                                                                                      | [Setup and run](#4-setup-and-run); [technical manual 4](docs/technical_manual.md#4-pipeline) |
| At least 1,000,000 rows | 1,130,294 resource records at a stated grain                                                                                                                                                      | [Million-row proof](#5-million-row-proof)                                                    |
| Data quality            | 95 dbt tests, including a classification accuracy test; row-level rules quarantine bad records                                                                                                    | [Data quality](#6-data-quality)                                                              |
| Agentic action          | The curator agent decides publish, send to review or reject for every resource, writes review tasks, and logs the evidence, decision, action and outcome                                          | [Curator agent](#7-curator-agent)                                                            |
| Frontend                | Streamlit app: catalog, review queue, agent log, pipeline runs, dbt docs; shows when data was last refreshed                                                                                      | [App](#8-app)                                                                                |
| High variety            | Structured arXiv and GitHub records plus unstructured READMEs and PDF syllabi; Cortex AI extracts fields used in the catalog and the agent's decisions; each field traces back to its source file | [App](#8-app); [technical manual 4.8](docs/technical_manual.md#48-extraction-cortex-ai)      |

## 2. Architecture

```
[1] SOURCES            arXiv (OAI-PMH)  |  GitHub (REST API)  |  syllabus PDFs
        |
        v
[2] LOAD               Snowflake stored procedures -> raw tables + files on stages
        |
        v
[3] EXTRACT            Cortex AI_EXTRACT / AI_COMPLETE on READMEs and PDFs
        |              -> format, price, hours, level, confidence
        v
[4] dbt TRANSFORM      staging -> intermediate (unified schema, domains) -> marts
        |
        v
[5] DATA QUALITY GATE  row rules: rule broken   -> quarantine_resources
        |                         all rules met -> dim_resource_catalog
        |              dbt tests fail -> pipeline stops, agent doesn't run
        v
[6] CURATOR AGENT      SQL stored procedure + Cortex AI_COMPLETE
        |              PUBLISH -> catalog_published | SEND_TO_REVIEW -> review_queue
        |              REJECT -> catalog_rejected   | every decision -> agent_action_log
        v
[7] STREAMLIT APP      Catalog | Review Queue + Agent Log | Pipeline Runs | dbt Docs
                       reviewer approve/reject -> review_queue + outcome tables
```

Boxes 1–6 run in order as one Snowflake task graph, started with one command (see
[Setup and run](#4-setup-and-run)). Each step starts only after the one before it
succeeds. The app reads the results. More detail:
[high-level design](docs/high_level_design.md) and
[data lineage](docs/data_lineage.md).

## 3. Data sources and licenses

| Source                                             | What is loaded                                                                                                                                               | How                                                                                                               | Records   |
| -------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------- | --------- |
| [arXiv](https://arxiv.org) computer science (`cs`) | Paper metadata: title, abstract, authors, categories, dates, license                                                                                         | [OAI-PMH interface](https://info.arxiv.org/help/oa/index.html), month by month since 2000                         | 1,088,785 |
| [GitHub](https://github.com)                       | Repository metadata for 10 topics (at least 10 stars): name, description, topics, license, stars, dates; plus a sample of 797 READMEs (up to 200 per domain) | [GitHub REST API](https://docs.github.com/en/rest)                                                                | 41,509    |
| Course syllabi                                     | 20 PDF syllabi of bootcamps and courses, 4 domains                                                                                                           | uploaded to a stage; list with source links in [`dbt/seeds/syllabus_sources.csv`](dbt/seeds/syllabus_sources.csv) | 20        |

### Attribution and license

| Source         | Terms                                                                                                                                                                                                                                                                                                                                                                                                              | What learningPath does                                                                                                                                                                                                                    |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| arXiv          | Descriptive metadata about arXiv e-prints may be used under the Creative Commons CC0 1.0 Public Domain Declaration ([Terms of Use for arXiv APIs](https://info.arxiv.org/help/api/tou.html)). The papers themselves carry the license their authors chose. The terms ask for at most one request every three seconds, on one connection                                                                            | Stores metadata only, never full texts, and links each record to its arXiv page. Keeps each paper's license (`RAW_ARXIV.license`). The loader pauses 3 seconds between requests                                                           |
| GitHub         | API use is subject to the [GitHub Terms of Service](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service) (section H, API terms) and the [Acceptable Use Policies](https://docs.github.com/en/site-policy/acceptable-use-policies/github-acceptable-use-policies): no spam, no selling personal information, respect rate limits. Repository content is under each repository's own license | Stores repository metadata and links each record to its repository. Keeps each repository's declared license (`RAW_GITHUB.license_spdx`). The README sample is used only to extract catalog fields, and the catalog links to the original |
| Course syllabi | The 20 PDFs are **AI-compiled summaries of public course listings**, not the providers' own documents (`content_note` in the seed and the catalog)                                                                                                                                                                                                                                                                 | Each row names the provider and links to its public page; the app shows the `content_note` next to each syllabus                                                                                                                          |

**Licenses recorded in the raw data (top values, 2027-01-01):**

| arXiv license                        | Papers  |     | GitHub license | Repositories |
| ------------------------------------ | ------- | --- | -------------- | ------------ |
| arXiv non-exclusive distribution 1.0 | 631,238 |     | MIT            | 14,307       |
| CC BY 4.0                            | 317,538 |     | none declared  | 11,266       |
| CC BY-NC-ND 4.0                      | 52,764  |     | Apache-2.0     | 8,522        |
| CC BY-NC-SA 4.0                      | 44,608  |     | NOASSERTION    | 2,448        |
| CC BY-SA 4.0                         | 20,852  |     | GPL-3.0        | 1,884        |
| none given                           | 8,767   |     | BSD-3-Clause   | 744          |

## 4. Setup and run

Everything runs inside Snowflake (account `aab46027`, database `BOOTCAMP`, schema
`LEARNINGPATH`, role `ALL_USERS_ROLE`, warehouse `COMPUTE_WH`).

**Environment variables:** none, and there is no `.env` file. The only credential is a
read-only GitHub token, stored as a Snowflake secret
([`sql/setup_github_secret.sql`](sql/setup_github_secret.sql)); it never appears in code
or in Git.

### One-time setup

Run these scripts once, in this order. Each is safe to re-run.

1. [`sql/setup_schema.sql`](sql/setup_schema.sql): the schema `BOOTCAMP.LEARNINGPATH`.
2. [`sql/setup_external_access.sql`](sql/setup_external_access.sql): allows downloads
   from arXiv and GitHub ([guide](docs/setup_external_access.md)).
3. [`sql/setup_github_secret.sql`](sql/setup_github_secret.sql): the GitHub token secret.
4. [`sql/setup_raw.sql`](sql/setup_raw.sql): stages, raw tables and the load log.
5. The loader and extraction procedures in [`ingestion/`](ingestion) and
   [`extraction/`](extraction).
6. [`agent/setup_agent_tables.sql`](agent/setup_agent_tables.sql), then
   [`agent/curator_agent.sql`](agent/curator_agent.sql).
7. The pipeline: [`pipeline/load_sources.sql`](pipeline/load_sources.sql),
   [`pipeline/deploy_dbt_project.sql`](pipeline/deploy_dbt_project.sql) (deploys
   `dbt/` as a dbt project object), [`pipeline/run_pipeline.sql`](pipeline/run_pipeline.sql)
   (the task graph).
8. The app: deploy [`learningpath_app/`](learningpath_app) from a Snowsight workspace
   (Deploy, then Share).

### Run the pipeline

```sql
EXECUTE TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE;
```

| Step (task)             | Runs                                                      |
| ----------------------- | --------------------------------------------------------- |
| 1. `PIPELINE_LOAD`      | `LOAD_SOURCES()`: arXiv, GitHub per topic, GitHub READMEs |
| 2. `PIPELINE_EXTRACT`   | `EXTRACT_DOCS` for READMEs and syllabus PDFs              |
| 3. `PIPELINE_DBT_BUILD` | `EXECUTE DBT PROJECT LEARNINGPATH_DBT ARGS = 'build'`     |
| 4. `PIPELINE_AGENT`     | `RUN_CURATOR_AGENT()`                                     |

Every step skips work already done, so a normal run only refreshes the current period.
Check a run with [`pipeline/verify_pipeline.sql`](pipeline/verify_pipeline.sql) or the
app's Pipeline Runs page. First full run (2026-12-28): every step succeeded in 12.5
minutes. When it stops, why, and how to recover:
[technical manual 4.2 and 8](docs/technical_manual.md#42-run-order).

## 5. Million-row proof

**Grain:** one row per source resource record (one arXiv paper, one GitHub
repository), deduplicated in staging, before any joins.

```sql
-- Grain: one row per source resource record (deduplicated, before joins)
SELECT data_source,
       COUNT(*)                    AS resource_records,
       COUNT(DISTINCT resource_id) AS distinct_resource_ids
FROM (
    SELECT resource_id, data_source FROM BOOTCAMP.LEARNINGPATH.STG_ARXIV
    UNION ALL
    SELECT resource_id, data_source FROM BOOTCAMP.LEARNINGPATH.STG_GITHUB
)
GROUP BY ROLLUP (data_source)
ORDER BY data_source NULLS LAST;
```

Result (2027-01-01, after the 2026 loads were completed):

| data_source | resource_records | distinct_resource_ids |
| ----------- | ---------------- | --------------------- |
| arxiv       | 1,088,785        | 1,088,785             |
| github      | 41,509           | 41,509                |
| **total**   | **1,130,294**    | **1,130,294**         |

The 20 syllabi come on top. After the quality gate, the catalog
(`dim_resource_catalog`) holds 1,130,254 resources and 60 are quarantined.

## 6. Data quality

Two levels of checks ([technical manual 5](docs/technical_manual.md#5-data-quality)):

| Level                                       | What it checks                                                                                                                                                                | When it fails                                                                                                             |
| ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| **Row-level rules** (inside the dbt models) | each record: "free" with a price above 0 (`FREE_WITH_PRICE`), more than 2,000 hours (`IMPLAUSIBLE_HOURS`), AI extraction confidence below 0.55 (`LOW_EXTRACTION_CONFIDENCE`)  | the record goes to `quarantine_resources` with the rule it broke; the build continues and the agent never sees the record |
| **dbt tests** (on the output)               | keys unique and not null, accepted values for domains, levels, formats, lengths and sources, each record in exactly one of catalog or quarantine, and classification accuracy | `dbt build` fails, the pipeline run stops, and the agent doesn't run                                                      |

**Passing run:** `EXECUTE DBT PROJECT BOOTCAMP.LEARNINGPATH.LEARNINGPATH_DBT ARGS =
'build'`: **PASS=113, WARN=0, ERROR=0** (7 seeds, 11 models, 95 tests).

**Bad-record demo** ([`demo/demo_bad_record.sql`](demo/demo_bad_record.sql)): a fake
repository whose README says "free" with a price of 499. After `dbt build`, it was in
`quarantine_resources` with broken rule `FREE_WITH_PRICE`, it was not in the catalog,
and the build still passed. It was then removed
([technical manual 5.5](docs/technical_manual.md#55-bad-record-demo-run-2026-12-24)).

**Classification accuracy:** 112 hand-labeled resources (stratified by domain and
source, rubric v2), [`dbt/seeds/labeled_sample_annotated.csv`](dbt/seeds/labeled_sample_annotated.csv).
The test `assert_classification_accuracy` fails below 85%; result **97 of 112
(86.6%)** ([technical manual 5.6](docs/technical_manual.md#56-labeled-sample-and-labeling-rubric)).

## 7. Curator agent

`RUN_CURATOR_AGENT` ([`agent/curator_agent.sql`](agent/curator_agent.sql)) is a SQL
stored procedure. It runs only after the dbt checks pass and decides only new or
changed resources. Cheap checks come first and AI last; the first match wins:

| Step                        | Rule                                                                               | Decision (action / reason)                                                                                    |
| --------------------------- | ---------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| Domain score check          | top domain score below 0.60                                                        | `SEND_TO_REVIEW` / `DOMAIN_UNCLEAR`                                                                           |
| Extraction confidence check | AI-extracted fields with confidence below 0.80                                     | `SEND_TO_REVIEW` / `EXTRACTION_UNCERTAIN`                                                                     |
| Field source check          | fields come from the source itself, not AI                                         | `PUBLISH` / `SOURCE_RULE`                                                                                     |
| Learning resource check     | Cortex `AI_COMPLETE` (`claude-haiku-5-5`) judges whether it is a learning resource | `PUBLISH` / `AI_APPROVED`, `REJECT` / `NOT_A_LEARNING_RESOURCE`, or `SEND_TO_REVIEW` / `AI_ANSWER_UNREADABLE` |

Each decision is logged in `AGENT_ACTION_LOG` with the evidence, the step, who decided
(`sql_rule` or `ai_complete`), the model, the agent version and the AI's explanation.
The action is written to `CATALOG_PUBLISHED`, `REVIEW_QUEUE` or `CATALOG_REJECTED`.

**Sample action** (from `AGENT_ACTION_LOG`, 2026-12-27):

| Field            | Value                                                                                                                                                                                                                                                                |
| ---------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Resource         | [fussek/Pinterest_Clone](https://github.com/fussek/Pinterest_Clone) (GitHub)                                                                                                                                                                                         |
| Decision         | `REJECT` / `NOT_A_LEARNING_RESOURCE`                                                                                                                                                                                                                                 |
| Step, decided by | `learning_resource_check`, `ai_complete` (`claude-haiku-5-5`, `curator_agent_v2`)                                                                                                                                                                                    |
| AI explanation   | "This is a personal portfolio project and a clone of an existing app (Pinterest), built with React and Firebase. The criteria explicitly exclude personal or portfolio projects and clones of existing apps, so it is not a learning resource for the four domains." |
| Outcome          | in `CATALOG_REJECTED`, not in `CATALOG_PUBLISHED`, so it doesn't appear in the catalog                                                                                                                                                                               |

**People in the loop:** review tasks are resolved in the app. Approve publishes the
resource (`REVIEWER_APPROVED`), Reject removes it (`REVIEWER_REJECTED`); the reviewer's
username and note are saved. Both were tested on real tasks on 2026-12-29
([technical manual 7](docs/technical_manual.md#7-streamlit-app)).

## 8. App

A Streamlit in Snowflake app ([`learningpath_app/`](learningpath_app);
[user manual](docs/user_manual.md)):

| Page                         | Shows                                                                                                                                                                                     |
| ---------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Catalog**                  | published resources with keyword search, filters (domain, source, cost, length, format, level), sort by last loaded, domain confidence or title, and **when the data was last refreshed** |
| **Review Queue + Agent Log** | open review tasks with the uncertain fields highlighted next to the source README, Approve / Reject; the **agent's action history** by run and per resource                               |
| **Pipeline Runs**            | live status of each pipeline step and load unit, with error messages                                                                                                                      |
| **dbt Docs**                 | dbt's documentation: models, columns, tests, SQL and the lineage graph                                                                                                                    |

**Variety route: tracing an extracted field to its source file.** For a resource with
AI-extracted fields, the Review Queue shows each field (format, price, hours, cost,
prerequisites, level) with its AI confidence, highlights the uncertain ones, and shows
the README it came from next to them. The Catalog shows the source file of every
AI-extracted resource ("Extracted from").

![Catalog](docs/images/LearningPath_Catalog.png)
![Review Queue](docs/images/LearningPath_ReviewQueue.png)
![Agent Log](docs/images/LearningPath_AgentLog.png)
![Pipeline Runs](docs/images/LearningPath_PipelineRuns.png)
![dbt Docs](docs/images/LearningPath_DBTdocs.png)

## 9. Tables

All in `BOOTCAMP.LEARNINGPATH`. Columns and tests for the dbt models are on the app's
dbt Docs page; full list in [technical manual 3](docs/technical_manual.md#3-data-model).

| Table                                           | Layer              | Holds                                                                 |
| ----------------------------------------------- | ------------------ | --------------------------------------------------------------------- |
| `RAW_ARXIV`, `RAW_GITHUB`                       | raw                | source records as loaded                                              |
| `RAW_EXTRACTED_DOCS`                            | raw                | Cortex AI answers for each README and PDF                             |
| `RAW_LOAD_LOG`                                  | raw                | one row per load unit (arXiv month, GitHub topic-year) and its status |
| `STG_ARXIV`, `STG_GITHUB`, `STG_EXTRACTED_DOCS` | staging (dbt)      | cleaned, typed, deduplicated per source                               |
| `INT_RESOURCES_UNIFIED`                         | intermediate (dbt) | every resource in one common schema                                   |
| `INT_DOMAIN_CLASSIFIED`                         | intermediate (dbt) | domains and confidence per resource                                   |
| `DIM_RESOURCE_CATALOG`                          | mart (dbt)         | resources that passed the row-level rules                             |
| `QUARANTINE_RESOURCES`                          | mart (dbt)         | resources that broke a rule, with the rule                            |
| `AGENT_ACTION_LOG`                              | agent              | every agent decision with evidence                                    |
| `CATALOG_PUBLISHED`, `CATALOG_REJECTED`         | agent              | outcomes (agent or reviewer)                                          |
| `REVIEW_QUEUE`                                  | agent              | review tasks and reviewer decisions                                   |

## 10. Repository layout

| Folder                                  | Contents                                                                          |
| --------------------------------------- | --------------------------------------------------------------------------------- |
| [`ingestion/`](ingestion)               | loader procedures (arXiv, GitHub, READMEs) and their verify scripts               |
| [`extraction/`](extraction)             | Cortex AI extraction procedure and verify script                                  |
| [`dbt/`](dbt)                           | dbt project: models, seeds (definitions, labeled sample, syllabus sources), tests |
| [`agent/`](agent)                       | curator agent procedure, its tables, verify script                                |
| [`pipeline/`](pipeline)                 | the task graph, the load step, the dbt project deploy, verify script              |
| [`learningpath_app/`](learningpath_app) | the Streamlit app                                                                 |
| [`labeling_app/`](labeling_app)         | the Streamlit app used to hand-label the sample                                   |
| [`sql/`](sql)                           | one-time setup scripts                                                            |
| [`demo/`](demo)                         | the demo script and the demo record scripts                                       |
| [`docs/`](docs)                         | manuals, design, lineage, decision log, proposal, screenshots                     |

## 11. Limitations

- **Evaluation:** 112 labeled resources and one labeler. Accuracy is reported overall,
  not as macro-F1 or a confusion matrix per domain, and there's no minimum per domain.
  Extracted fields aren't evaluated one by one (no error measure for hours or price).
- **Cost:** no budget alerts, query tags or token logging. Cortex use is kept small by
  extracting from a sample of READMEs and 20 PDFs only.
- **Freshness:** no automated freshness test; the app shows when the data was last
  loaded, and the pipeline has no schedule (it runs when started).
- **Current period:** the 2026 load units stay partial until the year is over; they
  are completed on 2027-01-01.
- **dbt Docs page:** a snapshot from its generation date (shown on the page).
- **Review:** a reviewer can approve or reject, but can't yet pick a domain for an
  unclear one; only one user may start a pipeline run from the app.

## 12. Documentation

| Document                                               | What it covers                                                                                           |
| ------------------------------------------------------ | -------------------------------------------------------------------------------------------------------- |
| [Technical manual](docs/technical_manual.md)           | data model, glossary, pipeline, data quality, agent, app, operations, with every test run and its result |
| [User manual](docs/user_manual.md)                     | how to use each app page                                                                                 |
| [High-level design](docs/high_level_design.md)         | components and how they fit together                                                                     |
| [Data lineage](docs/data_lineage.md)                   | how a resource moves from raw data to the catalog                                                        |
| [Decision log](docs/decision_log.md)                   | what changed after the proposal, and why                                                                 |
| [Proposal](docs/proposal.md)                           | the proposal as submitted                                                                                |
| [Bootcamp requirements](docs/capstone_requirements.md) | the project requirements                                                                                 |
