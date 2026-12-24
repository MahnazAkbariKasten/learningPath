-- An item is tagged with each domain at most once.
-- Returns duplicated item + domain pairs; passes when none are returned.
-- Docs: docs/technical_manual.md 5.2

select
    resource_id,
    domain,
    count(*) as tag_rows
from {{ ref('resource_domains') }}
group by resource_id, domain
having count(*) > 1
