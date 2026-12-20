
�
python/streamlit_demo.py�import streamlit as st

st.title("learningPath Catalog")
domain = st.selectbox("Domain", ["Data/AI", "DevOps", "PM", "UX"])
st.write(f"Showing resources for {domain}")*
���� 673ebfc1d3c473ede80e92cc64674de0
�
docs/setup_external_access.md�# learningPath — Setup: External Access for Source Downloads

Snowflake code can't reach the internet by default. This one-time setup allows
learningPath's procedures to download source data (arXiv, Stack Exchange, GitHub)
directly into Snowflake.

**Script:** `sql/setup_external_access.sql`
**Run after:** `sql/setup_schema.sql` (creates the project schema `BOOTCAMP.LEARNINGPATH`)
**Run as:** `ALL_USERS_ROLE` (needs `CREATE INTEGRATION` on the account and ownership
of the schema)

## 1. What gets created

| Object | Type | Purpose |
| --- | --- | --- |
| `BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE` | Network rule (egress) | The list of hosts code may call; everything else is blocked |
| `LEARNINGPATH_EXTERNAL_ACCESS` | External access integration (account level) | Switches the network rule on for procedures that name it |

## 2. Allowed hosts

| Host | Used for |
| --- | --- |
| `export.arxiv.org` | arXiv search API (counts per category) |
| `oaipmh.arxiv.org` | arXiv OAI-PMH metadata feed (full load) |
| `api.stackexchange.com` | Question and answer counts per site |
| `archive.org`, `*.us.archive.org`, `*.eu.archive.org`, `*.ca.archive.org` | Stack Exchange data dumps; archive.org redirects downloads to regional servers. A wildcard matches only one subdomain level, so each region is listed |
| `api.github.com` | Repository counts and metadata by topic |

To allow a new source, add its host to `VALUE_LIST` in the script and re-run it.

## 3. Using it in a procedure
A procedure gets access by naming the integration:

```sql
CREATE PROCEDURE ...
  EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
```

## 4. Verify
Run the row-count POC, `ingestion/poc_source_sizes.sql`. Every row should have
`status = 'ok'`. An error naming a host means that host is missing from the
network rule.

## 5. Remove
```sql
DROP EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS;
DROP NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE;
```
,
�Ҡ�""cba597e83e0c50487d4ac170faa8c425"
�7
docs/setup_github_workspace.md�7# learningPath — Setup Guide

How this project's development environment was set up: a Snowflake workspace
connected to this GitHub repository, so code can be written in Snowflake and
committed and pushed to GitHub.

> Status: covers environment and repository setup only. Pipeline setup (stages,
> tables, dbt, agent, app) will be added as those components are built; see
> [technical_manual.md](technical_manual.md).

## 1. Prerequisites

| Item | Value used in this project |
| --- | --- |
| Snowflake user and role | A user with a role that has `CREATE INTEGRATION` on the account (here: `ALL_USERS_ROLE`) |
| Warehouse | `COMPUTE_WH` |
| Database / schema | `BOOTCAMP.LEARNINGPATH` (project schema, see `sql/setup_schema.sql`) |
| GitHub account | `MahnazAkbariKasten` |
| Repository | `https://github.com/MahnazAkbariKasten/learningPath` |

All steps are done in a web browser (Snowsight and github.com). No local tools are
required.

## 2. Create the GitHub repository

1. On github.com, create a new repository named `learningPath` under your account.
2. Make sure it has **at least one commit**, e.g. by selecting "Add a README" when
   creating it or adding a file afterwards.
   *Why:* Snowflake Git workspaces don't support empty repositories; they need at
   least one branch.

## 3. Create a Snowflake API integration for GitHub

An API integration is a Snowflake object that tells Snowflake which external Git
URLs it may connect to and how to authenticate. Run in Snowsight (SQL):

```sql
CREATE API INTEGRATION IF NOT EXISTS MANA_GITHUB_INTEGRATION
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/MahnazAkbariKasten')
  API_USER_AUTHENTICATION = (TYPE = SNOWFLAKE_GITHUB_APP)
  ENABLED = TRUE
  COMMENT = 'Git access for learningPath (MahnazAkbariKasten)';
```

- `API_ALLOWED_PREFIXES` limits the integration to repositories under this GitHub
  account.
- `SNOWFLAKE_GITHUB_APP` means each user signs in with their own GitHub account
  through the Snowflake GitHub App (OAuth). No token is stored in Snowflake.

Verify:

```sql
DESCRIBE API INTEGRATION MANA_GITHUB_INTEGRATION;
```

Expected: `ENABLED = true`, `API_PROVIDER = GIT_HTTPS_API`,
`API_ALLOWED_PREFIXES = https://github.com/MahnazAkbariKasten`,
`API_USER_AUTHENTICATION = {TYPE=SNOWFLAKE_GITHUB_APP}`.

## 4. Install the Snowflake GitHub App on the repository

**This step is required for pushing.** Signing in through OAuth only *authorizes*
the app (it can confirm who you are). It must also be *installed* on the repository
before it can write to it.

1. On GitHub: profile picture » **Settings** » **Applications**.
2. Under **Authorized GitHub Apps**, click **snowflakedb** to open the app page.
   (It appears there after the first OAuth sign-in from Snowsight; if it isn't
   there yet, do step 5 first and come back.)
3. Click **Install** (or **Configure**) and choose your account.
4. **Repository access:** *Only select repositories* → `learningPath`.
5. Confirm. The app needs **Contents: Read and write**.

Verify: **Settings » Applications » Installed GitHub Apps** lists **snowflakedb**
with access to `learningPath`.

## 5. Create the Git-connected workspace

Existing Snowflake workspaces can't be connected to Git, so a new one is created
from the repository. This is done only in the Snowsight UI.

1. Snowsight » **Projects** » **Workspaces**.
2. Workspace menu » **From Git repository**.
3. Fill in:
   - **Repository URL:** `https://github.com/MahnazAkbariKasten/learningPath.git`
   - **Workspace name:** `learningPath`
   - **API integration:** `MANA_GITHUB_INTEGRATION`
   - **Authentication:** OAuth2
4. Sign in to GitHub when prompted and approve.
5. Create the workspace.

The role selected in your Snowsight user menu decides which integrations you can
pick in this dialog. The workspace itself belongs to your user, not to the role.

## 6. Add `.gitignore`

At the repository root, create `.gitignore` so private and generated files are never
committed:

```
# Private notes and reviews (not for the public repo)
developer_resources/project_notes.md
developer_resources/proposal_feedback.md

# Secrets and local environment
.env
*.pem
*.p8

# Python and dbt artifacts
__pycache__/
.venv/
target/
dbt_packages/
logs/
```

- `.gitignore` itself **is** committed (it shows as **A**, added), so the rules apply
  to every copy of the repository.
- Rules are path patterns. If a file is moved, update its rule, or the file will be
  picked up again.

## 7. Add project files, commit, and push

1. Add the project files to the workspace (`docs/`, `python/`).
2. Open the workspace's Git panel and review the changes:
   - Files to publish are marked **A** (added), **M** (modified), or **D**
     (deleted).
   - Files covered by `.gitignore` must **not** appear. If they do, fix the rule
     before committing.
3. Write a commit message and select **Commit & push**.

## 8. Verify

On `https://github.com/MahnazAkbariKasten/learningPath`, check:

- **Present:** `.gitignore`, `docs/`, `python/`
- **Absent:** everything listed in `.gitignore`

If a private file was pushed by mistake, deleting it in a new commit is not enough:
it stays in the Git history. Remove it from the history and rotate anything
sensitive it contained.

## 9. Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Workspace creation fails on an empty repo | The repository has no branch | Add a README or any file on GitHub, then retry |
| Push fails with an access error | The snowflakedb app is authorized but **not installed** on the repo | Step 4 |
| No GitHub sign-in option in the workspace | Workspace was created without OAuth | Create the workspace again (step 5) choosing OAuth2 |
| An ignored file still shows as **A** | The `.gitignore` path doesn't match the file's actual path (e.g. the file was moved) | Correct the rule; check for typos, leading `#`, or extra spaces |
| Integration missing from the workspace dialog | The current role lacks `USAGE` on it | Switch role in the Snowsight user menu |

### Alternative: personal access token
If OAuth can't be used, a fine-grained GitHub token can be used instead:

1. GitHub » Settings » Developer settings » Fine-grained tokens: access to
   `learningPath` only, **Contents: Read and write**, with an expiry date.
2. Store it in a Snowflake secret yourself, in a Snowsight SQL file. Never paste a
   token into chat or commit it.
3. Create an API integration that allows that secret, and select *Personal access
   token* when creating the workspace.

A secret owned by a shared role can be used by everyone with that role, so keep the
token's scope narrow and its expiry short.

## 10. Security notes

- No credentials are stored in this repository.
- The API integration only allows URLs under `https://github.com/MahnazAkbariKasten`.
- The integration is owned by a shared role, so others with that role could change
  it; they can't push to this repository, because pushing requires their own GitHub
  login and the app is installed only on this repo.
*
�Ƞ� cc710941327e95e19cf074fd885ad855
��
$developer_resources/project_notes.mdր# learningPath — Project Notes (personal reference)

> **PRIVATE — do not commit to the public GitHub repo.** This file contains the
> future-feature ideas (community features) that are kept out of the public docs to
> protect the production product's moat. It lives in `developer_resources/`, which is
> excluded in `.gitignore`.

Organized by project phase. Last updated: 2026-12-19.

> **New chat? Start here:** read **"Current status and next steps"** at the end of
> this file first, then `proposal.md`, `high_level_design.md`, and
> `proposal_feedback.md`. Phases 0–8 are the history behind the decisions; Phase 9
> records the decisions made after the first version of these notes.

---

## Phase 0 — Original idea and vision

### The problem (in my words)
- A learner who wants to learn something has to search many outlets and media.
- They check each result against their own criteria by hand, "hoping for the best"
  to find what they need.
- They do all of this alone.

### The vision
- Make finding learning material easier and more efficient.
- Build a **process/framework** around the search, not just a search box.
- **Take the learning journey from isolation to communities.**

### The full feature wish list (everything raised, before scoping)
1. **Searchable catalog** of learning material and sources from the web.
2. **Saved criteria per user**: each learner's search criteria can be stored.
3. **Peer recommendations** are taken into account.
4. **User-built source lists**: a user can build their own list of recommended
   sources.
5. **Categorization** of sources:
   - Cost: free / paid
   - Length: short / long / path
   - Format: text / video / repo / bootcamp / program
6. **Community features**:
   - Study groups
   - Cohorts
   - Discussion forums
   - Feedback / review requests
   - "…" more to come

Constraint: limited bootcamp time, so pick a few features now and leave the rest for
future iterations.

---

## Phase 1 — Understanding the capstone requirements

Source: the bootcamp's `README.md` (in the original workspace `snowflake-ai-bootcamp-capstone-project`).

- **Due:** December 27, 2026, 11:59 PM Pacific → **extended to January 4, 2027**.
- Pick one of five sample projects or **make your own** (I'm making my own).

| Requirement | What it means for learningPath |
| --- | --- |
| Snowflake + dbt | Land data in Snowflake; dbt cleans it and builds the models for the app and agent; include run instructions |
| ≥ 1,000,000 rows | 1M+ input records through a dbt transformation; a count query and result at a stated grain; no duplicate copies or join-inflated rows; aggregated output can be smaller |
| Data quality | dbt tests for key integrity + a rule specific to my data; show a passing run; show a bad record rejected, quarantined, or blocked from the agent |
| Agentic action | After quality checks pass, the agent inspects, decides, and **executes** an action (e.g., write to a review queue). A summary or recommendation alone doesn't count. Log evidence, decision, action, outcome |
| Frontend | Streamlit app or web app on Render; show results, last refresh time, and agent action history; app link or local run instructions |
| Variety **or** velocity | Variety: structured + unstructured (PDFs, images, video) with extraction used in a model, app, or agent decision. Velocity: live feed or replayed events with a latency target |

Other rules: keep external actions in a sandbox or behind human approval; don't
commit credentials or private data.

**Submission checklist (from README):**
- Pipeline, dbt, agent, frontend code + setup/run instructions
- Data source links or generator instructions, architecture diagram, million-row
  query + result
- dbt test results + evidence of a failing quality check
- Sample agent action with evidence and outcome visible in the app or log
- Demo: trace an extracted field to its source file (variety route)

The five sample projects (for reference, not chosen): NYC taxi demand monitor,
Wikimedia edit monitor, invoice reconciliation, retail returns review, cold-chain
temperature monitor.

---

## Phase 2 — Scoping decisions (Q&A with CoCo)

### Round 1
| Question | Options considered | Decision |
| --- | --- | --- |
| Variety or velocity? | Variety (extract from syllabi, transcripts, READMEs) / Velocity (stream learner events with a latency target) | **Variety** |
| Where do the 1M+ rows come from? | Real resources / synthetic learner events / both | **Real resources** |
| Agent action? | Curator review / cohort proposal / quality watchdog | **Curator review** |
| Domain? | Data/AI engineering / general tech / any subject | **Data/AI engineering**, with items from a variety of sources |

### Round 2
| Question | Options considered | Decision |
| --- | --- | --- |
| Saved learner criteria in MVP? | Demo profiles / defer | **Defer** → later changed to a *good to have, if time allows* feature (saved search preferences) after the deadline moved to Jan 4, 2027 |
| Agent technology? | Snowflake Cortex (stored procedure) / external Python (e.g., LangGraph) | **Undecided**, leaning external Python. CoCo recommended starting with a Python stored procedure in Snowflake calling Cortex `AI_COMPLETE` (no credentials, no extra infra), and moving to external Python later without changing tables |
| My dbt/Snowflake experience | Experienced / some / new | **New** → keep scope lean |
| Next deliverable | Proposal doc / doc + scaffold / chat only | Chat only at that point (docs came later) |

### Decision: expand from one domain to four
- **Issue raised by CoCo:** 1M+ real resources that are *all* Data/AI engineering is
  hard to reach.
- **First fix suggested:** land broad datasets (1M+ input rows) and let dbt classify
  and filter down to the domain; the 1M counts at input, the catalog can be smaller.
- **My fix:** pick several areas and verify how the system keeps things in the right
  category. Domains:
  1. Data/AI Engineering
  2. DevOps
  3. Product Management
  4. UX Design
- **Why it's good:** classification becomes a measurable, testable, demo-worthy
  feature.
- **Consequence:** the source mix had to change. arXiv covers Data/AI well, some UX
  (`cs.HC`) and DevOps-adjacent work (`cs.SE`), and almost no PM. Stack Exchange has
  sites for all four (datascience, devops, pm, ux). Exact sizes not yet verified; PM
  and UX sites are much smaller than Stack Overflow.
- **Risk control:** build Data/AI + DevOps end to end first, add PM and UX after.
  Two domains still meet every requirement.

### Decision: remove community features from the MVP
- CoCo had suggested a second agent action: propose a study group when several
  learners with matching criteria save the same path, writing a "cohort invite" task
  for approval.
- **I removed it**, for two reasons:
  1. It would require building study-group capability inside the app too.
  2. **Community is my app's moat** in the production version.
- It also depended on saved learner criteria, which was already deferred.
- Moat protection: the GitHub repo is public. Mention community only as "planned for
  future versions" with no design detail; don't commit design notes for study groups
  or cohort matching. In the demo pitch, I can say the catalog is the foundation for
  a community product.

---

## Phase 3 — MVP definition (final)

**Name:** learningPath — a curated, multi-domain learning catalog.

**MVP features:**
- Multi-source catalog across four domains
- Categories: free/paid · short/long/path · text/repo/course/program (`video` dropped from the MVP; see Phase 9)
- AI extraction from syllabus PDFs and READMEs (topic, level, prerequisites,
  estimated hours, cost, format, confidence)
- Domain classification: rules first, AI fallback, measured against a labeled sample
- Two-level quality gate: row-level rules → quarantine; catalog-level dbt tests
- Curator agent: `PUBLISH`, `ROUTE_TO_REVIEW`, `CATEGORY_AMBIGUOUS`, `REJECT`, all
  logged
- Human review queue
- Streamlit app

**Sources:**
| Source | Format | Domains | Role |
| --- | --- | --- | --- |
| arXiv metadata (Kaggle dump, ~2M+ papers, not verified) — `cs.DB`, `cs.LG`, `cs.AI`, `cs.SE`, `cs.HC` | Structured JSON | Data/AI, some DevOps, UX | Main volume |
| Stack Exchange dumps (datascience, devops, pm, ux) | Structured + text | All four | Volume + links to resources |
| GitHub repos + READMEs (GH Archive or API; topics like `dbt`, `kubernetes`, `product-management`, `ux`) | Semi-structured + markdown | Data/AI, DevOps, UX (weak PM) | Repos and tutorials |
| Course syllabi PDFs (a few hundred, sampled per domain; e.g., MIT OCW, course listing pages) | Unstructured | All four | Courses, bootcamps, programs |

**Million-row grain:** one row per source resource record, deduplicated in staging,
before any joins.

---

## Phase 4 — High-level design (MVP)

### Architecture diagram
```
SOURCES
  arXiv (JSON) | Stack Exchange | GitHub + READMEs | Syllabi (PDF)
        |
        v
[1] INGESTION  (Python loaders)
    files -> Snowflake stage -> COPY INTO raw tables
        |
        v
[2] RAW LAYER  (Snowflake)
    raw_arxiv, raw_stackexchange, raw_github, @docs_stage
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
    row rules (in models): fail -> quarantine_resources
                           pass -> dim_resource_catalog
    dbt tests (keys, accuracy): fail -> pipeline stops
        |
        v
[6] CURATOR AGENT  (Python + Cortex LLM)
    PUBLISH            -> catalog_published
    ROUTE_TO_REVIEW    -> review_queue
    CATEGORY_AMBIGUOUS -> review_queue
    REJECT             -> catalog_rejected
    every decision     -> agent_action_log
        |
        v
[7] STREAMLIT APP
    Catalog | Review Queue | Agent Log | Quality & Lineage
    reviewer approve/reject -> written back to review_queue
```
Orchestration: `run_pipeline` runs ingest → extract → dbt build → agent, manually or
as a scheduled task.

### Components
1. **Ingestion** — Python loaders; structured files via `COPY INTO`; PDFs/READMEs stay
   as files on `@docs_stage`.
2. **AI extraction** — Cortex AI functions; output keeps the file path for lineage;
   run on sampled files only to control cost.
3. **dbt**
   - Staging: `stg_arxiv`, `stg_stackexchange`, `stg_github`, `stg_docs` (renames,
     casts, dedup; 1M count here)
   - Intermediate: `int_resources_unified` (common schema),
     `int_domain_classified` (`primary_domain`, `secondary_domains`,
     `domain_confidence`, `classification_method` rule/ai)
   - Marts: `dim_resource_catalog`, `quarantine_resources`
   - Seed: `labeled_sample.csv` — originally ~50 per domain; instructor recommends
     150–250 per domain, stratified by source (see Phase 9)
4. **Quality gate (two levels)**
   - *Row-level rules in the models* (failures → `quarantine_resources`, pipeline
     continues): free ⇒ no price; short ⇒ extracted hours ≤ limit; extraction
     confidence ≥ quarantine cutoff
   - *Catalog-level dbt tests* (failure → `dbt build` fails, agent doesn't run):
     unique/not-null resource ID and URL; accepted values for domain and categories;
     exactly one primary domain per resource; no quarantine/catalog overlap;
     classification accuracy vs labeled sample ≥ 85%
   - Category-specific rule idea: a `kubernetes`-tagged resource can't be PM-only
   - Two confidence thresholds: quarantine cutoff and a higher trust level; between
     them the agent routes to review
5. **Curator agent** — reads only passing records; weighs extracted metadata, domain
   confidence, source, quality status; one action per resource; logs evidence (JSON),
   decision, action, outcome, timestamp to `agent_action_log`.
   - Rule 1 (code): low or tied domain confidence → `CATEGORY_AMBIGUOUS`
   - Rule 2 (code): borderline extraction confidence → `ROUTE_TO_REVIEW`
   - Then LLM (Cortex `AI_COMPLETE`, structured output): relevant → `PUBLISH`;
     off-topic / not a learning resource → `REJECT` with reason
   - Unparseable LLM output → `ROUTE_TO_REVIEW`, never publish
   - Runs only after `dbt build` succeeds; reads only new/changed rows
   - Only writes to Snowflake tables; no external actions.
6. **Streamlit app** — four pages:
   - Catalog: search + filters (domain, cost, length, format)
   - Review Queue: approve/reject, saves the reviewer's username
   - Agent Log: decision history with evidence
   - Quality & Lineage: last refresh, test results, accuracy per domain (confusion
     matrix), trace an extracted field to its source PDF

### Agent tables
- `catalog_published`, `catalog_rejected`
- `review_queue`: `task_id`, `resource_id`, `reason`, `status`
  (open/approved/rejected), `reviewer`, `reviewed_at`
- `agent_action_log`: `run_id`, `resource_id`, `evidence`, `decision`, `action`,
  `outcome`, `created_at`

### Demos to prepare
- **Bad record:** a syllabus marked "free" with a $499 price → fails a row-level
  rule → quarantine → no agent action, while the rest of the pipeline runs. Also: a DevOps repo mislabeled as UX → caught by the
  test or sent to review as `CATEGORY_AMBIGUOUS`.
- **Lineage:** trace an extracted field back to its source PDF in the app.
- **Agent:** show all four decision types with evidence in the log.

---

## Phase 5 — Frontend and early users

### What Streamlit is
- An open-source Python library for building web apps (dashboards, data tools) with
  only Python; no HTML/CSS/JavaScript.
- **Streamlit in Snowflake** runs the app inside the Snowflake account, querying
  tables directly with no separate hosting or credentials.
- One of the two frontend options in the README (the other is Render). Lowest effort
  for someone new to the stack.

### Sharing with classmates as initial users
- Snowflake docs: apps can be shared with a **role** or directly with a **user**;
  anyone with `USAGE` can open the **app-viewer URL** (no Snowsight interface around
  it). Two permission levels: "view and share" (`USAGE WITH GRANT OPTION`) and "view
  only".
- My setup (`BOOTCAMP.STUDENT_MANA`, `ALL_USERS_ROLE`) suggests classmates are in the
  same account.
- Steps: deploy the app → Share button (Projects » Streamlit) or
  `GRANT USAGE ON STREAMLIT BOOTCAMP.LEARNINGPATH.<app> TO ROLE ALL_USERS_ROLE;` →
  send the app-viewer URL (from `DESCRIBE STREAMLIT`).
- Watch-outs:
  - May need ownership of the app or admin permission to grant (not verified).
  - The app runs with **owner's rights** — viewers see what my role can query; limit
    the app to catalog, review, and log tables.
  - Classmates' approve/reject clicks write with the app's permissions; record the
    viewer's username for a meaningful log.
  - People outside the account can't use it → Render would be the alternative.
- Bonus: classmates' reviews give real human-in-the-loop data for the demo.

---

## Phase 6 — Documentation

| Doc | Purpose | Public? |
| --- | --- | --- |
| `docs/proposal.md` | Capstone proposal: problem, objectives, scope, requirements map, milestones, risks, success criteria | Yes |
| `docs/high_level_design.md` | Context, architecture diagram, components, flow, design decisions, risks | Yes |
| `docs/technical_manual.md` | Environment, repo layout, data model, pipeline run order, tests, agent, sharing, troubleshooting | Yes |
| `docs/user_manual.md` | Who it's for, access, how to use each page, FAQ | Yes |
| `docs/setup_github_workspace.md` | Setup: GitHub repo, Snowflake Git integration, Git-connected workspace | Yes |
| `docs/setup_external_access.md` | Setup: outbound internet access so Snowflake can download source data | Yes |
| `developer_resources/proposal_feedback.md` | Instructor feedback on the proposal (reformatted) | **No (gitignored)** |
| `developer_resources/project_notes.md` | This file — full history and future ideas | **No (private)** |

Public docs are kept free of any community/roadmap hints (see Phase 9).

Note: the first version of the design diagram used wide box-drawing characters and
became unreadable in the editor; it was replaced with a narrow plain-ASCII version.

---

## Phase 7 — Build plan (milestones)

1. Confirm source sizes per domain (**first task — not yet done**); set up Snowflake
   objects and the dbt project.
2. Land arXiv + Stack Exchange; build staging models; prove the 1M count.
3. Land GitHub READMEs + syllabus PDFs; run AI extraction.
4. Build unified + classified models; labeled sample + all tests; quarantine demo.
5. Build the Curator agent, review queue, action log.
6. Build the Streamlit app; share with test users (classmates).
7. README, architecture diagram, test evidence, demo recording.
8. If time allows: saved search preferences (named presets per user, stored in
   `user_search_preferences`, applied as Catalog filters).

Order: Data/AI + DevOps first, then PM + UX.

### Risks
| Risk | Mitigation |
| --- | --- |
| Too little PM/UX data | Stack Exchange pm/ux sites + sampled syllabi |
| Wrong domain assignment | Rules first, AI fallback, accuracy test |
| AI extraction cost | Sampled files only |
| New to dbt/Snowflake | Do setup + staging first; two-domain slice first |
| Time | Two domains still meet all requirements |

---

## Phase 8 — Future iterations backlog (not in the capstone)

Everything raised but not built, so nothing is lost.

### Personalization
- **Saved learner criteria / profiles** — each user stores their criteria; demo
  profiles were an option for the MVP but deferred.
- **Personalized search** driven by saved criteria.
- **User-built recommended source lists**, optionally shared publicly.

### Peer signals
- **Peer recommendations** — bookmarks, ratings, recommendations as ranking signals.
- `fct_resource_signals` model (peer mentions and votes).
- **Stack Overflow / Hacker News mentions** as a peer-recommendation signal.
- Data-quality ideas for this: every rating points to a real resource and learner;
  ratings within range.
- **Peer-backed ranking** in the catalog.

### Community (the moat — keep private)
- Study groups
- Cohorts
- Discussion forums
- Feedback / review requests
- **Cohort-matching agent**: when several learners with matching criteria save the
  same learning path, propose a study group by writing a "cohort invite" task to a
  queue for approval. Needs saved criteria + study-group capability in the app.

### More content and formats
- **YouTube educational videos**: metadata + transcripts (extraction from
  transcripts).
- More course/bootcamp/program sources (Class Central-style listings, edX/Coursera
  datasets on Kaggle, MIT OCW at scale).
- More domains beyond the four.

### More agents
- **Quality watchdog / link-rot monitor**: flag stale, broken, or low-rated resources
  into a maintenance queue.

### Alternative architecture options (kept for later)
- **Velocity route**: stream learner activity events (bookmarks, ratings) with a
  latency target — not chosen for the capstone.
- **Synthetic data**: a smaller real catalog (~10–50K) + 1M+ generated learner
  interactions — not chosen; could be useful for testing personalization later.
- **External Python agent** (e.g., LangGraph) instead of the in-Snowflake procedure.
- **Render deployment** for users outside the Snowflake account.
- **Mermaid diagram** for GitHub rendering of the architecture.

---

## Phase 9 — Decisions after the first notes (Dec 4–19, 2026)

### Public positioning
- **Name:** the product is **learningPath** (renamed from "LearnPath") — same as the
  GitHub repo name.
- **This is the start of a real product**, not only a capstone.
- **Public docs show only the current stage:** a systematic, searchable catalog. All
  community/"isolation to community" wording was removed from the proposal, design
  doc, and user manual. The roadmap lives only in this private file.
- Repo description options (pick one on GitHub):
  - "A searchable, quality-checked catalog of learning resources for Data/AI
    Engineering, DevOps, Product Management, and UX Design. Built on Snowflake, dbt,
    and Cortex AI, with an AI curator agent and a Streamlit app." (recommended)
  - "A curated, searchable catalog of learning resources, built on Snowflake, dbt,
    and Cortex AI."
- Suggested GitHub topics: `snowflake`, `dbt`, `cortex-ai`, `streamlit`,
  `data-engineering`, `ai-agent`, `learning-resources`.

### Scope changes
- **Deadline extended** from Dec 27, 2026 to **January 4, 2027**.
- **Saved search preferences** became a *good to have, if time allows* feature:
  named presets per user (domains, cost, length, format, level, max hours,
  keywords), stored in `user_search_preferences` keyed by Snowflake username,
  applied as Catalog filters. Built only after all required items.
- **`video` format dropped** from the MVP (no video source in scope).
- Proposal note added: **sources and domains are subject to change** as options are
  explored; any replacement must still meet ≥1M records + one unstructured format.

### Design changes (from the consistency review)
- **Two-level quality gate** (see Phase 4): row-level rules quarantine bad records
  without stopping the pipeline; only catalog-level test failures stop the agent.
  Reason: with a single gate, one bad record would have blocked the whole run.
- **Agent location** is "planned, not final": Python stored procedure in Snowflake
  calling Cortex `AI_COMPLETE` is the plan; external Python remains an option.
- Curator decision flow written into `high_level_design.md` §3.6 (flow diagram,
  how it works, example, open points).
- "Quality-checked" means **data quality** (completeness/consistency), not content
  quality. "Low quality" is not yet defined; `REJECT` currently covers off-topic
  items and non-resources. Possible future content signals: stars, recency, source
  reputation, reviewer approvals.

### Instructor feedback (see `proposal_feedback.md`)
Verdict: "very solid track." Main asks:
- Row-count POCs per source/domain; dedup keys per source; contingency for PM/UX.
- Licensing/TOS notes (Stack Exchange CC BY-SA attribution, arXiv terms, GitHub API
  + license) and an Attribution/License section in the README.
- Crisp domain and category definitions (e.g., where MLOps belongs), encoded as dbt
  seeds/enums.
- Bigger labeled sample (150–250 per domain); report accuracy, macro-F1, confusion
  matrix; per-class floor ≥80% plus overall ≥85%; per-field extraction evaluation.
- Suggested thresholds: quarantine < 0.55; trust ≥ 0.80; domain low-confidence max
  score < 0.60; tie margin 0.07. Tune once, then freeze.
- Suggested length cutoffs: short ≤ 20 h; long > 20 h; path > 60 h or multi-course.
- Cross-source dedup: keep separate resources, link via weak key (URL/title).
- Agent idempotency: `resource_version` in `agent_action_log` + uniqueness test.
- Unified schema field list, cost/hours normalization, extra dbt tests (freshness,
  macro-F1), observability KPIs on the Quality & Lineage page.
- Cost guardrails: warehouse sizes, query tagging, budget alerts, token logging.
- Deliverables: repo link, table/ERD list, dbt test names, `labeled_sample.csv`,
  screenshots by Dec 29.
- The proposal's Deliverables section was truncated in the file (a save error); it
  has since been rewritten in full.

### Definitions decided (2026-12-20)
Written into `technical_manual.md` 3.5 and 5.3, and `user_manual.md` 4.1.
- **Length cutoffs (defaults, overridable per domain):** bite ≤ 1 h; short ≤ 5 h;
  long ≤ 20 h; extended ≤ 60 h; path > 60 h. Hours only (not the instructor's
  "or multi-course" rule for path). The length was first called "program"; renamed
  to "extended" because "program" is already a format.
- **Levels:** beginner (how to start), intermediate (practical features), advanced
  (advanced features), pro (what happens under the hood).
- **Extraction confidence:** quarantine < 0.55; trust ≥ 0.80; in between → review.
- **Domains:** a resource in the overlap of two domains is tagged with both (all
  tags equal for search); the highest-scoring domain is recorded as `top_domain`
  (default label, sorting, accuracy measurement). Near ties just get both tags; only
  low confidence goes to review as `CATEGORY_AMBIGUOUS` (the instructor's tie-margin
  rule is dropped). Fast retrieval: `resource_domains` table, one row per resource
  and domain, clustered by domain. Replaces `primary_domain`/`secondary_domains`.
  Tag threshold and low-confidence threshold values still open.
  Also updated in `high_level_design.md` 3.4 and 3.6.

### Tooling decisions
- **Build everything in CoCo** (Snowflake), not Claude Code — avoid learning a second
  tool in a 2-week window. Browser for GitHub; laptop only if large downloads can't
  be done from Snowflake.
- **Git:** personal repo `https://github.com/MahnazAkbariKasten/learningPath`
  (created, empty). API integration **`MANA_GITHUB_INTEGRATION`** created
  (Snowflake GitHub App OAuth, allowed prefix
  `https://github.com/MahnazAkbariKasten`, owned by shared `ALL_USERS_ROLE`).
- Existing workspaces can't be connected to Git, so the project moves to a new
  **Git-connected workspace `learningPath`**; the old workspace
  (`snowflake-ai-bootcamp-capstone-project`) stays as a backup until the move is
  confirmed.
- The Snowflake account is the **shared bootcamp account** (user `MANA`, role
  `ALL_USERS_ROLE`, database `BOOTCAMP`, schema `STUDENT_MANA`, warehouse
  `COMPUTE_WH`). Course Git integrations (`DATAEXPERT_COURSE_GIT`,
  `GITHUB_TOKEN_INTEGRATION_ZACH`) belong to the course and aren't used for this
  repo. Keep code on GitHub in case the bootcamp account is closed.
- **Dedicated schema `BOOTCAMP.LEARNINGPATH`** (2026-12-20) for all project objects,
  instead of `STUDENT_MANA` (which holds lab objects). `ALL_USERS_ROLE` has
  `CREATE SCHEMA` on `BOOTCAMP`. Script: `sql/setup_schema.sql`.
- **First push failed** from the new workspace: the snowflakedb GitHub App was
  *authorized* on my GitHub account but not *installed*. Installing it on the
  `learningPath` repo fixed the push. (Authorizing only lets the app act as me;
  installing gives it access to a specific repo.)
- **Memory:** no account-wide memory (it would leak into other projects). In the
  new workspace, re-create project memory from this file.

---

## Current status and next steps (as of 2026-12-19)

### Done
- Proposal, high-level design, technical manual, user manual, and these notes
  written and cross-checked for consistency.
- Instructor feedback received and reformatted.
- GitHub repo created; Snowflake API integration created.
- Git-connected workspace `learningPath` created; files moved; private notes and
  feedback (now in `developer_resources/`) excluded in `.gitignore`; first push
  succeeded after installing the snowflakedb GitHub App on the repo (see Phase 9).
- Project memory re-created in the new workspace (2026-12-19). Immediate next steps
  1–4 below are done; continue from step 5.

### Not started
- No data loaded, no dbt project, no agent, no app beyond a 5-line demo
  (`python/streamlit_demo.py`).

### Immediate next steps
1. **Create the Git-connected workspace** in Snowsight: Projects » Workspaces »
   From Git repository → URL above, integration `MANA_GITHUB_INTEGRATION`, OAuth.
   (If the empty repo causes a branch error, add a README on GitHub first.)
2. **Copy files** from the old workspace: `docs/` (all) and `python/`. Add a
   `.gitignore` excluding `docs/project_notes.md`. Decide whether
   `proposal_feedback.md` is committed and whether to keep the bootcamp README as
   `docs/capstone_requirements.md`.
3. **Commit & push** from Snowsight (UI only).
4. In the first chat in the new workspace: read this file and save project memory
   (learningPath is a real product; public docs stay roadmap-free).
5. **Work through the instructor feedback**, starting with what blocks building:
   definitions (domains, categories, length cutoffs, levels), thresholds, unified
   schema fields, dedup keys, licensing notes — written into the technical manual.
6. **Row-count POC** per source and domain (also tests whether large downloads can
   be done from Snowflake).
7. Then build: dbt project → staging + 1M proof → extraction → classification +
   labeled sample + tests → agent → Streamlit → evidence and README.

### Daily schedule (hard deadline: January 4, 2027)
Only required items. Build Data/AI + DevOps first; PM + UX only if on track.
Every day counts as a work day (adjust if holidays are off).

| Date | Goal | Done when |
| --- | --- | --- |
| Sun Dec 20 | Row-count POC: can Snowflake download from the internet? Source sizes and dedup keys. Decide the agent runtime | Download route chosen (Snowflake or laptop → stage); runtime chosen |
| Mon Dec 21 | dbt project set up; arXiv + Stack Exchange in raw tables; staging models with dedup | `stg_arxiv`, `stg_stackexchange` built |
| Tue Dec 22 | **Prove ≥ 1M rows**; GitHub READMEs + syllabus PDFs on the stage | Count query ≥ 1,000,000 at the stated grain |
| Wed Dec 23 | Cortex extraction on sampled files; `int_resources_unified` | Extracted fields with `source_file_path` |
| Thu Dec 24 | Domain classification (rules → AI); row-level quarantine rules; catalog tests | `dbt build` green; bad-record demo works |
| Fri Dec 25 | Labeled sample (minimal) + accuracy test | Accuracy test runs and passes ≥ 85% |
| Sat Dec 26 | Curator agent + review queue + action log | All four decision types appear in the log |
| Sun Dec 27 | `run_pipeline` end to end; Streamlit Catalog + Review Queue pages | One command runs ingest → agent |
| Mon Dec 28 | Streamlit Agent Log + Quality & Lineage (field → source PDF); share with test users | App opens for a test user |
| **Tue Dec 29** | **Screenshots to the instructor**; test user completes a review | Screenshots sent |
| Wed Dec 30 | PM + UX domains if on track; otherwise buffer | — |
| Thu Dec 31 | README: setup, `run_pipeline`, `.env` template, source links + attribution, architecture diagram, 1M query + result | README complete |
| Fri Jan 1 | Evidence: dbt test results, quarantine demo, classification metrics, sample agent actions | Evidence in the repo/docs |
| Sat Jan 2 | Demo recording (field traced to its source file, agent actions); final docs | Recording done |
| Sun Jan 3 | Fresh full run and checklist check against `capstone_requirements.md`; buffer | Everything verified |
| **Mon Jan 4** | **Submit** | Submitted |

**Checkpoints (cut scope, never the deadline):**
- End of Dec 22: no 1M proof → add a bigger Stack Exchange slice or more GitHub topics immediately.
- End of Dec 24: `dbt build` not green → stay at two domains for good.
- End of Dec 27: agent not working end to end → simplify it to the two code rules + LLM only, no extras.

### Deferred until we're sure we deliver on time
Instructor tips and nice-to-haves, to do in any spare time (Dec 30 or later).
- Unified schema field list in full (instructor 3.1) and the ERD/table list
- Cost normalization (minor units + raw text) and hours normalization (ranges → one estimate)
- Licensing section beyond basic source links and attribution
- Cross-source weak linking (same URL/title)
- Labeled sample at 150–250 per domain; macro-F1, confusion matrix, per-class ≥ 80% floor
- Per-field extraction evaluation (MAE/MAPE for hours and cost)
- Domain tag threshold and low-confidence threshold tuning (use the instructor's 0.60 until then)
- Per-domain length cutoff overrides (defaults only for now)
- `resource_version` idempotency + uniqueness test (keep `run_id` now)
- Freshness test; macro-F1 dbt test
- Observability KPIs on the Quality & Lineage page
- Cost guardrails: warehouse sizes per stage, query tags, budget alerts, token logging
- Saved search preferences (good to have)

### Open decisions
- [ ] Agent runtime: in-Snowflake procedure vs external Python (instructor wanted
      a choice by Dec 14 — now overdue).
- [x] Commit `proposal_feedback.md` to GitHub or not → **not committed**; kept in
      `developer_resources/` (gitignored).
- [x] Keep the bootcamp README in the repo (as `docs/capstone_requirements.md`) or not
      → **kept** as `docs/capstone_requirements.md`.
- [ ] Final threshold and cutoff values (start from the instructor's defaults).
- [ ] Confirm I can grant app access to test users in the bootcamp account.
- [ ] Verify row counts per source and domain.
*
�Ǡ� 9e501629165f193f9cecc2f40df8ad36
�A
docs/proposal.md�A# learningPath — Capstone Proposal

**Program:** Senior AI Analytics Engineering Boot Camp
**Author:** Mana
**Deadline:** January 4, 2027 (extended from December 27, 2026)
**Route:** High variety

## 1. Problem
Someone who wants to learn a skill has to search many outlets: papers, GitHub repos,
videos, courses, Q&A sites. They check each result against their own criteria (cost,
length, level, format) by hand and hope it fits. The work is slow and inconsistent, and
results from different outlets are hard to compare.

## 2. Proposed solution
**learningPath** is a searchable catalog of learning resources collected from many
outlets and kept in one place. Every resource is:

- **Categorized**: free/paid · short/long/path · text/repo/course/program
- **Assigned a domain**: Data/AI Engineering, DevOps, Product Management, UX Design
- **Quality-checked** by automated data tests
- **Curated** by an AI agent that publishes it, rejects it, or sends it to a person
  for review

The goal is one systematic, searchable place where learners can find and compare
resources by the criteria that matter to them.

## 3. Objectives
1. Combine at least four outlets into one common resource model.
2. Process at least 1,000,000 real source records through dbt.
3. Extract structured details from unstructured files (PDFs, READMEs) with AI.
4. Assign each resource to the right domain, and measure how accurate that is.
5. Block bad records from reaching the agent.
6. Have an agent take logged, reviewable actions.
7. Show it all in a Streamlit app that test users can try.

## 4. Scope

### In scope (capstone)
- Sources: arXiv metadata, Stack Exchange dumps (datascience, devops, pm, ux),
  GitHub repos and READMEs, sampled course syllabus PDFs
- Four domains: Data/AI Engineering, DevOps, Product Management, UX Design
- AI extraction of topic, level, prerequisites, hours, cost, and format, with a
  confidence score
- Domain classification: rules first, AI fallback, checked against a labeled sample
- Two-level quality gate: row-level rules quarantine failing records; dbt tests on
  the clean catalog must pass before the agent runs
- Curator agent with four actions and a full action log
- Streamlit app: Catalog, Review Queue, Agent Log, Quality & Lineage

> **Note:** The data sources and domain areas listed above are subject to change as
> I explore more options. Any replacement will still meet the bootcamp requirements
> (at least 1,000,000 source records and at least one unstructured format).

### Good to have (if time allows)
**Saved search preferences.** A user can save their catalog search criteria and
reuse them instead of setting filters every time.
- Saved criteria: domains, cost (free/paid), length (short/long/path), format,
  level, maximum hours, keywords
- One or more named presets per user (e.g., "Free DevOps repos, beginner")
- Loading a preset applies its filters to the Catalog page; a default preset can
  load automatically
- Storage: a `user_search_preferences` table keyed by the Snowflake username
  (`preference_id`, `user_name`, `preset_name`, `criteria` JSON, `is_default`,
  `updated_at`)
- dbt/data tests: unique preset name per user; criteria values from the accepted
  lists
- Built only after every required item is done; it doesn't change the pipeline or
  the agent

### Out of scope (future iterations)
- Video transcripts
- More domains and sources

## 5. How the bootcamp requirements are met
| Requirement | How learningPath meets it |
| --- | --- |
| Snowflake + dbt | Raw data in Snowflake; dbt staging → intermediate → marts |
| ≥ 1M rows | arXiv, Stack Exchange, and GitHub records counted in staging; grain: one row per source resource record, deduplicated, before joins |
| Data quality | Key tests, accepted values, "free means no price", "short means limited hours", extraction confidence threshold, classification accuracy ≥ 85% |
| Bad-record demo | A syllabus marked "free" with a $499 price fails a row-level rule, is quarantined, and never reaches the agent, while the rest of the pipeline runs |
| Agentic action | Curator writes `PUBLISH`, `REJECT`, `ROUTE_TO_REVIEW`, or `CATEGORY_AMBIGUOUS` to Snowflake tables; logs evidence, decision, action, and outcome |
| Frontend | Streamlit in Snowflake app with results, last refresh time, and the agent's action history |
| Variety | Fields extracted from PDFs and READMEs feed the catalog and the agent; each field can be traced to its source file |

## 6. Solution overview
1. **Ingest:** Python loaders put the sources into Snowflake raw tables and a file stage.
2. **Extract:** Cortex AI functions turn PDFs and READMEs into structured fields.
3. **Transform:** dbt combines the sources into one schema, assigns domains, and
   builds the catalog.
4. **Test:** records that fail a row-level rule are quarantined; dbt tests on the
   clean catalog must pass before the agent runs.
5. **Act:** the Curator agent decides, writes its action, and logs it.
6. **Review:** people browse the catalog and resolve review tasks in Streamlit.

The architecture and component details are in
[high_level_design.md](high_level_design.md).

## 7. Technology
| Area | Choice |
| --- | --- |
| Data platform | Snowflake (`BOOTCAMP.LEARNINGPATH`) |
| Transformation and tests | dbt |
| AI | Snowflake Cortex AI functions |
| Agent | Python (planned: stored procedure in Snowflake; final choice still open) |
| Frontend | Streamlit in Snowflake |

## 8. Milestones
1. Confirm source sizes per domain; set up Snowflake objects and the dbt project.
2. Land arXiv and Stack Exchange data; build staging models; prove the 1M-row count.
3. Land GitHub READMEs and syllabus PDFs; run AI extraction.
4. Build the unified and classified models; add the labeled sample and all tests;
   run the quarantine demo.
5. Build the Curator agent, review queue, and action log.
6. Build the Streamlit app; share it with test users.
7. Finish the README, architecture diagram, test evidence, and demo recording.
8. *If time allows:* saved search preferences.

Data/AI and DevOps are built end to end first; PM and UX are added after.

## 9. Risks and mitigations
| Risk | Mitigation |
| --- | --- |
| Too little PM and UX data | Stack Exchange pm and ux sites, plus sampled syllabi |
| Wrong domain assignments | Rules first, AI fallback, and an accuracy test with a threshold |
| AI cost | Run extraction only on sampled files |
| New to dbt and Snowflake | Small first slice (two domains), then expand |
| Not enough time | Two domains still meet every requirement |

## 10. Success criteria
- [ ] Count query shows ≥ 1,000,000 source records at the stated grain
- [ ] `dbt build` passes; the bad-record demo shows quarantine working
- [ ] Classification accuracy ≥ 85% against the labeled sample
- [ ] Agent action log shows all four decision types, with evidence
- [ ] An extracted field can be traced to its source PDF in the app
- [ ] At least one test user has used the app and completed a review

## 11. Deliverables
Submitted by January 4, 2027.

### Code (GitHub repository)
- Pipeline, dbt, agent, and Streamlit app code
- README with:
  - Setup and run instructions, including `run_pipeline`
  - Environment variables and a sample `.env` template (no real credentials)
  - Data source links and an **Attribution/License** section
  - Architecture diagram
- A minimal `labeled_sample.csv` committed as a dbt seed

### Documentation
- This proposal
- High-level design
- Technical manual, including:
  - Table/ERD list: schemas, key fields, and accepted-value lists
  - dbt test names, and a description of the custom classification test with its
    expected assertions
- User manual

### Evidence
- Row-count queries and results per source and domain, plus the total, at the stated
  grain
- dbt test results from a passing run
- Bad-record demo: the failing rule, the quarantine row, and no agent action for it
- Classification metrics from the labeled sample
- Sample agent actions with evidence and outcome, visible in the app and the
  action log

### Demo
- Screenshots or a short recording of the Streamlit app by December 29, 2026
- Final demo recording: an extracted field traced back to its source file, and the
  agent's actions
- App access: a link for reviewers or, if it requires login, screenshots included in
  the submission*
�Ǡ� 6b3d7fef5d928da734b34834f4ea01a9
�X
docs/technical_manual.md�W# learningPath — Technical Manual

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
*
�Ǡ� ff715c319db5211cadfdb8d87e3f480c
�2
docs/capstone_requirements.md�2# Snowflake + dbt boot camp capstone

**Due: December 27, 2026 at 11:59 PM Pacific time**

Choose one of the five projects below (or make your own project). Build a Snowflake and dbt pipeline that processes at least one million rows, checks the data, and hands validated results to an agent that takes an action. Build a frontend so a reviewer can see the results and what the agent did.

## Requirements

| Requirement | What to build and show |
| --- | --- |
| Snowflake + dbt | Land your source data in Snowflake. Use dbt to clean it and build the models that feed the app and agent. Include instructions for running the pipeline. |
| At least 1,000,000 rows | Process at least one million input records through a dbt transformation. Include a Snowflake count query and its result at a stated grain (for example, one row per trip). Aggregated output can be smaller. Don't count copies of the same records or rows added by a join. |
| Data quality | Add dbt tests for key integrity and a rule specific to your data. Show a passing run, then demonstrate how a bad record is rejected, quarantined, or prevented from triggering the agent. |
| Agentic action | After the quality checks pass for the data the agent will use, have the agent inspect a result, decide what to do, and execute at least one action: for example, create a sandbox ticket or write a task to a Snowflake review queue. A summary or recommendation alone doesn't count. Log the evidence, decision, action, and outcome. |
| Frontend | Build a working Streamlit app or deploy a web app on Render. Show pipeline results, when the data last refreshed, and the agent's action history. Include an app link or local run instructions. |
| High variety **or** high velocity | For **variety**, combine structured records with at least one unstructured format such as PDFs, images, or video. Extract information from those files and use it in a model, the app, or an agent decision. For **velocity**, ingest a live feed or continuously replay timestamped events as they arrive at your pipeline. Declare a latency target and show measured time from event emission to app visibility. A one-time historical load doesn't demonstrate velocity. |

For the velocity route, the million rows can include a historical backfill. Demonstrate the ongoing feed separately. For the variety route, you don't need a million files; structured records can supply the volume. Keep external actions in a sandbox or behind human approval, and don't commit credentials or private data.

## Five project ideas

### 1. NYC taxi demand monitor · High velocity

Use [NYC TLC trip records](https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page). Load enough monthly files to cross one million trips, then replay a separate slice as timestamped events. Use incremental dbt models to track pickups by zone and time window.

Test for duplicate trip keys and drop-offs before pickups. In Streamlit, show a zone map and the most recent windows. When a surge appears, have the agent check whether late arrivals explain it, then either write a dispatch review task with the affected zone and time window or log why it held off.

### 2. Wikimedia edit activity monitor · High velocity

Backfill at least one million edit events from [Wikimedia dumps](https://dumps.wikimedia.org/) for one or more projects. Use [Wikimedia EventStreams](https://wikitech.wikimedia.org/wiki/Event_Platform/EventStreams) for the live demo. Normalize both sources into a common schema and track edit activity by page and project.

Test event key uniqueness and required page and timestamp fields. In the frontend, plot rolling edit counts and let reviewers drill into a burst. Have the agent distinguish a broad increase in activity from a burst concentrated on one page, then open a sandbox review ticket for a concentrated burst. Use the ticket to request review, not label edits as vandalism.

### 3. Invoice reconciliation desk · High variety

Generate at least one million purchase order and invoice line records across a synthetic procurement dataset. Render a sample of invoices as PDFs. Extract invoice numbers, amounts, and page references from those PDFs, then join the extracted values to the structured records in dbt.

Check for duplicate invoice lines, missing purchase orders, and mismatches between line sums and invoice totals. In the frontend, show the exceptions beside the source PDF. Have the agent check the available evidence and open either a discrepancy review task or a document verification task when the extraction is uncertain.

### 4. Retail returns review · High variety

Generate at least one million order-line and return records, and attach product or package photos to a sample of returns. Extract visible attributes such as packaging condition and join them to the return reasons and product records.

Test that every return maps to an order line and that cumulative returned quantities don't exceed purchased quantities. Build a review queue with the photo and order history side by side. Have the agent route cases with conflicting photo and return evidence to a manual review queue. Leave refund decisions to a person.

### 5. Cold-chain temperature monitor · High velocity

Generate at least one million timestamped temperature readings from simulated sensors across several refrigerators. Stream a subset continuously during the demo and use dbt to calculate time outside each unit's configured range.

Test reading uniqueness, sensor IDs, and units. Display temperature history and open incidents by unit. Have the agent compare recent readings with sensor freshness and choose between creating a temperature incident for a sustained excursion and creating a sensor investigation task for a stale feed.

## What to submit

Submit a link to your GitHub repository by the deadline. Include:

- [ ] Pipeline, dbt, agent, and frontend code, with setup and run instructions.
- [ ] Data source links or generator instructions, an architecture diagram, and the Snowflake query and result that prove the million-row count.
- [ ] dbt test results and evidence of what happens when a quality check fails.
- [ ] A sample agent action with its evidence and outcome visible in the app or action log.
- [ ] A demo showing the app and your chosen data route: trace an extracted field back to its source file, or show new events arriving and report the measured latency.
*
���� 4a3920678f04f0bfcb6f4a887a95145c
�
	README.md�# learningPath
A searchable, quality-checked catalog of learning resources for Data/AI Engineering, DevOps, Product Management, and UX Design. Built on Snowflake, dbt, and Cortex AI, with an AI curator agent and a Streamlit app.
*
�� 3ec800e431cf66fe6a3aa6b292aa35db
�l
docs/high_level_design.md�k# learningPath — High-Level Design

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
| ≥ 1,000,000 rows | Broad source datasets (arXiv, Stack Exchange, GitHub) landed raw; counted in staging at the grain **one row per source resource record**, after dedup and before joins |
| Data quality | Key tests, accepted values, data-specific rules, classification-accuracy test; failures quarantined |
| Agentic action | Curator agent publishes, rejects, or writes review tasks; every run logged |
| Frontend | Streamlit in Snowflake app |
| Variety | Cortex AI extracts fields from syllabus PDFs and READMEs; fields traceable to the source file |

## 2. Architecture diagram

```
SOURCES
  arXiv (JSON) | Stack Exchange | GitHub + READMEs | Syllabi (PDF)
        |
        v
[1] INGESTION  (Python loaders)
    files -> Snowflake stage -> COPY INTO raw tables
        |
        v
[2] RAW LAYER  (Snowflake)
    raw_arxiv, raw_stackexchange, raw_github, @docs_stage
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
    row rules (in models): fail -> quarantine_resources
                           pass -> dim_resource_catalog
    dbt tests (keys, accuracy): fail -> pipeline stops
        |
        v
[6] CURATOR AGENT  (Python + Cortex LLM)
    PUBLISH            -> catalog_published
    ROUTE_TO_REVIEW    -> review_queue
    CATEGORY_AMBIGUOUS -> review_queue
    REJECT             -> catalog_rejected
    every decision     -> agent_action_log
        |
        v
[7] STREAMLIT APP
    Catalog | Review Queue | Agent Log | Quality & Lineage
    reviewer approve/reject -> written back to review_queue
```

Orchestration: `run_pipeline` runs boxes 1 → 6 in order (manually or as a
scheduled task). Box 7, the app, reads the results and isn't part of the run. The
6-step list in section 4 follows the same order.

## 3. Components

### 3.1 Sources
| Source | Format | Domains covered | Role |
| --- | --- | --- | --- |
| arXiv metadata (`cs.DB`, `cs.LG`, `cs.AI`, `cs.SE`, `cs.HC`) | Structured JSON | Data/AI, some DevOps, UX | Main volume source |
| Stack Exchange dumps (datascience, devops, pm, ux sites) | Structured + text | All four | Volume + links to resources |
| GitHub repos + READMEs | Semi-structured + markdown | Data/AI, DevOps, UX | Repos and tutorials |
| Course syllabi PDFs (sampled per domain) | Unstructured | All four | Courses, bootcamps, programs |

Exact row counts per source and domain still need checking before building.

> **Note:** The data sources and domain areas are subject to change as more options
> are explored. Any replacement will still meet the bootcamp requirements (at least
> 1,000,000 source records and at least one unstructured format).

### 3.2 Ingestion
Python loaders download each source and load it into a Snowflake stage. Structured
files are loaded with `COPY INTO` raw tables. PDFs and READMEs stay as files on
`@docs_stage`.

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
  `quarantine_resources` (failed records).
- **Seed**: `labeled_sample.csv`, about 50 hand-labeled resources per domain.

### 3.5 Data quality gate
Quality is checked at two levels, so one bad record doesn't stop the whole pipeline.

**Row-level rules (in the dbt models).** Each record is checked as it is built.
Records that fail go to `quarantine_resources` with the rule they failed; the rest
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

Demo case: a syllabus that says "free" but lists a $499 price fails a row-level rule,
lands in quarantine, and never reaches the agent, while the rest of the pipeline and
the agent run as usual.

### 3.6 Curator agent
The agent reads only resources that passed the tests, weighs the evidence (extracted
metadata, domain confidence, source), and takes one action:

| Decision | Action |
| --- | --- |
| `PUBLISH` | Insert into `catalog_published` |
| `ROUTE_TO_REVIEW` | Insert a task into `review_queue` (uncertain extraction) |
| `CATEGORY_AMBIGUOUS` | Insert a task into `review_queue` (low domain confidence) |
| `REJECT` | Insert into `catalog_rejected` with a reason |

Every decision is written to `agent_action_log` with the evidence, decision, action,
outcome, and timestamp. Planned implementation: a Python stored procedure in
Snowflake that calls Cortex `AI_COMPLETE`, run right after `dbt build`. Moving the
logic to an external Python script later wouldn't change any tables.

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
  source, quality status
        |
        v
Rule 1: domain confidence low (no domain scores well)?
  yes -> CATEGORY_AMBIGUOUS -> review_queue task
  no  |
      v
Rule 2: extraction confidence borderline?
  yes -> ROUTE_TO_REVIEW -> review_queue task
  no  |
      v
LLM judgment (Cortex AI_COMPLETE, structured output)
  relevant + consistent       -> PUBLISH -> catalog_published
  off-topic / not a resource  -> REJECT  -> catalog_rejected
  unparseable output          -> ROUTE_TO_REVIEW (never publish)
        |
        v
Log every decision -> agent_action_log
  (run_id, resource_id, evidence JSON, decision,
   action, outcome, created_at)
        |
        v
Human review (Streamlit Review Queue)
  approve / reject (+ pick domain if ambiguous)
  -> outcome written back to the log
```

#### How it works
- **Trigger:** runs as the last step of `run_pipeline`, only after `dbt build`
  succeeds. Each run gets a `run_id`.
- **Input:** only rows that passed the tests and are new or changed since the last
  run, so no resource is decided twice.
- **Rules before the LLM:** the two confidence rules are code, applied in order, so
  routine cases are predictable and easy to explain. The LLM only sees what's left,
  which also keeps the number of calls down.
- **Safe default:** the LLM must return a decision from the allowed list plus a
  reason. If its output can't be parsed, the resource goes to review and is never
  published.
- **Actions stay in Snowflake:** every action is a table write; nothing goes outside.
- **Human in the loop:** reviewer decisions become the task's outcome. Reviewer
  overrides show where the agent's rules or thresholds need tuning.

#### Example
A GitHub repo "k8s-design-patterns" has domain scores DevOps 0.52 / UX 0.48 and
extraction confidence 0.91. No domain reaches the low-confidence threshold, so Rule 1 fires →
`CATEGORY_AMBIGUOUS` →
review task #341 with both candidate domains → a reviewer approves it as DevOps → it
is published, and the log shows every step.

#### Open points
- The tag threshold and the low-confidence threshold for domains still need values;
  tune them against the labeled sample. (Extraction cutoffs are set: see the
  technical manual 5.3.)
- "Low quality" isn't defined yet; for now `REJECT` covers off-topic items and
  things that aren't learning resources.

### 3.7 Streamlit app
A Streamlit in Snowflake app with four pages: Catalog, Review Queue, Agent Log, and
Quality & Lineage. Reviewer decisions are written back to `review_queue` with the
reviewer's username, which keeps a person in the loop.

As the bootcamp requires, the app shows the pipeline results (the catalog and
quality results), **when the data was last refreshed**, and the **agent's action
history** (the Agent Log page).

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
4. **Test**: records that fail a row-level rule are quarantined; catalog-level dbt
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
| Two-level quality gate | A bad record is quarantined without stopping the pipeline; only catalog-level failures stop the agent |
| Agent runs inside Snowflake (planned, not final) | No credentials or extra infrastructure for a first build; external Python is still an option |
| Streamlit in Snowflake | Lowest-effort frontend; can be shared with test users in the same account |

## 6. Risks
| Risk | Mitigation |
| --- | --- |
| Too little PM and UX data | Stack Exchange pm and ux sites + sampled syllabi |
| Inaccurate domain filtering | Rules first, AI fallback, accuracy test with a threshold |
| AI extraction cost | Run extraction on sampled files only |
| New to dbt and Snowflake | Build Data/AI + DevOps end to end first, then add PM and UX |
| Not enough time | Two domains still meet every requirement |
*
���� c38027ffef48b2087d788bbb9467868f
�
docs/user_manual.md�# learningPath — User Manual

> Status: describes the planned app. Screens and labels may change as the app is built.

## 1. What learningPath is
learningPath is one place to find learning resources (papers, repos, courses, bootcamps,
programs) for four areas:

- Data/AI Engineering
- DevOps
- Product Management
- UX Design

Resources come from several outlets. Each one is categorized, checked for quality, and
reviewed by an AI Curator before it's published. When the Curator isn't sure, a person
reviews the resource.

## 2. Who it's for
| User | What they do |
| --- | --- |
| **Learner** | Searches and filters the catalog |
| **Reviewer** | Approves or rejects resources the Curator flagged |
| **Evaluator** (bootcamp reviewer) | Checks the pipeline results, the agent history, and data quality |

## 3. Getting access
1. Get the app-viewer link from the app owner.
2. Sign in with your Snowflake account in the same bootcamp account.
3. If you see an access error, ask the owner to grant your role access to the app.

## 4. Pages

### 4.1 Catalog
Find learning resources.

- **Search** by keyword in the title or description.
- **Filter** by:
  - Domain: Data/AI, DevOps, PM, UX. A resource that belongs to more than one
    domain is tagged with each and shows up under each.
  - Cost: free / paid
  - Length: bite (up to 1 h) / short (up to 5 h) / long (up to 20 h) /
    extended (up to 60 h) / path (over 60 h)
  - Format: text / repo / course / program
  - Level: beginner (how to start) / intermediate (practical features) /
    advanced (advanced features) / pro (what happens under the hood)
- Each result shows the title, link, source, domain, categories, and the level and
  estimated hours when available.
- Only resources the Curator published (or a reviewer approved) appear here.

### 4.2 Review Queue
For reviewers. It lists resources the Curator flagged instead of publishing.

| Reason | What it means |
| --- | --- |
| `ROUTE_TO_REVIEW` | Extracted details (cost, hours, level) may be wrong |
| `CATEGORY_AMBIGUOUS` | The system isn't confident which domain the resource belongs to |

To review a resource:
1. Open the task to see the resource, the Curator's evidence, and the source file.
2. Click **Approve** to publish it, or **Reject** to remove it.
3. Your decision and username are saved.

### 4.3 Agent Log
The history of every Curator decision:
- When it ran
- The resource it looked at
- The evidence it used
- Its decision (publish / review / ambiguous / reject)
- The action it took and the outcome

Use it to understand why a resource was or wasn't published.

### 4.4 Quality & Lineage
- **Last refreshed:** when the data was last loaded.
- **Test results:** the latest data quality checks and how many records were
  quarantined.
- **Classification accuracy:** how often resources land in the right domain, per
  domain, compared with a hand-labeled sample.
- **Trace a field:** pick a resource and see each extracted field next to the source
  PDF or README it came from.

## 5. FAQ
**Why can't I find a resource I know exists?**
It may not be in the sources yet, it may have failed a quality check, or it may be
waiting in the Review Queue.

**Why was a resource rejected?**
Open the Agent Log and find the resource. The reason is in the decision row.

**Is the price or length always correct?**
Details from PDFs and READMEs are extracted by AI. Uncertain cases go to review, but
errors are possible. Always check the original link.

**Can I save my search preferences?**
Not yet. Saved search presets are planned and may be added if time allows.
*
���� 3df4499fe7d908b1a8354c85fb2d4e5e
�O
(developer_resources/proposal_feedback.md�N# Instructor Feedback on the learningPath Proposal

> Hi Mana — thanks for a clear, thoughtfully scoped proposal. You've identified a real
> pain point, mapped it to a tractable MVP, and aligned your design to the boot camp
> requirements. Below is concise, actionable feedback to help you de-risk delivery by
> the **January 4, 2027** deadline.

---

## 1. What's strong

| Area | Feedback |
| --- | --- |
| Problem and value | Well-motivated learner problem with a practical, comparative catalog as the solution |
| Requirements coverage | Snowflake + dbt, ≥1M rows (counted at a precise grain), variety via PDF/README extraction, agentic decisioning, Streamlit app, and explicit success criteria |
| Architecture | Clean, linear flow with two-level quality gates, rules→AI for classification, and human-in-the-loop review |
| Operability | Clear quarantine demo, agent action log, and "only run agent after dbt passes" control |
| Risks | Realistic risks with reasonable mitigations |

---

## 2. Top risks to address now (with concrete next steps)

### 2.1 Hitting ≥1,000,000 rows with time/cost control
- **Action:** By **December 8**, run quick row-count POCs for each source in Snowflake
  staging and log counts by domain and source.
- Confirm the "one row per source resource record" grain and the dedup applied per
  source (e.g., arXiv id, Stack Exchange post id, GitHub repo `full_name`).
- **Contingency:** if PM/UX are light, pre-commit a larger Stack Exchange slice or
  additional GitHub topics to guarantee the million.

### 2.2 Licensing and TOS compliance (must be explicit in repo/docs)
- **Action:** Document source licenses and access methods:

  | Source | Requirement |
  | --- | --- |
  | Stack Exchange dumps | CC BY-SA; keep attribution fields and note share-alike implications |
  | arXiv | Follow API/metadata terms and rate limits |
  | GitHub | Prefer the official API, capture repo license info, and store only metadata you're permitted to persist |

- Add an **"Attribution/License"** section to the README and propagate minimal
  necessary text in the catalog.

### 2.3 Domain and category semantics (prevent silent label drift)
- **Action:** Publish crisp definitions:
  - **Domains:** decision rules and boundary examples (e.g., does MLOps live under
    Data/AI Eng or DevOps?).
  - **Categories:** free/paid; short/long/path with numeric hours cutoffs;
    text/repo/course/program with examples.
- Encode these definitions as dbt seeds/enums and test accepted values.

### 2.4 Classification and extraction evaluation plan
*Make accuracy measurable, not just a single threshold.*
- **Labeled sample size:** 50 per domain is likely too small. Target **150–250 per
  domain** (stratified by source) so you can report macro/micro accuracy and
  per-class precision/recall.
- **Metrics:** report accuracy, macro-F1, and a per-class confusion matrix; require a
  **per-class floor (e.g., ≥80%)** in addition to overall ≥85%.
- **Extraction:** evaluate per field (level, hours, cost, format, prerequisites). For
  numeric fields (hours, cost), allow tolerance bands and report MAE/MAPE where
  relevant.

### 2.5 Concrete thresholds for gates and the agent
Proposed initial values to tune:

| Threshold | Value | Effect |
| --- | --- | --- |
| Extraction quarantine cutoff | < 0.55 | Quarantined |
| Extraction trust level | ≥ 0.80 | Publishable if everything else passes |
| Domain low-confidence | max score < 0.60 | `CATEGORY_AMBIGUOUS` |
| Tie margin | top two within 0.07 | `CATEGORY_AMBIGUOUS` |

- Commit to a **single tuning pass** using the labeled set by **December 18**, then
  freeze thresholds for the demo.

### 2.6 Deduplication and entity linking across sources
- **Action:** Define source-specific keys and a cross-source dedup policy:
  - **Within-source:** strict keys (arXiv id; Stack Exchange post id; GitHub
    owner/repo).
  - **Cross-source:** keep them as separate resources, but link via a weak key if
    the same URL/title appears; surface the linkage in lineage for transparency.

### 2.7 Agent determinism and idempotency
- **Action:** Document input filtering (only new/changed rows since the last run) and
  include `run_id` and `resource_version` in `agent_action_log`.
- Add a uniqueness test to prevent double decisions for the same `resource_version`.
- Define "unparseable LLM output" handling explicitly: always route to review; never
  publish.

### 2.8 Streamlit UX essentials for the demo
- **Must-haves:**
  - Fast keyword search
  - Domain/category/format filters
  - Sort by freshness and confidence
  - Last refresh time
  - Resource lineage to source file
  - One-click reviewer actions with audit trail
- **Nice-to-haves if time:**
  - Saved presets (already scoped)
  - A small "Quality & Lineage" vignette showing a quarantined record with the
    failing rule

### 2.9 Cost and performance guardrails
- **Action:** Choose warehouse sizes per stage, turn on query tagging, and set budget
  alerts.
- For Cortex usage, cap extraction to sampled PDFs/READMEs and log token counts per
  run.

### 2.10 Deliverables and reproducibility
Your "Deliverables" section is truncated ("Docs: this propo…"). Please include:
- GitHub repo link with a clear README (setup, `run_pipeline`, environment variables,
  sample `.env` template)
- Table/ERD list (schemas, key fields, and accepted value enums)
- Example dbt test names, plus the custom classification test description and
  expected assertions
- A minimal `labeled_sample.csv` committed to the repo (even if you expand it later)
- Screenshots or a short Loom/GIF of the Streamlit app by **December 29, 2026**

---

## 3. Concrete design nits and suggested improvements

### 3.1 Unified schema fields to finalize now
`resource_id`, `source`, `source_record_id`, `title`, `description`, `url`,
`domain_primary`, `domain_secondary` (array), `domain_confidence`, `category`
(free/paid, short/long/path, format), `level`, `hours_est`, `cost_amount`,
`cost_currency`, `is_free`, `topics` (array), `prerequisites` (array),
`extraction_confidence`, `source_file_path`, `created_at`, `updated_at`

### 3.2 Normalization
- **Cost:** store numeric in minor units plus the raw text; derive `is_free` via a
  rule, not a user-provided flag.
- **Hours:** normalize ranges to a single estimate and keep the raw value for lineage.

### 3.3 dbt tests to add
| Test | What it checks |
| --- | --- |
| Uniqueness | `(source, source_record_id)`, and `resource_id` in each mart |
| Accepted values | Categories, domains, levels, formats |
| Gate check | Zero overlap between quarantine and catalog |
| Freshness | Sources landed within an expected recency window for the demo data |
| Custom | Classification metrics computed from the labeled sample; fail if macro-F1 < threshold |

### 3.4 Observability
- Emit per-run volumes, quarantine rate, publish vs review vs reject counts, and top
  failing rules.
- Expose these KPIs on the "Quality & Lineage" page.

---

## 4. Suggested numeric defaults (tune once, then freeze)

| Item | Default |
| --- | --- |
| Short | ≤ 20 hours |
| Long | > 20 hours |
| Path | Curated sequence > 60 hours, or a multi-course program |
| Levels | Beginner / intermediate / advanced, with rubric examples in the README |
| Borderline extraction | 0.55–0.80 goes to review; ≥ 0.80 can be published if other checks pass |

---

## 5. Proposed mini-timeline
From Friday, December 4, 2026 to Monday, January 4, 2027.

| Dates | Work |
| --- | --- |
| Dec 4–8 | Source row-count POCs; finalize schemas/enums/definitions; licensing notes; initial dbt project skeleton; draft thresholds |
| Dec 9–13 | Land arXiv + Stack Exchange into raw/staging; prove ≥1M rows; basic marts; quarantine rules; baseline dbt tests green |
| Dec 14–18 | Land GitHub + docs stage; run Cortex extraction on sampled PDFs/READMEs; build unified model; first classification rules; assemble labeled sample ≥600 items; tune thresholds; implement custom classification test |
| Dec 19–23 | Implement agent (stored procedure or external script — **choose by Dec 14**); action log; review queue; idempotency tests; end-to-end dry run |
| Dec 24–27 | Streamlit pages (Catalog, Review, Agent Log, Quality & Lineage); performance polish; demo dataset freeze |
| Dec 28–29 | Test-user session; capture feedback; screenshots/short demo recording |
| Dec 30–Jan 2 | Final documentation, README, diagrams, evidence; contingency buffer |
| Jan 3–4 | Final verification and submission |

---

## 6. Open questions to resolve (include in your next update)

1. **Agent runtime:** final choice and rationale — in-database Python stored
   procedure vs external agent runner. If external, how will credentials and network
   access be handled?
2. **Accepted values:** the exact lists (domains, levels, formats) and any synonym
   mapping applied during extraction.
3. **Numeric definitions:** short/long/path, the tie margin, and the confidence
   thresholds used at demo time.
4. **Labeling:** target labeled sample size per domain, labeling rubric, and an
   inter-annotator agreement plan (if more than one annotator).
5. **Row-count evidence:** simple `SELECT COUNT(*)` queries per source/domain at the
   chosen grain.
6. **Cortex limits:** any hard limits on Cortex usage per run (budget guardrails).
7. **Links:** GitHub repository and, if available, a deployed Snowflake/Streamlit app
   or screenshots. If links are private or require login, make them public or paste
   content/screens into the submission.

---

## 7. Items the reviewer couldn't verify
- No repository or app links were received. Share public URLs or include key
  artifacts directly (schema, example models, screenshots).
- The Deliverables section appears truncated; include the full list and confirm what
  will be submitted on Jan 4, 2027.

---

## 8. Verdict
You're on a very solid track. If you lock down the semantics, thresholds, labeled
evaluation, and basic licensing notes, you should be able to deliver a compelling,
measurable MVP that meets all boot camp requirements.
*
���� d718cf23cac74ba38250900ee1abc41d
�E
ingestion/poc_source_sizes.sql�DBOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES/*
================================================================================
  learningPath | Row-count proof of concept (POC)
================================================================================
  Purpose : Before loading anything, ask each source how many records it has,
            and confirm Snowflake can reach each full-load route.
  Run     : After sql/setup_schema.sql and sql/setup_external_access.sql.
            Takes about 2 minutes (pauses respect the sources' rate limits).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.3 (Million-row proof)

  Output  : One row per source item and metric:
              source | item | domain | metric | value | status
            status = 'ok', or the error message when a request failed.

  Note    : These are totals reported by the sources, not the deliverable.
            The 1M proof is the count taken in dbt staging after dedup.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES()
    RETURNS TABLE (
        source STRING,
        item   STRING,
        domain STRING,
        metric STRING,
        value  NUMBER,
        status STRING
    )
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python', 'requests')
    EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
    HANDLER = 'main'
    COMMENT = 'learningPath: row-count POC - source totals and route checks'
AS
$$
"""Report record totals per source and domain, and check each download route."""

import time
import xml.etree.ElementTree as ET
from typing import Callable, List, Optional, Tuple

import requests
from snowflake.snowpark import DataFrame, Session
from snowflake.snowpark.types import LongType, StringType, StructField, StructType

# ------------------------------------------------------------------------------
# Configuration: which source items count toward which domain
# ------------------------------------------------------------------------------
ARXIV_CATEGORIES = {
    "cs.DB": "Data/AI",   # Databases
    "cs.LG": "Data/AI",   # Machine Learning
    "cs.AI": "Data/AI",   # Artificial Intelligence
    "cs.SE": "DevOps",    # Software Engineering
    "cs.HC": "UX",        # Human-Computer Interaction
}

STACKEXCHANGE_SITES = {
    "datascience": "Data/AI",
    "devops": "DevOps",
    "pm": "PM",
    "ux": "UX",
}

GITHUB_TOPICS = {
    "dbt": "Data/AI",
    "data-engineering": "Data/AI",
    "machine-learning": "Data/AI",
    "mlops": "Data/AI",
    "devops": "DevOps",
    "kubernetes": "DevOps",
    "terraform": "DevOps",
    "product-management": "PM",
    "ux": "UX",
    "ux-design": "UX",
}

HTTP_HEADERS = {"User-Agent": "learningPath-source-poc"}
HTTP_TIMEOUT_SECONDS = 120

ARXIV_PAUSE_SECONDS = 3    # arXiv asks clients to wait 3 s between requests
GITHUB_PAUSE_SECONDS = 7   # unauthenticated GitHub search: 10 requests/minute

RESULT_SCHEMA = StructType([
    StructField("SOURCE", StringType()),
    StructField("ITEM", StringType()),
    StructField("DOMAIN", StringType()),
    StructField("METRIC", StringType()),
    StructField("VALUE", LongType()),
    StructField("STATUS", StringType()),
])

ResultRow = Tuple[str, str, str, str, Optional[int], str]


# ------------------------------------------------------------------------------
# Source requests: each returns one integer total, or raises on failure
# ------------------------------------------------------------------------------
def arxiv_category_total(category: str) -> int:
    """Number of arXiv papers listed in one category (search API)."""
    response = requests.get(
        "https://export.arxiv.org/api/query",
        # max_results=1: a request with 0 returned HTTP 500 in testing
        params={"search_query": f"cat:{category}", "max_results": 1},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    namespace = {"opensearch": "http://a9.com/-/spec/opensearch/1.1/"}
    root = ET.fromstring(response.content)
    return int(root.find("opensearch:totalResults", namespace).text)


def arxiv_oai_cs_total() -> int:
    """Size of the arXiv 'cs' set in the OAI-PMH feed (the full-load route).

    The first page of a harvest carries a resumption token whose
    completeListSize attribute is the total number of records in the set.
    """
    response = requests.get(
        "https://oaipmh.arxiv.org/oai",
        params={"verb": "ListRecords", "set": "cs", "metadataPrefix": "arXiv"},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    namespace = {"oai": "http://www.openarchives.org/OAI/2.0/"}
    token = ET.fromstring(response.content).find(".//oai:resumptionToken", namespace)
    return int(token.attrib["completeListSize"])


def stackexchange_site_totals(site: str) -> dict:
    """Question and answer totals for one Stack Exchange site."""
    response = requests.get(
        "https://api.stackexchange.com/2.3/info",
        params={"site": site},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    return response.json()["items"][0]


def stackexchange_dump_bytes(site: str) -> int:
    """Size of the site's data dump file; also proves the download is reachable."""
    response = requests.head(
        f"https://archive.org/download/stackexchange/{site}.stackexchange.com.7z",
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
        allow_redirects=True,
    )
    response.raise_for_status()
    return int(response.headers["Content-Length"])


def github_topic_total(topic: str) -> int:
    """Number of public GitHub repositories tagged with one topic."""
    response = requests.get(
        "https://api.github.com/search/repositories",
        params={"q": f"topic:{topic}", "per_page": 1},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    return int(response.json()["total_count"])


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------
def measure(source: str, item: str, domain: str, metric: str,
            request: Callable[[], int]) -> ResultRow:
    """Run one request and return a result row.

    A failure is recorded in the status column instead of stopping the run,
    so one unreachable source does not hide the results of the others.
    """
    try:
        return (source, item, domain, metric, request(), "ok")
    except Exception as error:  # noqa: BLE001 - report any failure as data
        return (source, item, domain, metric, None, f"error: {error}"[:500])


# ------------------------------------------------------------------------------
# Entry point
# ------------------------------------------------------------------------------
def main(session: Session) -> DataFrame:
    rows: List[ResultRow] = []

    # arXiv: papers per category, then the full-load feed size
    for category, domain in ARXIV_CATEGORIES.items():
        rows.append(measure("arxiv", category, domain, "papers",
                            lambda: arxiv_category_total(category)))
        time.sleep(ARXIV_PAUSE_SECONDS)
    rows.append(measure("arxiv", "set:cs (OAI-PMH)", "all", "records",
                        arxiv_oai_cs_total))

    # Stack Exchange: one API call per site gives both totals
    for site, domain in STACKEXCHANGE_SITES.items():
        try:
            totals = stackexchange_site_totals(site)
            rows.append(("stackexchange", site, domain, "questions",
                         int(totals["total_questions"]), "ok"))
            rows.append(("stackexchange", site, domain, "answers",
                         int(totals["total_answers"]), "ok"))
        except Exception as error:  # noqa: BLE001 - report any failure as data
            rows.append(("stackexchange", site, domain, "questions+answers",
                         None, f"error: {error}"[:500]))
        rows.append(measure("stackexchange", site, domain, "dump_bytes",
                            lambda: stackexchange_dump_bytes(site)))

    # GitHub: repositories per topic
    for topic, domain in GITHUB_TOPICS.items():
        rows.append(measure("github", topic, domain, "repos",
                            lambda: github_topic_total(topic)))
        time.sleep(GITHUB_PAUSE_SECONDS)

    return session.create_dataframe(rows, schema=RESULT_SCHEMA)
$$;

-- Run the POC
CALL BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES();
,
�Ҡ�""7f76e466de39fbdffbd1a65edf97d362"
�
sql/setup_external_access.sql�/*
================================================================================
  learningPath | Setup: external access for source downloads
================================================================================
  Purpose : Allow learningPath procedures to call the source websites
            (arXiv, Stack Exchange, GitHub). Snowflake code cannot reach the
            internet unless a network rule and an integration allow it.
  Run     : Once, after sql/setup_schema.sql. Re-run after changing the host list.
  Role    : ALL_USERS_ROLE (CREATE INTEGRATION on the account; owns the schema).
  Docs    : docs/setup_external_access.md

  Objects created
    1. BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE   network rule (schema level)
    2. LEARNINGPATH_EXTERNAL_ACCESS                  integration (account level)
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

-- -----------------------------------------------------------------------------
-- 1. Network rule: the allow-list of hosts. Requests to any other host fail.
--    Port 443 = HTTPS only.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE
    MODE       = EGRESS        -- outbound: from Snowflake to the internet
    TYPE       = HOST_PORT
    VALUE_LIST = (
        'export.arxiv.org:443',       -- arXiv search API
        'oaipmh.arxiv.org:443',       -- arXiv OAI-PMH metadata feed (full load)
        'api.stackexchange.com:443',  -- Stack Exchange API: per-site totals
        'archive.org:443',            -- Stack Exchange data dumps: download page
        '*.us.archive.org:443',       -- archive.org redirects file downloads to
        '*.eu.archive.org:443',       --   regional servers; a wildcard matches one
        '*.ca.archive.org:443',       --   subdomain level, so each region is listed
        'api.github.com:443'          -- GitHub search API: repositories by topic
    )
    COMMENT    = 'learningPath: hosts allowed for source data downloads';

-- -----------------------------------------------------------------------------
-- 2. External access integration: turns the rule on. A procedure gets access
--    only if it names this integration in EXTERNAL_ACCESS_INTEGRATIONS.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS
    ALLOWED_NETWORK_RULES = (BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE)
    ENABLED               = TRUE
    COMMENT               = 'learningPath: outbound access for source data downloads';

-- Verify
SHOW EXTERNAL ACCESS INTEGRATIONS LIKE 'LEARNINGPATH%';

-- Teardown (only when the project no longer needs downloads):
-- DROP EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS;
-- DROP NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE;
*
�Ҡ� 12eadb9b5f88031db78a0f496470b26f
�
sql/setup_schema.sql�/*
================================================================================
  learningPath | Setup: project schema
================================================================================
  Purpose : Create the dedicated schema that holds every learningPath object
            (network rule, stages, raw tables, dbt models, agent tables, app).
  Run     : Once, before any other setup script.
  Role    : ALL_USERS_ROLE (has CREATE SCHEMA on database BOOTCAMP).
  Docs    : docs/technical_manual.md, section 1 (Environment).

  Why a dedicated schema: it keeps learningPath apart from lab objects in
  STUDENT_MANA, makes grants for test users simple (one schema), and lets the
  whole project be inspected or removed as one unit.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;

CREATE SCHEMA IF NOT EXISTS BOOTCAMP.LEARNINGPATH
    COMMENT = 'learningPath: curated, multi-domain learning catalog';

-- Verify
SHOW SCHEMAS LIKE 'LEARNINGPATH' IN DATABASE BOOTCAMP;
*
�͠� 96b26641c671d111048cb2cb49c56f23