-- Every item in int_resources_unified must be in exactly one of
-- dim_resource_catalog (passed) or quarantine_resources (failed a rule):
-- none lost, none in both.
-- Returns the items that break this; the test passes when none are returned.
-- Docs: docs/technical_manual.md 5.2

with placed as (

    select
        resource_id,
        1 as in_catalog,
        0 as in_quarantine
    from {{ ref('dim_resource_catalog') }}
    union all
    select
        resource_id,
        0 as in_catalog,
        1 as in_quarantine
    from {{ ref('quarantine_resources') }}

),

counted as (

    select
        u.resource_id,
        coalesce(sum(p.in_catalog), 0) as catalog_rows,
        coalesce(sum(p.in_quarantine), 0) as quarantine_rows
    from {{ ref('int_resources_unified') }} as u
    left join placed as p on u.resource_id = p.resource_id
    group by u.resource_id

)

select *
from counted
where catalog_rows + quarantine_rows != 1
