# learningPath — Capstone Proposal

> As submitted. Changes after submission are recorded in [decision_log.md](decision_log.md).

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
| Data platform | Snowflake (`BOOTCAMP.STUDENT_MANA`) |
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
  the submission