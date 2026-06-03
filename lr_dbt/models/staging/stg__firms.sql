/*
Model: stg__firms
Grain: one row per firm_ref
Description: Passthrough staging model for the firms reference table.
             Clean source with no known issues. Applies explicit type
             casting only.
*/

WITH source AS (
    SELECT * FROM {{ source('raw', 'raw_firms') }}
)

SELECT
    CAST(firm_ref AS VARCHAR)           AS firm_ref,
    CAST(firm_name AS VARCHAR)          AS firm_name,
    CAST(country AS VARCHAR)            AS country,
    CAST(city AS VARCHAR)               AS city,
    TRY_CAST(established_year AS INTEGER) AS established_year,
    CAST(is_active AS BOOLEAN)          AS is_active,
    TRY_CAST(created_at AS TIMESTAMP)   AS created_at,
    TRY_CAST(updated_at AS TIMESTAMP)   AS updated_at

FROM source