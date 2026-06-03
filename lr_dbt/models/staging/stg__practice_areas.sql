/*
 Model: stg__practice_areas
 Grain: one row per practice_area_id
 Description: Passthrough staging model for the practice areas taxonomy.
              Clean source with no known issues. Applies explicit type
              casting only.
*/

WITH source AS (
    SELECT * FROM {{ source('raw', 'raw_practice_areas') }}
)

SELECT
    CAST(practice_area_id AS VARCHAR)   AS practice_area_id,
    CAST(practice_group AS VARCHAR)     AS practice_group,
    CAST(practice_area AS VARCHAR)      AS practice_area,
    CAST(sub_practice_area AS VARCHAR)  AS sub_practice_area,
    CAST(country AS VARCHAR)            AS country,
    CAST(is_active AS BOOLEAN)          AS is_active

FROM source