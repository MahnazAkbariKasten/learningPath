# learningPath — Decision Log

Decisions made after the proposal was submitted. The proposal
([proposal.md](proposal.md)) is kept as submitted; this log records what changed,
why, and where it is implemented. Newest entries first.

---

## 2026-12-30 — dbt Docs page instead of Quality & Lineage

**Change:** the app's fourth page is **dbt Docs**: dbt's own documentation site,
generated with `dbt docs generate --static` and shipped with the app as one file. It
shows every model with its description, columns, tests and SQL, and the lineage graph
from the raw sources to the catalog. It replaces the optional Quality & Lineage page.

**Why:** the lineage and the tests already live in the dbt project, so dbt's site shows
them from one source of truth, with no new queries or drawings to maintain. The field
trace to the source file is already on the Review Queue tab.

**Trade-off:** the page is a snapshot from its generation date (shown on the page).
After a change in `dbt/`, regenerate, copy and redeploy (technical manual 8).

**Where:** `learningpath_app/app_pages/dbt_docs.py`,
`learningpath_app/dbt_docs/learningpath_dbt_docs.html`; technical manual 7, 8; user
manual 4.4; `high_level_design.md` box [7] and 3.7.

---

## 2026-12-29 — Streamlit app: three pages

**Change:** the app has three pages instead of the proposal's four: Catalog, Review
Queue + Agent Log, and Pipeline Runs. Quality & Lineage is optional (Dec 30, if time
allows).

| Decision | Choice | Why |
| --- | --- | --- |
| Review Queue and Agent Log | one page, two tabs | a reviewer needs the agent's evidence next to the task |
| Pipeline Runs page | added (not in the proposal) | live status of each step and load unit, with error messages, from `TASK_HISTORY` and `RAW_LOAD_LOG` |
| Catalog search | keyword (`ILIKE`) on title and description, in SQL with bound parameters | simple and exact; 1.7 s on 1.1M rows. Meaning-based search (Cortex Search) is optional, if time allows |
| Catalog sort | Last loaded (default), Domain confidence (added 2026-12-30, instructor feedback 2.8) or Title | the columns available in the catalog; "last updated at the source" needs a new column (backlog) |
| Reviewer decision | closes the review task and writes `CATALOG_PUBLISHED` (`REVIEWER_APPROVED`) or `CATALOG_REJECTED` (`REVIEWER_REJECTED`) in one transaction; **not** written to `AGENT_ACTION_LOG` | the agent didn't make it, and each table keeps one meaning; the agent leaves a reviewed resource alone unless its data changes (hash check) |
| Review Queue fields | each extracted field with its AI confidence; fields below 0.80 highlighted; the README shown next to them | the reason alone didn't tell the reviewer what to check |
| Start pipeline run | button enabled only for viewer `MANA`, checked again on click | a run calls arXiv and GitHub; role-based permission is in the backlog |

**Not built:** picking a domain for a `DOMAIN_UNCLEAR` review task (high-level design
3.6 example). The app offers Approve or Reject only. No real resource is unclear today
(technical manual 6).

**Where:** `learningpath_app/`; technical manual 3.6 (glossary), 7; user manual 4;
`high_level_design.md` box [7] and 3.7. Tested 2026-12-29 with one real approval and one
real rejection (technical manual 7).

---

## 2026-12-28 — `run_pipeline` as a task graph

**Change:** the pipeline is a Snowflake task graph, started with one command,
`EXECUTE TASK BOOTCAMP.LEARNINGPATH.RUN_PIPELINE`: root `RUN_PIPELINE`, then
`PIPELINE_LOAD` → `PIPELINE_EXTRACT` → `PIPELINE_DBT_BUILD` → `PIPELINE_AGENT`. dbt runs
from the dbt project object `LEARNINGPATH_DBT`. No schedule: it runs only when started.
The load step ends the pipeline run with an error when there is a failed load unit, after
all loaders have finished (glossary, technical manual 3.6).

**Why:** the proposal (line 145) and the instructor feedback ask for one command from
ingestion to the agent, and the requirements ask that the agent run only after the
checks pass. A task graph shows which step failed and its error (`TASK_HISTORY`), which
the Pipeline Runs page in the app will display. No schedule, because a run calls arXiv
and GitHub and should start only when we choose.

**Where:** `pipeline/`; technical manual 4.2, 8; `high_level_design.md` section 2.
First run 2026-12-28: every step succeeded in 12.5 min (technical manual 4.2).

---

## 2026-12-28 — Glossary: one word, one concept

**Change:** a glossary (technical manual 3.6) fixes the meaning of each term. **Failed**
means only "ended with an error", and only load units, dbt tests and pipeline runs can
fail. A record never fails: it breaks a row-level rule (quarantined record) or gets an
agent action (review task, rejected resource). The quarantine columns were renamed
`failed_rule` → `broken_rule` and `failed_rules` → `broken_rules`, and the docs were
reworded to match. The bad-record demo keeps the name the proposal uses.

**Why:** "failure" was used for a quarantined record, a failed load unit and a failed
pipeline run, which made it unclear what stops the pipeline run and what doesn't.

**Where:** `int_resource_quality.sql`, `quarantine_resources.sql`, `_marts.yml`,
`_intermediate.yml`, `demo/demo_bad_record.sql`; technical manual 3.6, 5.5;
`data_lineage.md`, `high_level_design.md`, `user_manual.md`.

---

## 2026-12-26 — Curator agent v2: learning to use a tool is learning

**Change:** the learning resource check publishes established tools, frameworks,
libraries and platforms that practitioners in the four domains learn to use, as well as
material made to teach. It rejects personal or portfolio projects, clones of existing
apps, personal configs, empty repos and software unrelated to the four domains. The
prompt was rewritten and `agent_version` raised to `curator_agent_v2`. A new agent
version re-decides only resources the AI decided before; SQL-rule decisions don't depend
on the prompt and are not repeated.

**Why:** v1 asked for "something a learner would use to learn" and the model rejected
548 of 633 (87%), mostly tools such as SeaweedFS or a Terraform provider. That was
inconsistent: only repos with a sampled README reach the AI, so the same kind of tool
repo was rejected when sampled and published by rule when not.

**Result:** 332 published, 301 rejected (was 85 / 548). v1 decisions stay in the log.

**Implemented in:** `agent/curator_agent.sql`; technical manual 6 (runs 5–8).

---

## 2026-12-26 — Curator agent: names, scope and runtime

**Change 1, names: a decision is an action plus a reason.** The proposal listed four
decision names that mixed actions and reasons (`ROUTE_TO_REVIEW` names an action,
`CATEGORY_AMBIGUOUS` a reason). The project now uses three actions (verbs) and six
reasons (situations), each reason belonging to one action, in all documents and code;
the proposal is kept as submitted.

| Proposal name | Action / reason |
| --- | --- |
| `PUBLISH` | `PUBLISH` / `SOURCE_RULE` or `AI_APPROVED` |
| `ROUTE_TO_REVIEW` | `SEND_TO_REVIEW` / `EXTRACTION_UNCERTAIN` (or `AI_ANSWER_UNREADABLE`) |
| `CATEGORY_AMBIGUOUS` | `SEND_TO_REVIEW` / `DOMAIN_UNCLEAR` |
| `REJECT` | `REJECT` / `NOT_A_LEARNING_RESOURCE` |

The catalog column `is_domain_ambiguous` is renamed `is_domain_unclear` to match. The
proposal's success check "all four decision types appear in the log" is met when all
three actions and both main review reasons (`DOMAIN_UNCLEAR`, `EXTRACTION_UNCERTAIN`)
appear.

Each log row also records which check decided (`decision_step`), what decided it
(`decided_by`: `sql_rule` or `ai_complete`), the `model` when AI decided, and
`agent_version`, so later phases can add checks or models and their decisions stay
distinguishable.

**Change 2, scope of the AI step (option A).** `AI_COMPLETE` sees only resources whose
fields came from AI and are trusted (633 on the first run). Resources described by
source rules (arXiv, GitHub without a README; 1,120,883) are published by rule, and the
log says so. **Why:** over a million AI calls on every full run (option B) would take
hours and cost far more, for resources whose fields no AI produced.

**Change 3, runtime: SQL stored procedure instead of Python.** The design planned a
Python procedure. The agent is built as a SQL procedure,
`RUN_CURATOR_AGENT()`: each rule is one set-based `INSERT ... SELECT`, so 1.1M rule
decisions take seconds, and `AI_COMPLETE` is called from SQL for the 633 rows that need
it. No Python dependency is added.

**Implemented in:** technical manual 6; `high_level_design.md` 2, 3.6; `user_manual.md`
4.2–4.3; `agent/`; `int_domain_classified`, `dim_resource_catalog`.

---

## 2026-12-25 — arXiv: main category decides the domain

**Change:** an arXiv paper gets domain scores only when its main category maps to a
domain. A paper whose main category maps to nothing (e.g. `q-bio.QM`) is now outside the
four domains, even if another category maps (e.g. `cs.LG`). Other categories still add
a 0.60 tag to papers whose main category maps (a `cs.LG` paper with `cs.DC` keeps Data/AI
and DevOps). A `none` label now counts as a match for an out-of-scope resource.

**Why:** in the labeled sample, all 7 papers tagged only through another category were
labeled `none` (0 of 7 agreed); a secondary category shows a link, not the main topic.
129,157 papers (16% of in-scope arXiv) were tagged this way.

**Result:** out-of-scope arXiv 293,523 → 422,680 (39%); agreement 90/112 (80.4%) →
97/112 (86.6%); `dbt build` PASS=107.

**Caveat:** the rule was changed after seeing the test results, on 7 rows. The sample no
longer measures this rule independently; a fresh sample of such papers would confirm it.

**Implemented in:** `dbt/models/intermediate/int_domain_scores.sql`; technical manual
3.3, 5.6.

---

## 2026-12-25 — Labeling: rubric v2 and a review pass

**Change:** the first labeling pass (112 rows, rubric v1) is treated as a test of the
rubric. The rubric is refined to v2 (a guiding question, a grey-area table and examples
from outside the sample), and all 112 rows are reviewed with v2 in a new review mode of
the labeling app. The review shows the first-pass label and note, never the pipeline's
answer. The first pass is kept unchanged (`LABELED_SAMPLE_ANSWERS_PASS1`,
`dbt/seeds/labeled_sample_annotated_pass1.csv`).

**Why:** the first pass agreed with the pipeline on 83/112 (74.1%), unevenly by position
(62%, 90%, 83%, 60%), and 19 of 29 mismatches were `none` labels. Of the possible causes
(labeler learning, fatigue, harder rows, generous rules), the rubric was judged the one
that mattered: v1 left grey areas undefined. Showing the earlier answer was chosen over a
fully blind relabel so the labeler can see past choices; this can anchor the review.

**Not done:** a second labeler. Two or more independent labelers and an agreement score
are recommended practice; learningPath is a one-person team. Recorded as a limitation.

**Implemented in:** technical manual 5.6; `labeling_app/labeling_app.py`;
`sql/setup_labeling.sql`.

---

## 2026-12-24 — After the first full build

**Change 1:** no resource is "unclear" with real data (rule scores are 0.90 or 0.60;
syllabus AI scores 0.90–1.00), so `DOMAIN_UNCLEAR` never fires. Scores are kept
as they are. The case will be shown with one demo record when the agent is built
(Dec 26). The bad-record demo uses a fake GitHub repo; GitHub rule scores are always
0.90, so that record can't be unclear.

**Why:** lowering the arXiv score for papers that match only through another
category would send tens of thousands of papers to review, too many for a person.

**Change 2:** the 8 of 20 syllabi quarantined by rule (c) stay quarantined; the
cutoff stays at 0.55.

**Why:** it shows quarantine working on real data, and the cutoff applies to all
data sources. The Stanford PDF used in the lineage demo is in the catalog.

**Implemented in:** `demo/demo_bad_record.sql` (bad-record demo); results in technical
manual 5.4 and 5.5.

---

## 2026-12-24 — Domain classification and quarantine rules

**Change**
- **Classification:** arXiv papers and GitHub repos get their domains from fixed rules
  (arXiv category → domain; GitHub topic → domain). The 20 syllabus PDFs are scored
  by Cortex `AI_COMPLETE`.
- **Papers outside the four domains** (about 40% of arXiv, e.g. robotics) are not
  given new domains. They keep arXiv's own category name, stay in the catalog, and
  are not sent to review (option B).
- **Thresholds:** a domain is tagged from a score of 0.50; a top score below 0.60 sends
  the resource to a person (`SEND_TO_REVIEW` / `DOMAIN_UNCLEAR`).
- **Quarantine rules:** (a) free but a price above 0; (b) more than 2,000 hours;
  (c) AI-extraction confidence below 0.55, counting only format, price and hours, and
  only when the AI found a value.
- **Wording:** the column `source` is renamed `data_source` in all dbt models, because
  "source" also names dbt's raw-table function (`source()`) and was used for the first
  step of several models. The raw tables (`RAW_EXTRACTED_DOCS`, `RAW_LOAD_LOG`) keep
  `source`.

**Why**
- Rules are free to run on over a million resources, easy to explain, and repeatable,
  which makes them a simple way to start. Their performance is to be monitored in
  production (accuracy test, review outcomes, user feedback) and the approach adjusted.
- New domains for the other 40% would add labeling, rules and app filters beyond the
  four domains in the proposal; keeping arXiv's category names costs almost nothing.
- Cost and prerequisites are left out of rule (c): sources often don't state them
  (many resources need no prerequisites, and dynamic pricing hides prices), so a low
  score there is not an error.

**Implemented in:** `dbt/seeds/` (category and topic mappings, arXiv names),
`dbt/dbt_project.yml` (`vars`), `dbt/models/intermediate/int_domain_*`,
`resource_domains`, `int_resource_quality`, `dbt/models/marts/`. Data flow:
`docs/data_lineage.md`.

---

## 2026-12-23 — Extraction approach and source rules

**Change**
- READMEs (and, later, syllabus PDFs) are read with Cortex `AI_EXTRACT` for cost, price,
  hours, format and prerequisites, each with a confidence score. **Level** comes from
  Cortex `AI_COMPLETE` instead, because it is a judgment rather than a fact in the file.
- Where nothing is extracted, **source rules** fill the fields: arXiv papers are free,
  `text`, level `pro`; GitHub repos are free, `repo`, with no level unless their README
  was sampled. Repos and papers have no hours.

**Why**
- In the first test, `AI_EXTRACT`'s level scores were 0.27–0.57, so every level would
  have gone to quarantine or review. `AI_CLASSIFY` returns no score and does not accept
  `.md` files.
- Each source is expected to lean towards one or two levels: READMEs start with setup
  steps (mostly beginner); papers explain what happens under the hood (pro).
- The level confidence from `AI_COMPLETE` clusters around 0.6, so it is recorded but not
  used for routing.

**Result:** 797 READMEs extracted, 0 errors; `INT_RESOURCES_UNIFIED` has 1,121,680 rows,
PASS=22 (technical manual 3.2, 4.3, 4.8).

**Implemented in:** `extraction/extract_docs.sql`, `dbt/models/staging/stg_extracted_docs.sql`,
`dbt/models/intermediate/int_resources_unified.sql`.

---

## 2026-12-22 — GitHub: topics and quality filter

**Change:** GitHub repositories are loaded by topic, and only repositories with at
least **10 stars** that are **not forks** and **not archived** are kept. The proposal
named GitHub as a source but set no filter or topic list.

| Domain | GitHub topics |
| --- | --- |
| Data/AI Engineering | `dbt`, `data-engineering`, `machine-learning`, `mlops` |
| DevOps | `devops`, `kubernetes`, `terraform` |
| Product Management | `product-management` |
| UX Design | `ux`, `ux-design` |

**Why**
- Stars are a simple signal that other people found a repository useful; forks are
  copies, and archived repositories are no longer maintained.
- A count-only check before loading showed that a higher threshold would leave too
  little for Product Management and UX (233 repositories each for `product-management`
  and `ux-design` at 10 stars).

**Result:** 41,299 unique repositories in `STG_GITHUB`, 0 duplicates; with arXiv,
1,121,680 records (technical manual 4.3, 4.6).

**Implemented in:** `ingestion/load_github.sql` (`GITHUB_TOPICS`, `MIN_STARS`),
`dbt/models/staging/stg_github.sql`.

---

## 2026-12-21 — Stack Exchange removed from the MVP

**Change:** Stack Exchange (datascience, devops, pm, ux sites) is no longer a source.
The MVP combines **three outlets**: arXiv, GitHub (repos and READMEs), and sampled
course syllabi (PDF). The proposal said "at least four outlets" (objective 1).

**Why**
- Stack Exchange posts are questions and answers to individual problems, not
  learning material a learner sets out to study.
- Its volume is no longer needed: arXiv alone provides 1,080,381 records at the
  stated grain (see the next entry).
- Removing it saves about a day of build time before the January 4, 2027 deadline.

**Effect on domains**

| Domain | Sources after the change |
| --- | --- |
| Data/AI Engineering | arXiv, GitHub, syllabi |
| DevOps | arXiv (`cs.SE`), GitHub, syllabi |
| Product Management | GitHub (`product-management` topic), syllabi |
| UX Design | arXiv (`cs.HC`), GitHub, syllabi |

All four domains stay. Product Management is the smallest, but large enough for
the labeled evaluation sample.

**Implemented in**
- Snowflake: `RAW_STACKEXCHANGE` and `STACKEXCHANGE_STAGE` dropped (both were
  empty); Stack Exchange hosts removed from the network rule.
- Code: `sql/setup_raw.sql`, `sql/setup_external_access.sql`.
- Docs: `high_level_design.md`, `technical_manual.md`, `setup_external_access.md`.
- The source-size POC (`ingestion/poc_source_sizes.sql`, technical manual 4.4) is
  kept as run on 2026-12-20, including its Stack Exchange figures.

---

## 2026-12-21 — arXiv: the whole computer science set

**Change:** the arXiv loader harvests every paper in the OAI-PMH `cs` set, not only
the five categories named in the proposal (`cs.DB`, `cs.LG`, `cs.AI`, `cs.SE`,
`cs.HC`).

**Why:** all papers count as input records, and dbt assigns domains later. The
result is a comfortable margin over 1,000,000 records.

**Result:** 1,080,381 papers in `STG_ARXIV`, 0 duplicates (technical manual 4.3, 4.5).

---

## 2026-12-20 — Agent runtime

**Change:** the Curator agent is a Python stored procedure in Snowflake that calls
Cortex `AI_COMPLETE`. The proposal left this open.

**Why:** no external credentials or infrastructure; Python procedures with external
access are proven to work in this account (source-size POC, arXiv loader).

---

## 2026-12-20 — Dedicated schema

**Change:** all project objects live in `BOOTCAMP.LEARNINGPATH`. The proposal named
`BOOTCAMP.STUDENT_MANA`.

**Why:** keeps learningPath apart from other objects in `STUDENT_MANA`, makes
grants for test users simple (one schema), and lets the project be inspected or
removed as one unit.

**Implemented in:** `sql/setup_schema.sql`.

---

## 2026-12-20 — Definitions and thresholds

**Change:** categories, levels, and thresholds are defined (technical manual 3.5, 5.3).

| Item | Decision |
| --- | --- |
| Length | bite ≤ 1 h, short ≤ 5 h, long ≤ 20 h, extended ≤ 60 h, path > 60 h (defaults; can be set per domain). The proposal used short / long / path. "Extended" is used instead of "program" because "program" is also a format. |
| Level | beginner, intermediate, advanced, pro |
| Extraction confidence | below 0.55 quarantined; 0.55 to 0.80 sent to review; 0.80 and above trusted |
| Domains | a resource is tagged with every domain it belongs to; the top-scoring domain is also recorded. Only low confidence goes to review (`DOMAIN_UNCLEAR`); a near tie gets both tags. |
