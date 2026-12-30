# learningPath — User Manual

> Status: describes the app as built on 2026-12-29.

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
The app has four pages, in the menu at the top.

### 4.1 Catalog
Find learning resources. The top line shows how many resources are published and when
the data was last refreshed.

- **Search** by keyword in the title or description (exact words: "k8s" doesn't find
  "kubernetes").
- **Filter** by:
  - Domain: Data/AI, DevOps, Product Management, UX Design. A resource that belongs to
    more than one domain is tagged with each and shows up under each.
  - Source: arXiv, GitHub, syllabus
  - Cost: free / paid
  - Length: bite (up to 1 h) / short (up to 5 h) / long (up to 20 h) /
    extended (up to 60 h) / path (over 60 h)
  - Format: text / repo / course / program
  - Level: beginner (how to start) / intermediate (practical features) /
    advanced (advanced features) / pro (what happens under the hood)
- **Sort** by Last loaded (default, newest first), Domain confidence (how sure the
  system is about the domain) or Title, in either order.
- Click **Search** to apply. Results come 200 at a time; use **Next 200** and
  **Previous 200**.
- Each result shows the title, a link, the source, domains, format, level, estimated
  hours, length, cost and price when known, a note on where the content came from,
  and the file its details were extracted from.
- Only published resources appear here: ones the Curator published or a reviewer
  approved.

### 4.2 Review Queue + Agent Log
Two tabs.

**Review Queue** (for reviewers) lists resources the Curator sent to review instead
of publishing.

| Reason | What it means | What you do |
| --- | --- | --- |
| `EXTRACTION_UNCERTAIN` | The AI wasn't sure about at least one of format, price or hours | Check the highlighted fields against the source file |
| `DOMAIN_UNCLEAR` | The system isn't confident which domain the resource belongs to | Decide whether it belongs in the catalog |
| `AI_ANSWER_UNREADABLE` | The Curator's AI check gave no usable answer | Decide whether to publish or reject |

To review a resource:
1. Click its row in the list. Its details appear below the list.
2. Read the warning: it names the fields to check. In the **Extracted fields** table,
   those fields are highlighted and marked **Check** (AI confidence below 0.80).
3. Compare them with the source file. A README is shown next to the table; for a
   syllabus PDF, open the link.
4. Add a note if you like, then click **Approve** to publish the resource or
   **Reject** to remove it. Your decision, username and note are saved. An approved
   resource appears in the Catalog right away.

**Agent Log** (for evaluators) shows the history of Curator decisions:
- **Latest runs:** for each of the last 10 runs, how many resources got each action
  (publish / send to review / reject) and reason.
- **History of one resource:** search by title, pick the resource, and see each
  decision in order: when, the action and reason, the decision step, whether a SQL
  rule or the AI decided, the model, and the AI's explanation. Reviewer decisions
  appear here too, with the reviewer's username and note.

Use it to understand why a resource was or wasn't published.

### 4.3 Pipeline Runs
For evaluators and the pipeline admin. Shows the latest pipeline run, refreshed
every 30 seconds while the page is open (switch off with the toggle).

- **Status:** in progress, succeeded, or failed (a step ended with an error).
- **Steps of the latest run:** each step (load, extract, dbt build, agent) with its
  state, start and end time, duration, and error message if any.
- **Load units in this run:** the arXiv months and GitHub topic-years loaded, by
  status (done, partial, failed).
- **Failed load units:** any load unit that still ended with an error, with its
  message.
- **Start pipeline run:** only the pipeline admin can use it. For everyone else it's
  greyed out: "You need permission to run the pipeline. Contact the admin."

### 4.4 dbt Docs
For evaluators. dbt's documentation for the project, inside the app:
- **Every model** (staging, intermediate, marts): its description, columns, and SQL.
- **Tests:** in a model's **Columns** table, the Tests column shows a badge per test
  (U unique, N not null, A accepted values). Custom tests, such as
  `assert_classification_accuracy`, are listed under **tests** in the sidebar.
- **Lineage:** the blue button at the bottom right opens the graph from the raw
  sources to the catalog; click a model to see what feeds it and what it feeds.
- The date the docs were generated is shown at the top. **Download** opens the same
  docs in your browser.

## 5. FAQ
**Why can't I find a resource I know exists?**
It may not be in the sources yet, it may have broken a quality rule, it may be
waiting in the Review Queue, or it may have been rejected.

**Why was a resource rejected?**
Open the Agent Log tab, search for the resource under **History of one resource**,
and read the reason in its decision row (or the reviewer's note).

**Is the price or length always correct?**
Details from PDFs and READMEs are extracted by AI. Uncertain cases go to review, but
errors are possible. Always check the original link.

**Can I save my search preferences?**
Not yet. Saved search presets are planned and may be added if time allows.
