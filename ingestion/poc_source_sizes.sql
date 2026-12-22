/*
================================================================================
  learningPath | Row-count proof of concept (POC)
================================================================================
  Purpose : Before loading anything, ask each source how many records it has,
            and confirm Snowflake can reach each full-load route.
  Run     : After sql/setup_schema.sql and sql/setup_external_access.sql.
            Takes about 2 minutes (pauses respect the sources' rate limits).
  Role    : ALL_USERS_ROLE
  Docs    : docs/technical_manual.md, section 4.4 (Source-size proof of concept)

  Output  : One row per source item and metric:
              source | item | domain | metric | value | status
            status = 'ok', or the error message when a request failed.

  Note    : These are totals reported by the sources, not the deliverable.
            The 1M proof is the count taken in dbt staging after dedup.

  History : Kept as run on 2026-12-20; its results are in the technical manual
            4.4. Stack Exchange was removed from the MVP afterwards (see
            docs/decision_log.md, 2026-12-21) and its hosts were removed from
            the network rule, so a re-run now reports errors for the Stack
            Exchange rows. The arXiv and GitHub rows are unaffected.
================================================================================
*/

USE ROLE ALL_USERS_ROLE;
USE SCHEMA BOOTCAMP.LEARNINGPATH;

CREATE OR REPLACE PROCEDURE BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES()
    RETURNS TABLE (
        source STRING,
        item   STRING,
        domain STRING,
        metric STRING,
        value  NUMBER,
        status STRING
    )
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python', 'requests')
    EXTERNAL_ACCESS_INTEGRATIONS = (LEARNINGPATH_EXTERNAL_ACCESS)
    HANDLER = 'main'
    COMMENT = 'learningPath: row-count POC - source totals and route checks'
AS
$$
"""Report record totals per source and domain, and check each download route."""

import time
import xml.etree.ElementTree as ET
from typing import Callable, List, Optional, Tuple

import requests
from snowflake.snowpark import DataFrame, Session
from snowflake.snowpark.types import LongType, StringType, StructField, StructType

# ------------------------------------------------------------------------------
# Configuration: which source items count toward which domain
# ------------------------------------------------------------------------------
ARXIV_CATEGORIES = {
    "cs.DB": "Data/AI",   # Databases
    "cs.LG": "Data/AI",   # Machine Learning
    "cs.AI": "Data/AI",   # Artificial Intelligence
    "cs.SE": "DevOps",    # Software Engineering
    "cs.HC": "UX",        # Human-Computer Interaction
}

STACKEXCHANGE_SITES = {
    "datascience": "Data/AI",
    "devops": "DevOps",
    "pm": "PM",
    "ux": "UX",
}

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

HTTP_HEADERS = {"User-Agent": "learningPath-source-poc"}
HTTP_TIMEOUT_SECONDS = 120

ARXIV_PAUSE_SECONDS = 3    # arXiv asks clients to wait 3 s between requests
GITHUB_PAUSE_SECONDS = 7   # unauthenticated GitHub search: 10 requests/minute

RESULT_SCHEMA = StructType([
    StructField("SOURCE", StringType()),
    StructField("ITEM", StringType()),
    StructField("DOMAIN", StringType()),
    StructField("METRIC", StringType()),
    StructField("VALUE", LongType()),
    StructField("STATUS", StringType()),
])

ResultRow = Tuple[str, str, str, str, Optional[int], str]


# ------------------------------------------------------------------------------
# Source requests: each returns one integer total, or raises on failure
# ------------------------------------------------------------------------------
def arxiv_category_total(category: str) -> int:
    """Number of arXiv papers listed in one category (search API)."""
    response = requests.get(
        "https://export.arxiv.org/api/query",
        # max_results=1: a request with 0 returned HTTP 500 in testing
        params={"search_query": f"cat:{category}", "max_results": 1},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    namespace = {"opensearch": "http://a9.com/-/spec/opensearch/1.1/"}
    root = ET.fromstring(response.content)
    return int(root.find("opensearch:totalResults", namespace).text)


def arxiv_oai_cs_total() -> int:
    """Size of the arXiv 'cs' set in the OAI-PMH feed (the full-load route).

    The first page of a harvest carries a resumption token whose
    completeListSize attribute is the total number of records in the set.
    """
    response = requests.get(
        "https://oaipmh.arxiv.org/oai",
        params={"verb": "ListRecords", "set": "cs", "metadataPrefix": "arXiv"},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    namespace = {"oai": "http://www.openarchives.org/OAI/2.0/"}
    token = ET.fromstring(response.content).find(".//oai:resumptionToken", namespace)
    return int(token.attrib["completeListSize"])


def stackexchange_site_totals(site: str) -> dict:
    """Question and answer totals for one Stack Exchange site."""
    response = requests.get(
        "https://api.stackexchange.com/2.3/info",
        params={"site": site},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    return response.json()["items"][0]


def stackexchange_dump_bytes(site: str) -> int:
    """Size of the site's data dump file; also proves the download is reachable."""
    response = requests.head(
        f"https://archive.org/download/stackexchange/{site}.stackexchange.com.7z",
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
        allow_redirects=True,
    )
    response.raise_for_status()
    return int(response.headers["Content-Length"])


def github_topic_total(topic: str) -> int:
    """Number of public GitHub repositories tagged with one topic."""
    response = requests.get(
        "https://api.github.com/search/repositories",
        params={"q": f"topic:{topic}", "per_page": 1},
        headers=HTTP_HEADERS,
        timeout=HTTP_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    return int(response.json()["total_count"])


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------
def measure(source: str, item: str, domain: str, metric: str,
            request: Callable[[], int]) -> ResultRow:
    """Run one request and return a result row.

    A failure is recorded in the status column instead of stopping the run,
    so one unreachable source does not hide the results of the others.
    """
    try:
        return (source, item, domain, metric, request(), "ok")
    except Exception as error:  # noqa: BLE001 - report any failure as data
        return (source, item, domain, metric, None, f"error: {error}"[:500])


# ------------------------------------------------------------------------------
# Entry point
# ------------------------------------------------------------------------------
def main(session: Session) -> DataFrame:
    rows: List[ResultRow] = []

    # arXiv: papers per category, then the full-load feed size
    for category, domain in ARXIV_CATEGORIES.items():
        rows.append(measure("arxiv", category, domain, "papers",
                            lambda: arxiv_category_total(category)))
        time.sleep(ARXIV_PAUSE_SECONDS)
    rows.append(measure("arxiv", "set:cs (OAI-PMH)", "all", "records",
                        arxiv_oai_cs_total))

    # Stack Exchange: one API call per site gives both totals
    for site, domain in STACKEXCHANGE_SITES.items():
        try:
            totals = stackexchange_site_totals(site)
            rows.append(("stackexchange", site, domain, "questions",
                         int(totals["total_questions"]), "ok"))
            rows.append(("stackexchange", site, domain, "answers",
                         int(totals["total_answers"]), "ok"))
        except Exception as error:  # noqa: BLE001 - report any failure as data
            rows.append(("stackexchange", site, domain, "questions+answers",
                         None, f"error: {error}"[:500]))
        rows.append(measure("stackexchange", site, domain, "dump_bytes",
                            lambda: stackexchange_dump_bytes(site)))

    # GitHub: repositories per topic
    for topic, domain in GITHUB_TOPICS.items():
        rows.append(measure("github", topic, domain, "repos",
                            lambda: github_topic_total(topic)))
        time.sleep(GITHUB_PAUSE_SECONDS)

    return session.create_dataframe(rows, schema=RESULT_SCHEMA)
$$;

-- Run the POC
CALL BOOTCAMP.LEARNINGPATH.POC_SOURCE_SIZES();
