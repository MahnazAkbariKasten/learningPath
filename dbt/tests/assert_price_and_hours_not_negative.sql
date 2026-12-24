-- Price and estimated hours can never be negative.
-- Returns the offending rows; the test passes when none are returned.
-- Docs: docs/technical_manual.md 5.2

select
    resource_id,
    data_source,
    price,
    est_hours
from {{ ref('int_resources_unified') }}
where
    price < 0
    or est_hours < 0
