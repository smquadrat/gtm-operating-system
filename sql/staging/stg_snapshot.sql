-- =============================================================================
-- stg_snapshot: one-row view holding the warehouse snapshot date.
-- Every downstream model reads dates from here instead of CURRENT_DATE so
-- results are reproducible.
-- =============================================================================

-- name: stg_snapshot
CREATE OR REPLACE TEMP VIEW stg_snapshot AS
SELECT
    MAX(signup_date)                                 AS as_of_date,
    CAST(DATE_TRUNC('quarter', MAX(signup_date)) AS DATE) AS quarter_start
FROM accounts;
