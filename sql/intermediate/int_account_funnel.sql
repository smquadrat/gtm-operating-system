-- =============================================================================
-- int_account_funnel: one row per account with the furthest funnel step,
-- per-step flags, latest usage snapshot and won-deal outcome.
-- Shared by the activation funnel, PQL scoring and capacity marts.
-- =============================================================================

-- name: int_account_funnel
CREATE OR REPLACE TEMP VIEW int_account_funnel AS
WITH steps AS (
    SELECT
        account_id,
        BOOL_OR(step_number = 1)                                             AS s1_signup,
        BOOL_OR(step_number = 2)                                             AS s2_workspace,
        BOOL_OR(step_number = 3)                                             AS s3_sso_api_key,
        BOOL_OR(step_number = 4)                                             AS s4_prod_traffic,
        BOOL_OR(step_number = 5)                                             AS s5_paid,
        MAX(step_number)                                                     AS max_step
    FROM stg_product_events
    GROUP BY account_id
),
latest AS (
    -- Most recent telemetry row per account.
    SELECT
        account_id,
        weekly_active_devs,
        api_calls_7d,
        api_calls_prev_7d,
        wow_api_growth
    FROM stg_product_events
    QUALIFY ROW_NUMBER() OVER (PARTITION BY account_id ORDER BY event_ts DESC, step_number DESC) = 1
),
won AS (
    SELECT account_id, acv_usd, sales_cycle_days
    FROM stg_opportunities
    WHERE is_won
),
any_opp AS (
    SELECT DISTINCT account_id FROM stg_opportunities
)
SELECT
    a.*,
    st.s1_signup,
    st.s2_workspace,
    st.s3_sso_api_key,
    st.s4_prod_traffic,
    st.s5_paid,
    st.max_step,
    l.weekly_active_devs,
    l.api_calls_7d,
    l.api_calls_prev_7d,
    l.wow_api_growth,
    w.acv_usd                                                                AS won_acv_usd,
    w.sales_cycle_days                                                       AS won_cycle_days,
    ao.account_id IS NOT NULL                                                AS has_opportunity
FROM stg_accounts AS a
JOIN steps   AS st USING (account_id)
JOIN latest  AS l  USING (account_id)
LEFT JOIN won     AS w  USING (account_id)
LEFT JOIN any_opp AS ao USING (account_id);
