"""Catalog: search and filter the published learning resources."""

import json

import pandas as pd
import streamlit as st

from learningpath_db import run_query

PAGE_SIZE = 200

# Sort options: label -> ORDER BY column (fixed list; a column name can't be a
# bound parameter).
SORT_COLUMNS = {
    "Last loaded": "c.loaded_at",
    "Domain confidence": "c.domain_confidence",
    "Title": "c.title",
}
DOMAIN_LABELS = {
    "data_ai": "Data/AI",
    "devops": "DevOps",
    "pm": "Product Management",
    "ux": "UX Design",
}


@st.cache_data(ttl=600, show_spinner=False)
def load_header() -> pd.DataFrame:
    return run_query(
        """
        select
            count(*) as published,
            max(c.loaded_at) as last_refreshed
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG as c
        inner join BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED as p
            on c.resource_id = p.resource_id
        """
    )


@st.cache_data(ttl=3600, show_spinner=False)
def load_filter_values() -> pd.DataFrame:
    return run_query(
        """
        select
            array_agg(distinct data_source) as data_source,
            array_agg(distinct cost_type) as cost_type,
            array_agg(distinct length_type) as length_type,
            array_agg(distinct format) as format,
            array_agg(distinct level) as level
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG
        """
    )


def build_where(filters: dict) -> tuple[str, list]:
    """Fixed SQL conditions for the chosen filters, with their bound values."""
    conditions, params = [], []
    if filters["search"]:
        conditions.append("(c.title ilike ? or c.description ilike ?)")
        term = f"%{filters['search']}%"
        params += [term, term]
    if filters["domain"]:
        conditions.append("array_contains(?::variant, c.domains)")
        params.append(filters["domain"])
    for column in ("data_source", "cost_type", "length_type", "format", "level"):
        if filters[column]:
            conditions.append(f"c.{column} = ?")
            params.append(filters[column])
    where = " and ".join(conditions) if conditions else "true"
    return where, params


@st.cache_data(ttl=600, show_spinner=False)
def load_page(filters: dict, sort: str, descending: bool, offset: int):
    where, params = build_where(filters)
    order = SORT_COLUMNS[sort] + (" desc" if descending else " asc")
    rows = run_query(
        f"""
        select
            c.title,
            c.url,
            c.data_source,
            array_to_string(c.domains, ', ') as domains,
            c.domain_confidence,
            c.format,
            c.level,
            c.est_hours,
            c.length_type,
            c.cost_type,
            c.price,
            c.content_note,
            c.source_file_path,
            c.loaded_at
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG as c
        inner join BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED as p
            on c.resource_id = p.resource_id
        where {where}
        order by {order} nulls last, c.resource_id
        limit {PAGE_SIZE} offset ?
        """,
        params + [int(offset)],
    )
    total = run_query(
        f"""
        select count(*) as n
        from BOOTCAMP.LEARNINGPATH.DIM_RESOURCE_CATALOG as c
        inner join BOOTCAMP.LEARNINGPATH.CATALOG_PUBLISHED as p
            on c.resource_id = p.resource_id
        where {where}
        """,
        params,
    )
    return rows, int(total["N"].iloc[0])


def choice(label: str, values) -> str | None:
    options = ["Any"] + sorted(v for v in values if v)
    picked = st.selectbox(label, options)
    return None if picked == "Any" else picked


def listed(values: pd.Series, name: str) -> list:
    """A list column from load_filter_values (arrays arrive as JSON text)."""
    raw = values[name.upper()]
    return json.loads(raw) if isinstance(raw, str) else list(raw or [])


st.caption(
    "Published learning resources for Data/AI, DevOps, Product Management and "
    "UX Design. Only resources the Curator published or a reviewer approved "
    "appear here."
)
header = st.empty()

with st.form("filters"):
    search = st.text_input("Search title and description", max_chars=100)
    cols = st.columns(3)
    with cols[0]:
        domain_label = st.selectbox("Domain", ["Any"] + list(DOMAIN_LABELS.values()))
    with st.spinner("Loading filters..."):
        values = load_filter_values().iloc[0]

    with cols[1]:
        data_source = choice("Source", listed(values, "data_source"))
    with cols[2]:
        cost_type = choice("Cost", listed(values, "cost_type"))
    cols = st.columns(3)
    with cols[0]:
        length_type = choice("Length", listed(values, "length_type"))
    with cols[1]:
        fmt = choice("Format", listed(values, "format"))
    with cols[2]:
        level = choice("Level", listed(values, "level"))
    cols = st.columns(2)
    with cols[0]:
        sort = st.selectbox("Sort by", list(SORT_COLUMNS))
    with cols[1]:
        direction = st.radio(
            "Order",
            [
                "Descending (newest, highest, Z–A first)",
                "Ascending (oldest, lowest, A–Z first)",
            ],
            horizontal=True,
        )
    st.form_submit_button("Search", type="primary")

filters = {
    "search": search.strip(),
    "domain": next((k for k, v in DOMAIN_LABELS.items() if v == domain_label), None),
    "data_source": data_source,
    "cost_type": cost_type,
    "length_type": length_type,
    "format": fmt,
    "level": level,
}
descending = direction.startswith("Descending")

# A new search starts again at the first page.
key = (tuple(sorted(filters.items())), sort, descending)
if st.session_state.get("catalog_key") != key:
    st.session_state.catalog_key = key
    st.session_state.catalog_offset = 0
offset = st.session_state.catalog_offset

with st.spinner("Loading the catalog..."):
    head = load_header().iloc[0]
    rows, total = load_page(filters, sort, descending, offset)

header.markdown(
    f"**{int(head['PUBLISHED']):,}** published resources · Last refreshed "
    f"**{pd.Timestamp(head['LAST_REFRESHED']).strftime('%Y-%m-%d %H:%M %Z')}**"
)

shown_to = min(offset + PAGE_SIZE, total)
st.write(f"Showing {offset + 1 if total else 0:,}–{shown_to:,} of {total:,}")
st.dataframe(
    rows,
    hide_index=True,
    use_container_width=True,
    column_config={
        "TITLE": "Title",
        "URL": st.column_config.LinkColumn("Link", display_text="Open"),
        "DATA_SOURCE": "Source",
        "DOMAINS": "Domains",
        "FORMAT": "Format",
        "LEVEL": "Level",
        "EST_HOURS": st.column_config.NumberColumn("Hours", format="%.1f"),
        "DOMAIN_CONFIDENCE": st.column_config.NumberColumn(
            "Domain confidence", format="%.2f"
        ),
        "LENGTH_TYPE": "Length",
        "COST_TYPE": "Cost",
        "PRICE": st.column_config.NumberColumn("Price", format="%.2f"),
        "CONTENT_NOTE": "Note",
        "SOURCE_FILE_PATH": "Extracted from",
        "LOADED_AT": st.column_config.DatetimeColumn(
            "Loaded", format="YYYY-MM-DD HH:mm"
        ),
    },
)

cols = st.columns(2)
with cols[0]:
    if st.button("Previous 200", disabled=offset == 0):
        st.session_state.catalog_offset = max(0, offset - PAGE_SIZE)
        st.rerun()
with cols[1]:
    if st.button("Next 200", disabled=shown_to >= total):
        st.session_state.catalog_offset = offset + PAGE_SIZE
        st.rerun()
