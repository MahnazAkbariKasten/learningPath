"""learningPath: catalog, review queue and agent log, and pipeline runs."""

import streamlit as st

st.set_page_config(page_title="learningPath", layout="wide")

page = st.navigation(
    [
        st.Page(
            "app_pages/catalog.py",
            title="Catalog",
            icon=":material/library_books:",
        ),
        st.Page(
            "app_pages/review_queue_agent_log.py",
            title="Review Queue + Agent Log",
            icon=":material/fact_check:",
        ),
        st.Page(
            "app_pages/pipeline_runs.py",
            title="Pipeline Runs",
            icon=":material/monitoring:",
        ),
    ],
    position="top",
)

st.title(f"learningPath · {page.title}")
page.run()
