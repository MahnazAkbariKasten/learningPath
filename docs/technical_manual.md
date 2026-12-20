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
│   ├── proposal.md
│   ├── high_level_design.md
│   ├── technical_manual.md
│   ├── user_manual.md
│   ├── setup_github_workspace.md  # one-time setup: GitHub repo + Git-connected workspace
│   └── setup_external_access.md   # one-time setup: outbound access for downloads
├── ingestion/                 # loaders, one per source; poc_source_sizes.sql (row-count POC)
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
| Object | Contents |
| --- | --- |
| `raw_arxiv` | arXiv metadata records (id, title, abstract, categories, dates) |
| `raw_stackexchange` | Posts from the datascience, devops, pm, and ux sites |
| `raw_github` | Repo metadata (name, topics, stars, license, URL) |
| `@docs_stage` | Syllabus PDFs and README files |
| `raw_extracted_docs` | AI-extracted fields per file + `file_path` + `confidence` |

### 3.2 Common resource schema (`int_resources_unified`)
| Column | Description |
| --- | --- |
| `resource_id` | Surrogate key (hash of source + source ID) |
| `source` | arxiv / stackexchange / github / syllabus |
| `source_record_id` | ID in the original source |
| `title`, `url`, `description` | Basic metadata |
| `cost_type`, `price` | free / paid, amount if paid |
| `length_type`, `est_hours` | bite / short / long / extended / path (see 3.5), estimated hours |
| `format` | text / repo / course / program |
| `level`, `prerequisites` | beginner / intermediate / advanced / pro (see 3.5); from extraction where available |
| `source_file_path` | For lineage back to the source PDF or README |
| `loaded_at` | Load timestamp (used for "last refreshed") |

### 3.3 Classification (`int_domain_classified`)
Scores each resource against every domain (Data/AI, DevOps, PM, UX) and adds:

| Column | Description |
| --- | --- |
| `domains` | All domains the resource is tagged with (see 3.5) |
| `top_domain` | The highest-scoring domain; used as the default label, for sorting, and for accuracy measurement |
| `domain_confidence` | Score of `top_domain` |
| `classification_method` | rule / ai |

For fast lookup by domain, the tags are also stored one row per resource and domain
in `resource_domains` (`resource_id`, `domain`, `domain_score`, `is_top_domain`),
clustered by `domain`. Filtering the catalog by a domain then reads only that
domain's rows and joins to the catalog on `resource_id`.

### 3.4 Marts and agent tables
| Object | Purpose |
| --- | --- |
| `dim_resource_catalog` | Records that passed the row-level rules; the agent reads from here |
| `quarantine_resources` | Records that failed a row-level rule + the rule they failed |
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
  threshold**) sends a resource to review as `CATEGORY_AMBIGUOUS`.
- Threshold values: not yet set (the instructor suggested 0.60 for low confidence).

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

## 4. Pipeline

### 4.1 One-time setup
1. Run `sql/setup.sql` to create the stages, raw tables, and agent tables.
2. Install dbt dependencies: `dbt deps`.
3. Load the seed: `dbt seed`.

### 4.2 Run order
1. **Ingest**: run the loaders in `ingestion/` to upload files and `COPY INTO` the raw tables.
2. **Extract**: run the extraction SQL to fill `raw_extracted_docs`.
3. **Transform + test**: `dbt build` (runs models, seeds, and tests in dependency order).
4. **Agent**: `CALL run_curator_agent();`
5. **App**: open the Streamlit app.

The run order can be wrapped in one `run_pipeline` procedure or Snowflake task.

### 4.3 Million-row proof
```sql
-- Grain: one row per source resource record (deduplicated, before joins)
SELECT COUNT(*) AS resource_records
FROM (
    SELECT resource_id FROM stg_arxiv
    UNION ALL SELECT resource_id FROM stg_stackexchange
    UNION ALL SELECT resource_id FROM stg_github
);
```
Record the query and its result in the README.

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
  (`*.eu`, `*.ca`); see `docs/setup_external_access.md`.

## 5. Data quality
Quality is checked at two levels so that one bad record doesn't stop the pipeline.

### 5.1 Row-level rules (inside the dbt models)
Each record is checked as the models are built. Failing records are written to
`quarantine_resources` with the rule they failed and left out of
`dim_resource_catalog`. `dbt build` still succeeds.

| Rule | Implementation |
| --- | --- |
| A free resource has no price | Model logic: `cost_type = 'free' AND price > 0` → quarantine |
| A resource's hours match its length type | Model logic: `est_hours` outside the range for its `length_type` (domain cutoffs, else default) → quarantine |
| Extraction confidence at or above the quarantine cutoff | Model logic: confidence below the cutoff → quarantine |

### 5.2 dbt tests (on the clean output)
These check the catalog as a whole. A failure makes `dbt build` fail, and the agent
doesn't run.

| Test | Implementation |
| --- | --- |
| `resource_id`, `url` unique and not null | Generic dbt tests |
| `top_domain`, `resource_domains.domain`, `cost_type`, `length_type`, `format`, `level` in accepted values | `accepted_values` |
| No overlap between quarantine and catalog | Singular test: join returns 0 rows |
| One row per resource and domain; exactly one top domain per resource | `unique` on (`resource_id`, `domain`) in `resource_domains`; singular test on `is_top_domain` |
| Classification accuracy ≥ 85% | Singular test joining `int_domain_classified` to `labeled_sample` |

### 5.3 Confidence thresholds
Applied to extraction confidence:

| Confidence | Result |
| --- | --- |
| < 0.55 (**quarantine cutoff**) | Quarantined |
| ≥ 0.55 and < 0.80 | Reaches the agent, which routes it to review |
| ≥ 0.80 (**trust level**) | Handled normally |

**Failure demo:** insert a syllabus record marked `free` with `price = 499`, run
`dbt build`, and show that the build still succeeds, the record is in
`quarantine_resources` with the failing rule, and no agent action exists for it.

## 6. Curator agent
- **Input:** new or changed rows in `dim_resource_catalog`.
- **Evidence collected:** extracted fields and confidence, domain confidence and
  method, source, quality status.
- **Runs only** after `dbt build` succeeds (catalog-level tests passed).
- **Decision rules**, in order (see the decision flow in `high_level_design.md` 3.6):
  1. Domain confidence low (top domain score below the low-confidence threshold) →
     `CATEGORY_AMBIGUOUS`. A near tie is not ambiguous; both domains are tagged.
  2. Extraction confidence borderline → `ROUTE_TO_REVIEW`
  3. Otherwise an LLM (Cortex `AI_COMPLETE`, structured output) decides:
     relevant and consistent → `PUBLISH`; off-topic or not a learning resource →
     `REJECT` with a reason
  4. LLM output that can't be parsed → `ROUTE_TO_REVIEW` (never publish)
- **Actions:** insert into the matching table (see 3.4).
- **Logging:** one `agent_action_log` row per decision, including the evidence JSON.
- **Safety:** the agent only writes to tables inside Snowflake; it takes no external
  actions.

## 7. Streamlit app
- Runs as Streamlit in Snowflake with the owner's rights; queries only the catalog,
  review, log, and quality tables.
- Reviewer actions update `review_queue` and record the viewer's username.
- **Sharing with test users:** `GRANT USAGE ON STREAMLIT <db>.<schema>.<app> TO ROLE <role>;`,
  then share the app-viewer URL (from `DESCRIBE STREAMLIT`). Requires permission to
  grant in the bootcamp account; test users must have users in the same account.

## 8. Operations and troubleshooting
| Symptom | Check |
| --- | --- |
| `dbt build` fails a test | A catalog-level test failed; check the dbt test output (record-level failures don't fail the build; they appear in `quarantine_resources`) |
| Agent wrote nothing | Confirm `dim_resource_catalog` has new rows; check `agent_action_log` for the last `run_id` |
| App shows old data | Compare the "last refreshed" value to `MAX(loaded_at)`; rerun the pipeline |
| Test user can't open the app | Check the `USAGE` grant and that they use the app-viewer URL |
