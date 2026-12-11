-- =============================================================================
-- stg_accounts: accounts with typed cohort fields and ownership flag.
-- =============================================================================

-- name: stg_accounts
CREATE OR REPLACE TEMP VIEW stg_accounts AS
SELECT
    a.account_id,
    a.company_domain,
    a.segment,
    a.region,
    CAST(a.signup_date AS DATE)                                              AS signup_date,
    CAST(DATE_TRUNC('quarter', a.signup_date) AS DATE)                       AS cohort_quarter_start,
    STRFTIME(a.signup_date, '%Y') || '-Q' || CAST(QUARTER(a.signup_date) AS VARCHAR) AS cohort_quarter,
    a.employee_band,
    a.is_ai_native,
    a.owner_rep_id,
    a.owner_rep_id IS NULL                                                   AS is_unassigned,
    DATE_DIFF('day', a.signup_date, s.as_of_date)                            AS days_since_signup
FROM accounts AS a
CROSS JOIN stg_snapshot AS s;
