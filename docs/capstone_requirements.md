# Snowflake + dbt boot camp capstone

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
