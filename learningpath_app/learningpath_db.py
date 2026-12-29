"""Shared connection and helpers for the learningPath app pages."""

import os

import pandas as pd
import streamlit as st

SCHEMA = "BOOTCAMP.LEARNINGPATH"


def session():
    """Snowpark session from the app's Snowflake connection (owner's rights)."""
    conn = st.connection("snowflake", ttl=os.getenv("SNOWFLAKE_CONNECTION_TTL"))
    return conn.session()


def run_query(sql: str, params: list | None = None) -> pd.DataFrame:
    """Run fixed SQL with bound values (qmark placeholders) and return a DataFrame."""
    return session().sql(sql, params=params or []).to_pandas()


def viewer() -> str:
    """Snowflake username of the person viewing the app."""
    # st.user replaced st.experimental_user in newer Streamlit versions.
    user = getattr(st, "user", None) or st.experimental_user
    return (user.user_name or "").upper()
