# learningPath — High-Level Design

> Status: design stage (Senior AI Analytics Engineering Boot Camp capstone, due 2027-01-04).

## 1. Context

### Problem
A person who wants to learn a skill has to search many outlets (papers, repos, videos,
courses, Q&A sites) and check each result against their own criteria by hand. Quality,
cost, length, and format are inconsistent, and results from different outlets are hard
to compare.

### Vision
learningPath is a searchable, quality-checked catalog of learning resources gathered from
many outlets. An AI **Curator agent** decides what enters the catalog, and humans review
the uncertain cases. The goal is one systematic, searchable place where learners can
find and compare resources by the criteria that matter to them.

### Capstone scope (MVP)
| In scope | Good to have (if time allows) | Deferred (future iterations) |
| --- | --- | --- |
| Multi-source catalog across 4 domains: **Data/AI Engineering, DevOps, Product Management, UX Design** | Saved search preferences | Video transcripts |
| Categorization: free/paid · short/long/path · text/repo/course/program | | More domains and sources |
| AI extraction from PDFs and READMEs (variety route) | | |
| Domain classification measured against a labeled sample | | |
| dbt quality tests + quarantine | | |
| Curator agent with logged actions + human review queue | | |
| Streamlit app | | |

### How the design meets the bootcamp requirements
| Requirement | Design answer |
| --- | --- |
| Snowflake + dbt | Raw data landed in Snowflake; dbt builds staging → intermediate → marts |
| ≥ 1,000,000 rows | Broad source datasets (arXiv, GitHub) landed raw; counted in staging at the grain **one row per source resource record**, after dedup and before joins. arXiv alone provides 1,080,381 records |
| Data quality | Key tests, accepted values, data-specific rules, classification-accuracy test; records that break a rule are quarantined |
| Agentic action | Curator agent publishes, rejects, or writes review tasks; every run logged |
| Frontend | Streamlit in Snowflake app |
| Variety | Cortex AI extracts fields from syllabus PDFs and READMEs; fields traceable to the source file |

## 2. Architecture diagram

```
SOURCES
  arXiv (OAI-PMH XML) | GitHub + READMEs | Syllabi (PDF)
        |
        v
[1] INGESTION  (Python loader procedures)
    download -> stage per source (original files)
             -> MERGE into raw tables (no duplicates)
        |
        v
[2] RAW LAYER  (Snowflake)
    RAW_ARXIV, RAW_GITHUB, RAW_LOAD_LOG
    one stage per source: ARXIV_, GITHUB_, SYLLABUS_STAGE
        |
        +--> [3] AI EXTRACTION (Cortex)
        |        PDF/README -> topic, level, hours, cost,
        |        format, confidence -> raw_extracted_docs
        |                 |
        v                 v
[4] dbt TRANSFORMATION
    staging       stg_* models  (>= 1M rows counted here)
    intermediate  int_resources_unified, int_domain_classified
    marts         dim_resource_catalog, quarantine_resources
        |
        v
[5] DATA QUALITY GATE
    row rules (in models): rule broken   -> quarantine_resources
                           all rules met -> dim_resource_catalog
    dbt tests (keys, accuracy): fail -> pipeline stops
        |
        v
[6] CURATOR AGENT  (SQL stored procedure + Cortex AI_COMPLETE)
    PUBLISH        -> catalog_published
    SEND_TO_REVIEW -> review_queue
    REJECT         -> catalog_rejected
    every decision -> agent_action_log
        |
        v
[7] STREAMLIT APP
    Catalog | Review Queue + Agent Log | Pipeline Runs | dbt Docs
    reviewer approve/reject -> review_queue + catalog_published / catalog_rejected
```

Orchestration: one command, `EXECUTE TASK RUN_PIPELINE`, runs boxes 1 → 6 in order
as a Snowflake task graph (load → extract → dbt build → agent); each step starts only
after the one before it succeeds. It runs when started, with no schedule; one can be
added later. Box 7, the app, reads the results and isn't part of the run. The 6-step
list in section 4 follows the same order.

## 3. Components

### 3.1 Sources
| Source | Format | Domains covered | Role |
| --- | --- | --- | --- |
| arXiv metadata (the whole computer science set, `cs`) | Structured XML (OAI-PMH) | Data/AI, DevOps (`cs.SE`), UX (`cs.HC`) | Main volume source |
| GitHub repos + READMEs | Semi-structured + markdown | All four (PM via the `product-management` topic) | Repos and tutorials |
| Course syllabi PDFs (sampled per domain) | Unstructured | All four | Courses, bootcamps, programs |

Exact row counts per source and domain still need checking before building.

> **Note:** The data sources and domain areas are subject to change as more options
> are explored. Any replacement will still meet the bootcamp requirements (at least
> 1,000,000 source records and at least one unstructured format).

### 3.2 Ingestion
Python loaders, running as Snowflake procedures, download each source. The original
files are kept on a stage per source (for example `ARXIV_STAGE`), and the records
are written to that source's raw table with `MERGE` on the source key, so re-runs
never create duplicates. PDFs and READMEs stay as files on `SYLLABUS_STAGE` and
`GITHUB_STAGE` for AI extraction.

### 3.3 AI extraction (variety)
Cortex AI functions read each document and return topic, level, prerequisites,
estimated hours, cost, format, and a confidence score into `raw_extracted_docs`. The
row keeps the file path so every field can be traced back to its source file. To
control cost, extraction runs only on the sampled files.

### 3.4 dbt transformation
- **Staging**: one model per source; renames, type casts, dedup. The million-row
  count is taken here.
- **Intermediate**: `int_resources_unified` maps all sources to one common schema;
  `int_domain_classified` tags each resource with every domain it belongs to
  (overlaps get both tags), records the highest-scoring `top_domain` and its
  `domain_confidence`, and stores the tags one row per resource and domain for fast
  lookup by domain. It uses rules first (source category or site, topics, keywords)
  and AI classification only where rules can't decide.
- **Marts**: `dim_resource_catalog` (categorized, agent-eligible) and
  `quarantine_resources` (quarantined records).
- **Seed**: `labeled_sample.csv`, about 50 hand-labeled resources per domain.

### 3.5 Data quality gate
Quality is checked at two levels, so one bad record doesn't stop the whole pipeline.

**Row-level rules (in the dbt models).** Each record is checked as it is built.
Records that break a rule go to `quarantine_resources` with the rule they broke; the rest
continue to `dim_resource_catalog`. The pipeline keeps running.

| Rule | Type |
| --- | --- |
| A free resource has no price | Data-specific rule |
| A "short" resource has extracted hours at or under the limit | Data-specific rule |
| Extraction confidence is at or above the quarantine cutoff | Agent eligibility |

**dbt tests (on the clean output).** These check the catalog as a whole. If one
fails, `dbt build` fails and the agent doesn't run.

| Test | Type |
| --- | --- |
| Unique and not-null resource ID and URL | Key integrity |
| Domain and category values are in the accepted list | Accepted values |
| No quarantined record appears in `dim_resource_catalog` | Gate check |
| Classification accuracy against the labeled sample is at or above 85% | Custom test |

**Two confidence thresholds.** Extraction confidence below the *quarantine cutoff*
sends a record to quarantine. Between the cutoff and a higher *trust level*, the
record reaches the agent, which sends it to review (Rule 2 in 3.6). At or above the
trust level, it is handled normally.

Demo case: a syllabus that says "free" but lists a $499 price breaks a row-level rule,
lands in quarantine, and never reaches the agent, while the rest of the pipeline and
the agent run as usual.

### 3.6 Curator agent
The agent reads only resources that passed the tests and gives each one **exactly
one decision: an action plus a reason**. The action is what it does; the reason is
why.

| Action | Reasons | Written to |
| --- | --- | --- |
| `PUBLISH` | `SOURCE_RULE`, `AI_APPROVED` | `catalog_published` |
| `SEND_TO_REVIEW` | `DOMAIN_UNCLEAR`, `EXTRACTION_UNCERTAIN`, `AI_ANSWER_UNREADABLE` | `review_queue` |
| `REJECT` | `NOT_A_LEARNING_RESOURCE` | `catalog_rejected` |

Every decision is written to `agent_action_log` with the evidence, action, reason,
which check decided, what decided it (a SQL rule or Cortex `AI_COMPLETE`, with the
model), the agent version and the time. Implementation: a SQL stored procedure,
`RUN_CURATOR_AGENT`, run right after the dbt build; each rule is one set-based
statement, and `AI_COMPLETE` is called only where a judgment is needed.

#### Decision flow
```
dbt build passed? (catalog-level tests)
  no  -> agent does not run
  yes -> read new/changed rows from dim_resource_catalog
           (quarantined records are never visible)
        |
        v
For each resource: collect evidence
  extracted fields + extraction confidence
  domain tags, top domain + domain confidence
  data source, field source (rule or AI)
        |
        v
1. Domain score check: top domain score below 0.60?
     yes -> SEND_TO_REVIEW / DOMAIN_UNCLEAR
     no  |
         v
2. Extraction confidence check: AI-extracted, confidence below 0.80?
     yes -> SEND_TO_REVIEW / EXTRACTION_UNCERTAIN
     no  |
         v
3. Field source check: fields from source rules (arXiv, GitHub without README)?
     yes -> PUBLISH / SOURCE_RULE
     no  |
         v
4. Learning resource check (Cortex AI_COMPLETE, JSON answer)
     learning resource       -> PUBLISH / AI_APPROVED
     not a learning resource -> REJECT / NOT_A_LEARNING_RESOURCE
     answer unreadable       -> SEND_TO_REVIEW / AI_ANSWER_UNREADABLE (never publish)
        |
        v
Log every decision -> agent_action_log
        |
        v
Human review (Streamlit Review Queue)
  DOMAIN_UNCLEAR: pick the domain; EXTRACTION_UNCERTAIN: check the fields
  -> outcome written back to review_queue
```

#### How it works
- **Trigger:** runs as the last step of `run_pipeline`, only after the dbt build
  succeeds. Each run gets a `run_id`.
- **Input:** only rows that passed the tests and are new or changed since their last
  decision (compared by a hash of the inputs), so no resource is decided twice.
- **Checks in order, first match wins:** checks 1–3 are SQL rules, so routine cases
  are predictable, free and easy to explain. Only resources whose fields came from AI
  and are trusted reach check 4, which keeps AI calls to a few hundred per full run.
- **Safe default:** the AI must return JSON with a yes/no answer and an explanation.
  If it can't be read, the resource goes to review and is never published.
- **Actions stay in Snowflake:** every action is a table write; nothing goes outside.
- **Human in the loop:** reviewer decisions become the task's outcome. Reviewer
  overrides show where the rules, thresholds or prompt need tuning.

#### Example
A GitHub repo "product-design-handbook" is tagged PM 0.55 and UX 0.55. Both reach the
tag threshold (0.50), but the top score is below 0.60, so the domain score check
fires: `SEND_TO_REVIEW` / `DOMAIN_UNCLEAR` → a review task with both candidate
domains → a reviewer picks UX → it is published, and the log shows every step.

#### Open points
- "Low quality" isn't defined yet; for now `REJECT` covers resources that aren't
  learning resources.

### 3.7 Streamlit app
A Streamlit in Snowflake app with four pages:

| Page | For | Shows |
| --- | --- | --- |
| Catalog | learners | published resources: keyword search, filters (domain, source, cost, length, format, level), sort by last loaded, domain confidence or title |
| Review Queue + Agent Log | reviewers, evaluators | open review tasks with the uncertain fields highlighted next to the source file, Approve / Reject; every agent decision by run and per resource |
| Pipeline Runs | evaluators, the pipeline admin | live status of each pipeline step and load unit, error messages; Start pipeline run for the admin only |
| dbt Docs | evaluators | dbt's documentation: models, columns, tests, SQL, and the lineage graph |

A reviewer decision closes the review task with the reviewer's username and note, and
publishes or rejects the resource, which keeps a person in the loop. The dbt Docs page
takes the place of the proposal's Quality & Lineage page.

As the bootcamp requires, the app shows the pipeline results (the catalog), **when the
data was last refreshed**, and the **agent's action history** (the Agent Log tab).

### 3.8 Saved search preferences (good to have, if time allows)
Users can save their catalog search criteria as named presets (domains, cost,
length, format, level, maximum hours, keywords) and load them on the Catalog page;
a default preset can load automatically. Presets are stored in
`user_search_preferences`, keyed by Snowflake username. Tests: unique preset name
per user; values from the accepted lists. Built only after every required item is
done; it doesn't change the pipeline or the agent.

## 4. End-to-end flow
1. **Ingest**: load the sources into raw tables and files into the stage.
2. **Extract**: Cortex AI turns documents into structured fields.
3. **Transform**: dbt combines the sources into one schema, classifies, and categorizes.
4. **Test**: records that break a row-level rule are quarantined; catalog-level dbt
   tests must pass before the agent runs.
5. **Act**: the agent decides and writes to the catalog, the review queue, or the
   rejected table, and logs each decision.
6. **Review and view**: people browse the catalog and resolve review tasks in the app.

## 5. Key design decisions
| Decision | Reason |
| --- | --- |
| Variety route | Extracting from PDFs and READMEs fits a catalog naturally |
| Four domains instead of one | Reaches 1M+ real rows and makes classification testable and demo-worthy |
| Rules first, AI as fallback for classification | Cheaper, easier to explain, AI only for hard cases |
| Labeled sample + accuracy test | Measurable proof that resources land in the right category |
| Two-level quality gate | A bad record is quarantined without stopping the pipeline; only failed dbt tests stop the agent |
| Agent runs inside Snowflake (decided 2026-12-20) | No credentials or extra infrastructure; the loaders run as Python procedures with external access, and the agent as a SQL procedure calling Cortex `AI_COMPLETE` |
| Streamlit in Snowflake | Lowest-effort frontend; can be shared with test users in the same account |

## 6. Risks
| Risk | Mitigation |
| --- | --- |
| Too little PM data | GitHub `product-management` repos + sampled syllabi |
| Inaccurate domain filtering | Rules first, AI fallback, accuracy test with a threshold |
| AI extraction cost | Run extraction on sampled files only |
| New to dbt and Snowflake | Build Data/AI + DevOps end to end first, then add PM and UX |
| Not enough time | Two domains still meet every requirement |
