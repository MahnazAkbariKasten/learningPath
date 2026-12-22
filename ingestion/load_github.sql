/*
================================================================================
  learningPath | Loader: GitHub (repository metadata)
================================================================================
  Purpose : Load metadata for public GitHub repositories tagged with the
            learningPath domain topics into RAW_GITHUB.
  Run     : After sql/setup_schema.sql, sql/setup_external_access.sql,
            sql/setup_raw.sql and sql/setup_github_secret.sql.
            First run the count-only check, then load one topic per call
            (see the end of this file).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.6 (GitHub loader)

  How it works
    1. Quality filter: only repositories with at least MIN_STARS stars that
       are not forks and not archived.
    2. GitHub search returns at most 1,000 results per query. Each topic is
       therefore split by repository creation date: one load unit per
       creation year, and within a year, time windows are halved until each
       window holds at most 1,000 repositories. Windows can shrink below one
       day (GitHub accepts times in UTC), so busy days are fully loaded too.
    3. Each results page (up to 100 repositories) is saved, gzipped, to
       @GITHUB_STAGE/search/<topic>/<year>/<window>_p<nn>.json.gz for lineage.
       File names are fixed, so a re-run replaces files instead of adding.
    4. Repositories are written to RAW_GITHUB with MERGE on repo_id. A repo
       found under several topics is stored once; its topics column lists
       all of its topics.
    5. RAW_LOAD_LOG gets one row per topic and creation year, for example
       'machine-learning/2019': 'running', then 'done', 'partial' (the
       current year, which can still grow) or 'failed'. Units marked 'done'
       are skipped on later calls, so an interrupted load resumes.

  Rate limits
    With a token, GitHub allows 30 search requests per minute. The loader
    pauses between searches and waits when GitHub reports a rate limit.

  Token
    Read from the secret BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN; it never appears
    in code, logs, or results.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.LOAD_GITHUB(
    TOPIC      STRING,    -- one topic from GITHUB_TOPICS; NULL with COUNT_ONLY = all topics
    MIN_STARS  NUMBER,    -- quality filter: minimum number of stars
    COUNT_ONLY BOOLEAN    -- TRUE: return totals only, write nothing
)
    RETURNS TABLE (
        load_unit     STRING,
        status        STRING,
        repos         NUMBER,
        pages         NUMBER,
        message       STRING
    )
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python', 'requests')
    EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
    SECRETS = ('github_token' = BOOTCAMP.LEARNINGPATH.GITHUB_TOKEN)
    HANDLER = 'main'
    COMMENT = 'learningPath: load GitHub repository metadata into RAW_GITHUB (resumable, by topic and year)'
    -- Caller's rights: batches are staged in a temporary table before MERGE,
    -- which owner's-rights procedures may not create (same as LOAD_ARXIV).
    EXECUTE AS CALLER
AS
$$
"""Load GitHub repository metadata for the learningPath topics into RAW_GITHUB."""

import datetime
import gzip
import io
import json
import math
import time
import uuid
from typing import Dict, List, Optional, Tuple

import _snowflake
import requests
from snowflake.snowpark import DataFrame, Session
from snowflake.snowpark.types import (BooleanType, LongType, StringType,
                                      StructField, StructType)

# ------------------------------------------------------------------------------
# Configuration
# ------------------------------------------------------------------------------
# Topics to load, and the domain each one feeds. The domain is reported in the
# count-only results; the final domain assignment happens in dbt.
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

SEARCH_URL = "https://api.github.com/search/repositories"
FIRST_YEAR = 2008                    # GitHub launched in 2008
RESULTS_CAP = 1000                   # GitHub search returns at most 1,000 results
PER_PAGE = 100                       # maximum page size for search

SOURCE = "github"
TARGET_TABLE = "BOOTCAMP.LEARNINGPATH.RAW_GITHUB"
LOG_TABLE = "BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG"
STAGE_PREFIX = "@BOOTCAMP.LEARNINGPATH.GITHUB_STAGE/search"
BATCH_TEMP_TABLE = "GITHUB_BATCH_TMP"

HTTP_TIMEOUT_SECONDS = 60
PAUSE_BETWEEN_SEARCHES_SECONDS = 2.1  # stays under 30 searches per minute
MAX_ATTEMPTS = 6                      # per request, including rate-limit waits
DEFAULT_WAIT_SECONDS = 60             # when GitHub gives no wait time
PAGES_PER_BATCH = 20                  # pages accumulated before each MERGE

BATCH_SCHEMA = StructType([
    StructField("REPO_ID", LongType()),
    StructField("FULL_NAME", StringType()),
    StructField("OWNER_LOGIN", StringType()),
    StructField("REPO_NAME", StringType()),
    StructField("DESCRIPTION", StringType()),
    StructField("HTML_URL", StringType()),
    StructField("TOPICS_JSON", StringType()),
    StructField("LANGUAGE", StringType()),
    StructField("LICENSE_SPDX", StringType()),
    StructField("STARGAZERS_COUNT", LongType()),
    StructField("FORKS_COUNT", LongType()),
    StructField("IS_FORK", BooleanType()),
    StructField("IS_ARCHIVED", BooleanType()),
    StructField("CREATED_AT", StringType()),
    StructField("UPDATED_AT", StringType()),
    StructField("PUSHED_AT", StringType()),
    StructField("SOURCE_FILE", StringType()),
    StructField("RECORD_JSON", StringType()),
])

RESULT_SCHEMA = StructType([
    StructField("LOAD_UNIT", StringType()),
    StructField("STATUS", StringType()),
    StructField("REPOS", LongType()),
    StructField("PAGES", LongType()),
    StructField("MESSAGE", StringType()),
])

# MERGE keeps one row per repository. Search results are a fresh snapshot, so
# an existing row is always updated with the latest values.
MERGE_SQL = f"""
MERGE INTO {TARGET_TABLE} AS tgt
USING (
    SELECT
        repo_id,
        full_name,
        owner_login,
        repo_name,
        description,
        html_url,
        PARSE_JSON(topics_json)::ARRAY   AS topics,
        language,
        license_spdx,
        stargazers_count,
        forks_count,
        is_fork,
        is_archived,
        TRY_TO_TIMESTAMP_TZ(created_at)  AS created_at,
        TRY_TO_TIMESTAMP_TZ(updated_at)  AS updated_at,
        TRY_TO_TIMESTAMP_TZ(pushed_at)   AS pushed_at,
        source_file,
        PARSE_JSON(record_json)          AS record
    FROM {BATCH_TEMP_TABLE}
) AS src
ON tgt.repo_id = src.repo_id
WHEN MATCHED THEN UPDATE SET
    full_name        = src.full_name,
    owner_login      = src.owner_login,
    repo_name        = src.repo_name,
    description      = src.description,
    html_url         = src.html_url,
    topics           = src.topics,
    language         = src.language,
    license_spdx     = src.license_spdx,
    stargazers_count = src.stargazers_count,
    forks_count      = src.forks_count,
    is_fork          = src.is_fork,
    is_archived      = src.is_archived,
    created_at       = src.created_at,
    updated_at       = src.updated_at,
    pushed_at        = src.pushed_at,
    source_file      = src.source_file,
    record           = src.record,
    load_id          = ?,
    loaded_at        = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN INSERT (
    repo_id, full_name, owner_login, repo_name, description, html_url, topics,
    language, license_spdx, stargazers_count, forks_count, is_fork, is_archived,
    created_at, updated_at, pushed_at, source_file, record, load_id, loaded_at
) VALUES (
    src.repo_id, src.full_name, src.owner_login, src.repo_name, src.description,
    src.html_url, src.topics, src.language, src.license_spdx,
    src.stargazers_count, src.forks_count, src.is_fork, src.is_archived,
    src.created_at, src.updated_at, src.pushed_at, src.source_file, src.record,
    ?, CURRENT_TIMESTAMP()
)
"""

# Same load-log MERGE as LOAD_ARXIV: one row per (source, load_unit).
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

BatchRow = Tuple
Window = Tuple[datetime.datetime, datetime.datetime, int]   # (start, end, total), UTC


# ------------------------------------------------------------------------------
# GitHub access
# ------------------------------------------------------------------------------
def http_headers() -> Dict[str, str]:
    """Request headers, with the token read from the Snowflake secret."""
    token = _snowflake.get_generic_secret_string("github_token")
    return {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "learningPath-github-loader",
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


def search(headers: Dict[str, str], query: str, page: int = 1,
           per_page: int = PER_PAGE) -> dict:
    """Run one repository search and return the JSON response.

    Waits and retries when GitHub answers with a rate limit (HTTP 403 or 429).
    Always pauses afterwards, to stay under 30 searches per minute.
    """
    params = {"q": query, "page": page, "per_page": per_page,
              "sort": "stars", "order": "desc"}
    try:
        for attempt in range(1, MAX_ATTEMPTS + 1):
            try:
                response = requests.get(SEARCH_URL, params=params, headers=headers,
                                        timeout=HTTP_TIMEOUT_SECONDS)
            except requests.RequestException:
                if attempt == MAX_ATTEMPTS:
                    raise
                time.sleep(DEFAULT_WAIT_SECONDS)
                continue

            if response.status_code in (403, 429) and attempt < MAX_ATTEMPTS:
                time.sleep(seconds_to_wait(response))
                continue

            response.raise_for_status()
            return response.json()

        raise RuntimeError("GitHub search failed after all retries")
    finally:
        time.sleep(PAUSE_BETWEEN_SEARCHES_SECONDS)


def utc_text(moment: datetime.datetime) -> str:
    """UTC timestamp in the form the created: qualifier accepts, e.g. 2020-03-15T08:00:00Z."""
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def build_query(topic: str, min_stars: int,
                start: Optional[datetime.datetime] = None,
                end: Optional[datetime.datetime] = None) -> str:
    """GitHub search query: topic + quality filter (+ creation-time window, both ends included)."""
    query = f"topic:{topic} stars:>={min_stars} fork:false archived:false"
    if start and end:
        query += f" created:{utc_text(start)}..{utc_text(end)}"
    return query


def count(headers: Dict[str, str], query: str) -> int:
    """Total number of repositories matching a query (one tiny request)."""
    return int(search(headers, query, per_page=1)["total_count"])


# ------------------------------------------------------------------------------
# Working around the 1,000-result cap
# ------------------------------------------------------------------------------
def split_into_windows(headers: Dict[str, str], topic: str, min_stars: int,
                       start: datetime.datetime,
                       end: datetime.datetime) -> List[Window]:
    """Split a time range into windows of at most 1,000 repositories each.

    The range is halved repeatedly, down to single seconds if needed, until
    each piece fits. Only a single second with more than 1,000 repositories
    could not be split; it would be flagged in the log (not expected).
    """
    total = count(headers, build_query(topic, min_stars, start, end))
    if total == 0:
        return []
    if total <= RESULTS_CAP or start == end:
        return [(start, end, total)]

    # Whole seconds keep both halves exact, with no gap or overlap between them.
    middle = start + datetime.timedelta(seconds=(end - start).total_seconds() // 2)
    return (split_into_windows(headers, topic, min_stars, start, middle)
            + split_into_windows(headers, topic, min_stars,
                                 middle + datetime.timedelta(seconds=1), end))


# ------------------------------------------------------------------------------
# Parsing and writing
# ------------------------------------------------------------------------------
def save_page(session: Session, payload: dict, path: str) -> None:
    """Save one results page, gzipped, to the GitHub stage (replacing any copy)."""
    content = gzip.compress(json.dumps(payload).encode("utf-8"))
    session.file.put_stream(io.BytesIO(content), path,
                            auto_compress=False, overwrite=True)


def parse_item(item: dict, source_file: str) -> BatchRow:
    """Turn one search result into a batch row."""
    license_info = item.get("license") or {}
    owner = item.get("owner") or {}
    return (
        int(item["id"]),
        item.get("full_name"),
        owner.get("login"),
        item.get("name"),
        item.get("description"),
        item.get("html_url"),
        json.dumps(item.get("topics") or []),
        item.get("language"),
        license_info.get("spdx_id"),
        item.get("stargazers_count"),
        item.get("forks_count"),
        item.get("fork"),
        item.get("archived"),
        item.get("created_at"),
        item.get("updated_at"),
        item.get("pushed_at"),
        source_file,
        json.dumps(item),
    )


def merge_batch(session: Session, batch: Dict[int, BatchRow], load_id: str) -> int:
    """MERGE a batch into RAW_GITHUB; return the number of repositories in it.

    The batch is keyed by repo_id, so each repository appears at most once per
    MERGE (a MERGE with duplicate source keys would be ambiguous).
    """
    if not batch:
        return 0
    (session.create_dataframe(list(batch.values()), schema=BATCH_SCHEMA)
            .write.mode("overwrite")
            .save_as_table(BATCH_TEMP_TABLE, table_type="temporary"))
    session.sql(MERGE_SQL, params=[load_id, load_id]).collect()
    return len(batch)


def log_unit(session: Session, unit: str, load_id: str, status: str,
             rows: int, files: int, message: Optional[str] = None) -> None:
    """Record the state of one load unit (one topic and year) in RAW_LOAD_LOG."""
    session.sql(LOG_SQL, params=[SOURCE, unit, load_id, status,
                                 rows, files, message]).collect()


def completed_units(session: Session) -> set:
    """Topic/year units already marked 'done' for this source."""
    rows = session.sql(
        f"SELECT load_unit FROM {LOG_TABLE} WHERE source = ? AND status = 'done'",
        params=[SOURCE],
    ).collect()
    return {row["LOAD_UNIT"] for row in rows}


# ------------------------------------------------------------------------------
# Load one topic and creation year
# ------------------------------------------------------------------------------
def load_year(session: Session, headers: Dict[str, str], topic: str, year: int,
              min_stars: int, load_id: str) -> Tuple[int, int, bool, Optional[str]]:
    """Load all matching repositories created in one year.

    Returns (repos, pages, is_complete, note). The current year is reported
    as not complete, because new repositories can still appear in it.
    """
    utc = datetime.timezone.utc
    now = datetime.datetime.now(utc).replace(microsecond=0)
    year_start = datetime.datetime(year, 1, 1, 0, 0, 0, tzinfo=utc)
    year_end = datetime.datetime(year, 12, 31, 23, 59, 59, tzinfo=utc)
    is_complete = year_end < now

    windows = split_into_windows(headers, topic, min_stars,
                                 year_start, min(year_end, now))
    capped = [w for w in windows if w[2] > RESULTS_CAP]

    batch: Dict[int, BatchRow] = {}
    repos_merged = 0
    pages_read = 0

    for window_start, window_end, total in windows:
        # File-name-safe form of the window, e.g. 20200315T000000Z_20200315T115959Z
        window_name = (f"{window_start.strftime('%Y%m%dT%H%M%SZ')}_"
                       f"{window_end.strftime('%Y%m%dT%H%M%SZ')}")
        query = build_query(topic, min_stars, window_start, window_end)
        page_count = math.ceil(min(total, RESULTS_CAP) / PER_PAGE)

        for page in range(1, page_count + 1):
            payload = search(headers, query, page=page)
            path = f"{STAGE_PREFIX}/{topic}/{year}/{window_name}_p{page:02d}.json.gz"
            save_page(session, payload, path)
            pages_read += 1

            for item in payload.get("items", []):
                row = parse_item(item, path)
                batch[row[0]] = row   # a later copy of the same repo replaces it

            if pages_read % PAGES_PER_BATCH == 0:
                repos_merged += merge_batch(session, batch, load_id)
                batch = {}

    repos_merged += merge_batch(session, batch, load_id)

    note = None
    if capped:
        seconds = ", ".join(utc_text(w[0]) for w in capped)
        note = f"over 1,000 repos in a single second, first 1,000 read: {seconds}"
    if not is_complete:
        note = "; ".join(filter(None, [note, "year not over; re-run later for the rest"]))
    return repos_merged, pages_read, is_complete, note


# ------------------------------------------------------------------------------
# Entry point
# ------------------------------------------------------------------------------
def main(session: Session, topic: Optional[str], min_stars: int,
         count_only: bool) -> DataFrame:
    headers = http_headers()
    min_stars = int(min_stars)
    results: List[Tuple] = []

    # Count-only check: totals per topic, nothing is written.
    if count_only:
        topics = [topic] if topic else list(GITHUB_TOPICS)
        for name in topics:
            try:
                total = count(headers, build_query(name, min_stars))
                results.append((name, "count", total, None,
                                f"domain {GITHUB_TOPICS.get(name, '?')}, stars >= {min_stars}"))
            except Exception as error:  # noqa: BLE001 - report and continue
                results.append((name, "failed", None, None,
                                f"{type(error).__name__}: {error}"[:1000]))
        return session.create_dataframe(results, schema=RESULT_SCHEMA)

    if topic not in GITHUB_TOPICS:
        raise ValueError(f"Unknown topic '{topic}'. Expected one of: {', '.join(GITHUB_TOPICS)}")

    load_id = f"github-{uuid.uuid4()}"
    done = completed_units(session)
    current_year = datetime.datetime.now(datetime.timezone.utc).year

    for year in range(FIRST_YEAR, current_year + 1):
        unit = f"{topic}/{year}"
        if unit in done:
            results.append((unit, "skipped", None, None, "already done"))
            continue

        log_unit(session, unit, load_id, "running", 0, 0)
        try:
            repos, pages, is_complete, note = load_year(
                session, headers, topic, year, min_stars, load_id)
            # 'partial' (the current year) is not skipped next time,
            # so a later run picks up repositories created since.
            status = "done" if is_complete else "partial"
            log_unit(session, unit, load_id, status, repos, pages, note)
            results.append((unit, status, repos, pages, note))
        except Exception as error:  # noqa: BLE001 - record and continue
            message = f"{type(error).__name__}: {error}"[:1000]
            log_unit(session, unit, load_id, "failed", 0, 0, message)
            results.append((unit, "failed", None, None, message))

    return session.create_dataframe(results, schema=RESULT_SCHEMA)
$$;

-- =============================================================================
-- Run
--   1. Count-only check for all topics (writes nothing), then choose MIN_STARS:
--        CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB(NULL, 10, TRUE);
--   2. Test with the smallest topic, then check with ingestion/verify_github.sql:
--        CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('product-management', 10, FALSE);
--   3. Load the other topics, one call each. Re-running a call skips the years
--      already marked 'done'; the current year is marked 'partial'.
-- =============================================================================

-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('ux', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('ux-design', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('dbt', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('mlops', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('data-engineering', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('terraform', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('devops', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('kubernetes', 10, FALSE);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_GITHUB('machine-learning', 10, FALSE);
