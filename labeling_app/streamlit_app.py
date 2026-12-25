"""
learningPath labeling app
-------------------------
Shows the hand-labeling sample one resource at a time, so each one can be
labeled with a single click (technical manual 5.6).

Reads : BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE (dbt seed, 112 rows)
Writes: BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS (sql/setup_labeling.sql)

Each click is saved straight away with MERGE, so closing the app loses
nothing. The pipeline's domain is never shown, so the labeling stays blind.
When every row is labeled, the results can be downloaded as
labeled_sample_annotated.csv.
"""

import os

import streamlit as st

SCHEMA = "BOOTCAMP.LEARNINGPATH"
DOMAINS = ["data_ai", "devops", "pm", "ux", "none"]

# Same rubric as docs/technical_manual.md 5.6; keep the two in step.
RUBRIC = """
**Choose the one domain** a learner would browse to study what this resource
teaches. Judge by the main topic, not by the tools it uses.

| Value | Main topic |
| --- | --- |
| `data_ai` | data engineering, analytics, machine learning, AI engineering |
| `devops` | software delivery, testing and release, infrastructure, cloud operations, security operations |
| `pm` | product management: discovery, PRDs, roadmaps, prioritization, go-to-market |
| `ux` | user experience, interface and interaction design, user studies of how people use technology |
| `none` | none of the four (e.g. robotics, network theory, biology) |

**Tie-breakers**
- A tool aimed at one profession belongs to that profession: an AI skill that writes PRDs is `pm`.
- ML applied in another field is `data_ai` when the contribution is the model or method; `none` when ML is only a minor tool.
- A user study is `ux`, even of an AI system, if it is about how people use or trust it.
- Software engineering research (testing, refactoring, program repair) is `devops`, unless the contribution is a new ML model.
- Text not in English: translate it in the browser, then label as usual.

**If unsure:** pick the best fit and write why in the note.
Read the title and description first; open the link only if needed.
"""

session = st.connection(
    "snowflake", ttl=os.getenv("SNOWFLAKE_CONNECTION_TTL")
).session()


@st.cache_data
def load_sample():
    """The resources to label, in the fixed order of the seed."""
    return session.sql(
        f"""
        select resource_id, data_source, title, url, description
        from {SCHEMA}.LABELED_SAMPLE
        order by hash(resource_id, 'shuffle')
        """
    ).to_pandas()


def load_answers():
    """Labels saved so far, keyed by resource_id."""
    rows = session.sql(
        f"select resource_id, my_domain, note from {SCHEMA}.LABELED_SAMPLE_ANSWERS"
    ).collect()
    return {r["RESOURCE_ID"]: (r["MY_DOMAIN"], r["NOTE"]) for r in rows}


def save_answer(resource_id, domain, note):
    """Insert or update one label (bound parameters, no string building)."""
    session.sql(
        f"""
        merge into {SCHEMA}.LABELED_SAMPLE_ANSWERS as t
        using (select ? as resource_id, ? as my_domain, ? as note) as s
            on t.resource_id = s.resource_id
        when matched then update set
            my_domain = s.my_domain,
            note = s.note,
            labeled_at = current_timestamp()
        when not matched then insert (resource_id, my_domain, note)
            values (s.resource_id, s.my_domain, s.note)
        """,
        params=[resource_id, domain, note or None],
    ).collect()


sample = load_sample()
answers = load_answers()
total = len(sample)

# Start at the first unlabeled row; afterwards keep the position across clicks.
if "pos" not in st.session_state:
    unlabeled = [i for i, rid in enumerate(sample["RESOURCE_ID"]) if rid not in answers]
    st.session_state.pos = unlabeled[0] if unlabeled else 0

st.title("learningPath labeling")
with st.sidebar:
    st.header("Rubric")
    st.markdown(RUBRIC)

done = len(answers)
st.progress(done / total, text=f"{done} / {total} labeled")

row = sample.iloc[st.session_state.pos]
rid = row["RESOURCE_ID"]
saved_domain, saved_note = answers.get(rid, (None, None))

st.caption(
    f"Row {st.session_state.pos + 1} of {total} · data source: {row['DATA_SOURCE']}"
)
st.subheader(row["TITLE"])
st.markdown(f"[Open link]({row['URL']})")
st.write(row["DESCRIPTION"] or "_No description._")
if saved_domain:
    st.info(f"Saved label: **{saved_domain}**. Click another button to change it.")

note = st.text_input("Note (optional)", value=saved_note or "", key=f"note_{rid}")

cols = st.columns(len(DOMAINS))
for col, domain in zip(cols, DOMAINS):
    if col.button(domain, key=f"{domain}_{rid}", use_container_width=True):
        save_answer(rid, domain, note.strip())
        st.session_state.pos = min(st.session_state.pos + 1, total - 1)
        st.rerun()

back, _, forward = st.columns([1, 4, 1])
if back.button("Back", disabled=st.session_state.pos == 0):
    st.session_state.pos -= 1
    st.rerun()
if forward.button("Next", disabled=st.session_state.pos == total - 1):
    st.session_state.pos += 1
    st.rerun()

if done == total:
    st.success("All rows labeled.")
    export = sample.copy()
    export["MY_DOMAIN"] = export["RESOURCE_ID"].map(lambda r: answers[r][0])
    export["NOTE"] = export["RESOURCE_ID"].map(lambda r: answers[r][1] or "")
    export.columns = [c.lower() for c in export.columns]
    st.download_button(
        "Download labeled_sample_annotated.csv",
        export.to_csv(index=False),
        file_name="labeled_sample_annotated.csv",
        mime="text/csv",
    )
