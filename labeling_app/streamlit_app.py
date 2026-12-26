"""
learningPath labeling app
-------------------------
Shows the hand-labeling sample one resource at a time, so each one can be
labeled with a single click (technical manual 5.6).

Modes
  - Review (rubric v2): goes over all rows, shows the first-pass label and
    note, and saves a confirmed or changed label with reviewed_at.
  - Label: the first pass (rubric v1); kept for repeating the test.

Reads : BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE (dbt seed, 112 rows)
        BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS_PASS1 (first pass, read-only)
Writes: BOOTCAMP.LEARNINGPATH.LABELED_SAMPLE_ANSWERS (sql/setup_labeling.sql)

Each click is saved straight away with MERGE, so closing the app loses
nothing. The pipeline's domain is never shown, so the labeling stays blind.
When every row is done, the results can be downloaded as
labeled_sample_annotated.csv.
"""

import streamlit as st
from snowflake.snowpark.context import get_active_session

SCHEMA = "BOOTCAMP.LEARNINGPATH"
DOMAINS = ["data_ai", "devops", "pm", "ux", "none"]
REVIEW = "Review all (rubric v2)"
LABEL = "Label (first pass)"

# Rubric v2, same as docs/technical_manual.md 5.6; keep the two in step.
RUBRIC = """
**Ask: what would a learner browse for to find this?** Choose the one domain
whose learners would want it. Judge by the main topic (what a reader learns),
not by the tools used or the field it is applied to.

1. Read title and description; open the link only if needed.
2. If two fit, pick the one a learner is most likely to search; write the other in the note.
3. `none` only when no learner of the four domains would want it.

| Value | Main topic |
| --- | --- |
| `data_ai` | data engineering, analytics, ML, deep learning, NLP, computer vision, AI engineering |
| `devops` | delivery, testing and release, infrastructure, cloud and network operations, reliability, security operations |
| `pm` | discovery, PRDs, roadmaps, prioritization, metrics, go-to-market |
| `ux` | UX, interface and interaction design, accessibility, user research, how people use technology |
| `none` | none of the four |

**Grey areas** (examples are not from the sample)
- **ML in another field:** `data_ai` if read to learn an ML/data method (new MRI tumor model);
  `none` if mainly about the field, ML only a tool (clinical trial using an off-the-shelf model).
- **Vision, NLP, robot learning:** `data_ai` for a learning method (drone navigation training);
  `none` for hardware or control without learning (gripper design).
- **Networking, distributed, wireless:** `devops` for building, running, tuning systems
  (5G load balancing); `none` for communication or information theory (channel-code bound).
- **Security:** `devops` for securing and operating systems (phishing detection);
  `none` for pure cryptography or maths.
- **HCI, user studies:** `ux` when about how people use, perceive or trust an interface
  (older adults using a voice assistant); `none` for social behavior with no interface question.
- **Visualization:** `ux` for designing visuals for people (which charts people misread);
  `data_ai` for analysis or data methods (dashboard aggregate library).
- **Theory (logic, algorithms, maths):** `none`, unless clearly aimed at one practice
  (faster SQL joins → `data_ai`).
- **Tools for a profession (agents, skills, templates):** the profession served
  (PRD skill → `pm`, accessibility audit skill → `ux`); `data_ai` only for building AI.
- **Software engineering research:** `devops` (flaky tests in CI), unless it is a new ML model.

**Always:** translate non-English text first; if unsure, pick the best fit and say why
in the note; never leave it empty.
"""

session = get_active_session()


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


@st.cache_data
def load_pass1():
    """First-pass labels (rubric v1), keyed by resource_id. Never changed."""
    rows = session.sql(
        f"select resource_id, my_domain, note from {SCHEMA}.LABELED_SAMPLE_ANSWERS_PASS1"
    ).collect()
    return {r["RESOURCE_ID"]: (r["MY_DOMAIN"], r["NOTE"]) for r in rows}


def load_answers():
    """Current labels: resource_id -> (domain, note, reviewed)."""
    rows = session.sql(
        f"""
        select resource_id, my_domain, note, reviewed_at is not null as reviewed
        from {SCHEMA}.LABELED_SAMPLE_ANSWERS
        """
    ).collect()
    return {r["RESOURCE_ID"]: (r["MY_DOMAIN"], r["NOTE"], r["REVIEWED"]) for r in rows}


def save_answer(resource_id, domain, note, reviewed):
    """Insert or update one label (bound parameters, no string building).

    In review mode reviewed_at is set, whether the label was confirmed or changed.
    """
    session.sql(
        f"""
        merge into {SCHEMA}.LABELED_SAMPLE_ANSWERS as t
        using (
            select ? as resource_id, ? as my_domain, ? as note,
                iff(?, current_timestamp(), null) as reviewed_at
        ) as s
            on t.resource_id = s.resource_id
        when matched then update set
            my_domain = s.my_domain,
            note = s.note,
            labeled_at = current_timestamp(),
            reviewed_at = coalesce(s.reviewed_at, t.reviewed_at)
        when not matched then insert (resource_id, my_domain, note, reviewed_at)
            values (s.resource_id, s.my_domain, s.note, s.reviewed_at)
        """,
        params=[resource_id, domain, note or None, reviewed],
    ).collect()


sample = load_sample()
pass1 = load_pass1()
answers = load_answers()
total = len(sample)
ids = list(sample["RESOURCE_ID"])

st.title("learningPath labeling")
with st.sidebar:
    mode = st.radio("Mode", [REVIEW, LABEL])
    st.header("Rubric v2")
    st.markdown(RUBRIC)
reviewing = mode == REVIEW


def is_done(rid):
    """Reviewed (review mode) or labeled (label mode)."""
    if reviewing:
        return rid in answers and answers[rid][2]
    return rid in answers


# Start at the first row not done; afterwards keep the position across clicks.
pos_key = f"pos_{mode}"
if pos_key not in st.session_state:
    todo = [i for i, rid in enumerate(ids) if not is_done(rid)]
    st.session_state[pos_key] = todo[0] if todo else 0
pos = st.session_state[pos_key]

done = sum(is_done(rid) for rid in ids)
st.progress(
    done / total, text=f"{done} / {total} {'reviewed' if reviewing else 'labeled'}"
)

row = sample.iloc[pos]
rid = row["RESOURCE_ID"]
saved_domain, saved_note, reviewed = answers.get(rid, (None, None, False))

st.caption(f"Row {pos + 1} of {total} · data source: {row['DATA_SOURCE']}")
st.subheader(row["TITLE"])
st.markdown(f"[Open link]({row['URL']})")
st.write(row["DESCRIPTION"] or "_No description._")

if reviewing:
    first_domain, first_note = pass1.get(rid, (None, None))
    earlier = f"First pass: **{first_domain}**"
    if first_note:
        earlier += f" (note: {first_note})"
    st.info(earlier)
    if reviewed:
        st.success(f"Reviewed: **{saved_domain}**. Click a button to change it.")
    else:
        st.caption("Click the same domain to confirm it, or another to change it.")
elif saved_domain:
    st.info(f"Saved label: **{saved_domain}**. Click another button to change it.")

note = st.text_input(
    "Note (optional)", value=saved_note or "", key=f"note_{mode}_{rid}"
)

cols = st.columns(len(DOMAINS))
for col, domain in zip(cols, DOMAINS):
    if col.button(domain, key=f"{mode}_{domain}_{rid}", use_container_width=True):
        save_answer(rid, domain, note.strip(), reviewing)
        st.session_state[pos_key] = min(pos + 1, total - 1)
        st.rerun()

back, _, forward = st.columns([1, 4, 1])
if back.button("Back", disabled=pos == 0):
    st.session_state[pos_key] -= 1
    st.rerun()
if forward.button("Next", disabled=pos == total - 1):
    st.session_state[pos_key] += 1
    st.rerun()

if done == total:
    st.success("All rows reviewed." if reviewing else "All rows labeled.")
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
