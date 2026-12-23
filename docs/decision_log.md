# learningPath — Decision Log

Decisions made after the proposal was submitted. The proposal
([proposal.md](proposal.md)) is kept as submitted; this log records what changed,
why, and where it is implemented. Newest entries first.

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
| Domains | a resource is tagged with every domain it belongs to; the top-scoring domain is also recorded. Only low confidence goes to review (`CATEGORY_AMBIGUOUS`); a near tie gets both tags. |
