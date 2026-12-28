# learningPath — Data Lineage

How data flows from the internet to the catalog the agent reads, and what each step
adds. Read this first; the code comments then fill in the details.

**Words used here**
- **Resource:** one learning item — one arXiv paper, one GitHub repo, or one syllabus
  PDF. Every resource has a `resource_id`.
- **Data source:** where a resource came from: `arxiv`, `github` or `syllabus` (the
  column `data_source` in the dbt models; the raw tables still call it `source`).
- **Grain:** what one row of a table stands for.

---

## 1. The big picture

```
1. RAW (procedures, not dbt)
   arXiv ──LOAD_ARXIV──▶ RAW_ARXIV
   GitHub ─LOAD_GITHUB─▶ RAW_GITHUB
   GitHub ─LOAD_GITHUB_READMES─▶ README files ─┐
   Syllabus PDFs (you uploaded) ───────────────┴─EXTRACT_DOCS (Cortex AI)─▶ RAW_EXTRACTED_DOCS
                         │
                         ▼
2. STAGING (clean each data source)
   stg_arxiv        stg_github        stg_extracted_docs
                         │
                         ▼
3. UNIFIED (one shape for all)            + seed syllabus_sources (titles, links)
   int_resources_unified  ── 1,121,700 resources
                         │
          ┌──────────────┴───────────────┐
          ▼                              ▼
4. DOMAINS                           5. QUALITY
   int_syllabus_domain_scores (AI)      int_resource_quality
   + seeds: arXiv/GitHub rules          (rules a, b, c)
   int_domain_scores                         │
   resource_domains (tags ≥ 0.50)            │
   int_domain_classified                     │
          │                                  │
          └──────────────┬───────────────────┘
                         ▼
6. MARTS (each resource goes to exactly one)
   dim_resource_catalog  ── passed → the agent and the app
   quarantine_resources  ── broke a rule → never reaches the agent
```

In one sentence: **raw records are cleaned (staging), put into one common shape
(unified), given domains (classified) and checked (quality); then each resource goes
either to the clean catalog or to quarantine.**

---

## 2. Step by step

### Step 1 — Raw: data lands in Snowflake (not dbt)
| Table | Grain | Filled by |
| --- | --- | --- |
| `RAW_ARXIV` | one arXiv paper | `LOAD_ARXIV` procedure |
| `RAW_GITHUB` | one GitHub repo | `LOAD_GITHUB` procedure |
| `RAW_EXTRACTED_DOCS` | one file (README or syllabus PDF) | `EXTRACT_DOCS` procedure: Cortex reads each file and answers questions (cost, price, hours, format, level, prerequisites) |

### Step 2 — Staging: clean each data source on its own (dbt views)
| Model | Grain | What it adds |
| --- | --- | --- |
| `stg_arxiv` | one paper | removes duplicates, renames columns, builds `resource_id` and the paper's URL |
| `stg_github` | one repo | same, for repos |
| `stg_extracted_docs` | one file | turns Cortex answers into proper values (numbers, allowed words only) and keeps each answer's confidence score |

### Step 3 — Unified: one common shape for every resource
| Model | Grain | What it adds |
| --- | --- | --- |
| `int_resources_unified` | one resource (1,121,700 rows) | stacks papers, repos and syllabi into the same columns (§3.2 of the technical manual); fills fields the data source doesn't have with **source rules** (e.g. arXiv papers are free); joins each sampled repo to its README answers; adds each syllabus's title and link from the seed `syllabus_sources` |

### Step 4 — Domains: which of the four domains each resource belongs to
| Model | Grain | What it adds |
| --- | --- | --- |
| `int_syllabus_domain_scores` | one syllabus | **AI:** Cortex `AI_COMPLETE` reads each PDF and scores it 0–1 for each domain |
| `int_domain_scores` | one resource + one domain | a score for every domain a resource matches: **rules** for papers (arXiv category → domain) and repos (GitHub topic → domain), the AI scores for syllabi |
| `resource_domains` | one resource + one tagged domain | keeps only scores of **0.50 or more** (the tag threshold); marks the top domain; stored by domain so the app can filter fast |
| `int_domain_classified` | one resource | the list of domains, the top domain and its score, and two flags: **outside the four domains** (no score at all, e.g. a robotics paper — kept under its arXiv category name) and **unclear** (best score below **0.60**, so a person decides) |

### Step 5 — Quality: the quarantine rules
| Model | Grain | What it adds |
| --- | --- | --- |
| `int_resource_quality` | one resource | which rules it breaks: (a) free with a price, (b) more than 2,000 hours, (c) AI confidence below 0.55 (format, price and hours only) |

### Step 6 — Marts: the final split
| Model | Grain | What it holds |
| --- | --- | --- |
| `quarantine_resources` | one quarantined resource | resources that broke a rule, with the rule; the agent never sees them |
| `dim_resource_catalog` | one passed resource | everything else, with its domains and a trust label (`trusted`, `review`, `not_ai`); the agent and the app read from here |

A test checks that **every resource is in exactly one of the two**.

---

## 3. Following one resource through

**A syllabus — `stanford_cs329z_syllabus.pdf`**
1. You uploaded it to `SYLLABUS_STAGE`.
2. `EXTRACT_DOCS` read it: paid, $4,866, 120 h, course, intermediate → a row in
   `RAW_EXTRACTED_DOCS`.
3. `stg_extracted_docs` turned "4866" into a number and kept the scores.
4. `int_resources_unified` gave it a `resource_id`, its title "CS329Z: Agent
   Engineering" (from the seed), and `length_type = path` (120 h).
5. `int_syllabus_domain_scores` asked Cortex for domain scores (expected: high for
   Data/AI).
6. `resource_domains` / `int_domain_classified` tagged it with every domain ≥ 0.50.
7. `int_resource_quality` checked the three rules; it passes if its format, price and
   hours confidence are all ≥ 0.55.
8. It lands in `dim_resource_catalog` — or in `quarantine_resources` with the broken
   rule.

**An arXiv robotics paper (`cs.RO`)**
- No extraction; source rules make it free, `text`, level `pro`.
- No arXiv category of it maps to a domain → no rows in `int_domain_scores` → marked
  **outside the four domains**, shown under "Robotics".
- Has no AI answers, so it can't break rule (c) → lands in the catalog.

---

## 4. Where each rule or number is set

| What | Where |
| --- | --- |
| Thresholds (0.50, 0.60, 0.55, 0.80, 2,000 h) | `dbt/dbt_project.yml`, `vars` |
| arXiv category → domain | `dbt/seeds/arxiv_category_domains.csv` |
| arXiv category names | `dbt/seeds/arxiv_category_names.csv` |
| GitHub topic → domain | `dbt/seeds/github_topic_domains.csv` |
| Syllabus titles, links, content note | `dbt/seeds/syllabus_sources.csv` |
| Questions asked of each file | `extraction/extract_docs.sql` |
| Why these choices were made | `docs/decision_log.md` |
