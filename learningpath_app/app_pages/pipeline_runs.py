"""Pipeline Runs: live status of the RUN_PIPELINE task graph and its load units."""

import pandas as pd
import streamlit as st

from learningpath_db import run_query, session, viewer

# Only this user may start a pipeline run, until role-based permissions exist
# (project notes, backlog).
PIPELINE_ADMIN = "MANA"
NO_PERMISSION = "You need permission to run the pipeline. Contact the admin."
STEPS = [
    "RUN_PIPELINE",
    "PIPELINE_LOAD",
    "PIPELINE_EXTRACT",
    "PIPELINE_DBT_BUILD",
    "PIPELINE_AGENT",
]


def load_latest_run() -> pd.DataFrame:
    """Each step of the latest pipeline run, from TASK_HISTORY."""
    return run_query(
        """
        with latest as (
            select graph_run_group_id
            from table(BOOTCAMP.INFORMATION_SCHEMA.TASK_HISTORY(
                scheduled_time_range_start =>
                    dateadd('day', -7, current_timestamp()),
                task_name => 'RUN_PIPELINE'))
            where database_name = 'BOOTCAMP' and schema_name = 'LEARNINGPATH'
            order by scheduled_time desc
            limit 1
        )
        select
            h.name as step,
            h.state,
            h.query_start_time as started_at,
            h.completed_time as finished_at,
            datediff('second', h.query_start_time,
                coalesce(h.completed_time, current_timestamp())) as seconds,
            h.error_message
        from table(BOOTCAMP.INFORMATION_SCHEMA.TASK_HISTORY(
            scheduled_time_range_start => dateadd('day', -7, current_timestamp()),
            result_limit => 1000)) as h
        inner join latest as l
            on h.graph_run_group_id = l.graph_run_group_id
        where h.database_name = 'BOOTCAMP' and h.schema_name = 'LEARNINGPATH'
        order by h.scheduled_time
        """
    )


def load_units(since) -> pd.DataFrame:
    """Load units this run finished or is working on, by source and status."""
    return run_query(
        """
        select
            source,
            status,
            count(*) as load_units,
            sum(rows_merged) as rows_merged,
            max(coalesce(finished_at, started_at)) as last_change
        from BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG
        where coalesce(finished_at, started_at) >= ?::timestamp_tz
        group by source, status
        order by source, status
        """,
        # Bound as ISO text: the connector can't bind a pandas Timestamp.
        [pd.Timestamp(since).isoformat()],
    )


def load_failed_units() -> pd.DataFrame:
    return run_query(
        """
        select source, load_unit, finished_at, message
        from BOOTCAMP.LEARNINGPATH.RAW_LOAD_LOG
        where status = 'failed'
        order by finished_at desc
        limit 50
        """
    )


def start_run() -> None:
    # Checked again here: a greyed-out button alone is not a permission check.
    if viewer() != PIPELINE_ADMIN:
        st.session_state.start_message = ("error", NO_PERMISSION)
        return
    session().sql("execute task BOOTCAMP.LEARNINGPATH.RUN_PIPELINE").collect()
    st.session_state.start_message = (
        "success",
        "Pipeline run started. The steps appear below within a minute.",
    )


st.caption(
    "Live status of the pipeline task graph: load → extract → dbt build → "
    "agent. Each step starts only after the one before it succeeds."
)

allowed = viewer() == PIPELINE_ADMIN
st.button(
    "Start pipeline run",
    type="primary",
    disabled=not allowed,
    on_click=start_run,
    help=None if allowed else NO_PERMISSION,
)
if not allowed:
    st.caption(NO_PERMISSION)
if "start_message" in st.session_state:
    kind, text = st.session_state.pop("start_message")
    getattr(st, kind)(text)

auto = st.toggle("Refresh every 30 seconds", value=True)


@st.fragment(run_every=30 if auto else None)
def live_status() -> None:
    steps = load_latest_run()
    st.caption(f"Checked {pd.Timestamp.now(tz='UTC'):%Y-%m-%d %H:%M:%S} UTC")
    if steps.empty:
        st.info("No pipeline run in the last 7 days.")
        return

    states = dict(zip(steps["STEP"], steps["STATE"]))
    if any(s in ("FAILED", "CANCELLED") for s in states.values()):
        st.error("Failed pipeline run: a step ended with an error (see below).")
    elif states.get("PIPELINE_AGENT") == "SUCCEEDED":
        st.success("Pipeline run succeeded: every step finished.")
    else:
        st.info("Pipeline run in progress.")

    st.subheader("Steps of the latest run")
    order = {name: i for i, name in enumerate(STEPS)}
    steps = steps.sort_values("STEP", key=lambda c: c.map(order))
    st.dataframe(
        steps,
        hide_index=True,
        use_container_width=True,
        column_config={
            "STEP": "Step",
            "STATE": "State",
            "STARTED_AT": st.column_config.DatetimeColumn(
                "Started", format="YYYY-MM-DD HH:mm:ss"
            ),
            "FINISHED_AT": st.column_config.DatetimeColumn(
                "Finished", format="YYYY-MM-DD HH:mm:ss"
            ),
            "SECONDS": st.column_config.NumberColumn("Seconds", format="%d"),
            "ERROR_MESSAGE": "Error message",
        },
    )

    st.subheader("Load units in this run")
    started = steps["STARTED_AT"].dropna().min()
    units = load_units(started) if pd.notna(started) else pd.DataFrame()
    if units.empty:
        st.write("No load units yet.")
    else:
        st.dataframe(
            units,
            hide_index=True,
            use_container_width=True,
            column_config={
                "SOURCE": "Source",
                "STATUS": "Status",
                "LOAD_UNITS": st.column_config.NumberColumn("Load units", format="%d"),
                "ROWS_MERGED": st.column_config.NumberColumn(
                    "Rows merged", format="%d"
                ),
                "LAST_CHANGE": st.column_config.DatetimeColumn(
                    "Last change", format="YYYY-MM-DD HH:mm:ss"
                ),
            },
        )

    failed = load_failed_units()
    st.subheader("Failed load units")
    if failed.empty:
        st.write("None. Every load unit is done or partial.")
    else:
        st.dataframe(failed, hide_index=True, use_container_width=True)


live_status()
