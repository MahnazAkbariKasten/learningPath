# learningPath — User Manual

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

| Reason | What it means | What you do |
| --- | --- | --- |
| `DOMAIN_UNCLEAR` | The system isn't confident which domain the resource belongs to | Pick the domain |
| `EXTRACTION_UNCERTAIN` | Extracted details (cost, hours, format, level) may be wrong | Check them against the source file |
| `AI_ANSWER_UNREADABLE` | The Curator's AI check gave no usable answer | Decide whether to publish or reject |

To review a resource:
1. Open the task to see the resource, the Curator's evidence, and the source file.
2. Click **Approve** to publish it, or **Reject** to remove it.
3. Your decision and username are saved.

### 4.3 Agent Log
The history of every Curator decision:
- When it ran
- The resource it looked at
- The evidence it used
- Its decision: the action (publish / send to review / reject) and the reason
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
