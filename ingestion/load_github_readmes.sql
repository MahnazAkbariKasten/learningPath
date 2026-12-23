/*
================================================================================
  learningPath | Loader: GitHub READMEs (sample for extraction)
================================================================================
  Purpose : Save the README of a fixed sample of repositories from RAW_GITHUB as
            files on GITHUB_STAGE, for Cortex extraction.
  Run     : After ingestion/load_github.sql has loaded RAW_GITHUB.
            Test with a small sample first (see the end of this file).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.7 (GitHub README loader)

  How it works
    1. Sample: each repository is assigned to one domain from its topics. A
       repo with topics from several domains goes to the smallest domain
       (PM, then UX, DevOps, Data/AI), so the small domains get every repo
       they can. Within a domain, repos are ordered by a hash of repo_id and
       the first PER_DOMAIN are taken: like a random sample, but the same on
       every run, and not biased towards popular repos.
    2. Each README is fetched as raw text from GitHub's README endpoint and
       saved, uncompressed, to
         @GITHUB_STAGE/readme/<domain>/<repo_id>.md
       The repo_id in the file name links the file back to RAW_GITHUB.
    3. Files already on the stage are not fetched again, so a re-run (or a
       larger PER_DOMAIN after a test) only fetches what is missing.
    4. RAW_LOAD_LOG gets one row per domain, e.g. 'readme/pm', with the number
       of files on the stage and a note of how many repos have no README.

  Token
    Read from the secret BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN, as in LOAD_GITHUB.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.LOAD_GITHUB_READMES(
    PER_DOMAIN NUMBER     -- repositories to sample per domain
)
    RETURNS TABLE (
        load_unit     STRING,
        status        STRING,
        sampled       NUMBER,
        fetched       NUMBER,
        already_saved NUMBER,
        no_readme     NUMBER,
        message       STRING
    )
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python', 'requests')
    EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
    SECRETS = ('github_token' = BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN)
    HANDLER = 'main'
    COMMENT = 'learningPath: save a fixed sample of GitHub READMEs to GITHUB_STAGE (resumable)'
    -- Caller's rights, like the other loaders.
    EXECUTE AS CALLER
AS
$$
"""Save the README of a fixed sample of RAW_GITHUB repositories to GITHUB_STAGE."""

import io
import time
import uuid
from typing import Dict, List, Optional, Set, Tuple

import _snowflake
import requests
from snowflake.snowpark import DataFrame, Session
from snowflake.snowpark.types import LongType, StringType, StructField, StructType

# ------------------------------------------------------------------------------
# Configuration
# ------------------------------------------------------------------------------
# Domain key (used in stage paths and load units) -> GitHub topics.
# Order matters: a repo with topics from several domains goes to the first
# domain listed, so the smallest domains come first.
DOMAIN_TOPICS = {
    "pm": ["product-management"],
    "ux": ["ux", "ux-design"],
    "devops": ["devops", "kubernetes", "terraform"],
    "data_ai": ["dbt", "data-engineering", "machine-learning", "mlops"],
}

README_URL = "https://api.github.com/repos/{full_name}/readme"
STAGE = "@BOOTCAMP.LEARNINGPATH.GITHUB_STAGE"
SOURCE = "github"
LOG_TABLE = "BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG"

HTTP_TIMEOUT_SECONDS = 60
PAUSE_BETWEEN_REQUESTS_SECONDS = 0.2   # gentle; the limit is 5,000 requests per hour
MAX_ATTEMPTS = 6
DEFAULT_WAIT_SECONDS = 60

RESULT_SCHEMA = StructType([
    StructField("LOAD_UNIT", StringType()),
    StructField("STATUS", StringType()),
    StructField("SAMPLED", LongType()),
    StructField("FETCHED", LongType()),
    StructField("ALREADY_SAVED", LongType()),
    StructField("NO_README", LongType()),
    StructField("MESSAGE", StringType()),
])

# Same load-log MERGE as the other loaders: one row per (source, load_unit).
LOG_SQL = f"""
MERGE INTO {LOG_TABLE} AS tgt
USING (
    SELECT ? AS source, ? AS load_unit, ? AS load_id, ? AS status,
           ?::NUMBER AS rows_merged, ?::NUMBER AS files_written, ? AS message
) AS src
ON tgt.source = src.source AND tgt.load_unit = src.load_unit
WHEN MATCHED THEN UPDATE SET
    load_id       = src.load_id,
    status        = src.status,
    rows_merged   = src.rows_merged,
    files_written = src.files_written,
    started_at    = IFF(src.status = 'running', CURRENT_TIMESTAMP(), tgt.started_at),
    finished_at   = IFF(src.status = 'running', NULL, CURRENT_TIMESTAMP()),
    message       = src.message
WHEN NOT MATCHED THEN INSERT (
    source, load_unit, load_id, status, rows_merged, files_written,
    started_at, finished_at, message
) VALUES (
    src.source, src.load_unit, src.load_id, src.status, src.rows_merged,
    src.files_written, CURRENT_TIMESTAMP(), NULL, src.message
)
"""


# ------------------------------------------------------------------------------
# Sample
# ------------------------------------------------------------------------------
def sample_sql() -> str:
    """SQL that picks the sample. Topic values come from DOMAIN_TOPICS above
    (constants in this file), never from the caller."""
    rows = []
    for priority, (domain, topics) in enumerate(DOMAIN_TOPICS.items(), start=1):
        rows += [f"('{topic}', '{domain}', {priority})" for topic in topics]
    topic_map = ",\n            ".join(rows)
    return f"""
    WITH topic_map (topic, domain, priority) AS (
        SELECT * FROM VALUES
            {topic_map}
    ),
    repo_domain AS (
        -- One domain per repo: the highest-priority (smallest) domain it has.
        SELECT g.repo_id, g.full_name, m.domain
        FROM BOOTCAMP.LEARNINGPATH.RAW_GITHUB AS g,
             LATERAL FLATTEN(input => g.topics) AS t
        JOIN topic_map AS m ON m.topic = t.value::STRING
        QUALIFY ROW_NUMBER() OVER (PARTITION BY g.repo_id ORDER BY m.priority) = 1
    )
    SELECT domain, repo_id, full_name
    FROM repo_domain
    -- HASH gives a repeatable, random-like order.
    QUALIFY ROW_NUMBER() OVER (PARTITION BY domain ORDER BY HASH(repo_id), repo_id) <= ?
    """


def pick_sample(session: Session, per_domain: int) -> Dict[str, List[Tuple[int, str]]]:
    """Return {domain: [(repo_id, full_name), ...]} for every domain."""
    sample: Dict[str, List[Tuple[int, str]]] = {domain: [] for domain in DOMAIN_TOPICS}
    for row in session.sql(sample_sql(), params=[per_domain]).collect():
        sample[row["DOMAIN"]].append((int(row["REPO_ID"]), row["FULL_NAME"]))
    return sample


# ------------------------------------------------------------------------------
# GitHub access
# ------------------------------------------------------------------------------
def http_headers() -> Dict[str, str]:
    """Request headers, with the token read from the Snowflake secret.
    The 'raw' media type returns the README text itself, not JSON."""
    token = _snowflake.get_generic_secret_string("github_token")
    return {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github.raw+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "learningPath-readme-loader",
    }


def seconds_to_wait(response: requests.Response) -> int:
    """How long GitHub asks us to wait after a rate-limit response."""
    retry_after = response.headers.get("Retry-After", "")
    if retry_after.isdigit():
        return int(retry_after) + 1
    if response.headers.get("X-RateLimit-Remaining") == "0":
        reset_at = int(response.headers.get("X-RateLimit-Reset", "0"))
        return max(reset_at - int(time.time()), 0) + 1
    return DEFAULT_WAIT_SECONDS


def fetch_readme(headers: Dict[str, str], full_name: str) -> Optional[bytes]:
    """Return the README bytes, or None when the repo has no README (HTTP 404)."""
    url = README_URL.format(full_name=full_name)
    try:
        for attempt in range(1, MAX_ATTEMPTS + 1):
            try:
                response = requests.get(url, headers=headers, timeout=HTTP_TIMEOUT_SECONDS)
            except requests.RequestException:
                if attempt == MAX_ATTEMPTS:
                    raise
                time.sleep(DEFAULT_WAIT_SECONDS)
                continue

            if response.status_code == 404:
                return None
            if response.status_code in (403, 429) and attempt < MAX_ATTEMPTS:
                time.sleep(seconds_to_wait(response))
                continue

            response.raise_for_status()
            return response.content

        raise RuntimeError("README request failed after all retries")
    finally:
        time.sleep(PAUSE_BETWEEN_REQUESTS_SECONDS)


# ------------------------------------------------------------------------------
# Stage and log
# ------------------------------------------------------------------------------
def saved_repo_ids(session: Session, domain: str) -> Set[int]:
    """repo_ids that already have a README file on the stage for this domain."""
    rows = session.sql(f"LIST {STAGE}/readme/{domain}/").collect()
    # LIST returns names like 'github_stage/readme/pm/12345.md'
    names = [row["name"].rsplit("/", 1)[-1] for row in rows]
    return {int(name[:-3]) for name in names if name.endswith(".md") and name[:-3].isdigit()}


def save_readme(session: Session, domain: str, repo_id: int, content: bytes) -> None:
    """Save one README, uncompressed so Cortex can read it directly."""
    session.file.put_stream(io.BytesIO(content), f"{STAGE}/readme/{domain}/{repo_id}.md",
                            auto_compress=False, overwrite=True)


def log_unit(session: Session, unit: str, load_id: str, status: str,
             rows: int, files: int, message: Optional[str] = None) -> None:
    """Record the state of one domain in RAW_LOAD_LOG."""
    session.sql(LOG_SQL, params=[SOURCE, unit, load_id, status,
                                 rows, files, message]).collect()


# ------------------------------------------------------------------------------
# Entry point
# ------------------------------------------------------------------------------
def main(session: Session, per_domain: int) -> DataFrame:
    per_domain = int(per_domain)
    headers = http_headers()
    load_id = f"github-readme-{uuid.uuid4()}"
    results: List[Tuple] = []

    for domain, repos in pick_sample(session, per_domain).items():
        unit = f"readme/{domain}"
        log_unit(session, unit, load_id, "running", 0, 0)
        fetched = no_readme = 0
        try:
            saved = saved_repo_ids(session, domain)
            already_saved = sum(1 for repo_id, _ in repos if repo_id in saved)

            for repo_id, full_name in repos:
                if repo_id in saved:
                    continue
                content = fetch_readme(headers, full_name)
                if content is None:
                    no_readme += 1
                    continue
                save_readme(session, domain, repo_id, content)
                fetched += 1

            files = already_saved + fetched
            message = (f"sample {len(repos)} of {per_domain} requested; "
                       f"{no_readme} without README")
            # rows_merged = READMEs fetched in this run; files_written = files on stage
            log_unit(session, unit, load_id, "done", fetched, files, message)
            results.append((unit, "done", len(repos), fetched, already_saved,
                            no_readme, message))
        except Exception as error:  # noqa: BLE001 - record and continue
            message = f"{type(error).__name__}: {error}"[:1000]
            log_unit(session, unit, load_id, "failed", fetched, 0, message)
            results.append((unit, "failed", len(repos), fetched, None, no_readme, message))

    return session.create_dataframe(results, schema=RESULT_SCHEMA)
$$;

-- =============================================================================
-- Run
--   1. Test with a small sample, then check with ingestion/verify_github_readmes.sql:
--        CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB_READMES(5);
--   2. Full sample. Files saved by the test are kept and not fetched again:
--        CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB_READMES(200);
-- =============================================================================
