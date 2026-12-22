/*
================================================================================
  learningPath | Loader: arXiv (computer science papers)
================================================================================
  Purpose : Harvest metadata for every paper in the arXiv computer science set
            ('cs') from the OAI-PMH feed into RAW_ARXIV.
  Run     : After sql/setup_schema.sql, sql/setup_external_access.sql and
            sql/setup_raw.sql. Call the procedure in chunks of years (see the
            end of this file); each call skips months that are already done.
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4 (Pipeline)

  How it works
    1. The feed is harvested one month at a time, by record datestamp (the
       date arXiv last changed the record). Each record has exactly one
       datestamp, so the monthly windows never overlap.
    2. Each response page is saved, gzipped, to
       @ARXIV_STAGE/oai/<yyyy-mm>/page_<nnnn>.xml.gz for lineage and re-parsing.
    3. Records are parsed and written to RAW_ARXIV with MERGE on arxiv_id,
       in batches. An existing paper is updated, never duplicated.
    4. RAW_LOAD_LOG gets one row per month: 'running' while harvesting, then
       'done' or 'failed'. Months marked 'done' are skipped on later calls,
       so an interrupted harvest resumes from the month where it stopped.

  Feed etiquette
    The procedure pauses between requests and honors HTTP 503 "Retry-After"
    responses, which is how arXiv asks harvesters to slow down.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(
    FROM_YEAR NUMBER,   -- first datestamp year to harvest
    TO_YEAR   NUMBER    -- last datestamp year to harvest (inclusive)
)
    RETURNS TABLE (
        load_unit    STRING,
        status       STRING,
        rows_merged  NUMBER,
        pages        NUMBER,
        message      STRING
    )
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python', 'requests')
    EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
    HANDLER = 'main'
    COMMENT = 'learningPath: harvest arXiv cs metadata into RAW_ARXIV (resumable, by month)'
    -- Caller's rights: the loader stages each batch in a temporary table before
    -- MERGE, and Snowflake does not allow owner's-rights procedures to create
    -- temporary tables. Owner and caller are both ALL_USERS_ROLE, so access
    -- is unchanged.
    EXECUTE AS CALLER
AS
$$
"""Harvest arXiv computer science metadata (OAI-PMH) into RAW_ARXIV."""

import calendar
import datetime
import gzip
import io
import json
import re
import time
import uuid
import xml.etree.ElementTree as ET
from typing import Dict, List, Optional, Tuple

import requests
from snowflake.snowpark import DataFrame, Session
from snowflake.snowpark.types import LongType, StringType, StructField, StructType

# ------------------------------------------------------------------------------
# Configuration
# ------------------------------------------------------------------------------
OAI_URL = "https://oaipmh.arxiv.org/oai"
OAI_SET = "cs"
OAI_METADATA_PREFIX = "arXiv"

SOURCE = "arxiv"
TARGET_TABLE = "BOOTCAMP.LEARNINGPATH.RAW_ARXIV"
LOG_TABLE = "BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG"
STAGE_PREFIX = "@BOOTCAMP.LEARNINGPATH.ARXIV_STAGE/oai"
BATCH_TEMP_TABLE = "ARXIV_BATCH_TMP"

HTTP_HEADERS = {"User-Agent": "learningPath-arxiv-loader"}
HTTP_TIMEOUT_SECONDS = 180
PAUSE_BETWEEN_REQUESTS_SECONDS = 3   # conservative pace for the shared feed
MAX_ATTEMPTS = 6                     # per request, including 503 retries
DEFAULT_RETRY_AFTER_SECONDS = 30     # when a 503 carries no Retry-After header
PAGES_PER_BATCH = 10                 # pages accumulated before each MERGE

NS = {
    "oai": "http://www.openarchives.org/OAI/2.0/",
    "arxiv": "http://arxiv.org/OAI/arXiv/",
}

BATCH_SCHEMA = StructType([
    StructField("ARXIV_ID", StringType()),
    StructField("OAI_DATESTAMP", StringType()),
    StructField("TITLE", StringType()),
    StructField("ABSTRACT", StringType()),
    StructField("AUTHORS", StringType()),
    StructField("CATEGORIES_JSON", StringType()),
    StructField("PRIMARY_CATEGORY", StringType()),
    StructField("LICENSE", StringType()),
    StructField("DOI", StringType()),
    StructField("CREATED_DATE", StringType()),
    StructField("UPDATED_DATE", StringType()),
    StructField("SOURCE_FILE", StringType()),
    StructField("RECORD_JSON", StringType()),
])

RESULT_SCHEMA = StructType([
    StructField("LOAD_UNIT", StringType()),
    StructField("STATUS", StringType()),
    StructField("ROWS_MERGED", LongType()),
    StructField("PAGES", LongType()),
    StructField("MESSAGE", StringType()),
])

# MERGE keeps one row per paper. A row is only overwritten by a record with the
# same or a newer datestamp, so re-harvesting old data never rolls a paper back.
MERGE_SQL = f"""
MERGE INTO {TARGET_TABLE} AS tgt
USING (
    SELECT
        arxiv_id,
        TO_DATE(oai_datestamp)               AS oai_datestamp,
        title,
        abstract,
        authors,
        PARSE_JSON(categories_json)::ARRAY   AS categories,
        primary_category,
        license,
        doi,
        TRY_TO_DATE(created_date)            AS created_date,
        TRY_TO_DATE(updated_date)            AS updated_date,
        source_file,
        PARSE_JSON(record_json)              AS record
    FROM {BATCH_TEMP_TABLE}
) AS src
ON tgt.arxiv_id = src.arxiv_id
WHEN MATCHED AND src.oai_datestamp >= tgt.oai_datestamp THEN UPDATE SET
    oai_datestamp    = src.oai_datestamp,
    title            = src.title,
    abstract         = src.abstract,
    authors          = src.authors,
    categories       = src.categories,
    primary_category = src.primary_category,
    license          = src.license,
    doi              = src.doi,
    created_date     = src.created_date,
    updated_date     = src.updated_date,
    source_file      = src.source_file,
    record           = src.record,
    load_id          = ?,
    loaded_at        = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN INSERT (
    arxiv_id, oai_datestamp, title, abstract, authors, categories,
    primary_category, license, doi, created_date, updated_date,
    source_file, record, load_id, loaded_at
) VALUES (
    src.arxiv_id, src.oai_datestamp, src.title, src.abstract, src.authors,
    src.categories, src.primary_category, src.license, src.doi,
    src.created_date, src.updated_date, src.source_file, src.record,
    ?, CURRENT_TIMESTAMP()
)
"""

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

BatchRow = Tuple[Optional[str], ...]


# ------------------------------------------------------------------------------
# Feed access
# ------------------------------------------------------------------------------
def fetch_page(params: Dict[str, str]) -> bytes:
    """Request one OAI-PMH page, retrying when arXiv asks us to wait.

    arXiv answers HTTP 503 with a Retry-After header when a harvester should
    slow down. Other transient failures are retried with a growing pause.
    """
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            response = requests.get(OAI_URL, params=params, headers=HTTP_HEADERS,
                                    timeout=HTTP_TIMEOUT_SECONDS)
        except requests.RequestException:
            if attempt == MAX_ATTEMPTS:
                raise
            time.sleep(DEFAULT_RETRY_AFTER_SECONDS * attempt)
            continue

        if response.status_code == 503 and attempt < MAX_ATTEMPTS:
            wait = response.headers.get("Retry-After", "")
            time.sleep(int(wait) if wait.isdigit() else DEFAULT_RETRY_AFTER_SECONDS)
            continue

        response.raise_for_status()
        return response.content

    raise RuntimeError("OAI-PMH request failed after all retries")


def save_page(session: Session, content: bytes, unit: str, page: int) -> str:
    """Save one response page, gzipped, to the arXiv stage; return its path.

    The file name is fixed per month and page, and overwrite=True replaces an
    earlier copy, so a re-run never creates duplicate files.
    """
    path = f"{STAGE_PREFIX}/{unit}/page_{page:04d}.xml.gz"
    session.file.put_stream(io.BytesIO(gzip.compress(content)), path,
                            auto_compress=False, overwrite=True)
    return path


# ------------------------------------------------------------------------------
# Parsing
# ------------------------------------------------------------------------------
def clean_text(value: Optional[str]) -> Optional[str]:
    """Collapse line breaks and repeated spaces from the feed's wrapped text."""
    if value is None:
        return None
    return re.sub(r"\s+", " ", value).strip() or None


def child_text(element: ET.Element, tag: str) -> Optional[str]:
    """Cleaned text of an arXiv metadata child element, or None if absent."""
    return clean_text(element.findtext(f"arxiv:{tag}", namespaces=NS))


def parse_record(record: ET.Element, source_file: str) -> Optional[BatchRow]:
    """Turn one OAI-PMH record into a batch row; None for deleted records."""
    header = record.find("oai:header", NS)
    if header is None or header.get("status") == "deleted":
        return None

    meta = record.find("oai:metadata/arxiv:arXiv", NS)
    if meta is None:
        return None

    authors = []
    for author in meta.findall("arxiv:authors/arxiv:author", NS):
        name = " ".join(filter(None, [child_text(author, "forenames"),
                                      child_text(author, "keyname"),
                                      child_text(author, "suffix")]))
        if name:
            authors.append(name)

    categories = (child_text(meta, "categories") or "").split()
    fields = {
        "arxiv_id": child_text(meta, "id"),
        "oai_datestamp": clean_text(header.findtext("oai:datestamp", namespaces=NS)),
        "title": child_text(meta, "title"),
        "abstract": child_text(meta, "abstract"),
        "authors": ", ".join(authors) or None,
        "categories": categories,
        "comments": child_text(meta, "comments"),
        "journal_ref": child_text(meta, "journal-ref"),
        "license": child_text(meta, "license"),
        "doi": child_text(meta, "doi"),
        "created": child_text(meta, "created"),
        "updated": child_text(meta, "updated"),
    }
    if not fields["arxiv_id"]:
        return None

    return (
        fields["arxiv_id"],
        fields["oai_datestamp"],
        fields["title"],
        fields["abstract"],
        fields["authors"],
        json.dumps(categories),
        categories[0] if categories else None,
        fields["license"],
        fields["doi"],
        fields["created"],
        fields["updated"],
        source_file,
        json.dumps(fields),
    )


# ------------------------------------------------------------------------------
# Writing
# ------------------------------------------------------------------------------
def merge_batch(session: Session, batch: Dict[str, BatchRow], load_id: str) -> int:
    """MERGE a batch into RAW_ARXIV; return the number of records in the batch.

    The batch is keyed by arxiv_id, so each paper appears at most once per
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
    """Record the state of one load unit (one month) in RAW_LOAD_LOG."""
    session.sql(LOG_SQL, params=[SOURCE, unit, load_id, status,
                                 rows, files, message]).collect()


def completed_units(session: Session) -> set:
    """Months already marked 'done' for this source."""
    rows = session.sql(
        f"SELECT load_unit FROM {LOG_TABLE} WHERE source = ? AND status = 'done'",
        params=[SOURCE],
    ).collect()
    return {row["LOAD_UNIT"] for row in rows}


# ------------------------------------------------------------------------------
# Harvest one month
# ------------------------------------------------------------------------------
def harvest_month(session: Session, year: int, month: int,
                  load_id: str) -> Tuple[int, int, bool]:
    """Harvest all records with a datestamp in one month.

    Returns (rows, pages, is_complete). The feed rejects an 'until' date in
    the future, so the current month is harvested up to today only and
    reported as partial; a later run fetches it again for the remaining days.
    """
    unit = f"{year}-{month:02d}"
    first_day = datetime.date(year, month, 1)
    last_day = datetime.date(year, month, calendar.monthrange(year, month)[1])
    # Today's date in UTC, so the result doesn't depend on the server's time zone.
    today = datetime.datetime.now(datetime.timezone.utc).date()

    # A month that has not started yet has nothing to harvest.
    if first_day > today:
        return 0, 0, False

    # Past month: harvest to its last day; the month is complete.
    # Current month: harvest to today only; the rest comes in a later run.
    is_complete = last_day < today
    until_day = last_day if is_complete else today

    params = {
        "verb": "ListRecords",
        "set": OAI_SET,
        "metadataPrefix": OAI_METADATA_PREFIX,
        # The feed expects dates as text in YYYY-MM-DD form; isoformat()
        # turns a Python date into exactly that, e.g. '2026-12-21'.
        "from": first_day.isoformat(),
        "until": until_day.isoformat(),
    }
    batch: Dict[str, BatchRow] = {}
    rows_merged = 0
    page = 0

    while True:
        content = fetch_page(params)
        root = ET.fromstring(content)

        # 'noRecordsMatch' is the feed's normal answer for an empty window.
        # A window before the feed's first datestamp (October 2005) is
        # rejected as 'start date too early'; it cannot hold records either.
        error = root.find("oai:error", NS)
        if error is not None:
            code, text = error.get("code"), error.text or ""
            if code == "noRecordsMatch":
                break
            if code == "badArgument" and "start date too early" in text:
                break
            raise RuntimeError(f"OAI-PMH error {code}: {text}")

        page += 1
        source_file = save_page(session, content, unit, page)
        for record in root.findall("oai:ListRecords/oai:record", NS):
            row = parse_record(record, source_file)
            if row is not None:
                batch[row[0]] = row   # a later copy of the same id replaces it

        if page % PAGES_PER_BATCH == 0:
            rows_merged += merge_batch(session, batch, load_id)
            batch = {}

        # An empty or missing resumption token means this was the last page.
        token = root.findtext("oai:ListRecords/oai:resumptionToken", namespaces=NS)
        if not token or not token.strip():
            break
        params = {"verb": "ListRecords", "resumptionToken": token.strip()}
        time.sleep(PAUSE_BETWEEN_REQUESTS_SECONDS)

    rows_merged += merge_batch(session, batch, load_id)
    return rows_merged, page, is_complete


# ------------------------------------------------------------------------------
# Entry point
# ------------------------------------------------------------------------------
def main(session: Session, from_year: int, to_year: int) -> DataFrame:
    load_id = f"arxiv-{uuid.uuid4()}"
    done = completed_units(session)
    results: List[Tuple] = []

    for year in range(int(from_year), int(to_year) + 1):
        for month in range(1, 13):
            unit = f"{year}-{month:02d}"
            if unit in done:
                results.append((unit, "skipped", None, None, "already done"))
                continue

            log_unit(session, unit, load_id, "running", 0, 0)
            try:
                rows, pages, is_complete = harvest_month(session, year, month, load_id)
                # 'partial' (current or future month) is not skipped next time,
                # so a later run picks up the rest of the month.
                status = "done" if is_complete else "partial"
                note = None if is_complete else "month not over; re-run later for the rest"
                log_unit(session, unit, load_id, status, rows, pages, note)
                results.append((unit, status, rows, pages, note))
            except Exception as error:  # noqa: BLE001 - record and continue
                message = f"{type(error).__name__}: {error}"[:1000]
                log_unit(session, unit, load_id, "failed", 0, 0, message)
                results.append((unit, "failed", None, None, message))

    return session.create_dataframe(results, schema=RESULT_SCHEMA)
$$;

-- =============================================================================
-- Run
--   1. Test with one year first, then check for duplicates with
--      ingestion/verify_arxiv.sql.
--   2. Harvest the rest in chunks. Re-running a chunk skips the months already
--      marked 'done'; months with no records finish immediately.
--   3. The current month is loaded up to today and marked 'partial'. Run its
--      year again after the month ends to complete it.
-- =============================================================================

-- Test
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2010, 2010);

-- Full harvest. The feed's first datestamp is in October 2005; months before
-- that are recorded as 'done' with 0 rows.
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2000, 2012);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2013, 2018);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2019, 2022);
-- CALL BOOTCAMP.LEARNINGPATH.LOAD_ARXIV(2023, 2026);
