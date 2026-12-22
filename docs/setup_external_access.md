# learningPath — Setup: External Access for Source Downloads

Snowflake code can't reach the internet by default. This one-time setup allows
learningPath's procedures to download source data (arXiv, GitHub) directly into
Snowflake.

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
| `api.github.com` | Repository counts and metadata by topic |

To allow a new source, add its host to `VALUE_LIST` in the script and re-run it.



## 3. Using it in a procedure
A procedure gets access by naming the integration:

```sql
CREATE PROCEDURE ...
  EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
```

## 4. Verify
Check the host list:

```sql
DESCRIBE NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE;
```

`value_list` should show the three hosts above. When a loader fails with an error
naming a host, that host is missing from the network rule.

## 5. Remove
```sql
DROP EXTERNAL ACCESS INTEGRATION LEARNINGPATH_EXTERNAL_ACCESS;
DROP NETWORK RULE BOOTCAMP.LEARNINGPATH.LEARNINGPATH_NET_RULE;
```
