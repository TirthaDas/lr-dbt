-- =============================================================================
-- Model: stg__submissions
-- Grain: one row per submission_id
-- Description: Cleans the raw submissions portal data. Deduplicates on
--              submission_id keeping the latest submitted_at row. Filters
--              invalid firm_refs and malformed emails. Normalises
--              submission_type casing variants. Handles reversed timestamps.
-- Note: Business grain deduplication (one submission per firm + practice area
--       + edition) is intentionally NOT applied here — that belongs in the
--       intermediate layer where business rules are applied. Staging cleans
--       the source at its natural key grain only.
-- =============================================================================

WITH source AS (
    -- Pull raw data untouched. No transformations here.
    SELECT * FROM {{ source('raw', 'raw_submissions') }}
),

fix_values AS (
    -- Normalise dirty values and handle type issues.
    SELECT
        submission_id,
        firm_ref,
        practice_area_id,
        edition_year,

        -- Normalise submission_type — raw contains FIRM, Law Firm, law_firm
        -- all representing the same type as 'firm'. 'individual' is kept as-is.
        CASE
            WHEN LOWER(REPLACE(submission_type, '_', ' ')) IN (
                'firm',
                'law firm'
            ) THEN 'firm'
            ELSE LOWER(TRIM(submission_type))
        END                                             AS submission_type,

        -- Lowercase and trim email for consistency
        -- Malformed emails are filtered in filter_invalid CTE below
        LOWER(TRIM(submitted_by_email))                 AS submitted_by_email,

        submitted_at,
        created_ts,
        num_referees,

        -- Lowercase status for consistency
        LOWER(TRIM(status))                             AS status

    FROM source
),

deduplicate AS (
    -- Deduplicate on submission_id keeping the most recently submitted row.
    -- Duplicate submission_ids indicate the submissions portal sent the same
    -- submission more than once — keep the latest version only.
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY submission_id
            ORDER BY submitted_at DESC
        ) AS row_num
    FROM fix_values
),

filter_invalid AS (
    -- Apply all filters in one place for clarity.
    -- 1. Keep only latest row per submission_id
    -- 2. Filter invalid firm_refs (null or not matching F followed by digits)
    -- 3. Filter malformed emails (must contain @ with content on both sides)
    -- 4. Filter rows where submitted_at is before created_ts — logically
    --    impossible, indicates data entry error in the submissions portal
    -- 5. Filter future-dated submitted_at — data entry errors
    SELECT *
    FROM deduplicate
    WHERE row_num = 1
      AND firm_ref IS NOT NULL
      AND regexp_matches(firm_ref, '^F[0-9]+$')
      AND regexp_matches(submitted_by_email, '^[^@]+@[^@]+\.[^@]+$')
      --   AND submitted_by_email LIKE '%@%.%' -- simpler regex that just checks for presence of @ and . — but allows malformed emails like test@com
      AND TRY_CAST(submitted_at AS TIMESTAMP) >= TRY_CAST(created_ts AS TIMESTAMP)
      AND TRY_CAST(submitted_at AS TIMESTAMP) <= CURRENT_TIMESTAMP
)

-- Final SELECT — cast all columns to correct types and order logically
SELECT
    -- Primary key
    CAST(submission_id AS VARCHAR)                      AS submission_id,

    -- Entity identifiers
    CAST(firm_ref AS VARCHAR)                           AS firm_ref,
    CAST(practice_area_id AS VARCHAR)                   AS practice_area_id,
    TRY_CAST(edition_year AS INTEGER)                   AS edition_year,

    -- Submission attributes
    CAST(submission_type AS VARCHAR)                    AS submission_type,
    CAST(submitted_by_email AS VARCHAR)                 AS submitted_by_email,
    TRY_CAST(num_referees AS INTEGER)                   AS num_referees,
    CAST(status AS VARCHAR)                             AS status,

    -- Timestamps
    TRY_CAST(submitted_at AS TIMESTAMP)                 AS submitted_at,
    TRY_CAST(created_ts AS TIMESTAMP)                   AS created_ts

FROM filter_invalid