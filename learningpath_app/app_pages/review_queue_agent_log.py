"""Review Queue and Agent Log: resolve review tasks, see why resources were decided."""

import pandas as pd
import streamlit as st

from learningpath_db import run_query, session, viewer

REVIEW_REASON_HELP = {
    "DOMAIN_UNCLEAR": "The domain scores are too close or too low. Pick the domain.",
    "EXTRACTION_UNCERTAIN": (
        "The AI wasn't sure about at least one of format, price or hours. The "
        "highlighted fields below are the ones to check against the source file."
    ),
    "AI_ANSWER_UNREADABLE": "The AI check gave no usable answer. Decide yourself.",
}

# Fields at or above this AI confidence are trusted (technical manual 5.3).
TRUST_LEVEL = 0.80
# Extracted field: label, value column, score column, counts toward review.
# Review is triggered by the lowest score among format, price and hours
# (int_resource_quality.sql); the other scores are shown for context.
FIELDS = [
    ("Format", "FORMAT", "FORMAT_SCORE", True),
    ("Price", "PRICE", "PRICE_SCORE", True),
    ("Hours", "EST_HOURS", "EST_HOURS_SCORE", True),
    ("Cost", "COST_TYPE", "COST_TYPE_SCORE", False),
    ("Prerequisites", "PREREQUISITES", "PREREQUISITES_SCORE", False),
    ("Level", "LEVEL", "LEVEL_CONFIDENCE", False),
]


@st.cache_data(ttl=60, show_spinner=False)
def load_open_tasks() -> pd.DataFrame:
    return run_query(
        """
        select
            q.task_id,
            q.resource_id,
            q.reason,
            q.created_at,
            c.title,
            c.url,
            c.data_source,
            array_to_string(c.domains, ', ') as domains,
            c.cost_type,
            c.price,
            c.est_hours,
            c.format,
            c.level,
            c.extraction_confidence,
            c.source_file_path,
            c.prerequisites,
            x.cost_type_score,
            x.price_score,
            x.est_hours_score,
            x.format_score,
            x.prerequisites_score,
            x.level_confidence,
            x.level_reason,
            l.decision_step,
            l.evidence
        from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE as q
        inner join BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG as c
            on q.resource_id = c.resource_id
        left join BOOTCAMP.LEARNINGPATH.STG_EXTRACTED_DOCS as x
            on c.source_file_path = x.file_path
        left join BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG as l
            on q.run_id = l.run_id and q.resource_id = l.resource_id
        where q.status = 'open'
        order by q.created_at, c.title
        """
    )


def field_checks(task: pd.Series) -> pd.DataFrame:
    """One row per extracted field: value, AI confidence, and whether to check it."""
    rows = []
    for label, value_col, score_col, counts in FIELDS:
        value = task[value_col]
        score = task[score_col]
        low = pd.notna(score) and score < TRUST_LEVEL
        rows.append(
            {
                "Field": label,
                "Extracted value": "—" if pd.isna(value) else str(value),
                "AI confidence": None if pd.isna(score) else float(score),
                "Check": "Check" if low else "",
                "Sent to review": "yes" if low and counts else "",
            }
        )
    return pd.DataFrame(rows)


def highlight_low(row: pd.Series) -> list[str]:
    color = "background-color: #fde2e1" if row["Check"] else ""
    return [color] * len(row)


@st.cache_data(ttl=600, show_spinner=False)
def load_source_text(source_file_path: str) -> str | None:
    """Text of a README on its stage; None for files that aren't text (PDFs)."""
    if not source_file_path.lower().endswith(".md"):
        return None
    stage, _, path = source_file_path.partition("/")
    stream = session().file.get_stream(f"@BOOTCAMP.LEARNINGPATH.{stage}/{path}")
    return stream.read().decode("utf-8", errors="replace")


def decide(task_id: str, approve: bool, note: str) -> bool:
    """Close one open review task and record its outcome, in one transaction.

    Approve: CATALOG_PUBLISHED, reason REVIEWER_APPROVED.
    Reject: CATALOG_REJECTED, reason REVIEWER_REJECTED.
    Returns False when the task was no longer open.
    """
    s = session()
    s.sql("begin").collect()
    try:
        updated = s.sql(
            """
            update BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
            set status = ?, reviewer = ?, reviewer_note = ?,
                reviewed_at = current_timestamp()
            where task_id = ? and status = 'open'
            """,
            params=["approved" if approve else "rejected", viewer(), note, task_id],
        ).collect()[0][0]
        if updated != 1:
            s.sql("rollback").collect()
            return False
        # One outcome per resource: remove any earlier outcome first.
        for table in ("CATALOG_PUBLISHED", "CATALOG_REJECTED"):
            s.sql(
                f"""
                delete from BOOTCAMP.LEARNINGPATH.{table}
                where resource_id = (
                    select resource_id from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
                    where task_id = ?
                )
                """,
                params=[task_id],
            ).collect()
        if approve:
            s.sql(
                """
                insert into BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED
                    (resource_id, run_id, reason, published_at)
                select resource_id, run_id, 'REVIEWER_APPROVED', current_timestamp()
                from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
                where task_id = ?
                """,
                params=[task_id],
            ).collect()
        else:
            s.sql(
                """
                insert into BOOTCAMP.LEARNINGPATH.CATALOG_REJECTED
                    (resource_id, run_id, reason, ai_explanation, rejected_at)
                select resource_id, run_id, 'REVIEWER_REJECTED', null,
                    current_timestamp()
                from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
                where task_id = ?
                """,
                params=[task_id],
            ).collect()
        s.sql("commit").collect()
        return True
    except Exception:
        s.sql("rollback").collect()
        raise


@st.cache_data(ttl=300, show_spinner=False)
def load_runs() -> pd.DataFrame:
    return run_query(
        """
        select
            run_id,
            min(created_at) as run_at,
            any_value(agent_version) as agent_version,
            action,
            reason,
            count(*) as decisions
        from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
        where run_id in (
            select run_id from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
            group by run_id
            order by min(created_at) desc
            limit 10
        )
        group by run_id, action, reason
        order by run_at desc, action, reason
        """
    )


@st.cache_data(ttl=300, show_spinner=False)
def find_resources(term: str) -> pd.DataFrame:
    return run_query(
        """
        select resource_id, title, data_source
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG
        where title ilike ?
        order by title
        limit 20
        """,
        [f"%{term}%"],
    )


def load_history(resource_id: str) -> pd.DataFrame:
    """Every agent decision and review outcome for one resource, oldest first."""
    return run_query(
        """
        select
            created_at as decided_at,
            'agent' as decided_by_kind,
            action,
            reason,
            decision_step,
            decided_by,
            model,
            agent_version,
            ai_explanation,
            null as reviewer_note
        from BOOTCAMP.LEARNINGPATH.AGENT_ACTION_LOG
        where resource_id = ?
        union all
        select
            reviewed_at,
            'reviewer',
            iff(status = 'approved', 'PUBLISH', 'REJECT'),
            iff(status = 'approved', 'REVIEWER_APPROVED', 'REVIEWER_REJECTED'),
            'human_review',
            reviewer,
            null,
            null,
            null,
            reviewer_note
        from BOOTCAMP.LEARNINGPATH.REVIEW_QUEUE
        where resource_id = ? and status in ('approved', 'rejected')
        order by decided_at
        """,
        [resource_id, resource_id],
    )


queue_tab, log_tab = st.tabs(["Review Queue", "Agent Log"])

with queue_tab:
    st.caption(
        "Resources the Curator agent sent to review instead of publishing. "
        "Approve publishes the resource; Reject removes it. Your username and "
        "note are saved."
    )
    with st.spinner("Loading open review tasks..."):
        tasks = load_open_tasks()
    if tasks.empty:
        st.success("No open review tasks.")
    else:
        st.write(f"**{len(tasks)}** open review tasks · click a row to review it")
        table = tasks[["TITLE", "REASON", "DATA_SOURCE", "EXTRACTION_CONFIDENCE"]]
        table_config = {
            "TITLE": "Title",
            "REASON": "Reason",
            "DATA_SOURCE": "Source",
            "EXTRACTION_CONFIDENCE": st.column_config.NumberColumn(
                "Extraction confidence", format="%.2f"
            ),
        }
        try:
            event = st.dataframe(
                table,
                hide_index=True,
                use_container_width=True,
                column_config=table_config,
                key="review_table",
                on_select="rerun",
                selection_mode="single-row",
            )
            picked = event.selection.rows
            row = picked[0] if picked else 0
        except TypeError:
            # Streamlit without row selection: choose the task from a list.
            st.dataframe(
                table,
                hide_index=True,
                use_container_width=True,
                column_config=table_config,
            )
            labels = {r.TASK_ID: f"{r.TITLE}  ({r.REASON})" for r in tasks.itertuples()}
            chosen = st.selectbox(
                "Task to review", list(labels), format_func=labels.get
            )
            row = int(tasks.index[tasks["TASK_ID"] == chosen][0])
        task_id = tasks["TASK_ID"].iloc[row]
        task = tasks.set_index("TASK_ID").loc[task_id]
        st.divider()
        st.subheader(f"Reviewing task {row + 1} of {len(tasks)}")
        st.info(REVIEW_REASON_HELP.get(task["REASON"], task["REASON"]))
        st.markdown(
            f"**[{task['TITLE']}]({task['URL']})** · {task['DATA_SOURCE']} · "
            f"domains: {task['DOMAINS']}"
        )

        checks = field_checks(task)
        to_check = checks.loc[checks["Check"] != "", "Field"].tolist()
        if to_check:
            st.warning(
                "Check these fields against the source file: "
                + ", ".join(to_check)
                + f" (AI confidence below {TRUST_LEVEL:.2f})."
            )
        cols = st.columns([1, 1])
        with cols[0]:
            st.markdown("**Extracted fields**")
            st.dataframe(
                checks.style.apply(highlight_low, axis=1).format(
                    {"AI confidence": "{:.2f}"}, na_rep="—"
                ),
                hide_index=True,
                use_container_width=True,
            )
            if pd.notna(task["LEVEL_REASON"]):
                st.caption(f"Level reason: {task['LEVEL_REASON']}")
            with st.expander("Agent's evidence"):
                st.caption(f"Decision step: {task['DECISION_STEP']}")
                st.json(task["EVIDENCE"] or {}, expanded=False)
        with cols[1]:
            st.markdown(f"**Source file** · `{task['SOURCE_FILE_PATH']}`")
            text = None
            if pd.notna(task["SOURCE_FILE_PATH"]):
                with st.spinner("Loading the source file..."):
                    text = load_source_text(task["SOURCE_FILE_PATH"])
            if text is None:
                st.write("This file can't be shown here. Open the link above.")
            else:
                with st.container(height=420):
                    st.markdown(text)
        note = st.text_input("Note (optional)", key=f"note_{task_id}")
        cols = st.columns(2)
        for col, approve, label, done_label in (
            (cols[0], True, "Approve", "Approved"),
            (cols[1], False, "Reject", "Rejected"),
        ):
            with col:
                if st.button(label, key=f"{label}_{task_id}", type="primary"):
                    done = decide(task_id, approve, note.strip())
                    load_open_tasks.clear()
                    if done:
                        st.toast(f"{done_label}: {task['TITLE']}")
                    else:
                        st.warning("Someone already decided this task.")
                    st.rerun()

with log_tab:
    st.caption(
        "Every decision the Curator agent made, by run, and the full history "
        "of one resource, including reviewer decisions."
    )
    with st.spinner("Loading agent runs..."):
        runs = load_runs()
    st.subheader("Latest runs")
    st.dataframe(
        runs,
        hide_index=True,
        use_container_width=True,
        column_config={
            "RUN_ID": "Run",
            "RUN_AT": st.column_config.DatetimeColumn(
                "Run at", format="YYYY-MM-DD HH:mm"
            ),
            "AGENT_VERSION": "Agent version",
            "ACTION": "Action",
            "REASON": "Reason",
            "DECISIONS": st.column_config.NumberColumn("Decisions", format="%d"),
        },
    )

    st.subheader("History of one resource")
    term = st.text_input("Find a resource by title", max_chars=100).strip()
    if term:
        with st.spinner("Searching..."):
            found = find_resources(term)
        if found.empty:
            st.write("No resource matches.")
        else:
            names = {
                row.RESOURCE_ID: f"{row.TITLE}  ({row.DATA_SOURCE})"
                for row in found.itertuples()
            }
            resource_id = st.selectbox("Resource", list(names), format_func=names.get)
            with st.spinner("Loading history..."):
                history = load_history(resource_id)
            st.dataframe(history, hide_index=True, use_container_width=True)
