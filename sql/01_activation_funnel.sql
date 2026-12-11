-- =============================================================================
-- 01_activation_funnel.sql
-- Cohort activation funnel: step-by-step conversion by signup quarter and
-- segment, plus the quarter-over-quarter change in the Step 2 -> Step 3 rate.
--
-- Question answered: where in the activation path are accounts stalling, for
-- which segments and since when?
--
-- Conventions
--   * Reads from int_account_funnel (sql/intermediate), which is built on the
--     staging views in sql/staging.
--   * Cohorts need 30 days of age before they count. Step 3 lands within ~2
--     weeks of signup, so younger accounts would read as false drop-off.
--   * Every ratio uses NULLIF on the denominator.
--   * Each "-- name:" block is one statement. The dashboard and tests execute
--     the blocks in order and read the result of each SELECT block by name.
-- =============================================================================

-- name: funnel_base
CREATE OR REPLACE TEMP VIEW funnel_base AS
SELECT
    account_id,
    segment,
    region,
    signup_date,
    cohort_quarter_start,
    cohort_quarter,
    s1_signup,
    s2_workspace,
    s3_sso_api_key,
    s4_prod_traffic,
    s5_paid
FROM int_account_funnel
WHERE days_since_signup >= 30;   -- cohort maturity window

-- name: funnel_matrix
-- Cohort x segment conversion matrix. Each rate is conditional on reaching the
-- prior step, so it shows which transition is losing accounts.
SELECT
    segment,
    cohort_quarter,
    cohort_quarter_start,
    COUNT(*)                                                                  AS signups,
    COUNT_IF(s2_workspace)                                                    AS workspace_created,
    COUNT_IF(s3_sso_api_key)                                                  AS sso_or_api_key,
    COUNT_IF(s4_prod_traffic)                                                 AS production_traffic,
    COUNT_IF(s5_paid)                                                         AS paid_conversion,
    ROUND(COUNT_IF(s2_workspace)    / NULLIF(COUNT_IF(s1_signup), 0), 4)      AS conv_s1_to_s2,
    ROUND(COUNT_IF(s3_sso_api_key)  / NULLIF(COUNT_IF(s2_workspace), 0), 4)   AS conv_s2_to_s3,
    ROUND(COUNT_IF(s4_prod_traffic) / NULLIF(COUNT_IF(s3_sso_api_key), 0), 4) AS conv_s3_to_s4,
    ROUND(COUNT_IF(s5_paid)         / NULLIF(COUNT_IF(s4_prod_traffic), 0), 4) AS conv_s4_to_s5,
    ROUND(COUNT_IF(s5_paid)         / NULLIF(COUNT_IF(s1_signup), 0), 4)      AS conv_signup_to_paid
FROM funnel_base
GROUP BY segment, cohort_quarter, cohort_quarter_start
ORDER BY segment, cohort_quarter_start;

-- name: funnel_stage_totals
-- Stage volumes for the funnel chart, by segment and in total.
WITH by_segment AS (
    SELECT
        segment,
        COUNT_IF(s1_signup)                                                   AS s1,
        COUNT_IF(s2_workspace)                                                AS s2,
        COUNT_IF(s3_sso_api_key)                                              AS s3,
        COUNT_IF(s4_prod_traffic)                                             AS s4,
        COUNT_IF(s5_paid)                                                     AS s5
    FROM funnel_base
    GROUP BY segment
    UNION ALL
    SELECT 'All Segments', COUNT_IF(s1_signup), COUNT_IF(s2_workspace), COUNT_IF(s3_sso_api_key),
           COUNT_IF(s4_prod_traffic), COUNT_IF(s5_paid)
    FROM funnel_base
),
unpivoted AS (
    UNPIVOT by_segment ON s1, s2, s3, s4, s5 INTO NAME step_key VALUE accounts
)
SELECT
    segment,
    CASE step_key
        WHEN 's1' THEN '01_signup'
        WHEN 's2' THEN '02_workspace_created'
        WHEN 's3' THEN '03_sso_or_api_key_configured'
        WHEN 's4' THEN '04_production_traffic_active'
        WHEN 's5' THEN '05_paid_conversion'
    END                                                                     AS step_name,
    accounts,
    ROUND(accounts / NULLIF(FIRST_VALUE(accounts) OVER w, 0), 4)              AS pct_of_signups,
    ROUND(accounts / NULLIF(LAG(accounts) OVER w, 0), 4)                      AS conv_from_prior_step
FROM unpivoted
WINDOW w AS (PARTITION BY segment ORDER BY step_key)
ORDER BY segment, step_name;

-- name: step3_qoq
-- Quarter-over-quarter change in the Step 2 -> Step 3 rate. LAG gives the
-- prior quarter; ROW_NUMBER ranks each segment's quarters by size of decline so
-- the cliff quarter is the rank-1 row with a drop of at least 10 points.
WITH step3 AS (
    SELECT
        segment,
        cohort_quarter,
        cohort_quarter_start,
        COUNT_IF(s2_workspace)                                                AS workspace_created,
        COUNT_IF(s3_sso_api_key)                                              AS sso_or_api_key,
        COUNT_IF(s3_sso_api_key) / NULLIF(COUNT_IF(s2_workspace), 0)          AS step3_rate
    FROM funnel_base
    GROUP BY segment, cohort_quarter, cohort_quarter_start
),
deltas AS (
    SELECT
        *,
        LAG(step3_rate) OVER (PARTITION BY segment ORDER BY cohort_quarter_start) AS prior_step3_rate
    FROM step3
),
ranked AS (
    SELECT
        *,
        step3_rate - prior_step3_rate                                  AS qoq_delta,
        ROW_NUMBER() OVER (
            PARTITION BY segment
            ORDER BY step3_rate - prior_step3_rate ASC NULLS LAST
        )                                                              AS decline_rank
    FROM deltas
)
SELECT
    segment,
    cohort_quarter,
    cohort_quarter_start,
    workspace_created,
    sso_or_api_key,
    ROUND(step3_rate, 4)                                                      AS step3_rate,
    ROUND(prior_step3_rate, 4)                                                AS prior_step3_rate,
    ROUND(qoq_delta * 100, 1)                                                 AS qoq_delta_pp,
    (decline_rank = 1 AND qoq_delta <= -0.10)                          AS is_step3_cliff
FROM ranked
ORDER BY segment, cohort_quarter_start;

-- name: step3_significance
-- Two-proportion z-test of each cohort's Step 3 rate against the prior
-- cohort, pooled standard error. |z| > 1.96 is significant at alpha = 0.05.
-- p-values are computed from z in Python (DuckDB has no normal CDF).
WITH step3 AS (
    SELECT
        segment,
        cohort_quarter,
        cohort_quarter_start,
        COUNT_IF(s2_workspace)                                                AS n,
        COUNT_IF(s3_sso_api_key)                                              AS x
    FROM funnel_base
    GROUP BY segment, cohort_quarter, cohort_quarter_start
),
paired AS (
    SELECT
        *,
        LAG(n) OVER (PARTITION BY segment ORDER BY cohort_quarter_start)      AS n_prior,
        LAG(x) OVER (PARTITION BY segment ORDER BY cohort_quarter_start)      AS x_prior
    FROM step3
)
SELECT
    segment,
    cohort_quarter,
    cohort_quarter_start,
    n                                                                         AS workspace_created,
    n_prior                                                                   AS workspace_created_prior,
    ROUND(x / NULLIF(n, 0), 4)                                                AS step3_rate,
    ROUND(x_prior / NULLIF(n_prior, 0), 4)                                    AS prior_step3_rate,
    ROUND(
        (x / NULLIF(n, 0) - x_prior / NULLIF(n_prior, 0))
        / NULLIF(SQRT(
            ((x + x_prior) / NULLIF(n + n_prior, 0))
            * (1 - (x + x_prior) / NULLIF(n + n_prior, 0))
            * (1.0 / NULLIF(n, 0) + 1.0 / NULLIF(n_prior, 0))
        ), 0),
    3)                                                                        AS z_score
FROM paired
WHERE n_prior IS NOT NULL
ORDER BY segment, cohort_quarter_start;

-- name: step3_did
-- Difference-in-differences against a control group of the segments with no
-- setup-path change (Enterprise and AI_Native, pooled). A dip that hits every
-- segment in the same quarter (seasonality, traffic mix) cancels out. A break
-- in one segment shows up as a gap against the control. all_segment_dip flags quarters where every
-- segment declined QoQ and the average decline is at least 2 points.
WITH rates AS (
    SELECT
        segment,
        cohort_quarter,
        cohort_quarter_start,
        COUNT_IF(s3_sso_api_key) / NULLIF(COUNT_IF(s2_workspace), 0)          AS step3_rate
    FROM funnel_base
    GROUP BY segment, cohort_quarter, cohort_quarter_start
),
indexed AS (
    SELECT
        *,
        step3_rate - FIRST_VALUE(step3_rate) OVER (
            PARTITION BY segment ORDER BY cohort_quarter_start
        )                                                                     AS change_vs_first,
        step3_rate - LAG(step3_rate) OVER (
            PARTITION BY segment ORDER BY cohort_quarter_start
        )                                                                     AS qoq_delta
    FROM rates
),
control_rates AS (
    SELECT
        cohort_quarter_start,
        COUNT_IF(s3_sso_api_key) / NULLIF(COUNT_IF(s2_workspace), 0)          AS control_rate
    FROM funnel_base
    WHERE segment IN ('Enterprise', 'AI_Native')
    GROUP BY cohort_quarter_start
),
control AS (
    SELECT
        cohort_quarter_start,
        control_rate - FIRST_VALUE(control_rate) OVER (ORDER BY cohort_quarter_start) AS control_change
    FROM control_rates
),
quarter_flags AS (
    SELECT
        cohort_quarter_start,
        BOOL_AND(qoq_delta < 0) AND AVG(qoq_delta) <= -0.02                   AS all_segment_dip
    FROM indexed
    WHERE qoq_delta IS NOT NULL
    GROUP BY cohort_quarter_start
)
SELECT
    i.segment,
    i.cohort_quarter,
    i.cohort_quarter_start,
    ROUND(i.step3_rate, 4)                                                    AS step3_rate,
    ROUND(i.change_vs_first * 100, 1)                                         AS change_vs_first_pp,
    ROUND(c.control_change * 100, 1)                                          AS control_change_pp,
    ROUND((i.change_vs_first - c.control_change) * 100, 1)                    AS did_effect_pp,
    COALESCE(q.all_segment_dip, FALSE)                                        AS all_segment_dip
FROM indexed AS i
JOIN control AS c USING (cohort_quarter_start)
LEFT JOIN quarter_flags AS q USING (cohort_quarter_start)
ORDER BY i.segment, i.cohort_quarter_start;
