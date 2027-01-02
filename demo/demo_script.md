# Demo script

The steps for the demo video: what to click, what appears on screen, and what to say.
Values were checked against the live tables on 2027-01-01, after the run that completed
the 2026 loads.

| File                             | What it is for                                                                             |
| -------------------------------- | ------------------------------------------------------------------------------------------ |
| `demo_script.md`                 | this script                                                                                |
| `demo_bad_record.sql`            | adds a record that breaks a rule, shows it quarantined, then removes it                    |
| `demo_domain_unclear_record.sql` | adds a record whose domain is unclear, shows the agent sends it to review, then removes it |
| `demo_review_tasks.sql`          | demo review tasks (not run)                                                                |

| Scenario                                | Requirement it shows                       | Status                        |
| --------------------------------------- | ------------------------------------------ | ----------------------------- |
| 1. App tour and a pipeline run          | Frontend: results, last refresh            | run clips recorded 2027-01-01 |
| 2. Trace an extracted field to its file | Variety route: field traced to source file | recorded 2027-01-01           |
| 3. Agent action                         | Agent: evidence, decision, action, outcome | to record                     |
| 4. A record that breaks a rule          | Data quality: a bad record is quarantined  | to record                     |

## Scenario 1: App tour and a pipeline run (about 90 seconds plus the run clips)

**Already recorded:** the start of a run (click **Start pipeline run**, steps move on) and
its finish (all four steps succeeded). Put them after step 3 below.

| Step | Click                                                  | Shown on screen                                               | Say                                                                                                |
| ---- | ------------------------------------------------------ | ------------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| 1    | **Catalog**                                            | **1,129,820** published resources · Last refreshed 2027-01-01 | "One catalog of learning resources from arXiv, GitHub and course syllabi, over a million records." |
| 2    | Search `kubernetes`, sort by **Domain confidence**     | matching resources, highest confidence first                  | "Search, filters and sorting run in Snowflake."                                                    |
| 3    | **Pipeline Runs**                                      | the run's four steps, load units, no failed load units        | "One button runs load, extraction, dbt build and the agent, in that order."                        |
| 4    | _(run clips)_                                          |                                                               | "The run takes about 13 minutes; here it is starting, and here it is finished."                    |
| 5    | **dbt Docs** → lineage graph of `dim_resource_catalog` | the models and tests                                          | "The dbt docs show how the catalog is built and which tests guard it."                             |

## Scenario 2: Trace an extracted field back to its source file (about 90 seconds)

**Goal:** show that the price **$3,000** in the Catalog came from a PDF, and how it got
there.
**Resource:** "Analytics Engineering" (DataExpert.io), the syllabus published after a
reviewer approved it.

**Before recording:** open three tabs: the app on the Catalog page, a SQL worksheet with
the two queries below, and an empty browser tab for the PDF.

| Step | Click                                                                                                         | Shown on screen                                                                                                                          | Say                                                                                                                                                                         |
| ---- | ------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1    | **Catalog** → search `Analytics Engineering`, Source = `syllabus`                                             | Price **3,000.00**, Hours **123.0**, Format `program`; **Extracted from** `SYLLABUS_STAGE/dataexpert-analytics-engineering-bootcamp.pdf` | "This price wasn't typed in. It was extracted from a PDF, and the Catalog shows which file."                                                                                |
| 2    | **Review Queue + Agent Log** → **Agent Log** tab → **History of one resource** → type `Analytics Engineering` | agent: `SEND_TO_REVIEW`, `EXTRACTION_UNCERTAIN` (2026-12-27); reviewer MANA: `PUBLISH`, `REVIEWER_APPROVED` (2026-12-29)                 | "Overall extraction confidence was 0.57, below the 0.80 trust level, so the agent didn't publish it. It sent it to a person. I checked it against the PDF and approved it." |
| 3    | Worksheet → run query 1                                                                                       | `price` **3000.00**, `price_score` **0.91**, `est_hours` 123.0, `est_hours_score` **0.57**                                               | "The price itself scored high. Hours scored 0.57, which pulled the overall confidence down."                                                                                |
| 4    | Worksheet → run query 2 → click the url                                                                       | the PDF opens                                                                                                                            | —                                                                                                                                                                           |
| 5    | Scroll to the price in the PDF                                                                                | **$3,000** and **123+ hours**                                                                                                            | "Same value, same file. That's the trace: PDF, extraction, agent decision, reviewer, Catalog."                                                                              |

**Query 1: the extraction row for this file**

```sql
select file_path, price, price_score, est_hours, est_hours_score, extracted_at
from BOOTCAMP.LEARNINGPATH.STG_EXTRACTED_DOCS
where file_path = 'SYLLABUS_STAGE/dataexpert-analytics-engineering-bootcamp.pdf';
```

**Query 2: a link to the PDF** (expires after 1 hour; run it just before recording)

```sql
select get_presigned_url(
    @BOOTCAMP.LEARNINGPATH.SYLLABUS_STAGE,
    'dataexpert-analytics-engineering-bootcamp.pdf',
    3600
) as url;
```

## Scenario 3: Agent action (about 90 seconds)

**Goal:** show the agent inspecting a record, deciding, acting, and logging the evidence,
decision, action and outcome: once on its own, once with a reviewer.

| Step | Click                                                                                                            | Shown on screen                                                                                                                                                                                                 | Say                                                                                                             |
| ---- | ---------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| 1    | **Review Queue + Agent Log** → **Agent Log** tab → **Latest runs**                                               | today's run: 4,882 decisions (4,868 `PUBLISH`/`SOURCE_RULE`, 4 `PUBLISH`/`AI_APPROVED`, 4 `REJECT`/`NOT_A_LEARNING_RESOURCE`, 6 `SEND_TO_REVIEW`/`EXTRACTION_UNCERTAIN`)                                        | "The agent runs only after dbt build passes. It decides on new or changed records only."                        |
| 2    | **History of one resource** → type `founder-decisions`                                                           | `REJECT`, `NOT_A_LEARNING_RESOURCE`, step `learning_resource_check`, decided by `ai_complete`, model `claude-haiku-5-5`, and its explanation ("a personal repo of essays … not a structured learning resource") | "Here it acted on its own: the AI judged this repo isn't a learning resource, and the log keeps its reasoning." |
| 3    | **Review Queue** tab → click the first open task → **Agent's evidence**                                          | the reason, the highlighted fields below 0.80, the source file, and the evidence the agent saw                                                                                                                  | "When it isn't sure, it doesn't guess. It writes a review task with its evidence."                              |
| 4    | **Agent Log** → **History of one resource** → type `openresearch` → pick the GitHub repo `Dannyzen/openresearch` | agent: `SEND_TO_REVIEW`, `EXTRACTION_UNCERTAIN` (0.78); reviewer MANA: `REJECT`, `REVIEWER_REJECTED`, note "It's out of scope, not a learning material in PM domain."                                           | "A reviewer closes the task. The outcome and the note are logged next to the agent's decision."                 |

The search `openresearch` also lists three arXiv papers; pick the one marked `(github)`.

## Scenario 4: A record that breaks a rule (about 45 seconds)

**Goal:** show that a record that breaks a quality rule is quarantined and never reaches
the agent or the Catalog.
**Record:** the DataCamp syllabus. Its price was extracted as 13.88 (a monthly fee) with a
price score of 0.32, below the 0.55 quarantine cutoff.

| Step | Click                                  | Shown on screen                                                                                                  | Say                                                                                    |
| ---- | -------------------------------------- | ---------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------- |
| 1    | **Catalog** → search `Python Data Eng` | no result                                                                                                        | "This syllabus isn't in the Catalog."                                                  |
| 2    | Worksheet → run query 3                | `Python Data Eng`, price 13.88, `extraction_confidence` **0.32**, `broken_rules` `["LOW_EXTRACTION_CONFIDENCE"]` | "dbt quarantined it: its extraction confidence is below 0.55. The build still passed." |
| 3    | Worksheet → run query 4                | `agent_decisions` **0**                                                                                          | "The agent never saw it, so it couldn't publish it by mistake."                        |

**Query 3: the quarantine row**

```sql
select title, source_file_path, price, extraction_confidence, broken_rules, quarantined_at
from BOOTCAMP.LEARNINGPATH.QUARANTINE_RESOURCES
where source_file_path = 'SYLLABUS_STAGE/datacamp-python-for-data-engineering-track.pdf';
```

**Query 4: agent decisions for this record**

```sql
select count(*) as agent_decisions
from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
where resource_id = '457fa7b01421a9bd1e758ab383acf000';
```
