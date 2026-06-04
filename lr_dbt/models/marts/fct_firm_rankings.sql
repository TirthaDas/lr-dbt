/*
 Model: fct_firm_rankings
 Grain: one row per ranking_id
 Description: Final mart for the Top Tier Firms client product. Sources from
              int__rankings and adds derived boolean flags for efficient
              filtering by the API widget. Materialised as a table for fast
              reads by the downstream API.
 Derived flags justification:
   is_ranked: primary filter for the widget, avoids repeated CASE logic
   is_published: widget only shows published rankings, pre-computed here
   is_top_tier: tier 1 firms are the primary widget view, flag avoids
                repeated WHERE ranking_tier = 1 in API queries
   is_premium: premium listings are displayed with a badge in the widget
   is_vip: vip listings have elevated placement in the widget
   is_active_firm: filters inactive firms without requiring a join at query time
*/
SELECT
    -- Edition identifiers
    edition_year,
    edition_id,

    -- Geography
    country,
    city,

    -- Entity identifiers
    firm_ref,
    firm_name,
    practice_area_id,
    practice_group,
    practice_area,
    sub_practice_area,

    -- Ranking attributes
    ranking_id,
    ranking_tier,
    ranking_type,
    listing_type,
    commentary,

    -- Status fields
    ranking_decision_status,
    post_status,
    publication_status,

    -- Derived boolean flags for the Top Tier Firms widget
    -- Pre-computed to avoid repeated CASE logic in API queries
    CASE WHEN ranking_decision_status = 'ranked'  THEN TRUE ELSE FALSE END  AS is_ranked,
    CASE WHEN post_status = 'publish'             THEN TRUE ELSE FALSE END  AS is_published,
    CASE WHEN ranking_tier = 1                    THEN TRUE ELSE FALSE END  AS is_top_tier,
    CASE WHEN listing_type = 'premium'            THEN TRUE ELSE FALSE END  AS is_premium,
    CASE WHEN listing_type = 'vip'                THEN TRUE ELSE FALSE END  AS is_vip,

    -- Timestamps
    modified_ts

FROM {{ ref('int__rankings') }}