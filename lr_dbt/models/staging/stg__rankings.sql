-- =============================================================================
-- Model: stg__rankings
-- Grain: one row per ranking_id
-- Description: Cleans and unifies the raw rankings export from the CMS.
--              Handles dual-schema coexistence (ranking_tier vs tier_rank)
--              following the 18:45 UTC CMS deployment. Deduplicates on
--              ranking_id keeping the latest modified row. Filters invalid
--              firm_refs. Standardises post_status and ranking_type casing.
-- =============================================================================

WITH source AS (
    -- Pull raw data untouched. No transformations here.
    SELECT * FROM {{ source('raw', 'raw_rankings') }}
),

fix_schema AS (
    -- Resolve dual-schema coexistence and standardise dirty values.
    -- After the 18:45 UTC CMS deployment, ranking_tier (old, integer) and
    -- tier_rank (new, varchar) coexist in the same table. Old rows have
    -- ranking_tier populated, new rows have tier_rank populated.
    -- tier_rank also contains dirty values like 'TIER_3' alongside plain '3'.
    SELECT
        ranking_id,
        edition_year,
        edition_id,
        firm_ref,
        practice_area_id,

        -- Unify old schema (ranking_tier integer) and new schema (tier_rank varchar)
        -- First strip 'TIER_' prefix from tier_rank dirty values e.g. TIER_3 -> 3
        -- Then COALESCE: prefer tier_rank (new schema) over ranking_tier (old schema)
        -- TRY_CAST handles gracefully if tier_rank contains non-numeric values -> NULL
        TRY_CAST(
            COALESCE(
                REPLACE(UPPER(tier_rank), 'TIER_', ''),
                CAST(ranking_tier AS VARCHAR)
            ) AS INTEGER
        )                                                   AS ranking_tier,

        -- Normalise ranking_type — CMS introduced typos and casing variants
        -- 'Firm Recommended', 'firm reccommended', 'firm_recommended' -> 'firm recommended'
        -- 'firm to watch' variants -> 'firm to watch'
        CASE
            WHEN LOWER(REPLACE(ranking_type, '_', ' ')) IN (
                'firm recommended',
                'firm reccommended'
            ) THEN 'firm recommended'
            WHEN LOWER(REPLACE(ranking_type, '_', ' ')) = 'firm to watch'
                THEN 'firm to watch'
            ELSE LOWER(TRIM(ranking_type))
        END                                                 AS ranking_type,

        -- Standardise post_status to lowercase
        -- Old schema: 'Publish', 'Draft' — new schema: 'publish', 'draft'
        LOWER(TRIM(post_status))                            AS post_status,

        -- Standardise publication_status to lowercase for consistency
        LOWER(TRIM(publication_status))                     AS publication_status,

        -- listing_type is a new nullable field introduced in the new schema
        -- NULL for all pre-migration rows — this is expected and valid
        listing_type,

        commentary,
        modified_ts,

        -- Keep tier_rank raw for the new schema column
        tier_rank,

        -- Keep ranking_tier raw for the old schema column
        ranking_tier AS ranking_tier_raw

    FROM source
),

deduplicate AS (
    -- Deduplicate on ranking_id keeping the most recently modified row.
    -- Duplicate ranking_ids cause double-counting in the Top Tier Firms widget
    -- which directly caused the 15% count regression in the incident.
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY ranking_id
            ORDER BY modified_ts DESC
        ) AS row_num
    FROM fix_schema
),

filter_invalid AS (
    -- Filter out rows where firm_ref is invalid.
    -- Invalid is defined as:
    --   1. NULL firm_ref — cannot be joined to any firm downstream
    --   2. firm_ref not matching format F followed by digits e.g. F0513
    --      Includes literal '0' values and malformed refs like 'UNKNOWN'
    -- These rows are useless downstream and must not reach the mart.
    SELECT *
    FROM deduplicate
    WHERE row_num = 1
      AND firm_ref IS NOT NULL
      AND regexp_matches(firm_ref, '^F[0-9]+$')
)

-- Final SELECT — cast all columns to correct types and order logically
SELECT
    -- Primary key
    CAST(ranking_id AS VARCHAR)                             AS ranking_id,

    -- Edition identifiers
    TRY_CAST(edition_year AS INTEGER)                       AS edition_year,
    CAST(edition_id AS VARCHAR)                             AS edition_id,

    -- Entity identifiers
    CAST(firm_ref AS VARCHAR)                               AS firm_ref,
    CAST(practice_area_id AS VARCHAR)                       AS practice_area_id,

    -- Ranking attributes
    ranking_tier,
    CAST(ranking_type AS VARCHAR)                           AS ranking_type,
    CAST(listing_type AS VARCHAR)                           AS listing_type,
    CAST(commentary AS VARCHAR)                             AS commentary,

    -- Status fields
    CAST(post_status AS VARCHAR)                            AS post_status,
    CAST(publication_status AS VARCHAR)                     AS publication_status,

    -- Timestamps
    TRY_CAST(modified_ts AS TIMESTAMP)                      AS modified_ts

FROM filter_invalid