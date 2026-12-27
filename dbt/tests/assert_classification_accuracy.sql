-- Domain classification must agree with the hand labels on at least
-- min_classification_accuracy (85%) of the labeled sample.
-- A row agrees when the hand label is any of the domains the pipeline tagged,
-- or the hand label is 'none' and the pipeline tagged no domain.
-- Labels: seed labeled_sample_annotated (rubric v2 review pass).
-- Returns one row with the counts when agreement is too low; passes when empty.
-- Docs: docs/technical_manual.md 5.6

with labels as (

    select
        resource_id,
        my_domain
    from {{ ref('labeled_sample_annotated') }}

),

compared as (

    select
        l.resource_id,
        coalesce(
            array_contains(l.my_domain::variant, c.domains)
            or (
                l.my_domain = 'none' and coalesce(array_size(c.domains), 0) = 0
            ),
            false
        ) as agrees
    -- A labeled row missing from the classification counts as a miss.
    from labels as l
    left join {{ ref('int_domain_classified') }} as c
        on l.resource_id = c.resource_id

),

summary as (

    select
        count(*) as labeled_rows,
        count_if(agrees) as agreeing_rows,
        count_if(agrees) / count(*) as accuracy
    from compared

)

select *
from summary
where accuracy < {{ var('min_classification_accuracy') }}
