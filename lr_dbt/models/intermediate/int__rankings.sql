/*
 Model: int__rankings
 Grain: one row per ranking_id
 Description: Enriches staged rankings with firm and practice area display
              names. Derives ranking_decision_status using business rules
              provided by the editorial team. All rankings from stg__rankings
              are preserved via LEFT JOIN — unresolvable firm_refs or
              practice_area_ids surface as nulls rather than silent row loss.
*/

WITH rankings AS (
    SELECT * FROM {{ ref('stg__rankings') }}
),

firms AS (
    SELECT * FROM {{ ref('stg__firms') }}
),

practice_areas AS (
    SELECT * FROM {{ ref('stg__practice_areas') }}
),

joined AS (
    SELECT
        -- Edition identifiers
        r.edition_year,
        r.edition_id,

        -- Geography (resolved from firms)
        f.country,
        f.city,

        -- Entity identifiers
        r.firm_ref,
        f.firm_name,
        r.practice_area_id,
        pa.practice_group,
        pa.practice_area,
        pa.sub_practice_area,

        -- Ranking attributes
        r.ranking_id,
        r.ranking_tier,
        r.ranking_type,
        r.listing_type,
        r.commentary,

        -- Status fields
        -- ranking_decision_status business rules:
        -- Rule 1: firm recommended + tier 0 = not ranked
        --         These are placeholder entries with no actual tier assigned
        -- Rule 2: firm to watch + tier 0 + post_status != publish = not ranked
        --         Unpublished watch entries with no tier are not active rankings
        -- Rule 3: all other cases = ranked
        --         Includes published firm to watch entries regardless of tier
        CASE
            WHEN r.ranking_type = 'firm recommended'
                AND r.ranking_tier = 0
                THEN 'not ranked'
            WHEN r.ranking_type = 'firm to watch'
                AND r.ranking_tier = 0
                AND r.post_status != 'publish'
                THEN 'not ranked'
            ELSE 'ranked'
        END                             AS ranking_decision_status,

        r.post_status,
        r.publication_status,

        -- Timestamps
        r.modified_ts

    FROM rankings r
    LEFT JOIN firms f
        ON r.firm_ref = f.firm_ref
    LEFT JOIN practice_areas pa
        ON r.practice_area_id = pa.practice_area_id
)

SELECT * FROM joined